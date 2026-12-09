export default {
  worker: {
    name: "civiltrust-app",
    compatibilityDate: "2026-09-01",
    compatibilityFlags: ["nodejs_compat"],
    entrypoint: "coordinator/src/cf-worker.js",
    assets: {
      notFoundHandling: "single-page-application",
      runWorkerFirst: ["/coordinator", "/coordinator/*"],
    },
    exports: {
      CoordinatorDO: {
        type: "durable-object",
        storage: "sqlite",
      },
    },
    env: {
      APP_ENV: { type: "text", value: "staging" },
      ALLOWED_ORIGINS: {
        type: "text",
        value: "https://civiltrust-app.cdzungx.workers.dev",
      },
      ASSETS: { type: "assets" },
      COORDINATOR: {
        type: "durable-object",
        worker: "civiltrust-app",
        exportName: "CoordinatorDO",
      },
    },
  },
};
