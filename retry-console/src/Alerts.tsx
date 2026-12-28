import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Bell, RefreshCw, Plus, History } from "lucide-react";
import { api, type Callback, type Policy } from "./api";

const signals = {
  EXHAUSTED: "Exhausted transactions",
  CALLBACK_FAILURES_5M: "Callback failures in 5 minutes",
  OLDEST_DUE_LAG_SECONDS: "Oldest overdue retry (seconds)",
  UNRESOLVED_SECONDS: "Oldest unresolved failure (seconds)",
};
type Metric = keyof typeof signals;
type Definition = {
  name: string;
  metric: Metric;
  threshold: number;
  enabled: boolean;
  callbackId: string;
  transactionServiceName?: string;
  transactionGroupName?: string;
  escalationCallbackId?: string;
  escalationAfterSeconds?: number;
};
type Rule = {
  id: string;
  definition: Definition;
  observed?: number;
  checkedAt?: string;
  openedAt?: string;
  escalatedAt?: string;
};
type Event = {
  message: {
    eventId: string;
    name: string;
    kind: string;
    metric: Metric;
    occurredAt: string;
    observed: number;
    threshold: number;
  };
  destinationId: string;
  status: string;
  attempts: number;
};
const date = (s?: string) => (s ? new Date(s).toLocaleString() : "—");
const state = (r: Rule) =>
  !r.definition.enabled
    ? "Disabled"
    : r.escalatedAt
      ? "Escalated"
      : r.openedAt
        ? "Open"
        : r.checkedAt
          ? "Healthy"
          : "Waiting";
export function Alerts({
  token,
  writable,
  callbacks,
  policies,
}: {
  token: string;
  writable: boolean;
  callbacks: Callback[];
  policies: Policy[];
}) {
  const request = useMemo(() => api(token, () => {}), [token]);
  const [rules, setRules] = useState<Rule[]>([]),
    [events, setEvents] = useState<Event[]>([]);
  const [edit, setEdit] = useState<Rule | null>(),
    [busy, setBusy] = useState(false),
    [error, setError] = useState("");
  const [service, setService] = useState(""),
    [escalate, setEscalate] = useState(false);
  const generation = useRef(0);
  const refresh = useCallback(async () => {
    const n = ++generation.current;
    try {
      const [list, recent] = await Promise.all([
        request<{ rules: Rule[] }>("/alerts"),
        request<{ events: Event[] }>("/alert-events"),
      ]);
      if (n === generation.current) {
        setRules(list.rules);
        setEvents(recent.events);
        setError("");
      }
    } catch (e) {
      if (n === generation.current) setError((e as Error).message);
    }
  }, [request]);
  useEffect(() => {
    if (busy || edit !== undefined) return;
    void refresh();
    const t = setInterval(() => {
      if (!document.hidden) void refresh();
    }, 10000);
    return () => {
      clearInterval(t);
      generation.current++;
    };
  }, [refresh, busy, edit]);
  const start = (r: Rule | null) => {
    setService(r?.definition.transactionServiceName || "");
    setEscalate(!!r?.definition.escalationCallbackId);
    setEdit(r);
    setError("");
  };
  const change = async (id?: string, body?: Definition) => {
    setBusy(true);
    setError("");
    try {
      await request(
        "/alerts" + (id ? "/" + id : ""),
        body ? (id ? "PUT" : "POST") : "DELETE",
        body,
      );
      setEdit(undefined);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  };
  const label = (id: string) => {
    const c = callbacks.find((v) => v.id === id)?.callback;
    return c ? c.name + " · " + Object.keys(c.endpoint)[0] : id;
  };
  const choices = callbacks.map((c) => (
    <option key={c.id} value={c.id}>
      {label(c.id)}
    </option>
  ));
  const d = edit?.definition;
  const lock = busy || edit !== undefined;
  return (
    <div className="client-admin archives">
      <div className="bar">
        <div>
          <h1>Alerts</h1>
          <p>
            Monitor retry health and notify a second destination if a breach
            persists.
          </p>
        </div>
        <div className="actions">
          <button disabled={busy} onClick={() => void refresh()}>
            <RefreshCw />
            Refresh
          </button>
          {writable && (
            <button
              className="primary"
              disabled={lock || !callbacks.length}
              onClick={() => start(null)}
            >
              <Plus />
              New rule
            </button>
          )}
        </div>
      </div>
      {error && <div role="alert">{error}</div>}
      {!callbacks.length && (
        <p>Create a callback to use as a notification destination.</p>
      )}
      {edit !== undefined && (
        <form
          className="panel"
          onSubmit={(e) => {
            e.preventDefault();
            const f = new FormData(e.currentTarget);
            const value = (k: string) => String(f.get(k) || "").trim();
            void change(edit?.id, {
              name: value("name"),
              metric: value("metric") as Metric,
              threshold: Number(value("threshold")),
              enabled: value("enabled") === "yes",
              callbackId: value("callbackId"),
              transactionServiceName: service.trim() || undefined,
              transactionGroupName: value("group") || undefined,
              escalationCallbackId: escalate ? value("secondary") : undefined,
              escalationAfterSeconds: escalate
                ? Number(value("delay"))
                : undefined,
            });
          }}
        >
          <fieldset disabled={busy}>
            <h2>{edit ? "Edit rule" : "New rule"}</h2>
            <div className="client-fields">
              <label>
                Name
                <input
                  required
                  maxLength={128}
                  name="name"
                  defaultValue={d?.name}
                  placeholder="Invoice backlog"
                />
              </label>
              <label>
                Signal
                <select name="metric" defaultValue={d?.metric}>
                  {Object.entries(signals).map(([k, v]) => (
                    <option key={k} value={k}>
                      {v}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Alert at or above
                <input
                  name="threshold"
                  type="number"
                  min={1}
                  max={2147483647}
                  required
                  defaultValue={d?.threshold ?? 1}
                />
              </label>
              <label>
                Status
                <select
                  name="enabled"
                  defaultValue={d?.enabled === false ? "no" : "yes"}
                >
                  <option value="yes">Enabled</option>
                  <option value="no">Disabled</option>
                </select>
              </label>
            </div>
            <div className="client-fields">
              <label>
                Service
                <input
                  list="alert-services"
                  value={service}
                  maxLength={128}
                  placeholder="All services"
                  onChange={(e) => setService(e.target.value)}
                />
              </label>
              <datalist id="alert-services">
                {Array.from(
                  new Set(
                    policies.map((p) => p.definition.transactionServiceName),
                  ),
                ).map((v) => (
                  <option key={v} value={v} />
                ))}
              </datalist>
              <label>
                Group
                <input
                  key={service}
                  list="alert-groups"
                  disabled={!service.trim()}
                  name="group"
                  maxLength={128}
                  placeholder="All groups"
                  defaultValue={
                    service === d?.transactionServiceName
                      ? d?.transactionGroupName
                      : ""
                  }
                />
              </label>
              <datalist id="alert-groups">
                {policies
                  .filter(
                    (p) => p.definition.transactionServiceName === service,
                  )
                  .map((p) => (
                    <option
                      key={p.definition.transactionGroupName}
                      value={p.definition.transactionGroupName}
                    />
                  ))}
              </datalist>
              <label>
                Notify
                <select
                  name="callbackId"
                  required
                  defaultValue={d?.callbackId || ""}
                >
                  <option value="">Select callback</option>
                  {choices}
                </select>
              </label>
            </div>
            <div className="client-fields">
              <label>
                Escalation
                <select
                  value={escalate ? "yes" : "no"}
                  onChange={(e) => setEscalate(e.target.value === "yes")}
                >
                  <option value="no">Off</option>
                  <option value="yes">If still open</option>
                </select>
              </label>
              {escalate && (
                <>
                  <label>
                    After (seconds)
                    <input
                      type="number"
                      min={1}
                      max={2147483647}
                      required
                      name="delay"
                      defaultValue={d?.escalationAfterSeconds ?? 300}
                    />
                  </label>
                  <label>
                    Escalate to
                    <select
                      required
                      name="secondary"
                      defaultValue={d?.escalationCallbackId || ""}
                    >
                      <option value="">Select callback</option>
                      {choices}
                    </select>
                  </label>
                </>
              )}
            </div>
            <p>
              Use a destination that accepts alert JSON. No-op records delivery
              locally. Changes reset the current incident and cancel pending
              notifications.
            </p>
            <div className="actions">
              <button type="button" onClick={() => setEdit(undefined)}>
                Cancel
              </button>
              <button className="primary">Save rule</button>
            </div>
          </fieldset>
        </form>
      )}
      <section className="panel">
        <h2>
          <Bell />
          Rules <em>{rules.length}</em>
        </h2>
        {!rules.length ? (
          <p>No alert rules configured.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Rule / scope</th>
                <th>Signal</th>
                <th>Reading / limit</th>
                <th>State</th>
                <th>Routing</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {rules.map((r) => {
                const v = r.definition;
                return (
                  <tr key={r.id}>
                    <td>
                      <b>{v.name}</b>
                      <small>
                        {v.transactionServiceName || "All services"} /{" "}
                        {v.transactionGroupName || "All groups"}
                      </small>
                    </td>
                    <td>{signals[v.metric]}</td>
                    <td>
                      {r.observed ?? "—"} / {v.threshold}
                      <small>{date(r.checkedAt)}</small>
                    </td>
                    <td>
                      <span className={"badge " + state(r).toLowerCase()}>
                        {state(r)}
                      </span>
                      {r.openedAt && <small>Since {date(r.openedAt)}</small>}
                    </td>
                    <td>
                      {label(v.callbackId)}
                      {v.escalationCallbackId && (
                        <small>
                          After {v.escalationAfterSeconds}s →{" "}
                          {label(v.escalationCallbackId)}
                        </small>
                      )}
                    </td>
                    <td>
                      {writable && (
                        <div className="actions">
                          <button disabled={lock} onClick={() => start(r)}>
                            Edit
                          </button>
                          <button
                            disabled={lock}
                            onClick={() => {
                              if (
                                window.confirm(
                                  "Delete " +
                                    v.name +
                                    " and cancel pending notifications?",
                                )
                              )
                                void change(r.id);
                            }}
                          >
                            Delete
                          </button>
                        </div>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </section>
      <section className="panel">
        <h2>
          <History />
          Recent notifications
        </h2>
        {!events.length ? (
          <p>No notifications yet.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Time</th>
                <th>Rule</th>
                <th>Event</th>
                <th>Reading / limit</th>
                <th>Destination</th>
                <th>Delivery</th>
              </tr>
            </thead>
            <tbody>
              {events.map(({ message: m, destinationId, status, attempts }) => (
                <tr key={m.eventId}>
                  <td>{date(m.occurredAt)}</td>
                  <td>
                    {m.name}
                    <small>{signals[m.metric]}</small>
                  </td>
                  <td>{m.kind}</td>
                  <td>
                    {m.observed} / {m.threshold}
                  </td>
                  <td>{label(destinationId)}</td>
                  <td>
                    {status}
                    <small>Attempts {attempts}</small>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
