// Local server for the "Bên thử" Web build (lib/main_test_party.dart).
//
// Serves build/web-test-party on loopback and relays /coordinator and
// /notary to the deployed services server-side. The browser then only talks
// to its own origin, so the deployed coordinator's CORS allow-list (which
// only admits the public Web origin) does not need to change, and the phone
// app and this page share the same coordinator sessions.
//
// The relay forwards only what the app needs: method, path, query, body,
// Content-Type and the per-session Authorization capability (coordinator
// only). It binds to 127.0.0.1, so nothing on the LAN can use it.
import { createServer } from "node:http";
import { readFile, stat } from "node:fs/promises";
import { extname, join, normalize, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const here = fileURLToPath(new URL(".", import.meta.url));
const webRoot = resolve(process.env.WEB_ROOT || join(here, "../../build/web-test-party"));
const coordinatorUpstream = (process.env.COORDINATOR_UPSTREAM ||
  "https://civiltrust-app.cdzungx.workers.dev/coordinator").replace(/\/+$/, "");
const notaryUpstream = (process.env.NOTARY_UPSTREAM ||
  "https://civiltrust-service.cdzungx.workers.dev").replace(/\/+$/, "");
const port = Number(process.env.PORT || 8795);

// Coordinator accepts up to 16 MB per request; leave headroom for JSON.
const maxCoordinatorBody = 17 * 1024 * 1024;
const maxNotaryBody = 64 * 1024;
const notaryPaths = /^\/(health|api\/v1\/agreements(\/[A-Za-z0-9_/-]+)?)$/;
const coordinatorPaths = /^(\/[A-Za-z0-9_.\/-]*)?$/;

const types = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json",
  ".wasm": "application/wasm",
  ".css": "text/css",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".otf": "font/otf",
  ".ttf": "font/ttf",
  ".bin": "application/octet-stream",
};

async function readBody(request, limit) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > limit) return null;
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

async function relay(request, response, target, { forwardAuth, limit }) {
  const headers = {};
  const contentType = request.headers["content-type"];
  if (contentType) headers["content-type"] = contentType;
  if (forwardAuth && request.headers.authorization) {
    headers.authorization = request.headers.authorization;
  }
  let body;
  if (!["GET", "HEAD"].includes(request.method)) {
    body = await readBody(request, limit);
    if (body === null) {
      response.writeHead(413).end();
      return;
    }
  }
  let upstream;
  try {
    upstream = await fetch(target, {
      method: request.method,
      headers,
      body,
      signal: AbortSignal.timeout(30000),
    });
  } catch {
    response.writeHead(502, { "content-type": "application/json" })
      .end(JSON.stringify({ error: "Upstream unavailable" }));
    return;
  }
  const buffer = Buffer.from(await upstream.arrayBuffer());
  response.writeHead(upstream.status, {
    "content-type": upstream.headers.get("content-type") ?? "application/json",
    "cache-control": "no-store",
  }).end(buffer);
}

async function serveStatic(url, response) {
  let path = decodeURIComponent(url.pathname);
  if (path.endsWith("/")) path += "index.html";
  let file = normalize(join(webRoot, path));
  if (file !== webRoot && !file.startsWith(webRoot + sep)) {
    response.writeHead(403).end();
    return;
  }
  try {
    if (!(await stat(file)).isFile()) throw new Error();
  } catch {
    // Single-page app: unknown paths load the shell.
    file = join(webRoot, "index.html");
  }
  const data = await readFile(file);
  response.writeHead(200, {
    "content-type": types[extname(file)] ?? "application/octet-stream",
    "cache-control": "no-cache",
  }).end(data);
}

const server = createServer(async (request, response) => {
  try {
    const url = new URL(request.url, "http://127.0.0.1");
    if (url.pathname === "/coordinator" || url.pathname.startsWith("/coordinator/")) {
      const rest = url.pathname.slice("/coordinator".length);
      if (!coordinatorPaths.test(rest)) {
        response.writeHead(404).end();
        return;
      }
      await relay(request, response, coordinatorUpstream + rest + url.search, {
        forwardAuth: true,
        limit: maxCoordinatorBody,
      });
      return;
    }
    if (url.pathname === "/notary" || url.pathname.startsWith("/notary/")) {
      const rest = url.pathname.slice("/notary".length) || "/";
      if (!notaryPaths.test(rest) || !["GET", "POST"].includes(request.method)) {
        response.writeHead(404).end();
        return;
      }
      await relay(request, response, notaryUpstream + rest + url.search, {
        forwardAuth: false,
        limit: maxNotaryBody,
      });
      return;
    }
    if (!["GET", "HEAD"].includes(request.method)) {
      response.writeHead(405, { allow: "GET, HEAD" }).end();
      return;
    }
    await serveStatic(url, response);
  } catch {
    if (!response.headersSent) response.writeHead(500).end();
  }
});

await stat(join(webRoot, "index.html")).catch(() => {
  console.error(`Chưa có bản build tại ${webRoot}. Chạy tool/test_party/run.ps1 trước.`);
  process.exit(1);
});
server.listen(port, "127.0.0.1", () => {
  console.log(`Bên thử: http://localhost:${port}`);
  console.log(`  coordinator → ${coordinatorUpstream}`);
  console.log(`  notary      → ${notaryUpstream}`);
});
