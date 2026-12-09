import { Buffer } from "node:buffer";
globalThis.Buffer ??= Buffer;

import { DurableObject } from "cloudflare:workers";
import { createCoordinator } from "./coordinator.js";
import { coordinatorOptions } from "./cors.js";

function reviveBuffers(_key, value) {
  if (
    value &&
    typeof value === "object" &&
    value.type === "Buffer" &&
    Array.isArray(value.data)
  ) {
    return Buffer.from(value.data);
  }
  return value;
}

export class DurableSqliteSessionStore {
  constructor(sql) {
    this.sql = sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS sessions (
        id TEXT PRIMARY KEY,
        version INTEGER NOT NULL,
        expires_at INTEGER NOT NULL,
        data TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_sessions_expires_at ON sessions(expires_at);
    `);
  }

  get size() {
    const row = this.sql.exec("SELECT COUNT(*) AS count FROM sessions").one();
    return Number(row?.count ?? 0);
  }

  keys() {
    return [...this.sql.exec("SELECT id FROM sessions")].map((row) => row.id);
  }

  get(id) {
    const rows = this.sql.exec("SELECT data FROM sessions WHERE id = ?", id).toArray();
    if (rows.length === 0) return undefined;
    return JSON.parse(rows[0].data, reviveBuffers);
  }

  set(id, record, expectedVersion = null) {
    const jsonData = JSON.stringify(record);
    if (expectedVersion !== null) {
      const existing = this.sql.exec("SELECT version FROM sessions WHERE id = ?", id).toArray();
      if (existing.length === 0 || Number(existing[0].version) !== expectedVersion) {
        return false;
      }
      this.sql.exec(
        "UPDATE sessions SET version = ?, expires_at = ?, data = ? WHERE id = ? AND version = ?",
        record.version,
        record.expiresAt,
        jsonData,
        id,
        expectedVersion,
      );
      return true;
    }
    this.sql.exec(
      "INSERT OR REPLACE INTO sessions (id, version, expires_at, data) VALUES (?, ?, ?, ?)",
      id,
      record.version,
      record.expiresAt,
      jsonData,
    );
    return true;
  }

  delete(id) {
    this.sql.exec("DELETE FROM sessions WHERE id = ?", id);
    return true;
  }
}

async function runCoordinatorHandler(handler, request) {
  const url = new URL(request.url);
  let strippedPath = url.pathname;
  if (strippedPath === "/coordinator") {
    strippedPath = "/";
  } else if (strippedPath.startsWith("/coordinator/")) {
    strippedPath = strippedPath.slice("/coordinator".length);
  }

  const headers = {};
  for (const [key, value] of request.headers.entries()) {
    headers[key.toLowerCase()] = value;
  }

  const bodyBuffer =
    request.body != null && !["GET", "HEAD"].includes(request.method)
      ? Buffer.from(await request.arrayBuffer())
      : null;

  const nodeReq = {
    method: request.method,
    url: `${strippedPath}${url.search}`,
    headers,
    async *[Symbol.asyncIterator]() {
      if (bodyBuffer && bodyBuffer.length > 0) {
        yield bodyBuffer;
      }
    },
  };

  return await new Promise((resolve, reject) => {
    let statusCode = 200;
    let responseHeaders = {};
    const chunks = [];
    let ended = false;

    const nodeRes = {
      writeHead(status, extraHeaders = {}) {
        statusCode = status;
        responseHeaders = { ...responseHeaders, ...extraHeaders };
      },
      end(chunk) {
        if (ended) return;
        ended = true;
        if (chunk !== undefined && chunk !== null) {
          chunks.push(typeof chunk === "string" ? Buffer.from(chunk, "utf8") : chunk);
        }
        const nullBodyStatus = statusCode === 204 || statusCode === 304;
        const body = nullBodyStatus
          ? null
          : chunks.length > 0
            ? Buffer.concat(chunks)
            : null;
        resolve(new Response(body, { status: statusCode, headers: responseHeaders }));
      },
    };

    Promise.resolve(handler(nodeReq, nodeRes)).catch(reject);
  });
}

export class CoordinatorDO extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    const store = new DurableSqliteSessionStore(ctx.storage.sql);
    const { allowedOrigins } = coordinatorOptions(env);
    this.handler = createCoordinator({
      allowedOrigins,
      store,
    });
  }

  async fetch(request) {
    return await runCoordinatorHandler(this.handler, request);
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/coordinator" || url.pathname.startsWith("/coordinator/")) {
      const id = env.COORDINATOR.idFromName("singleton");
      const stub = env.COORDINATOR.get(id);
      return await stub.fetch(request);
    }
    return await env.ASSETS.fetch(request);
  },
};
