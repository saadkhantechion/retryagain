import { defineConfig } from "@playwright/test";
const target = new URL(process.env.E2E_URL || "http://127.0.0.1:4173");
if (
  target.href !== target.origin + "/" ||
  (target.protocol !== "https:" &&
    !["localhost", "127.0.0.1"].includes(target.hostname))
)
  throw Error("Expected a console origin using HTTPS or loopback");
export default defineConfig({
  testMatch: "*.spec.ts",
  workers: 1,
  retries: 0,
  timeout: 90000,
  expect: { timeout: 15000 },
  use: {
    baseURL: target.origin,
    browserName: "chromium",
    trace: "off",
    video: "off",
    screenshot: "off",
  },
  reporter: [["list"], ["html", { open: "never" }]],
});
