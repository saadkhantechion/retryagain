import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Archive, CalendarClock, RefreshCw, Search } from "lucide-react";
import { api } from "./api";

type Schedule = {
  ageDays: number;
  everyHours: number;
  paused: boolean;
  nextRun?: string;
};
type Run = {
  id: string;
  trigger: string;
  status: "QUEUED" | "RUNNING" | "COMPLETED" | "FAILED";
  requestedAt: string;
  cutoff: string;
  archived: number;
  attempts: number;
  publications: number;
  finishedAt?: string;
  failure?: string;
};
type Status = { runs: Run[]; schedule?: Schedule };
type Preview = { eligible: number; cutoff: string };
const local = (value: string) => new Date(value).toLocaleString();
const valid = (v: number, max: number) =>
  Number.isInteger(v) && v >= 1 && v <= max;

export function Archives({
  token,
  writable,
}: {
  token: string;
  writable: boolean;
}) {
  const request = useMemo(() => api(token, () => {}), [token]);
  const [status, setStatus] = useState<Status>();
  const [days, setDays] = useState(30),
    [scheduleDays, setScheduleDays] = useState(30),
    [hours, setHours] = useState(24);
  const [preview, setPreview] = useState<Preview>();
  const [busy, setBusy] = useState(false),
    [error, setError] = useState(""),
    [message, setMessage] = useState("");
  const sequence = useRef(0),
    initialized = useRef(false);
  const refresh = useCallback(async () => {
    const n = ++sequence.current;
    try {
      const value = await request<Status>("/archives");
      if (n !== sequence.current) return;
      setStatus(value);
      if (!initialized.current && value.schedule) {
        setScheduleDays(value.schedule.ageDays);
        setHours(value.schedule.everyHours);
      }
      initialized.current = true;
    } catch (e) {
      if (n === sequence.current) setError((e as Error).message);
    }
  }, [request]);
  const active = status?.runs.some(
    (r) => r.status === "RUNNING" || r.status === "QUEUED",
  );
  useEffect(() => {
    void refresh();
    const timer = setInterval(refresh, active ? 4000 : 30000);
    return () => {
      clearInterval(timer);
      sequence.current++;
    };
  }, [refresh, active]);
  async function act(work: () => Promise<string>) {
    setBusy(true);
    setError("");
    setMessage("");
    try {
      setMessage(await work());
    } catch (e) {
      setError((e as Error).message);
    } finally {
      await refresh();
      setBusy(false);
    }
  }
  const schedule = status?.schedule;
  return (
    <div className="client-admin archives">
      <div className="bar">
        <div>
          <h1>Archives</h1>
          <p>
            Move completed delivery history out of the live retry tables. You
            can still read it in transaction details.
          </p>
        </div>
        <button
          disabled={busy}
          onClick={() => {
            setError("");
            void refresh();
          }}
        >
          <RefreshCw />
          Refresh
        </button>
      </div>
      {error && <p role="alert">{error}</p>}
      {message && <p role="status">{message}</p>}
      <fieldset disabled={!writable || busy || !status}>
        <div className="archive-options">
          <section className="panel">
            <h2>
              <Archive />
              Run once
            </h2>
            <p>
              Only successful, resolved transactions qualify. Payloads and
              transaction identities stay in place.
            </p>
            <div className="client-fields">
              <label>
                Resolved at least (days ago)
                <input
                  type="number"
                  min="1"
                  max="36500"
                  value={days || ""}
                  onChange={(e) => {
                    setDays(Number(e.target.value));
                    setPreview(undefined);
                  }}
                />
              </label>
              <button
                disabled={!valid(days, 36500)}
                onClick={() =>
                  act(async () => {
                    setPreview(
                      await request<Preview>(
                        "/archives/preview?ageDays=" + days,
                      ),
                    );
                    return "";
                  })
                }
              >
                <Search />
                Preview
              </button>
            </div>
            {preview && (
              <p role="status">
                <strong>{preview.eligible.toLocaleString()} eligible</strong>{" "}
                through {local(preview.cutoff)}. The cutoff is recalculated when
                you queue the run.
              </p>
            )}
            <button
              className="primary"
              disabled={!preview?.eligible || active}
              onClick={() =>
                act(async () => {
                  await request("/archives/runs", "POST", { ageDays: days });
                  setPreview(undefined);
                  return "Archive queued. You can leave this page.";
                })
              }
            >
              {active ? "Archive in progress" : "Run archive"}
            </button>
          </section>
          <section className="panel">
            <h2>
              <CalendarClock />
              Recurring schedule
            </h2>
            <p>
              {schedule
                ? "Every " +
                  schedule.everyHours +
                  " hours for records resolved at least " +
                  schedule.ageDays +
                  " days ago." +
                  (schedule.paused
                    ? " Schedule paused."
                    : schedule.nextRun
                      ? " Next run " + local(schedule.nextRun) + "."
                      : " Schedule enabled.")
                : "No recurring schedule."}
            </p>
            <div className="client-fields">
              <label>
                Minimum age (days)
                <input
                  type="number"
                  min="1"
                  max="36500"
                  value={scheduleDays || ""}
                  onChange={(e) => setScheduleDays(Number(e.target.value))}
                />
              </label>
              <label>
                Repeat every (hours)
                <input
                  type="number"
                  min="1"
                  max="8760"
                  value={hours || ""}
                  onChange={(e) => setHours(Number(e.target.value))}
                />
              </label>
            </div>
            <div className="actions">
              <button
                className="primary"
                disabled={!valid(scheduleDays, 36500) || !valid(hours, 8760)}
                onClick={() =>
                  act(async () => {
                    await request("/archives/schedule", "PUT", {
                      ageDays: scheduleDays,
                      everyHours: hours,
                    });
                    return "Schedule saved.";
                  })
                }
              >
                Save schedule
              </button>
              {schedule && (
                <button
                  onClick={() =>
                    act(async () => {
                      const action = schedule.paused ? "resume" : "pause";
                      await request("/archives/schedule/" + action, "POST");
                      return schedule.paused ? "Schedule resumed." : "Schedule paused.";
                    })
                  }
                >
                  {schedule.paused ? "Resume" : "Pause"}
                </button>
              )}
              {schedule && (
                <button
                  onClick={() =>
                    act(async () => {
                      await request("/archives/schedule", "DELETE");
                      return "Schedule removed.";
                    })
                  }
                >
                  Remove schedule
                </button>
              )}
            </div>
          </section>
        </div>
      </fieldset>
      <section className="panel">
        <h2>Recent runs</h2>
        {!status ? (
          <p>Waiting for archive status…</p>
        ) : !status.runs.length ? (
          <p>No archive runs yet.</p>
        ) : (
          <table>
            <thead>
              <tr>
                {[
                  "Requested",
                  "Trigger",
                  "Resolved through",
                  "Transactions",
                  "Attempts",
                  "Publications",
                  "Outcome",
                ].map((h) => (
                  <th key={h}>{h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {status.runs.map((r) => (
                <tr key={r.id}>
                  <td>{local(r.requestedAt)}</td>
                  <td>{r.trigger === "MANUAL" ? "Manual" : "Scheduled"}</td>
                  <td>{local(r.cutoff)}</td>
                  <td>{r.archived}</td>
                  <td>{r.attempts}</td>
                  <td>{r.publications}</td>
                  <td>
                    <strong className={"archive-" + r.status}>
                      {r.status.toLowerCase()}
                    </strong>
                    {r.finishedAt && <p>{local(r.finishedAt)}</p>}
                    {r.failure && <p>{r.failure}</p>}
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
