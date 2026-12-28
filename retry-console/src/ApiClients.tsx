import { useState, useEffect, useMemo } from "react";
import { api, date } from "./api";
import { RefreshCw, KeyRound } from "lucide-react";

type Client = {
  clientId: string;
  transactionServiceName: string;
  enabled: boolean;
  revision: number;
  rotationPending: boolean;
  lastIssuedAt?: string;
};
type Event = {
  clientId: string;
  actor: string;
  action: string;
  recordedAt: string;
};
type Directory = { clients: Client[]; events: Event[] };
type Result = { client: Client; clientSecret?: string };

export function ApiClients({
  token,
  services,
  onGenerated,
}: {
  token: string;
  services: string[];
  onGenerated: (sender: {
    clientId: string;
    transactionServiceName: string;
    token: string;
  }) => void;
}) {
  const request = useMemo(() => api(token, () => {}), [token]);
  const [directory, setDirectory] = useState<Directory>();
  const [busy, setBusy] = useState(true);
  const [error, setError] = useState("");
  const [credential, setCredential] = useState<Result>();
  const [id, setId] = useState("");
  const [service, setService] = useState("");
  const path = "/api-clients";
  function report(e: unknown) {
    setError(
      e instanceof Error
        ? e.message
        : "Check the client directory before retrying.",
    );
  }
  async function refresh() {
    setBusy(true);
    setError("");
    try {
      setDirectory(await request<Directory>(path));
    } catch (e) {
      report(e);
    } finally {
      setBusy(false);
    }
  }
  useEffect(() => {
    void refresh();
  }, [request]);
  async function generate(clientId: string) {
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/local/test-token", {
        method: "POST",
        cache: "no-store",
        redirect: "error",
        headers: {
          Authorization: "Bearer " + token,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ clientId }),
      });
      if (response.status === 403)
        throw Error(
          "This client is disabled or missing. Refresh the directory.",
        );
      if (response.status === 401)
        throw Error("Sign in again with a fresh local operator token.");
      if (!response.ok) throw Error("Could not generate a sender token.");
      const result = await response.json();
      onGenerated({
        clientId,
        token: result.token,
        transactionServiceName: result.transactionServiceName,
      });
    } catch (e) {
      report(e);
    } finally {
      setBusy(false);
    }
  }
  async function mutate(client?: Client, action?: string) {
    if (
      client &&
      !window.confirm(
        `${action} for ${client.clientId}? ` +
          (action === "RETIRE"
            ? "The old secret will stop working."
            : action === "DISABLE"
              ? "Existing access tokens remain valid until expiry."
              : ""),
      )
    )
      return;
    setBusy(true);
    setError("");
    try {
      const result = await request<Result>(
        client ? path + "/" + client.clientId : path,
        "POST",
        client
          ? { action, revision: client.revision }
          : { clientId: id, transactionServiceName: service },
      );
      if (result.clientSecret) setCredential(result);
      if (!client) {
        setId("");
        setService("");
      }
      await refresh();
    } catch (e) {
      report(e);
    } finally {
      setBusy(false);
    }
  }
  return (
    <div className="client-admin">
      <div className="bar">
        <div>
          <h1>API clients</h1>
          <p>
            Each application can submit messages for all groups in its assigned
            service.
          </p>
        </div>
        <button disabled={busy} onClick={refresh}>
          <RefreshCw /> Refresh
        </button>
      </div>
      {error && <div role="alert">{error}</div>}
      {credential && (
        <section className="panel" role="status">
          <h2>Save the secret for {credential.client.clientId}</h2>
          <p>Store this secret now. You cannot retrieve it again.</p>
          <input
            aria-label="One-time client secret"
            readOnly
            value={credential.clientSecret}
            onFocus={(e) => e.target.select()}
          />
          <button onClick={() => setCredential(undefined)}>
            I saved the secret
          </button>
        </section>
      )}
      {directory && (
        <fieldset disabled={busy || !!credential}>
          <form
            className="panel"
            onSubmit={(e) => {
              e.preventDefault();
              void mutate();
            }}
          >
            <h2>Register client</h2>
            <div className="client-fields">
              <label>
                Client ID
                <input
                  required
                  pattern="[a-zA-Z0-9][a-zA-Z0-9_\-]{0,63}"
                  placeholder="billing-app"
                  value={id}
                  onChange={(e) => setId(e.target.value)}
                />
              </label>
              <label>
                Transaction service
                <input
                  required
                  maxLength={128}
                  list="client-services"
                  placeholder="BillingService"
                  value={service}
                  onChange={(e) => setService(e.target.value)}
                />
              </label>
              <datalist id="client-services">
                {services.map((s) => (
                  <option key={s}>{s}</option>
                ))}
              </datalist>
              <button className="primary">
                <KeyRound /> Register client
              </button>
            </div>
            <p>
              Use HTTP Basic client authentication with
              grant_type=client_credentials at{" "}
              <code>{location.origin}/oauth/token</code>.
            </p>
          </form>
          <section className="panel">
            <h2>Registered applications</h2>
            <p>
              Rotate to issue a second secret. Deploy it before retiring the old
              one.
            </p>
            {!directory.clients.length ? (
              <p>No clients yet.</p>
            ) : (
              <table>
                <thead>
                  <tr>
                    <th>Client</th>
                    <th>Service</th>
                    <th>State</th>
                    <th>Last token issued</th>
                    <th>Credentials</th>
                  </tr>
                </thead>
                <tbody>
                  {directory.clients.map((c) => (
                    <tr key={c.clientId}>
                      <td>{c.clientId}</td>
                      <td>{c.transactionServiceName}</td>
                      <td>{c.enabled ? "Enabled" : "Disabled"}</td>
                      <td>{date(c.lastIssuedAt)}</td>
                      <td>
                        <div className="actions">
                          <button
                            onClick={() =>
                              mutate(c, c.rotationPending ? "RETIRE" : "ROTATE")
                            }
                          >
                            {c.rotationPending ? "Retire old secret" : "Rotate"}
                          </button>
                          <button
                            onClick={() =>
                              mutate(c, c.enabled ? "DISABLE" : "ENABLE")
                            }
                          >
                            {c.enabled ? "Disable" : "Enable"}
                          </button>
                          <button
                            type="button"
                            disabled={!c.enabled}
                            onClick={() => generate(c.clientId)}
                            title="Open Submit message with a 15-minute sender token"
                          >
                            Generate token
                          </button>
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
          <section className="panel">
            <h2>Recent administration activity</h2>
            {directory.events.length === 0 ? (
              <p>No changes yet.</p>
            ) : (
              <table>
                <thead>
                  <tr>
                    <th>Time</th>
                    <th>Actor</th>
                    <th>Action</th>
                    <th>Client</th>
                  </tr>
                </thead>
                <tbody>
                  {directory.events.map((e, i) => (
                    <tr key={i}>
                      <td>{date(e.recordedAt)}</td>
                      <td>{e.actor}</td>
                      <td>{e.action}</td>
                      <td>{e.clientId}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        </fieldset>
      )}
    </div>
  );
}
