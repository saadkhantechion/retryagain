import { useState, useEffect, useRef } from "react";
import { api } from "./api";

type Member = { subject: string; role: string; enabled: boolean };
type Revision = {
  entityId: string;
  version: number;
  recordedAt: string;
  definition: unknown;
};
export function Versions({ token, path }: { token: string; path: string }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [entries, set] = useState<Revision[]>(),
    [error, fail] = useState("");
  async function show() {
    dialog.current?.showModal();
    fail("");
    set(undefined);
    try {
      set(
        (await api(token, () => {})<{ entries: Revision[] }>(path + "/history"))
          .entries,
      );
    } catch (e) {
      fail((e as Error).message);
    }
  }
  return (
    <>
      <button onClick={show}>Versions</button>
      <dialog ref={dialog}>
        <div className="bar">
          <h2>Version history</h2>
          <button onClick={() => dialog.current?.close()}>Close</button>
        </div>
        <p>
          Pending retries keep their original settings. Changes apply to new
          failures.
        </p>
        {error ||
          entries?.map((r, i) => (
            <details open={i === 0} key={r.entityId + r.version}>
              <summary>
                Version {r.version} · {new Date(r.recordedAt).toLocaleString()}
              </summary>
              <small>{r.entityId}</small>
              <pre>{JSON.stringify(r.definition, null, 2)}</pre>
            </details>
          )) ||
          "Loading…"}
      </dialog>
    </>
  );
}
export function Users({ token }: { token: string }) {
  const [users, set] = useState<Member[]>([]),
    [error, fail] = useState(""),
    [busy, wait] = useState(false);
  const [subject, identify] = useState(""),
    [role, select] = useState("viewer");
  const request = api(token, () => {});
  useEffect(() => {
    request<{ users: Member[] }>("/users")
      .then((r) => set(r.users))
      .catch((e) => fail(e.message));
  }, [token]);
  async function save(m: Member) {
    wait(true);
    fail("");
    try {
      const updated = await request<Member>("/users", "PUT", m);
      set((rows) => [
        updated,
        ...rows.filter((u) => u.subject !== updated.subject),
      ]);
      identify("");
    } catch (e) {
      fail((e as Error).message);
    } finally {
      wait(false);
    }
  }
  return (
    <div className="client-admin">
      <h1>Tenant users</h1>
      <p>
        Use the subject (sub) from your identity provider. Viewers can read,
        operators can manage retries, and admins can also manage users and API
        clients.
      </p>
      {error && <p role="alert">{error}</p>}
      <form
        className="client-fields"
        onSubmit={(e) => {
          e.preventDefault();
          void save({ subject: subject.trim(), role, enabled: true });
        }}
      >
        <label>
          Subject
          <input
            required
            value={subject}
            maxLength={256}
            onChange={(e) => identify(e.target.value)}
          />
        </label>
        <label>
          Role
          <select value={role} onChange={(e) => select(e.target.value)}>
            {["viewer", "operator", "admin"].map((r) => (
              <option key={r}>{r}</option>
            ))}
          </select>
        </label>
        <button
          className="primary"
          disabled={
            busy ||
            !subject.trim() ||
            users.some((u) => u.subject === subject.trim())
          }
        >
          Add user
        </button>
      </form>
      <table>
        <thead>
          <tr>
            <th>Subject</th>
            <th>Role</th>
            <th>Status</th>
            <th>Access</th>
          </tr>
        </thead>
        <tbody>
          {users.map((u) => (
            <tr key={u.subject}>
              <td>{u.subject}</td>
              <td>
                <select
                  aria-label={"Role for " + u.subject}
                  value={u.role}
                  disabled={busy}
                  onChange={(e) => save({ ...u, role: e.target.value })}
                >
                  {["viewer", "operator", "admin"].map((r) => (
                    <option key={r}>{r}</option>
                  ))}
                </select>
              </td>
              <td>{u.enabled ? "Enabled" : "Disabled"}</td>
              <td>
                <button
                  disabled={busy}
                  onClick={() => save({ ...u, enabled: !u.enabled })}
                >
                  {u.enabled ? "Disable" : "Enable"}
                </button>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
