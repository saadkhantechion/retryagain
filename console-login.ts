export type Provider = { domain: string; clientId: string };
const storageKey = "retryagain.pkce";
const redirect = () => location.origin + "/";
const encode = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
const random = () => encode(crypto.getRandomValues(new Uint8Array(32)));

export async function discover(path: string): Promise<Provider | null> {
  const response = await fetch(path + "/login", {
    cache: "no-store",
    redirect: "error",
  });
  if (!response.ok)
    throw Error("Sign-in settings unavailable. Reload to retry.");
  const data = await response.json();
  if (Object.keys(data).length === 0) return null;
  if (
    !/^https:\/\/[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$/.test(data.domain) ||
    !/^[a-zA-Z0-9]+$/.test(data.clientId)
  )
    throw Error("Invalid sign-in configuration.");
  return data;
}

export async function signIn(p: Provider) {
  const verifier = random(),
    state = random();
  const challenge = encode(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)),
    ),
  );
  sessionStorage.setItem(
    storageKey,
    JSON.stringify({ state, verifier, created: Date.now(), ...p }),
  );
  location.assign(
    p.domain +
      "/oauth2/authorize?" +
      new URLSearchParams({
        client_id: p.clientId,
        response_type: "code",
        redirect_uri: redirect(),
        scope: "openid",
        state,
        code_challenge_method: "S256",
        code_challenge: challenge,
      }),
  );
}

export async function complete(p: Provider) {
  const params = new URLSearchParams(location.search);
  if (!params.has("code") && !params.has("error")) return;
  history.replaceState(null, "", "/");
  const saved = sessionStorage.getItem(storageKey);
  sessionStorage.removeItem(storageKey);
  const pending = saved && JSON.parse(saved);
  if (
    !pending ||
    params.getAll("state").length !== 1 ||
    params.get("state") !== pending.state ||
    pending.clientId !== p.clientId ||
    pending.domain !== p.domain ||
    Date.now() - pending.created > 600000 ||
    params.has("error") ||
    params.getAll("code").length !== 1
  )
    throw Error("Sign-in was cancelled or expired. Please try again.");
  const res = await fetch(p.domain + "/oauth2/token", {
    method: "POST",
    credentials: "omit",
    redirect: "error",
    cache: "no-store",
    body: new URLSearchParams({
      grant_type: "authorization_code",
      client_id: p.clientId,
      code: params.get("code")!,
      redirect_uri: redirect(),
      code_verifier: pending.verifier,
    }),
  });
  if (!res.ok) throw Error("Could not complete sign-in. Please try again.");
  const token = (await res.json()).access_token;
  if (typeof token !== "string" || !token) throw Error("Missing access token.");
  return token;
}

export function signOut(p: Provider) {
  sessionStorage.removeItem(storageKey);
  location.assign(
    p.domain +
      "/logout?" +
      new URLSearchParams({ client_id: p.clientId, logout_uri: redirect() }),
  );
}
