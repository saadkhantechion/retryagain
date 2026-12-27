import {
  discover,
  signIn,
  complete,
  signOut,
  type Provider,
} from "../../console-login";
import { Users, Versions } from "./Directory";
import { Archives } from "./Archives";
import { ApiClients } from "./ApiClients";
import { SubmitFailure } from "./SubmitFailure";
import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  Archive,
  KeyRound,
  Send,
  Activity,
  ArrowRight,
  ArrowUpRight,
  Boxes,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Clock3,
  History,
  LayoutDashboard,
  LogOut,
  Pause,
  Pencil,
  Play,
  Plus,
  RefreshCw,
  RotateCcw,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  TimerOff,
  Trash2,
  Webhook,
  X,
  CircleAlert,
} from "lucide-react";
import {
  api,
  date,
  key,
  label,
  recovery,
  type Dashboard,
  type Catalog,
  type Scope,
  type Modal,
  type Summary,
  type Audit,
  type Detail,
} from "./api";
import { Editor, Confirm } from "./Editors";
import "./style.css";

const pages = [
  "Overview",
  "Callbacks",
  "Retry policies",
  "Schedulers",
  "Submit failure",
  "API clients",
  "Archives",
  "Users",
] as const;
const icons = [
  LayoutDashboard,
  Webhook,
  SlidersHorizontal,
  Clock3,
  Send,
  KeyRound,
  Archive,
  ShieldCheck,
];
const metrics = [
  ["backlog", "Backlog", Boxes],
  ["exhausted", "Exhausted", CircleAlert],
  ["expired", "Expired", TimerOff],
  ["resolved", "Resolved", CheckCircle2],
] as const;
const brand = (
  <div className="brand">
    <i>
      <RotateCcw size={22} strokeWidth={2.7} />
    </i>
    RetryAgain
  </div>
);
function SignIn() {
  const [token, setToken] = useState(""),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  const [provider, configure] = useState<Provider | null>();
  async function verify(value: string) {
    setBusy(true);
    setError("");
    try {
      const request = api(value, () => {});
      await request("/dashboard");
      setToken(value);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  }
  useEffect(() => {
    discover("/management")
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
  };
  if (token) return <Console token={token} exit={exit} />;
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
        <h1>Recovery operations</h1>
        <p>
          Trace transactions, review delivery attempts and manage retry
          policies.
        </p>
      </section>
      {provider !== null ? (
        <section className="sso">
          <ShieldCheck size={32} />
          <h1>Tenant sign in</h1>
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
          <h1>Operator sign in</h1>
          <p>Use an access token with the retryagain.manage scope.</p>
          <label>
            Access token
            <input
              name="token"
              type="password"
              autoComplete="off"
              placeholder="Paste your operator token"
              required
            />
          </label>
          {error && <div role="alert">{error}</div>}
          <button className="primary" disabled={busy}>
            {busy ? "Verifying…" : "Open console"}
            <ArrowRight size={16} />
          </button>
          <small>Kept in memory only. Reloading signs you out.</small>
        </form>
      )}
    </main>
  );
}
function Status({ value }: { value: string }) {
  return (
    <span className={"badge " + value.toLowerCase()}>
      {value.toLowerCase()}
    </span>
  );
}
function AuditList({ audit }: { audit: Audit }) {
  return (
    <>
      <h3>Group audit</h3>
      {audit.entries.length === 0 && <p>No changes recorded.</p>}
      {audit.entries.map((a, i) => (
        <article key={i}>
          <b>
            {a.action} · {a.actor}
          </b>
          <small>{date(a.recordedAt)}</small>
          <p>{a.reason}</p>
          {a.transactionUUID && <code>{a.transactionUUID}</code>}
        </article>
      ))}
    </>
  );
}
function Console({
  token,
  exit,
}: {
  token: string;
  exit: (msg?: string) => void;
}) {
  const [permissions, grant] = useState<string[]>([]);
  useEffect(() => {
    api(token, () => {})<{ permissions: string[] }>("/me")
      .then((r) => grant(r.permissions))
      .catch(() => grant([]));
  }, [token]);
  const writable = permissions.includes("write");
  const [sender, setSender] = useState<{
    clientId: string;
    transactionServiceName: string;
    token: string;
  }>();
  const [page, setPage] = useState(0),
    [modal, setModal] = useState<Modal | null>(null),
    [busy, setBusy] = useState(false),
    [error, setError] = useState(""),
    [notice, setNotice] = useState("");
  useEffect(() => {
    if (page !== 4) setSender(undefined);
  }, [page]);
  const [data, setData] = useState<Dashboard>(),
    [catalog, setCatalog] = useState<Catalog>({
      callbacks: [],
      policies: [],
      schedulers: [],
    });
  const [filters, setFilters] = useState({
      state: "",
      service: "",
      group: "",
      search: "",
      offset: 0,
    }),
    [input, setInput] = useState("");
  const request = api(token, () =>
    exit("Access denied or expired. Sign in with an operator token."),
  );
  const dialog = useRef<HTMLDialogElement>(null);
  const { callbacks, policies, schedulers } = catalog;
  const call = async (task: () => Promise<void>) => {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      await task();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  };
  const load = async (f = filters) => {
    const q = new URLSearchParams();
    Object.entries(f).forEach(([k, v]) => {
      if (v) q.set(k, String(v));
    });
    const [dash, c, p, s] = await Promise.all([
      request<Dashboard>("/dashboard?" + q),
      request<Pick<Catalog, "callbacks">>("/callbacks"),
      request<Pick<Catalog, "policies">>("/policies"),
      request<Pick<Catalog, "schedulers">>("/schedulers"),
    ]);
    setCatalog({ ...c, ...p, ...s });
    setData(dash);
    setFilters(f);
  };
  useEffect(() => {
    void call(() => load());
  }, []);
  useEffect(() => {
    if (modal) {
      dialog.current?.showModal();
      dialog.current?.scrollTo(0, 0);
    } else dialog.current?.close();
  }, [modal]);
  const open = (next: Modal | null) => {
    setError("");
    setNotice("");
    setModal(next);
  };
  const save = (path: string, method: string, body?: unknown) =>
    call(async () => {
      await request(path, method, body);
      open(null);
      setNotice("Change accepted");
      await load();
    });
  const filter = (values: Partial<typeof filters>) =>
    call(() => load({ ...filters, offset: 0, ...values }));
  const audit = (s: Scope) => request<Audit>(recovery(s) + "/audit");
  const trace = (s: Scope, t: Summary) =>
    call(async () => {
      const [detail, events] = await Promise.all([
        request<Detail>(recovery(s) + "/transactions/" + t.transactionUUID),
        audit(s),
      ]);
      open({ type: "trace", scope: s, detail, audit: events });
    });
  const groupButton = (s: Scope, paused: boolean) => {
    if (!writable) return null;
    const type = paused ? "resume" : "pause";
    return (
      <button
        onClick={() =>
          open({ type, title: label(s), path: recovery(s) + "/" + type })
        }
      >
        {paused ? <Play /> : <Pause />}
        {paused ? "Resume" : "Pause"}
      </button>
    );
  };
  const remove = (path: string, name: string) =>
    writable && (
      <button
        title={"Delete " + name}
        onClick={() =>
          open({ type: "delete", path, title: "Delete " + name + "?" })
        }
      >
        <Trash2 />
      </button>
    );
  const nav = (i: number) => {
    if (page === 4 && i === 0) void call(() => load());
    setPage(i);
    setError("");
    setNotice("");
  };
  const services = [
    ...new Set(policies.map((p) => p.definition.transactionServiceName)),
  ];
  const groups = [
    ...new Set(
      policies
        .filter(
          (p) =>
            !filters.service ||
            filters.service === p.definition.transactionServiceName,
        )
        .map((p) => p.definition.transactionGroupName),
    ),
  ];
  const states = [
    "BACKLOG",
    "PENDING",
    "QUEUED",
    "EXECUTING",
    "EXHAUSTED",
    "EXPIRED",
    "RESOLVED",
  ];
  const titles = [
    "Transactions",
    "Callback destinations",
    "Policy configuration",
    "Scheduler control",
  ];
  const info = [
    "Monitor retry activity across your services.",
    "Manage where retries are delivered.",
    "Set timing, limits and destinations for each group.",
    "Assign groups and control polling workers.",
  ];
  const headings = [
    ["Transaction", "Service / group", "State", "Attempts", "Updated", ""],
    ["Name", "Type", "Destination", "Actions"],
    ["Service / group", "Callback", "Interval", "Retries", "Group", "Actions"],
    ["Name", "Status", "Assigned groups", "Actions"],
  ];
  const rows =
    page === 0
      ? data?.rows.map(({ transaction: t, service, group, updatedAt }) => {
          const s = {
            transactionServiceName: service,
            transactionGroupName: group,
          };
          return (
            <tr
              key={key(s) + t.transactionUUID}
              className="click"
              onClick={() => trace(s, t)}
            >
              <td>
                <button className="link">
                  {t.correlationId || t.transactionUUID.slice(0, 12)}
                </button>
                <code title={t.transactionUUID}>{t.transactionUUID}</code>
              </td>
              <td>
                <b>{service}</b>
                <small>
                  {group}
                  {t.paused ? " · Paused" : ""}
                </small>
              </td>
              <td>
                <Status value={t.state} />
              </td>
              <td>
                {t.attempts} / {t.retryLimit}
              </td>
              <td>{date(updatedAt)}</td>
              <td>
                <ChevronRight size={16} />
              </td>
            </tr>
          );
        })
      : page === 1
        ? callbacks.map((c) => {
            const { name, endpoint } = c.callback,
              [type, v] = Object.entries(endpoint)[0];
            return (
              <tr key={c.id}>
                <td>
                  <b>{name}</b>
                </td>
                <td>
                  <Status value={type} />
                </td>
                <td className="wrap">
                  {v.url?.split("?")[0] || v.topic || v.streamName}
                  <small>{v.region || v.clusterRef || v.authRef}</small>
                </td>
                <td>
                  <div className="actions">
                    <button
                      disabled={!writable}
                      onClick={() => open({ type: "callback", item: c })}
                    >
                      <Pencil />
                      Edit
                    </button>
                    <Versions token={token} path={"/callbacks/" + c.id} />
                    {remove("/callbacks/" + c.id, name)}
                  </div>
                </td>
              </tr>
            );
          })
        : page === 2
          ? policies.map((p) => {
              const d = p.definition,
                i = d.retryInterval;
              return (
                <tr key={key(d)}>
                  <td>
                    <b>{d.transactionServiceName}</b>
                    <small>
                      {d.transactionGroupName} · v{p.version}
                    </small>
                  </td>
                  <td>
                    {
                      callbacks.find((c) => c.id === d.callbackId)?.callback
                        .name
                    }
                  </td>
                  <td>
                    {i.fixed
                      ? i.fixed.intervalSeconds + "s fixed"
                      : i.backoff?.initialDelaySeconds + "s backoff"}
                  </td>
                  <td>{d.retryCount}</td>
                  <td>
                    <Status value={p.paused ? "Paused" : "Active"} />
                  </td>
                  <td>
                    <div className="actions">
                      <Versions
                        token={token}
                        path={
                          "/services/" +
                          encodeURIComponent(d.transactionServiceName) +
                          "/groups/" +
                          encodeURIComponent(d.transactionGroupName) +
                          "/policy"
                        }
                      />
                      {groupButton(d, p.paused)}
                      <button
                        title="Group audit"
                        onClick={() =>
                          call(async () =>
                            open({
                              type: "audit",
                              scope: d,
                              audit: await audit(d),
                            }),
                          )
                        }
                      >
                        <History />
                      </button>
                      <button
                        disabled={!writable}
                        title="Edit policy"
                        onClick={() => open({ type: "policy", item: p })}
                      >
                        <Pencil />
                      </button>
                      {remove(
                        "/services/" +
                          encodeURIComponent(d.transactionServiceName) +
                          "/groups/" +
                          encodeURIComponent(d.transactionGroupName) +
                          "/policy",
                        label(d),
                      )}
                    </div>
                  </td>
                </tr>
              );
            })
          : schedulers.map((s) => {
              const path = "/schedulers/" + s.id,
                type = s.running ? "stop" : "start";
              return (
                <tr key={s.id}>
                  <td>
                    <b>{s.name}</b>
                  </td>
                  <td>
                    <Status value={s.running ? "Running" : "Stopped"} />
                  </td>
                  <td>{s.policies.map(label).join(", ") || "Unassigned"}</td>
                  <td>
                    {writable && (
                      <div className="actions">
                        <button
                          onClick={() =>
                            open({
                              type,
                              title: s.name,
                              path: path + "/" + type,
                            })
                          }
                        >
                          {s.running ? <Pause /> : <Play />}
                          {s.running ? "Stop" : "Start"}
                        </button>
                        <button
                          onClick={() => open({ type: "assign", item: s })}
                        >
                          Assign
                        </button>
                        <button
                          title="Rename"
                          onClick={() => open({ type: "scheduler", item: s })}
                        >
                          <Pencil />
                        </button>
                        {remove(path, s.name)}
                      </div>
                    )}
                  </td>
                </tr>
              );
            });
  const feedback = error ? (
    <div role="alert">{error}</div>
  ) : notice ? (
    <div role="status">{notice}</div>
  ) : null;
  return (
    <div className="layout">
      <aside>
        {brand}
        <nav>
          {pages.map((name, i) => {
            if (
              (i === 4 && !writable) ||
              (i === 7 && !permissions.includes("users")) ||
              (i === 5 && !permissions.includes("clients"))
            )
              return null;
            const Icon = icons[i];
            return (
              <button
                key={name}
                disabled={i === 4 && busy && !data}
                aria-current={i === page ? "page" : undefined}
                onClick={() => nav(i)}
              >
                <Icon />
                {name}
              </button>
            );
          })}
        </nav>
        <button onClick={() => exit()}>
          <LogOut />
          Sign out
        </button>
      </aside>
      <main>
        <header>
          <span>
            <Activity /> Operations console
          </span>
          <span>
            <ShieldCheck />
            {permissions.includes("users")
              ? "Admin"
              : permissions.includes("write")
                ? "Operator"
                : "Viewer"}
          </span>
        </header>
        <div className="content">
          {page === 7 ? (
            <Users token={token} />
          ) : page === 6 ? (
            <Archives token={token} writable={writable} />
          ) : page === 5 ? (
            <ApiClients
              token={token}
              services={services}
              onGenerated={(value) => {
                setSender(value);
                nav(4);
              }}
            />
          ) : page === 4 ? (
            <SubmitFailure
              sender={sender}
              operator={token}
              policies={policies}
              view={(target) => {
                setInput(target.transactionUUID);
                setPage(0);
                void filter({
                  service: target.transactionServiceName,
                  group: target.transactionGroupName,
                  search: target.transactionUUID,
                  state: "",
                });
              }}
            />
          ) : (
            <fieldset disabled={busy}>
              <div className="bar">
                <div>
                  <h1>{pages[page]}</h1>
                  <p>{info[page]}</p>
                </div>
                <div className="actions">
                  <button onClick={() => call(() => load())}>
                    <RefreshCw className={busy ? "spin" : ""} />
                    Refresh
                  </button>
                  {writable && page > 0 && (
                    <button
                      className="primary"
                      onClick={() =>
                        open(
                          page === 1
                            ? { type: "callback" }
                            : page === 2
                              ? { type: "policy" }
                              : { type: "scheduler" },
                        )
                      }
                    >
                      <Plus />
                      New {["", "callback", "policy", "scheduler"][page]}
                    </button>
                  )}
                </div>
              </div>
              {!modal && feedback}
              {page === 0 && (
                <div className="metrics">
                  {metrics.map(([k, name, Icon]) => (
                    <button
                      key={k}
                      className={"metric " + k}
                      aria-pressed={filters.state === k.toUpperCase()}
                      onClick={() =>
                        filter({
                          state:
                            filters.state === k.toUpperCase()
                              ? ""
                              : k.toUpperCase(),
                        })
                      }
                    >
                      <span>
                        <i>
                          <Icon />
                        </i>
                        {name}
                        <ArrowUpRight />
                      </span>
                      <strong>{data?.[k].toLocaleString() ?? "—"}</strong>
                    </button>
                  ))}
                </div>
              )}
              <section className="panel">
                <div className="bar">
                  <h2>
                    {titles[page]} <em>{page ? rows?.length : data?.total}</em>
                  </h2>
                  {page === 0 && (
                    <form
                      className="search"
                      onSubmit={(e) => {
                        e.preventDefault();
                        filter({ search: input.trim() });
                      }}
                    >
                      <Search size={16} />
                      <input
                        aria-label="Transaction or correlation ID"
                        value={input}
                        onChange={(e) => setInput(e.target.value)}
                        placeholder="Transaction or correlation ID"
                      />
                      <button>Search</button>
                    </form>
                  )}
                </div>
                {page === 0 && (
                  <div className="filters">
                    <select
                      aria-label="Service"
                      value={filters.service}
                      onChange={(e) =>
                        filter({ service: e.target.value, group: "" })
                      }
                    >
                      <option value="">All services</option>
                      {services.map((x) => (
                        <option key={x}>{x}</option>
                      ))}
                    </select>
                    <select
                      aria-label="Group"
                      value={filters.group}
                      onChange={(e) => filter({ group: e.target.value })}
                    >
                      <option value="">All groups</option>
                      {groups.map((x) => (
                        <option key={x}>{x}</option>
                      ))}
                    </select>
                    <select
                      aria-label="State"
                      value={filters.state}
                      onChange={(e) => filter({ state: e.target.value })}
                    >
                      <option value="">All states</option>
                      {states.map((x) => (
                        <option key={x} value={x}>
                          {x[0] + x.slice(1).toLowerCase()}
                        </option>
                      ))}
                    </select>
                    <button
                      className="link"
                      onClick={() => {
                        setInput("");
                        filter({
                          state: "",
                          search: "",
                          group: "",
                          service: "",
                        });
                      }}
                    >
                      Clear filters
                    </button>
                  </div>
                )}
                <div className="scroll">
                  <table>
                    <thead>
                      <tr>
                        {headings[page].map((x) => (
                          <th key={x}>{x}</th>
                        ))}
                      </tr>
                    </thead>
                    <tbody>{rows}</tbody>
                  </table>
                </div>
                {!rows?.length && (
                  <div className="empty">
                    <Boxes />
                    <h3>{busy ? "Loading…" : "No records found"}</h3>
                    <p>
                      {page === 0
                        ? "Adjust your filters or check back after a submission."
                        : "Use the new " +
                          ["", "callback", "policy", "scheduler"][page] +
                          " button to get started."}
                    </p>
                  </div>
                )}
                {page === 0 && data && (
                  <footer>
                    Page {1 + filters.offset / 25} of{" "}
                    {Math.max(1, Math.ceil(data.total / 25))}
                    <div className="actions">
                      <button
                        disabled={!filters.offset}
                        onClick={() => filter({ offset: filters.offset - 25 })}
                      >
                        <ChevronLeft />
                        Previous
                      </button>
                      <button
                        disabled={filters.offset + 25 >= data.total}
                        onClick={() => filter({ offset: filters.offset + 25 })}
                      >
                        Next
                        <ChevronRight />
                      </button>
                    </div>
                  </footer>
                )}
              </section>
            </fieldset>
          )}
        </div>
      </main>
      <dialog
        ref={dialog}
        onCancel={(e) => {
          e.preventDefault();
          if (!busy) open(null);
        }}
      >
        {modal && (
          <fieldset disabled={busy}>
            <div className="bar">
              <h2>
                {modal.type === "trace"
                  ? "Transaction detail"
                  : modal.type === "audit"
                    ? label(modal.scope)
                    : modal.type === "assign"
                      ? "Assign policies"
                      : "item" in modal
                        ? "Edit " + modal.type
                        : ["callback", "scheduler", "policy"].includes(
                              modal.type,
                            )
                          ? "New " + modal.type
                          : modal.type}
              </h2>
              <button aria-label="Close" onClick={() => open(null)}>
                <X />
              </button>
            </div>
            {feedback}
            {modal.type === "trace" ? (
              <Trace
                writable={writable}
                detail={modal.detail}
                scope={modal.scope}
                audit={modal.audit}
                open={open}
              >
                {groupButton(modal.scope, modal.detail.transaction.paused)}
              </Trace>
            ) : modal.type === "audit" ? (
              <AuditList audit={modal.audit} />
            ) : "path" in modal ? (
              <Confirm action={modal} save={save} />
            ) : (
              <Editor edit={modal} catalog={catalog} save={save} />
            )}
          </fieldset>
        )}
      </dialog>
    </div>
  );
}
function Trace({
  writable,
  scope,
  detail,
  audit,
  open,
  children,
}: {
  writable: boolean;
  scope: Scope;
  detail: Detail;
  audit: Audit;
  open: (m: Modal) => void;
  children: React.ReactNode;
}) {
  const t = detail.transaction;
  const eligible =
    t.state === "EXHAUSTED" &&
    t.status === "FAILED" &&
    !t.paused &&
    (!t.expiresAt || Date.parse(t.expiresAt) > Date.now());
  return (
    <>
      <h3>{label(scope)}</h3>
      <code>{t.transactionUUID}</code>
      <p>{t.correlationId}</p>
      <Status value={t.state} /> · {t.attempts} / {t.retryLimit} attempts ·
      Revision {t.revision}
      <p>
        Next due {date(t.due)} · Expires {date(t.expiresAt)}
      </p>
      <div className="actions">
        {children}
        <button
          disabled={!writable || !eligible}
          className="primary"
          onClick={() =>
            open({
              type: "replay",
              path:
                recovery(scope) +
                "/transactions/" +
                t.transactionUUID +
                "/replay",
              title: label(scope) + " · " + t.transactionUUID,
              revision: t.revision,
            })
          }
        >
          <RotateCcw />
          Replay
        </button>
      </div>
      <h3>Attempt history</h3>
      {!detail.history.length && <p>No attempts recorded.</p>}
      {detail.history.map((a) => (
        <article key={a.executionUUID}>
          <b>
            #{a.attemptNumber} · {a.callbackType.toUpperCase()} {a.httpStatus}
          </b>{" "}
          <Status value={a.outcome} />
          <small>
            {date(a.startedAt)} → {date(a.completedAt)}
          </small>
        </article>
      ))}
      <AuditList audit={audit} />
    </>
  );
}
createRoot(document.getElementById("root")!).render(<SignIn />);
