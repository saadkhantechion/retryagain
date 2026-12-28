import { useState } from "react";
import { type Catalog, type Edit, type Action, key, label } from "./api";
type Save = (path: string, method: string, data?: unknown) => void;
const fields: Record<string, string[][]> = {
  noop: [],
  http: [
    ["url", "Endpoint URL"],
    ["authRef", "Credential alias (optional)"],
  ],
  kafka: [
    ["clusterRef", "Cluster alias"],
    ["topic", "Topic"],
  ],
  sqs: [
    ["region", "AWS region"],
    ["queueUrl", "Queue URL"],
    ["roleRef", "Role alias (optional)"],
    ["messageGroupId", "FIFO message group ID (optional)"],
  ],
  sns: [
    ["region", "AWS region"],
    ["topicArn", "Topic ARN"],
    ["roleRef", "Role alias (optional)"],
    ["messageGroupId", "FIFO message group ID (optional)"],
  ],
  kinesis: [
    ["region", "AWS region"],
    ["streamName", "Stream name"],
    ["roleRef", "Role alias (optional)"],
  ],
};
function Form({
  save,
  children,
  button = "Save changes",
}: {
  save: (data: FormData) => void;
  children: React.ReactNode;
  button?: string;
}) {
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        save(new FormData(e.currentTarget));
      }}
    >
      {children}
      <button className="primary">{button}</button>
    </form>
  );
}
export function Editor({
  edit,
  catalog,
  save,
}: {
  edit: Edit;
  catalog: Catalog;
  save: Save;
}) {
  const [kind, setKind] = useState(
    edit.type === "callback" && edit.item
      ? Object.keys(edit.item.callback.endpoint)[0]
      : "http",
  );
  const [aliasMode, setAliasMode] = useState(
    edit.type === "callback" &&
      !!edit.item?.callback.endpoint.kafka?.clusterRef,
  );
  const policy = edit.type === "policy" ? edit.item?.definition : undefined;
  const calendar = policy?.businessCalendar;
  const [strategy, setStrategy] = useState(
    policy ? Object.keys(policy.retryInterval)[0] : "fixed",
  );
  const [sequence, setSequence] = useState(
    policy?.retryInterval.sequence?.delaysSeconds.join(", ") ?? "60, 300, 900",
  );
  const delays = sequence.split(",").map((s) => Number(s.trim()));
  const [useCalendar, setUseCalendar] = useState(!!calendar);
  const method = edit.item ? "PUT" : "POST";
  if (edit.type === "callback") {
    const cb = edit.item;
    const transport = ["sqs", "sns", "kinesis"].includes(kind) ? "aws" : kind;
    const aliases = catalog.credentials.filter(
      (ref) => ref.transport === transport,
    );
    const inputs =
      kind === "kafka" && !aliasMode
        ? [
            [
              "bootstrapServers",
              "Broker addresses (host:port, comma-separated)",
            ],
            ["securityProtocol", "Security protocol"],
            [
              "authRef",
              "Credential alias (required for SASL, optional for TLS)",
            ],
            ["topic", "Topic"],
          ]
        : fields[kind];
    return (
      <Form
        save={(f) =>
          save("/callbacks" + (cb ? "/" + cb.id : ""), method, {
            name: f.get("name"),
            endpoint: {
              [kind]: Object.fromEntries(
                inputs.map(([k]) => [k, f.get(k)]).filter(([, v]) => v),
              ),
            },
          })
        }
      >
        <label>
          Name
          <input name="name" defaultValue={cb?.callback.name} required />
        </label>
        <label>
          Destination
          <select value={kind} onChange={(e) => setKind(e.target.value)}>
            <option value="noop">No-op (discard)</option>
            <option value="http">HTTP</option>
            <option value="kafka">Kafka</option>
            <option value="kinesis">Kinesis</option>
            <option value="sqs">Amazon SQS</option>
            <option value="sns">Amazon SNS</option>
          </select>
        </label>
        {kind === "noop" && (
          <p>
            Discard the message locally. Each retry is recorded until the limit
            or expiry.
          </p>
        )}
        {kind === "kafka" && (
          <label>
            Connection
            <select
              value={aliasMode ? "alias" : "direct"}
              onChange={(e) => setAliasMode(e.target.value === "alias")}
            >
              <option value="direct">Broker addresses</option>
              <option value="alias">Configured cluster alias</option>
            </select>
            <small>
              {aliasMode
                ? "An alias maps to brokers in the executor configuration."
                : "Use addresses reachable from the executor. For local Docker, use kafka:9092."}
            </small>
          </label>
        )}
        {inputs.map(([k, title]) => (
          <label key={kind + k}>
            {title}
            {k === "securityProtocol" ? (
              <select
                name={k}
                defaultValue={
                  cb?.callback.endpoint.kafka?.securityProtocol || "PLAINTEXT"
                }
              >
                <option value="PLAINTEXT">PLAINTEXT</option>
                <option value="SSL">SSL (TLS)</option>
                <option value="SASL_SSL">SASL over TLS (PLAIN or SCRAM)</option>
              </select>
            ) : k === "authRef" || k === "roleRef" ? (
              <select
                name={k}
                defaultValue={cb?.callback.endpoint[kind]?.[k] || ""}
              >
                <option value="">
                  {k === "roleRef" ? "Default AWS credentials" : "None"}
                </option>
                {cb?.callback.endpoint[kind]?.[k] &&
                  !aliases.some(
                    (ref) => ref.alias === cb.callback.endpoint[kind][k],
                  ) && (
                    <option value={cb.callback.endpoint[kind][k]}>
                      {cb.callback.endpoint[kind][k]} (unavailable)
                    </option>
                  )}
                {aliases.map((ref) => (
                  <option key={ref.alias} value={ref.alias}>
                    {ref.alias} · {ref.mechanism}
                  </option>
                ))}
              </select>
            ) : (
              <input
                name={k}
                placeholder={
                  k === "bootstrapServers"
                    ? "broker1.example.com:9092, broker2.example.com:9092"
                    : k === "queueUrl"
                      ? "https://sqs.us-east-1.amazonaws.com/123456789012/billing"
                      : k === "topicArn"
                        ? "arn:aws:sns:us-east-1:123456789012:billing"
                        : undefined
                }
                type={k === "url" || k === "queueUrl" ? "url" : "text"}
                defaultValue={cb?.callback.endpoint[kind]?.[k]}
                required={!title.includes("optional")}
              />
            )}
          </label>
        ))}
        <small>
          {(kind === "sqs" || kind === "sns") &&
            "Leave the group ID blank for standard destinations. FIFO defaults to the transaction UUID. "}
          Keep secrets out of URLs and names.
        </small>
      </Form>
    );
  }
  if (edit.type === "policy") {
    const p = edit.item?.definition,
      b = p?.retryInterval.backoff;
    return (
      <Form
        save={(f) =>
          save(
            p
              ? "/services/" +
                  encodeURIComponent(p.transactionServiceName) +
                  "/groups/" +
                  encodeURIComponent(p.transactionGroupName) +
                  "/policy"
              : "/policies",
            method,
            {
              transactionServiceName: f.get("service"),
              transactionGroupName: f.get("group"),
              callbackId: f.get("callbackId"),
              retryCount:
                strategy === "sequence"
                  ? delays.length
                  : Number(f.get("count")),
              businessCalendar: useCalendar
                ? {
                    timeZone: String(f.get("zone")).trim(),
                    weekdays: f.getAll("day").map(Number),
                    opensAt: f.get("opensAt"),
                    closesAt: f.get("closesAt"),
                    holidays: String(f.get("holidays") || "")
                      .split(",")
                      .map((v) => v.trim())
                      .filter(Boolean),
                  }
                : undefined,
              retryExpirySeconds: Number(f.get("ttl")) || undefined,
              retryInterval:
                strategy === "manual"
                  ? { manual: {} }
                  : strategy === "sequence"
                    ? { sequence: { delaysSeconds: delays } }
                    : strategy === "fixed"
                      ? { fixed: { intervalSeconds: Number(f.get("seconds")) } }
                      : {
                          backoff: {
                            initialDelaySeconds: Number(f.get("seconds")),
                            multiplier: Number(f.get("multiplier")),
                            maxDelaySeconds: Number(f.get("max")),
                          },
                        },
            },
          )
        }
      >
        <div className="pair">
          <label>
            Service
            <input
              name="service"
              defaultValue={p?.transactionServiceName}
              required
              readOnly={!!p}
            />
          </label>
          <label>
            Group
            <input
              name="group"
              defaultValue={p?.transactionGroupName}
              required
              readOnly={!!p}
            />
          </label>
        </div>
        <label>
          Callback
          <select name="callbackId" defaultValue={p?.callbackId || ""} required>
            <option value="">Select a callback</option>
            {catalog.callbacks.map((c) => (
              <option value={c.id} key={c.id}>
                {c.callback.name}
              </option>
            ))}
          </select>
        </label>
        {!catalog.callbacks.length && <small>Create a callback first.</small>}
        <div className="pair">
          <label>
            Retry count
            {strategy === "sequence" ? (
              <input type="number" value={delays.length} readOnly />
            ) : (
              <input
                type="number"
                required
                name="count"
                min="1"
                defaultValue={p?.retryCount ?? 3}
              />
            )}
          </label>
          <label>
            Expiry (seconds)
            <input
              type="number"
              name="ttl"
              min="1"
              placeholder="No expiry"
              defaultValue={p?.retryExpirySeconds}
            />
          </label>
        </div>
        <label>
          Interval
          <select
            value={strategy}
            onChange={(e) => setStrategy(e.target.value)}
          >
            <option value="fixed">Fixed</option>
            <option value="backoff">Exponential backoff</option>
            <option value="sequence">Custom sequence</option>
            <option value="manual">Manual only</option>
          </select>
        </label>
        {strategy === "manual" ? (
          <small>
            Each attempt requires Replay or a confirmed bulk retry. Assign a
            running scheduler to deliver released attempts.
          </small>
        ) : strategy === "sequence" ? (
          <label>
            Delays in seconds, one per attempt
            <input
              required
              pattern="[ ]*[1-9][0-9]*[ ]*(,[ ]*[1-9][0-9]*[ ]*)*"
              title="Enter positive whole seconds separated by commas"
              value={sequence}
              onChange={(e) => setSequence(e.target.value)}
            />
            <small>
              The first delay starts at registration. Later delays start when
              the preceding attempt finishes.
            </small>
          </label>
        ) : (
          <label>
            {strategy === "fixed" ? "Interval" : "Initial delay"} (seconds)
            <input
              name="seconds"
              type="number"
              min="1"
              required
              defaultValue={
                b?.initialDelaySeconds ??
                p?.retryInterval.fixed?.intervalSeconds ??
                60
              }
            />
          </label>
        )}
        {strategy === "backoff" && (
          <div className="pair">
            <label>
              Multiplier
              <input
                type="number"
                name="multiplier"
                required
                min="2"
                defaultValue={b?.multiplier ?? 2}
              />
            </label>
            <label>
              Maximum (seconds)
              <input
                type="number"
                name="max"
                min="1"
                required
                defaultValue={b?.maxDelaySeconds ?? 600}
              />
            </label>
          </div>
        )}
        <label>
          Business calendar
          <select
            value={useCalendar ? "enabled" : "always"}
            onChange={(e) => setUseCalendar(e.target.value === "enabled")}
          >
            <option value="always">Always available</option>
            <option value="enabled">Restrict delivery hours</option>
          </select>
        </label>
        {useCalendar && (
          <>
            <label>
              Time zone (IANA)
              <input
                name="zone"
                required
                defaultValue={
                  calendar?.timeZone ||
                  Intl.DateTimeFormat().resolvedOptions().timeZone ||
                  "UTC"
                }
                placeholder="America/New_York"
              />
            </label>
            <div className="pair">
              <label>
                Opens at
                <input
                  required
                  type="time"
                  name="opensAt"
                  defaultValue={calendar?.opensAt ?? "09:00"}
                />
              </label>
              <label>
                Closes at
                <input
                  required
                  type="time"
                  name="closesAt"
                  defaultValue={calendar?.closesAt ?? "17:00"}
                />
              </label>
            </div>
            <fieldset className="policy-week">
              <legend>Delivery days</legend>
              {["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map(
                (day, i) => (
                  <label key={day}>
                    <input
                      name="day"
                      type="checkbox"
                      value={i + 1}
                      defaultChecked={
                        calendar ? calendar.weekdays.includes(i + 1) : i < 5
                      }
                    />
                    {day}
                  </label>
                ),
              )}
            </fieldset>
            <label>
              Holidays (optional)
              <input
                name="holidays"
                placeholder="2026-01-01, 2026-12-25"
                defaultValue={calendar?.holidays?.join(", ")}
              />
            </label>
            <small>
              Choose at least one weekday and a same-day window. Outside those
              hours, delivery waits until the next opening. Expiry still
              applies.
            </small>
          </>
        )}
        <small>
          Changes apply to new transactions. Assign the policy under Schedulers.
        </small>
      </Form>
    );
  }
  if (edit.type === "scheduler")
    return (
      <Form
        save={(f) =>
          save("/schedulers" + (edit.item ? "/" + edit.item.id : ""), method, {
            name: f.get("name"),
          })
        }
      >
        <label>
          Scheduler name
          <input name="name" required defaultValue={edit.item?.name} />
        </label>
        <small>
          New schedulers start stopped. Assign policies before starting.
        </small>
      </Form>
    );
  const scheduler = edit.item;
  return (
    <Form
      save={(f) =>
        save("/schedulers/" + scheduler.id + "/policies", "PUT", {
          policies: catalog.policies
            .filter((p) => f.has(key(p.definition)))
            .map(({ definition: d }) => ({
              transactionServiceName: d.transactionServiceName,
              transactionGroupName: d.transactionGroupName,
            })),
        })
      }
    >
      <p>{scheduler.name}</p>
      {catalog.policies.map(({ definition: d }) => {
        const owner = catalog.schedulers.find((s) =>
          s.policies.some((p) => key(p) === key(d)),
        );
        return (
          <label className="check" key={key(d)}>
            <input
              type="checkbox"
              name={key(d)}
              defaultChecked={owner?.id === scheduler.id}
              disabled={!!owner && owner.id !== scheduler.id}
            />
            {label(d)}{" "}
            {owner && owner.id !== scheduler.id ? " · " + owner.name : ""}
          </label>
        );
      })}
      <small>
        Unchecked policies are detached. Policies owned by another scheduler are
        disabled.
      </small>
    </Form>
  );
}
export function Confirm({ action: a, save }: { action: Action; save: Save }) {
  const reason = [
    "pause",
    "resume",
    "replay",
    "quarantine",
    "release",
    "override-expiry",
  ].includes(a.type);
  return (
    <Form
      button={"Confirm " + a.type}
      save={(f) =>
        save(
          a.path,
          a.type === "delete" ? "DELETE" : "POST",
          reason
            ? { reason: f.get("reason"), expectedRevision: a.revision }
            : undefined,
        )
      }
    >
      <p>{a.title}</p>
      {a.type === "quarantine" && (
        <small>
          Hold this transaction until an operator releases it. The current
          deadline still applies.
        </small>
      )}
      {a.type === "release" && (
        <small>
          Schedule the next available attempt within the policy calendar. If the
          budget is exhausted, replay requires separate approval.
        </small>
      )}
      {a.type === "override-expiry" && (
        <small>
          Extend the deadline to 24 hours from now. This keeps any quarantine in
          place. Release or replay separately to retry.
        </small>
      )}
      {a.type === "replay" && (
        <small>
          This releases one attempt at revision {a.revision}. Only exhausted
          transactions gain an extra attempt. Existing history and deadlines
          remain unchanged.
        </small>
      )}
      {a.type === "pause" && (
        <small>Queued work will wait. In-flight deliveries can finish.</small>
      )}
      {reason && (
        <label>
          Reason
          <textarea
            name="reason"
            required
            maxLength={500}
            placeholder="Explain the change for the audit log"
          />
        </label>
      )}
    </Form>
  );
}
