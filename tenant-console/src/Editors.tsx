import { useState } from "react";
import { type Catalog, type Edit, type Action, key, label } from "./api";
type Save = (path: string, method: string, data?: unknown) => void;
const fields: Record<string, string[][]> = {
  http: [
    ["url", "Endpoint URL"],
    ["authRef", "Credential alias (optional)"],
  ],
  kafka: [
    ["clusterRef", "Cluster alias"],
    ["topic", "Topic"],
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
  const [strategy, setStrategy] = useState(
    edit.type === "policy" && edit.item?.definition.retryInterval.backoff
      ? "backoff"
      : "fixed",
  );
  const method = edit.item ? "PUT" : "POST";
  if (edit.type === "callback") {
    const cb = edit.item;
    return (
      <Form
        save={(f) =>
          save("/callbacks" + (cb ? "/" + cb.id : ""), method, {
            name: f.get("name"),
            endpoint: {
              [kind]: Object.fromEntries(
                fields[kind].map(([k]) => [k, f.get(k)]).filter(([, v]) => v),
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
            <option value="http">HTTP</option>
            <option value="kafka">Kafka</option>
            <option value="kinesis">Kinesis</option>
          </select>
        </label>
        {fields[kind].map(([k, title]) => (
          <label key={kind + k}>
            {title}
            <input
              name={k}
              type={k === "url" ? "url" : "text"}
              defaultValue={cb?.callback.endpoint[kind]?.[k]}
              required={!title.includes("optional")}
            />
          </label>
        ))}
        <small>
          Use configured aliases. Keep secrets out of URLs and names.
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
              retryCount: Number(f.get("count")),
              retryExpirySeconds: Number(f.get("ttl")) || undefined,
              retryInterval:
                strategy === "fixed"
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
            <input
              type="number"
              required
              name="count"
              min="1"
              defaultValue={p?.retryCount ?? 3}
            />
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
          </select>
        </label>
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
              30
            }
          />
        </label>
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
  const reason = ["pause", "resume", "replay"].includes(a.type);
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
      {a.type === "replay" && (
        <small>
          This grants one more attempt at revision {a.revision}. Existing
          history and deadlines remain unchanged.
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
