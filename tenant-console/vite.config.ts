import { defineConfig } from "vite";
export default defineConfig({
  server: {
    proxy: {
      "/transactions": "http://127.0.0.1:8080",
      "/management": "http://127.0.0.1:8081",
    },
  },
});
