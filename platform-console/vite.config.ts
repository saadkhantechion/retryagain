import { defineConfig } from "vite";
export default defineConfig({
  server: { port: 5174, proxy: { "/platform": "http://127.0.0.1:8083" } },
});
