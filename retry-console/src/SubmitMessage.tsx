import { useEffect, useState } from "react";
import { ArrowRight, FileJson, Send, Upload } from "lucide-react";
import { type Policy, type Scope, label, key } from "./api";

const limit = 1024 * 1024;
export type Target = Scope & { transactionUUID: string };
function validate(text: string): Target {
  if (new Blob([text]).size > limit)
    throw Error("The receiver accepts up to 1 MiB.");
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    throw Error("Enter a valid JSON object.");
  }
  if (!["FAILED", "SUCCESS"].includes(body?.transactionStatus))
    throw Error('Set transactionStatus to "FAILED" or "SUCCESS".');
  if (body.contractVersion !== "1.0")
    throw Error('Set contractVersion to "1.0".');
  for (const field of [
    "transactionServiceName",
    "transactionGroupName",
    "transactionTimestamp",
    "transactionUUID",
  ]) {
    if (typeof body[field] !== "string" || !body[field].trim())
      throw Error("Missing or invalid " + field + ".");
  }
  if (body.transactionStatus === "FAILED" && body.transactionPayload == null)
    throw Error("Provide a non-null transactionPayload.");
  return {
    transactionServiceName: body.transactionServiceName,
    transactionGroupName: body.transactionGroupName,
    transactionUUID: body.transactionUUID,
  };
}

// Unverified claims provide hints only. The receiver authorizes every request.
function senderHint(token: string, text: string): string | undefined {
  if (!token) return;
  try {
    const encoded = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const bytes = Uint8Array.from(atob(encoded), (c) => c.charCodeAt(0));
    const claims = JSON.parse(new TextDecoder().decode(bytes));
    if (claims.exp && claims.exp * 1000 <= Date.now())
      return "This token has expired. Paste a fresh sender token.";
    if (claims.scope?.split(" ").includes("retryagain/submit")) return;
    if (!claims.scope?.split(" ").includes("retryagain.submit"))
      return "Paste a sender token with retryagain.submit. The console operator token cannot submit messages.";
    const service = claims.transactionServiceName;
    if (typeof service !== "string" || !service.trim())
      return "Use a sender token with a transactionServiceName claim.";
    const requested = JSON.parse(text)?.transactionServiceName;
    if (typeof requested === "string" && requested !== service)
      return `This token is for ${service}. Use a sender token for ${requested} or choose a ${service} policy and replace the example.`;
  } catch {
    // Leave incomplete JSON and unreadable tokens to the normal validation path.
  }
}

function exampleJson(sample?: Scope): string {
  return JSON.stringify(
    {
      contractVersion: "1.0",
      transactionUUID: crypto.randomUUID(),
      transactionServiceName:
        sample?.transactionServiceName ?? "BillingService",
      transactionGroupName: sample?.transactionGroupName ?? "Invoices",
      transactionTimestamp: new Date().toISOString(),
      transactionStatus: "FAILED",
      transactionCorrelationId: "invoice-" + Date.now(),
      transactionFailureCode: "TIMEOUT",
      transactionFailureMessage: "Downstream request timed out",
      transactionMetadata: { source: "console" },
      transactionPayload: { invoiceId: "INV-1001" },
    },
    null,
    2,
  );
}

function successJson(target: Target) {
  return JSON.stringify(
    {
      contractVersion: "1.0",
      transactionServiceName: target.transactionServiceName,
      transactionGroupName: target.transactionGroupName,
      transactionUUID: target.transactionUUID,
      transactionTimestamp: new Date().toISOString(),
      transactionStatus: "SUCCESS",
    },
    null,
    2,
  );
}

export function SubmitMessage({
  acknowledgment,
  sender,
  operator,
  policies,
  view,
}: {
  acknowledgment?: Target;
  sender?: { clientId: string; transactionServiceName: string; token: string };
  operator: string;
  policies: Policy[];
  view: (t: Target) => void;
}) {
  const [transport, setTransport] = useState("http");
  const endpoint =
    transport === "kafka" ? "/transactions/kafka" : "/transactions";
  const [token, setToken] = useState(sender?.token ?? ""),
    [busy, setBusy] = useState(false);
  const [error, setError] = useState(""),
    [drag, setDrag] = useState(false);
  const [receipt, setReceipt] = useState<{
    target: Target;
    status: number;
    state: string;
  }>();
  const [selection, setSelection] = useState("");
  const options = policies.map((p) => p.definition);
  const preferred = sender?.transactionServiceName ?? "BillingService";
  const sample =
    options.find((p) => key(p) === selection) ??
    options.find((p) => p.transactionServiceName === preferred) ??
    (sender ? undefined : options[0]);
  const exampleScope = sample ?? {
    transactionServiceName: preferred,
    transactionGroupName: "Invoices",
  };
  const [text, setText] = useState(() =>
    acknowledgment ? successJson(acknowledgment) : exampleJson(exampleScope),
  );
  const hint = senderHint(token, text);
  const [local, setLocal] = useState(false);
  useEffect(() => {
    if (!["127.0.0.1", "localhost", "[::1]"].includes(location.hostname))
      return;
    const controller = new AbortController();
    fetch("/local/test-token", {
      headers: { Authorization: "Bearer " + operator },
      signal: controller.signal,
      redirect: "error",
      cache: "no-store",
    })
      .then((res) => setLocal(res.status === 204))
      .catch(() => {});
    return () => controller.abort();
  }, [operator]);
  async function generate() {
    setError("");
    setReceipt(undefined);
    setBusy(true);
    try {
      const { transactionServiceName } = validate(text);
      const res = await fetch("/local/test-token", {
        method: "POST",
        redirect: "error",
        cache: "no-store",
        headers: {
          Authorization: "Bearer " + operator,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ transactionServiceName }),
      });
      if (res.status === 401)
        throw Error("Sign in again with a fresh local operator token.");
      if (!res.ok) throw Error("Could not generate a test token.");
      setToken((await res.json()).token);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  function change(value: string) {
    setText(value);
    setError("");
    setReceipt(undefined);
  }
  function example() {
    change(exampleJson(exampleScope));
  }
  async function read(files: FileList) {
    if (busy || !files.length) return;
    setReceipt(undefined);
    setError("");
    if (files.length !== 1 || files[0].size > limit) {
      setError("Choose one JSON file up to 1 MiB.");
      return;
    }
    setBusy(true);
    try {
      change(await files[0].text());
    } catch {
      setError("Could not read this file.");
    } finally {
      setBusy(false);
    }
  }
  async function send() {
    setReceipt(undefined);
    setError("");
    let target: Target;
    try {
      target = validate(text);
    } catch (e) {
      setError((e as Error).message);
      return;
    }
    setBusy(true);
    try {
      const response = await fetch(endpoint, {
        method: "POST",
        redirect: "error",
        headers: {
          Authorization: "Bearer " + token.trim().replace(/^Bearer +/i, ""),
          "Content-Type": "application/json; version=1.0",
          Accept: "text/plain",
        },
        body: text,
      });
      const messages: Record<number, string> = {
        400: "Check the transaction UUID, UTC timestamp, metadata and required fields.",
        401: "Your sender token is invalid or expired.",
        403:
          "Use a sender token authorized for " +
          target.transactionServiceName +
          ".",
        404: "No matching transaction. Check the service, group and UUID against the original failure.",
        409: "That transaction UUID already has a different request. Use a new UUID for a new failure.",
        413: "This request exceeds 1 MiB.",
        503: "Kafka did not confirm publication. Check Overview before retrying.",
        422:
          transport === "kafka"
            ? "No Kafka ingress topic is configured for this service."
            : "No retry policy for " +
              label(target) +
              ". Create it under Retry policies.",
      };
      if (!response.ok) {
        setError(
          "HTTP " +
            response.status +
            " · " +
            (messages[response.status] ?? "Receiver request failed."),
        );
        return;
      }
      setReceipt({
        target,
        status: response.status,
        state: await response.text(),
      });
    } catch {
      setError("Could not confirm delivery. Check Overview before retrying.");
    } finally {
      setBusy(false);
    }
  }
  return (
    <div className="submission">
      <h1>Submit message</h1>
      <p>Send FAILED with a payload or SUCCESS for an existing transaction.</p>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          void send();
        }}
      >
        <fieldset disabled={busy} className="submit-grid">
          <section className="panel">
            <div className="bar">
              <h2>Request JSON</h2>
              <button type="button" onClick={() => change("")}>
                Clear
              </button>
            </div>
            <label
              className={"dropzone" + (drag ? " over" : "")}
              onDragOver={(e) => {
                e.preventDefault();
                setDrag(true);
              }}
              onDragLeave={() => setDrag(false)}
              onDrop={(e) => {
                e.preventDefault();
                setDrag(false);
                void read(e.dataTransfer.files);
              }}
            >
              <Upload size={19} /> Drop a JSON file or browse
              <input
                type="file"
                accept=".json,application/json"
                onChange={(e) => {
                  if (e.target.files) void read(e.target.files);
                  e.target.value = "";
                }}
              />
            </label>
            <textarea
              aria-label="Request JSON"
              placeholder="Paste your transaction JSON here"
              spellCheck={false}
              value={text}
              required
              onChange={(e) => change(e.target.value)}
              onDragOver={(e) => {
                if (e.dataTransfer.types.includes("Files")) e.preventDefault();
              }}
              onDrop={(e) => {
                if (e.dataTransfer.files.length) {
                  e.preventDefault();
                  void read(e.dataTransfer.files);
                }
              }}
            />
            <button
              type="button"
              onClick={() => {
                try {
                  const {
                    transactionUUID,
                    transactionServiceName,
                    transactionGroupName,
                  } = JSON.parse(text);
                  if (
                    ![
                      transactionUUID,
                      transactionServiceName,
                      transactionGroupName,
                    ].every((v) => typeof v === "string" && v.trim())
                  )
                    throw Error();
                  change(
                    successJson({
                      transactionUUID,
                      transactionServiceName,
                      transactionGroupName,
                    }),
                  );
                } catch {
                  setError(
                    "Enter a JSON object with the original UUID, service and group first.",
                  );
                }
              }}
            >
              Prepare SUCCESS for this transaction
            </button>
            <small>
              Replaces the editor contents. Review and submit to confirm
              success.
            </small>
            <small>UTF-8 · Maximum 1 MiB · Sent exactly as entered</small>
          </section>
          <div>
            <section className="panel">
              <h2>Receiver</h2>
              <label>
                Transport
                <select
                  value={transport}
                  onChange={(e) => {
                    setTransport(e.target.value);
                    setReceipt(undefined);
                    setError("");
                  }}
                >
                  <option value="http">HTTP · Direct</option>
                  <option value="kafka">Kafka · Asynchronous</option>
                </select>
              </label>
              <code>POST {endpoint}</code>
              {transport === "kafka" && (
                <small>
                  Kafka confirms publication first. Check Overview for the
                  processing result.
                </small>
              )}
              {sender && token === sender.token && (
                <p role="status">
                  Sender token ready for {sender.clientId} · {preferred}. Valid
                  for 15 minutes.
                </p>
              )}
              {sender && !sample && (
                <p>Create a retry policy for {preferred} before submitting.</p>
              )}
              <label>
                Sender token
                <input
                  type="password"
                  required
                  autoComplete="off"
                  placeholder="Paste sender token"
                  value={token}
                  onChange={(e) => {
                    setToken(e.target.value);
                    setError("");
                    setReceipt(undefined);
                  }}
                />
              </label>
              {local && (
                <>
                  <button type="button" onClick={generate}>
                    Generate test token
                  </button>
                  <small>
                    Fills the sender token for the service in Request JSON.
                    Valid for 15 minutes.
                  </small>
                </>
              )}
              <small>
                Requires retryagain.submit for the service in the JSON. The
                token stays in memory on this page.
              </small>
              <button
                className="primary"
                disabled={!text.trim() || !token.trim()}
              >
                <Send />
                {busy ? "Working…" : "Submit message"}
              </button>
              {!receipt && (error || hint) && (
                <div role="alert">{error || hint}</div>
              )}
              {receipt && (
                <div role="status">
                  HTTP {receipt.status} · {receipt.state}
                  <small>
                    {receipt.state === "PUBLISHED"
                      ? "Accepted by Kafka. Processing is asynchronous."
                      : receipt.state === "RESOLVED"
                        ? "Passed"
                        : receipt.status === 202
                          ? "Registered"
                          : "Existing transaction"}
                  </small>
                  <button type="button" onClick={() => view(receipt.target)}>
                    View transaction
                    <ArrowRight />
                  </button>
                </div>
              )}
            </section>
            <section className="panel">
              <h2>Sample failure</h2>
              {options.length ? (
                <label>
                  Policy
                  <select
                    value={sample ? key(sample) : ""}
                    onChange={(e) => setSelection(e.target.value)}
                  >
                    {!sample && (
                      <option value="">No policy for {preferred}</option>
                    )}
                    {options.map((p) => (
                      <option key={key(p)} value={key(p)}>
                        {label(p)}
                      </option>
                    ))}
                  </select>
                </label>
              ) : (
                <p>
                  Create a callback and retry policy before submitting. The
                  example uses {preferred} / Invoices.
                </p>
              )}
              <button type="button" onClick={example}>
                <FileJson />
                {text ? "Replace with FAILED example" : "Load FAILED example"}
              </button>
              <small>Generates a new UUID and timestamp each time.</small>
            </section>
          </div>
        </fieldset>
      </form>
    </div>
  );
}
