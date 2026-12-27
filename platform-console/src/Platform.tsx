import { useRef, useState, type ReactNode } from "react";
import {
  Building2,
  CheckCircle2,
  Clock3,
  PauseCircle,
  LogOut,
  Plus,
  RefreshCw,
  Search,
  ShieldCheck,
  X,
  ChevronRight,
  Pencil,
  LayoutDashboard,
} from "lucide-react";
import { api } from "./api";

export type Tenant = {
  tenantId: string;
  tenantName: string;
  subdomain: string;
  schemaName: string;
  createdAt: string;
  status: "PENDING" | "ACTIVE" | "SUSPENDED";
  provisioned?: boolean;
};
const cards = [
  ["ALL", "All customers", Building2],
  ["PENDING", "Pending", Clock3],
  ["ACTIVE", "Active", CheckCircle2],
  ["SUSPENDED", "Suspended", PauseCircle],
] as const;
type Mode = "register" | "details" | "edit" | "activate" | "suspend" | "cancel";
const titles = {
  register: "Register customer",
  details: "Customer details",
  edit: "Edit registration",
  activate: "Activate tenant",
  suspend: "Suspend tenant",
  cancel: "Cancel registration",
};
const path = (t: Tenant) => "/tenants/" + encodeURIComponent(t.tenantId);
const badge = (t: Tenant) => (
  <span className={"badge " + t.status.toLowerCase()}>
    {t.status.toLowerCase()}
  </span>
);
const created = (t: Tenant) =>
  new Date(t.createdAt).toLocaleDateString(undefined, {
    month: "short",
    day: "numeric",
    year: "numeric",
  });
export function Platform({
  brand,
  token,
  initial,
  exit,
}: {
  brand: ReactNode;
  token: string;
  initial: Tenant[];
  exit: (reason?: string) => void;
}) {
  const [rows, setRows] = useState(initial);
  const [filter, setFilter] = useState<(typeof cards)[number][0]>("ALL");
  const [search, setSearch] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [mode, setMode] = useState<Mode>("details");
  const [tenant, setTenant] = useState<Tenant>();
  const [open, setOpen] = useState(false);
  const drawer = useRef<HTMLDialogElement>(null);
  const request = api(token, () =>
    exit("Platform access expired or denied. Sign in again."),
  );
  const query = search.trim().toLowerCase();
  const matches = rows.filter(
    (t) =>
      (filter === "ALL" || t.status === filter) &&
      [t.tenantName, t.subdomain, t.tenantId].some((v) =>
        v.toLowerCase().includes(query),
      ),
  );
  function show(next: Mode) {
    setError("");
    setNotice("");
    setMode(next);
    setOpen(true);
    if (!drawer.current?.open) drawer.current?.showModal();
    drawer.current?.scrollTo(0, 0);
  }
  function close() {
    setOpen(false);
    setMode("details");
    drawer.current?.close();
    setTenant(undefined);
    setNotice("");
    setError("");
  }
  async function perform(action: () => Promise<void>) {
    if (busy) return;
    setError("");
    setNotice("");
    setBusy(true);
    try {
      await action();
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  }
  function update(t: Tenant) {
    setRows((old) =>
      [...old.filter((v) => v.tenantId !== t.tenantId), t].sort((a, b) =>
        a.subdomain.localeCompare(b.subdomain),
      ),
    );
    setTenant(t);
  }
  function details(t: Tenant) {
    return perform(async () => {
      const fresh = await request<Tenant>(path(t));
      if (fresh.provisioned === undefined && fresh.status !== "ACTIVE")
        throw Error("Update the platform service to check database readiness.");
      update(fresh);
      show("details");
    });
  }
  function refresh() {
    return perform(async () => {
      setRows((await request<{ tenants: Tenant[] }>("/tenants")).tenants);
      setNotice("Directory refreshed.");
    });
  }
  function save(data: FormData) {
    return perform(async () => {
      if (mode === "register" || mode === "edit") {
        const tenantName = String(data.get("name")).trim(),
          subdomain = String(data.get("subdomain")).trim().toLowerCase();
        if (!tenantName) throw Error("Enter a customer name.");
        if (["www", "admin", "app", "api", "auth", "docs"].includes(subdomain))
          throw Error("That subdomain is reserved for the platform.");
        const result = await request<Tenant>(
          tenant ? path(tenant) : "/tenants",
          tenant ? "PUT" : "POST",
          { tenantName, subdomain },
        );
        update({ ...result, provisioned: tenant?.provisioned });
        if (!tenant) {
          setSearch("");
          setFilter("ALL");
        }
        show("details");
        setNotice(
          tenant
            ? "Registration updated."
            : "Customer registered. Provision the database before activation.",
        );
      } else if (tenant) {
        if (mode === "cancel") {
          await request(path(tenant), "DELETE");
          setRows((old) => old.filter((v) => v.tenantId !== tenant.tenantId));
          close();
          setNotice("Registration cancelled for " + tenant.tenantName + ".");
        } else if (mode === "activate" || mode === "suspend") {
          const result = await request<Tenant>(
            path(tenant) + "/" + mode,
            "POST",
          );
          update({
            ...result,
            provisioned: mode === "activate" || tenant.provisioned,
          });
          show("details");
          setNotice(
            mode === "activate" ? "Tenant activated." : "Tenant suspended.",
          );
        }
      }
    });
  }
  const feedback = error ? (
    <div role="alert">{error}</div>
  ) : notice ? (
    <div role="status">{notice}</div>
  ) : null;

  const form = mode === "register" || mode === "edit";
  const title =
    mode === "activate" && tenant?.status === "SUSPENDED"
      ? "Reactivate tenant"
      : titles[mode];
  return (
    <div className="layout platform">
      <aside>
        {brand}
        <nav>
          <button
            aria-current={filter !== "PENDING" ? "page" : undefined}
            onClick={() => {
              setFilter("ALL");
              setSearch("");
            }}
          >
            <LayoutDashboard />
            Dashboard
          </button>
          <button
            aria-current={filter === "PENDING" ? "page" : undefined}
            onClick={() => {
              setFilter("PENDING");
              setSearch("");
            }}
          >
            <Clock3 />
            Onboarding
          </button>
        </nav>
        <button onClick={() => exit()}>
          <LogOut />
          Sign out
        </button>
      </aside>
      <main>
        <header>
          <span>
            <Building2 />
            Platform dashboard
          </span>
          <span>
            <ShieldCheck />
            Platform administrator
          </span>
        </header>
        <div className="content">
          <div className="bar">
            <div>
              <h1>Customer onboarding</h1>
              <p>Register customers and manage tenant access.</p>
            </div>
            <div className="actions">
              <button
                disabled={busy}
                onClick={refresh}
                aria-label="Refresh directory"
              >
                <RefreshCw size={17} />
              </button>
              <button
                className="primary"
                disabled={busy}
                onClick={() => show("register")}
              >
                <Plus size={17} />
                Register customer
              </button>
            </div>
          </div>
          {!open && feedback}
          <div className="metrics">
            {cards.map(([status, label, Icon]) => (
              <button
                className="metric"
                key={status}
                aria-pressed={filter === status}
                onClick={() => setFilter(status)}
              >
                <span>
                  <Icon />
                  {label}
                </span>
                <strong>
                  {status === "ALL"
                    ? rows.length
                    : rows.filter((t) => t.status === status).length}
                </strong>
              </button>
            ))}
          </div>
          <section className="panel">
            <div className="bar">
              <h2>
                {filter === "PENDING"
                  ? "Pending registrations"
                  : "Customer directory"}{" "}
                <em>{matches.length}</em>
              </h2>
              <label className="search">
                <Search size={15} />
                <input
                  type="search"
                  aria-label="Search customers"
                  placeholder="Name, subdomain or tenant ID"
                  value={search}
                  onChange={(e) => setSearch(e.target.value)}
                />
              </label>
            </div>
            {matches.length ? (
              <div className="scroll">
                <table>
                  <thead>
                    <tr>
                      <th>Customer</th>
                      <th>Subdomain</th>
                      <th>Status</th>
                      <th>Registered</th>
                      <th>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {matches.map((t) => (
                      <tr key={t.tenantId}>
                        <td className="wrap">
                          <b>{t.tenantName}</b>
                        </td>
                        <td>{t.subdomain}</td>
                        <td>{badge(t)}</td>
                        <td>{created(t)}</td>
                        <td>
                          <button
                            disabled={busy}
                            onClick={() => details(t)}
                            aria-label={"Manage " + t.tenantName}
                          >
                            Manage
                            <ChevronRight size={15} />
                          </button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <div className="empty">
                <Building2 />
                <h3>
                  {rows.length
                    ? "No matching customers"
                    : "No registered customers"}
                </h3>
                {rows.length ? (
                  <button
                    onClick={() => {
                      setSearch("");
                      setFilter("ALL");
                    }}
                  >
                    Clear filters
                  </button>
                ) : (
                  <p>Register your first customer to begin onboarding.</p>
                )}
              </div>
            )}
          </section>
        </div>
      </main>
      <dialog
        ref={drawer}
        aria-labelledby="platform-title"
        onCancel={(e) => {
          e.preventDefault();
          if (!busy) close();
        }}
      >
        <div className="bar">
          <h2 id="platform-title">{title}</h2>
          <button disabled={busy} aria-label="Close" onClick={close}>
            <X size={16} />
          </button>
        </div>
        {open && feedback}
        {mode === "details" && tenant ? (
          <>
            <div className="bar">
              <h2>{tenant.tenantName}</h2>
              {badge(tenant)}
            </div>
            <dl>
              {[
                ["Subdomain", tenant.subdomain],
                ["Tenant ID", tenant.tenantId],
                ["Database schema", tenant.schemaName],
                ["Registered", created(tenant)],
              ].map(([k, v]) => (
                <div key={k}>
                  <dt>{k}</dt>
                  <dd>{v}</dd>
                </div>
              ))}
            </dl>
            <button disabled={busy} onClick={() => show("edit")}>
              <Pencil size={15} />
              Edit registration
            </button>
            {tenant.status !== "ACTIVE" && (
              <article>
                <b>
                  {tenant.provisioned === true
                    ? "Database ready"
                    : tenant.provisioned === false
                      ? "Migration required"
                      : "Check database readiness"}
                </b>
                <p>
                  {tenant.provisioned
                    ? "The latest versioned migration succeeded."
                    : "Run the standalone migrator, then check readiness. For local SaaS, run this from the project root."}
                </p>
                {!tenant.provisioned && (
                  <code>
                    cd scala-services &amp;&amp; docker compose -f
                    ../local-saas-compose.yaml run --rm --no-deps migrator
                  </code>
                )}
                <button disabled={busy} onClick={() => details(tenant)}>
                  <RefreshCw size={15} />
                  Check readiness
                </button>
              </article>
            )}
            <div className="actions lifecycle">
              {tenant.status === "ACTIVE" ? (
                <button disabled={busy} onClick={() => show("suspend")}>
                  Suspend tenant
                </button>
              ) : (
                <button
                  className="primary"
                  disabled={busy || tenant.provisioned !== true}
                  onClick={() => show("activate")}
                >
                  {tenant.status === "SUSPENDED" ? "Reactivate" : "Activate"}{" "}
                  tenant
                </button>
              )}
              {tenant.status === "PENDING" &&
                tenant.tenantId !== "00000000-0000-0000-0000-000000000001" && (
                  <button disabled={busy} onClick={() => show("cancel")}>
                    Cancel registration
                  </button>
                )}
            </div>
          </>
        ) : (
          <form
            key={mode}
            onSubmit={(e) => {
              e.preventDefault();
              save(new FormData(e.currentTarget));
            }}
          >
            {form ? (
              <>
                <label>
                  Customer name
                  <input
                    name="name"
                    required
                    maxLength={160}
                    defaultValue={tenant?.tenantName}
                    placeholder="Acme Corporation"
                  />
                </label>
                <label>
                  Subdomain
                  <input
                    name="subdomain"
                    required
                    maxLength={63}
                    defaultValue={tenant?.subdomain}
                    placeholder="acme"
                    pattern="[a-zA-Z0-9](([a-zA-Z0-9]|-)*[a-zA-Z0-9])?"
                    title="Use letters, numbers and internal hyphens."
                  />
                </label>
                <small>
                  {tenant
                    ? "Changing the subdomain changes the hostname used for shared access. The tenant ID and schema stay the same."
                    : "New customers start in Pending. Activation requires a successful schema migration."}
                </small>
              </>
            ) : (
              tenant && (
                <div>
                  <h2>{tenant.tenantName}</h2>
                  <code>{tenant.subdomain}</code>
                  <p>
                    {mode === "suspend"
                      ? "New tenant requests and retry processing will stop. In-flight callbacks may still complete."
                      : mode === "cancel"
                        ? "Remove this pending registration? Any provisioned schema will remain in PostgreSQL."
                        : "Enable tenant access and retry processing? Queued work may resume."}
                  </p>
                </div>
              )
            )}
            <div className="actions">
              <button
                type="button"
                disabled={busy}
                onClick={() => (tenant ? show("details") : close())}
              >
                Back
              </button>
              <button className="primary" disabled={busy}>
                {busy ? "Saving…" : title}
              </button>
            </div>
          </form>
        )}
      </dialog>
    </div>
  );
}
