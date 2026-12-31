import { invoice } from "./local-fixture.js";
import { test as base, expect, type Page } from "@playwright/test";
import { setTimeout as wait } from "node:timers/promises";
import { TOTP } from "otpauth";

function required(name: string) {
  const value = process.env[name];
  if (!value) throw Error("Set " + name);
  return value;
}
const button = (page: Page, name: string) =>
  page.getByRole("button", { name, exact: true });
const test = base.extend<{ consolePage: Page }>({
  consolePage: async ({ page, baseURL }, use) => {
    await page.goto("/");
    const origin = new URL(baseURL!);
    if (["localhost", "127.0.0.1"].includes(origin.hostname)) {
      expect(new URL(page.url()).origin).toBe(baseURL);
      await page.getByLabel("Access token").fill(required("E2E_TOKEN"));
      await button(page, "Open console").click();
    } else {
      const domain = required("E2E_COGNITO_ORIGIN");
      if (!/^https:\/\/[\w-]+\.auth\.[\w-]+\.amazoncognito\.com$/.test(domain))
        throw Error("Expected Cognito hosted login origin");
      await button(page, "Sign in with Cognito").click();
      await page.waitForURL((url) => url.origin === domain);
      await page
        .locator("input[name=username]:visible")
        .first()
        .fill(required("E2E_USERNAME"));
      expect(new URL(page.url()).origin).toBe(domain);
      await page
        .locator("input[type=password]:visible")
        .first()
        .fill(required("E2E_PASSWORD"));
      const submit = () =>
        page
          .locator("input[type=submit]:visible,button[type=submit]:visible")
          .first()
          .click();
      await submit();
      const code = page.getByRole("textbox", { name: /authentication code/i });
      await code.waitFor({ timeout: 15000 });
      // Cognito rejects codes already consumed during enrollment or earlier tests.
      const otp = new TOTP({ secret: required("E2E_TOTP_SECRET") });
      await wait(otp.period * 1000 - (Date.now() % (otp.period * 1000)) + 500);
      expect(new URL(page.url()).origin).toBe(domain);
      await code.fill(otp.generate());
      await submit();
      await page.waitForURL((url) => url.origin === baseURL);
    }
    await expect(page.getByRole("heading", { name: "Overview" })).toBeVisible();
    await button(page, "Archives & purge").click();
    await expect(
      page.getByRole("heading", { name: "Archiving & purging" }),
    ).toBeVisible();
    await expect(button(page, "Preview purge")).toBeEnabled();
    await use(page);
  },
});
test("operator sees history, policy and both read-only previews", async ({
  consolePage: p,
}) => {
  await expect(p.getByRole("heading", { name: "Recent runs" })).toBeVisible();
  await expect(
    p
      .getByText("No archive runs yet.")
      .or(p.getByRole("columnheader", { name: "Outcome" })),
  ).toBeVisible();
  await expect(p.getByText(/days in archive/)).toBeVisible();
  await button(p, "Preview").click();
  await expect(p.getByText(/^[\d,]+ eligible$/)).toBeVisible();
  await button(p, "Preview purge").click();
  await expect(p.getByText(/transactions archived through/)).toBeVisible();
});
test("confirmation requires exact text and can be cancelled (synthetic preview)", async ({
  consolePage: p,
}) => {
  await p.route("**/archives/purge/preview", (route) =>
    route.fulfill({
      json: {
        eligible: 1,
        attempts: 1,
        publications: 1,
        cutoff: new Date().toISOString(),
        token: "synthetic",
      },
    }),
  );
  await p.route("**/archives/purge/runs", (route) => route.abort());
  await button(p, "Preview purge").click();
  const input = p.getByLabel(/Type PURGE/);
  await input.fill("purge");
  await expect(button(p, "Purge now")).toBeDisabled();
  await input.fill("PURGE");
  await expect(button(p, "Purge now")).toBeEnabled();
  await button(p, "Cancel").click();
  await expect(input).toHaveCount(0);
});
test.describe("isolated schedule", () => {
  test.skip(
    process.env.E2E_SCHEDULE_TARGET !==
      new URL(process.env.E2E_URL || "http://127.0.0.1:4173").origin,
    "Requires an isolated target",
  );
  test("create, pause, edit, resume and remove an archive schedule", async ({
    consolePage: p,
  }) => {
    await expect(p.getByText("No recurring schedule.")).toBeVisible();
    await p.getByLabel("Minimum age").fill("36500");
    await p.getByLabel("Repeat every").fill("24");
    await button(p, "Save schedule").click();
    await expect(button(p, "Remove schedule")).toBeVisible();
    try {
      await expect(
        p.getByText(/Every 24 hours for records resolved at least 36500/),
      ).toBeVisible();
      await button(p, "Pause").click();
      await expect(button(p, "Resume")).toBeVisible();
      await p.getByLabel("Repeat every").fill("48");
      await button(p, "Save schedule").click();
      await expect(
        p.getByText(/Every 48 hours.*Schedule paused/),
      ).toBeVisible();
      await button(p, "Resume").click();
      await expect(button(p, "Pause")).toBeVisible();
    } finally {
      await button(p, "Remove schedule").click();
      await expect(p.getByText("No recurring schedule.")).toBeVisible();
    }
  });
});
test.describe("disposable local lifecycle", () => {
  test.skip(
    !process.env.E2E_DISPOSABLE_PROJECT,
    "Requires a fresh dedicated Compose project",
  );
  test("archive and purge one invoice while preserving SUCCESS", async ({
    consolePage: p,
    baseURL,
  }) => {
    await expect(p.getByText("No archive runs yet.")).toBeVisible();
    await expect(p.getByText("No recurring schedule.")).toBeVisible();
    await expect(p.getByText("Automatic purge off")).toBeVisible();
    await expect(p.getByLabel("Days to keep after archiving")).toHaveValue(
      "180",
    );
    const data = invoice(baseURL!);
    await button(p, "Preview").click();
    await expect(p.getByText("1 eligible", { exact: true })).toBeVisible();
    await button(p, "Run archive").click();
    const completed = async (operation: string) => {
      const row = p.getByRole("row").filter({ hasText: operation });
      await expect(row).toContainText("completed", { timeout: 45000 });
      for (const index of [4, 5, 6])
        await expect(row.getByRole("cell").nth(index)).toHaveText("1");
    };
    await completed("Archive");
    data.ageArchive();
    await button(p, "Preview purge").click();
    await expect(p.getByText(/^1 transactions archived through/)).toBeVisible();
    await p.getByLabel(/Type PURGE/).fill("PURGE");
    await button(p, "Purge now").click();
    await completed("Purge · 180d");
    data.verify();
  });
});

// The AWS fixture must provision a disabled, time-bounded schedule on an empty validation pod.
test.describe("timed AWS archive", () => {
  test.skip(
    !process.env.E2E_TIMED_START,
    "Requires a disposable scheduled occurrence",
  );
  test("EventBridge archives one resolved invoice at the scheduled time", async ({
    consolePage: p,
    baseURL,
  }) => {
    test.setTimeout(420000);
    const start = Date.parse(required("E2E_TIMED_START"));
    expect(baseURL).toMatch(/^https:\/\//);
    expect(required("E2E_SCHEDULE_TARGET")).toBe(baseURL);
    expect(start - Date.now()).toBeLessThan(240000);
    await expect(
      p.getByText(
        /Every 1 hours for records resolved at least 36500 days ago. Schedule paused/,
      ),
    ).toBeVisible();
    await expect(p.getByText("Automatic purge off")).toBeVisible();
    await p.getByLabel("Resolved at least").fill("29000");
    await button(p, "Preview").click();
    await expect(p.getByText("1 eligible", { exact: true })).toBeVisible();
    await p.getByLabel("Minimum age").fill("29000");
    await button(p, "Save schedule").click();
    await expect(
      p.getByText(/Every 1 hours.*29000.*Schedule paused/),
    ).toBeVisible();
    expect(start - Date.now()).toBeGreaterThan(15000);
    try {
      await button(p, "Resume").click();
      await expect(button(p, "Pause")).toBeVisible();
      console.log(
        "Schedule enabled",
        new Date().toISOString(),
        "expected",
        new Date(start).toISOString(),
      );
      const latest = p.getByRole("row").nth(1);
      await expect
        .poll(
          async () => {
            const response = p.waitForResponse(
              (r) =>
                new URL(r.url()).pathname === "/management/archives" &&
                r.request().method() === "GET",
            );
            await button(p, "Refresh").click();
            const { runs } = await (await response).json();
            const run = runs.find(
              (r: {
                requestedAt: string;
                operation: string;
                trigger: string;
              }) =>
                Date.parse(r.requestedAt) >= start &&
                r.operation === "ARCHIVE" &&
                r.trigger === "SCHEDULED",
            );
            if (run?.status === "COMPLETED")
              console.log("Scheduled run", run.id, run.requestedAt);
            return run?.status;
          },
          { timeout: 330000, intervals: [5000, 10000] },
        )
        .toBe("COMPLETED");
      await expect(latest).toContainText("Scheduled");
      await expect(latest).toContainText("completed");
      for (const index of [4, 5, 6])
        await expect(latest.getByRole("cell").nth(index)).toHaveText("1");
      await button(p, "Preview").click();
      await expect(p.getByText("0 eligible", { exact: true })).toBeVisible();
    } finally {
      await button(p, "Remove schedule").click();
      await expect(p.getByText("No recurring schedule.")).toBeVisible();
    }
  });
});

test.describe("timed AWS purge", () => {
  test.skip(
    !process.env.E2E_PURGE_START,
    "Requires an isolated validation database and a bounded Scheduler window",
  );
  test("EventBridge purges only the disposable archived invoice", async ({
    consolePage: p,
    baseURL,
  }) => {
    test.setTimeout(420000);
    const start = Date.parse(required("E2E_PURGE_START"));
    expect(baseURL).toMatch(/^https:\/\//);
    expect(required("E2E_DISPOSABLE_PURGE_TARGET")).toBe(baseURL);
    expect(start - Date.now()).toBeLessThan(240000);
    await expect(p.getByText("No recurring schedule.")).toBeVisible();
    await expect(p.getByText("Automatic purge off")).toBeVisible();
    await expect(p.getByLabel("Days to keep after archiving")).toHaveValue(
      "180",
    );
    const status = async () => {
      const response = p.waitForResponse(
        (r) =>
          new URL(r.url()).pathname === "/management/archives" &&
          r.request().method() === "GET",
      );
      await button(p, "Refresh").click();
      return (await (await response).json()).runs[0];
    };
    expect(await status()).toMatchObject({
      id: required("E2E_FIXTURE_ARCHIVE_ID"),
      operation: "ARCHIVE",
      status: "COMPLETED",
      archived: 1,
      attempts: 1,
      publications: 1,
    });
    const preview = async (n: number) => {
      const res = p.waitForResponse(
        (r) =>
          new URL(r.url()).pathname === "/management/archives/purge/preview",
      );
      await button(p, "Preview purge").click();
      expect(await (await res).json()).toMatchObject({
        eligible: n,
        attempts: n,
        publications: n,
      });
      await expect(
        p.getByText(new RegExp("^" + n + " transactions archived through")),
      ).toBeVisible();
    };
    await preview(1);
    expect(start - Date.now()).toBeGreaterThan(45000);
    p.once("dialog", (dialog) =>
      dialog.type() === "confirm" &&
      dialog.message() ===
        "Automatically delete delivery history weekly after 180 days in archive?"
        ? dialog.accept()
        : dialog.dismiss(),
    );
    try {
      await button(p, "Enable weekly purge").click();
      await expect(button(p, "Pause weekly purge")).toBeEnabled();
      console.log("Weekly purge enabled", new Date().toISOString());
      await expect
        .poll(
          async () => {
            const run = await status();
            if (
              run.operation !== "PURGE" ||
              run.trigger !== "SCHEDULED" ||
              Date.parse(run.requestedAt) < start
            )
              return null;
            if (run.status === "COMPLETED")
              console.log("Scheduled purge", run.id, run.requestedAt);
            return run;
          },
          { timeout: 330000, intervals: [5000, 10000] },
        )
        .toMatchObject({
          status: "COMPLETED",
          retentionDays: 180,
          archived: 1,
          attempts: 1,
          publications: 1,
        });
      const row = p.getByRole("row").nth(1);
      for (const value of ["Purge · 180d", "Scheduled", "completed"])
        await expect(row).toContainText(value);
      for (const index of [4, 5, 6])
        await expect(row.getByRole("cell").nth(index)).toHaveText("1");
      await preview(0);
    } finally {
      if (await button(p, "Pause weekly purge").isVisible())
        await button(p, "Pause weekly purge").click();
      await expect(p.getByText("Automatic purge off")).toBeVisible();
    }
  });
});

test.describe("runtime redeployment", () => {
  const phase = process.env.E2E_REDEPLOY_PHASE;
  test.skip(!phase, "Run separately before and after a runtime rollout");
  test("preserves the operator's paused archive schedule", async ({
    consolePage: p,
    baseURL,
  }) => {
    expect(required("E2E_SCHEDULE_TARGET")).toBe(baseURL);
    expect(baseURL).toMatch(/^https:\/\//);
    expect(["before", "after"]).toContain(phase);
    await expect(p.getByText("Automatic purge off")).toBeVisible();
    if (phase === "before") {
      await expect(p.getByText("No recurring schedule.")).toBeVisible();
      await p.getByLabel("Resolved at least").fill("36500");
      await button(p, "Preview").click();
      await expect(p.getByText("0 eligible", { exact: true })).toBeVisible();
      await p.getByLabel("Minimum age").fill("36500");
      await p.getByLabel("Repeat every").fill("37");
      await button(p, "Save schedule").click();
      await button(p, "Pause").click();
      await expect(button(p, "Resume")).toBeEnabled();
      await p.getByLabel("Repeat every").fill("43");
      await button(p, "Save schedule").click();
    }
    await expect(
      p.getByText(/Every 43 hours.*36500 days ago\. Schedule paused/),
    ).toBeVisible();
    await expect(p.getByLabel("Minimum age")).toHaveValue("36500");
    await expect(p.getByLabel("Repeat every")).toHaveValue("43");
    await expect(button(p, "Resume")).toBeEnabled();
    if (phase === "after") {
      await button(p, "Remove schedule").click();
      await expect(p.getByText("No recurring schedule.")).toBeVisible();
    }
  });
});
