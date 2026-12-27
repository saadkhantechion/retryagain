import {
  discover,
  signIn,
  complete,
  signOut,
  type Provider,
} from "../../console-login";
import { Platform, type Tenant } from "./Platform";
import { useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import { ArrowRight, RotateCcw, ShieldCheck } from "lucide-react";
import { api } from "./api";
import "./style.css";

const brand = (
  <div className="brand">
    <i>
      <RotateCcw size={22} strokeWidth={2.7} />
    </i>
    RetryAgain
  </div>
);
function SignIn() {
  const [tenants, setTenants] = useState<Tenant[]>([]);
  const [token, setToken] = useState(""),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  const [provider, configure] = useState<Provider | null>();
  async function verify(value: string) {
    setBusy(true);
    setError("");
    try {
      const request = api(value, () => {});
      setTenants((await request<{ tenants: Tenant[] }>("/tenants")).tenants);

      setToken(value);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  }
  useEffect(() => {
    discover("/platform")
      .then(async (p) => {
        configure(p);
        if (p) {
          const value = await complete(p);
          if (value) await verify(value);
        }
      })
      .catch((e) => setError(e.message));
  }, []);
  const exit = (message = "") => {
    if (provider && !message) signOut(provider);
    setError(message);
    setToken("");
    setTenants([]);
  };
  if (token)
    return (
      <Platform brand={brand} initial={tenants} token={token} exit={exit} />
    );
  return (
    <main className="login">
      <section>
        {brand}
        <div className="art" aria-hidden="true">
          <div />
          <div />
          <div />
          <RotateCcw size={100} />
        </div>
        <h1>Customer onboarding</h1>
        <p>
          Register customers, verify database provisioning and manage tenant
          access.
        </p>
      </section>
      {provider !== null ? (
        <section className="sso">
          <ShieldCheck size={32} />
          <h1>Platform sign in</h1>
          {error && <p role="alert">{error}</p>}
          {provider ? (
            <>
              <button
                className="primary"
                disabled={busy}
                onClick={() =>
                  signIn(provider).catch((e) => setError(e.message))
                }
              >
                {busy ? "Verifying…" : "Sign in with Cognito"}
                <ArrowRight />
              </button>
              {error && (
                <button onClick={() => signOut(provider)}>
                  Switch account
                </button>
              )}
            </>
          ) : (
            !error && <p>Loading sign-in settings…</p>
          )}
        </section>
      ) : (
        <form
          onSubmit={async (e) => {
            e.preventDefault();
            const value = String(new FormData(e.currentTarget).get("token"))
              .trim()
              .replace(/^Bearer +/i, "");
            await verify(value);
          }}
        >
          <ShieldCheck size={32} color="#6352cc" />
          <h1>Platform sign in</h1>
          <p>Use an access token with the retryagain.platform scope.</p>
          <label>
            Access token
            <input
              name="token"
              type="password"
              autoComplete="off"
              placeholder="Paste your platform token"
              required
            />
          </label>
          {error && <div role="alert">{error}</div>}
          <button className="primary" disabled={busy}>
            {busy ? "Verifying…" : "Open platform dashboard"}
            <ArrowRight size={16} />
          </button>
          <small>Kept in memory only. Reloading signs you out.</small>
        </form>
      )}
    </main>
  );
}
createRoot(document.getElementById("root")!).render(<SignIn />);
