import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { discover, signIn, complete, signOut } from "../console-login.ts";

const provider = { domain: "https://login.example.com", clientId: "console" };
const origin = "https://acme.example.com";
let target;
const store = new Map();
globalThis.location = { origin, assign: (url) => (target = new URL(url)) };
globalThis.history = {
  replaceState: (_, __, path) => {
    assert.equal(path, "/");
    location.search = "";
  },
};
Object.defineProperty(globalThis, "sessionStorage", {
  value: {
    setItem: (k, v) => store.set(k, v),
    getItem: (k) => store.get(k),
    removeItem: (k) => store.delete(k),
  },
});

test("Manual login requires explicit empty configuration", async () => {
  globalThis.fetch = async () => Response.json({});
  assert.equal(await discover("/management"), null);
  globalThis.fetch = async () =>
    Response.json({ domain: "http://invalid", clientId: "app" });
  await assert.rejects(discover("/management"));
});
test("PKCE exchange returns only the access token and consumes state once", async () => {
  await signIn(provider);
  assert.equal(target.pathname, "/oauth2/authorize");
  const params = target.searchParams;
  assert.equal(params.get("redirect_uri"), origin + "/");
  assert.equal(params.get("code_challenge_method"), "S256");
  const callback = "?code=code&state=" + params.get("state");
  location.search = callback;
  globalThis.fetch = async (url, { body }) => {
    assert.equal(url, provider.domain + "/oauth2/token");
    assert.equal(
      createHash("sha256")
        .update(body.get("code_verifier"))
        .digest("base64url"),
      params.get("code_challenge"),
    );
    assert.equal(body.get("code"), "code");
    return Response.json({
      access_token: "access",
      id_token: "id",
      refresh_token: "refresh",
    });
  };
  assert.equal(await complete(provider), "access");
  assert.equal(location.search, "");
  assert.equal(store.size, 0);
  location.search = callback;
  await assert.rejects(complete(provider), /expired/);
  signOut(provider);
  assert.equal(target.pathname, "/logout");
  assert.equal(target.searchParams.get("logout_uri"), origin + "/");
});
test("Unexpected state blocks token exchange", async () => {
  await signIn(provider);
  location.search = "?code=code&state=other";
  globalThis.fetch = () => assert.fail("unexpected exchange");
  await assert.rejects(complete(provider), /expired/);
  assert.equal(store.size, 0);
});
