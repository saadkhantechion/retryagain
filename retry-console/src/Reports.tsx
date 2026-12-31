import { useState, useEffect } from "react";
import { api, type Policy } from "./api";
import { Download, RefreshCw } from "lucide-react";

const columns = {
  registered: "Registered",
  resolved: "Recovered",
  outstanding: "Outstanding",
  exhausted: "Exhausted",
  expired: "Expired",
  quarantined: "Quarantined",
  attempts: "Attempts",
  delivered: "Delivered",
  unsuccessful: "Unsuccessful",
  meanRecoverySeconds: "Mean recovery (s)",
};
type Metrics = Partial<Record<keyof typeof columns, number>>;
type Report = { totals: Metrics; days: { date: string; metrics: Metrics }[] };
const keys = Object.keys(columns) as (keyof Metrics)[];
const day = (offset: number) =>
  new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
function download(report: Report) {
  const lines = [
    ["UTC date", ...Object.values(columns), "History scope"],
    ...report.days.map(({ date, metrics }) => [
      date,
      ...keys.map((k) => metrics[k]),
      "Retained attempts only. Purged history excluded.",
    ]),
  ];
  const link = document.createElement("a");
  link.href = URL.createObjectURL(
    new Blob([lines.map((row) => row.join(",")).join("\r\n")], {
      type: "text/csv",
    }),
  );
  link.download = "recovery-" + report.days[0].date + ".csv";
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}
export function Reports({
  token,
  policies,
}: {
  token: string;
  policies: Policy[];
}) {
  const [from, setFrom] = useState(() => day(-29)),
    [until, setUntil] = useState(() => day(1));
  const [service, setService] = useState(""),
    [group, setGroup] = useState("");
  const [report, setReport] = useState<Report>(),
    [error, setError] = useState(""),
    [refresh, reload] = useState(0);
  const scopes = policies.map((p) => p.definition);
  const services = [
    ...new Set(scopes.map((s) => s.transactionServiceName)),
  ].sort();
  const groups = [
    ...new Set(
      scopes
        .filter((s) => !service || service === s.transactionServiceName)
        .map((s) => s.transactionGroupName),
    ),
  ].sort();
  useEffect(() => {
    let active = true;
    setReport(undefined);
    setError("");
    const span = (Date.parse(until) - Date.parse(from)) / 86400000;
    if (!(span >= 1 && span <= 366)) {
      setError("Select a range of 1 to 366 days. The end date is excluded.");
      return;
    }
    const query = new URLSearchParams({ from, until });
    if (service) query.set("service", service);
    if (group) query.set("group", group);
    api(token, () => {})<Report>("/reports/recovery?" + query)
      .then((r) => {
        if (active) setReport(r);
      })
      .catch(() => {
        if (active)
          setError("Could not load the recovery report. Try refreshing.");
      });
    return () => {
      active = false;
    };
  }, [token, from, until, service, group, refresh]);
  const total = report?.totals;
  const max = Math.max(
    1,
    ...(report?.days.map((d) => d.metrics.attempts ?? 0) ?? []),
  );
  return (
    <>
      <div className="bar">
        <div>
          <h1>Recovery reports</h1>
          <p>
            Current outcomes by registration day and retry activity by attempt
            start day. Attempt totals can decrease when archived history is purged.
          </p>
        </div>
        <button onClick={() => reload(refresh + 1)}>
          <RefreshCw />
          Refresh
        </button>
      </div>
      <section className="panel">
        <div className="filters" style={{ flexWrap: "wrap" }}>
          <label>
            From (UTC)
            <input
              type="date"
              value={from}
              onChange={(e) => setFrom(e.target.value)}
            />
          </label>
          <label>
            Until (exclusive)
            <input
              type="date"
              value={until}
              onChange={(e) => setUntil(e.target.value)}
            />
          </label>
          <label>
            Service
            <select
              value={service}
              onChange={(e) => {
                setService(e.target.value);
                setGroup("");
              }}
            >
              <option value="">All services</option>
              {services.map((s) => (
                <option key={s}>{s}</option>
              ))}
            </select>
          </label>
          <label>
            Group
            <select value={group} onChange={(e) => setGroup(e.target.value)}>
              <option value="">All groups</option>
              {groups.map((g) => (
                <option key={g}>{g}</option>
              ))}
            </select>
          </label>
          <button disabled={!report} onClick={() => report && download(report)}>
            <Download />
            Daily CSV
          </button>
        </div>
      </section>
      {error ? (
        <p role="alert">{error}</p>
      ) : !total || !report ? (
        <p>Loading report…</p>
      ) : (
        <>
          <div className="metrics">
            {[
              ["Registered", total.registered],
              ["Recovered", total.resolved],
              ["Outstanding", total.outstanding],
              [
                "Mean recovery",
                total.meanRecoverySeconds == null
                  ? "—"
                  : total.meanRecoverySeconds + " s",
              ],
            ].map(([title, value]) => (
              <div className="metric" key={title}>
                <span>{title}</span>
                <strong>{value}</strong>
              </div>
            ))}
          </div>
          <section className="panel">
            <div className="bar">
              <div>
                <h2>Daily activity</h2>
                <p>
                  Bars show attempts relative to the busiest day. Delivery alone
                  does not confirm recovery.
                </p>
              </div>
            </div>
            <div className="scroll">
              <table>
                <thead>
                  <tr>
                    <th>UTC date</th>
                    {keys.map((k) => (
                      <th key={k}>{columns[k]}</th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {[{ date: "Total", metrics: total }, ...report.days].map(
                    ({ date, metrics }) => (
                      <tr key={date}>
                        <th scope="row">{date}</th>
                        {keys.map((k) => (
                          <td key={k}>
                            {metrics[k] ?? "—"}
                            {k === "attempts" && date !== "Total" && (
                              <div
                                aria-hidden
                                style={{
                                  height: 5,
                                  background: "#6555cb",
                                  borderRadius: 3,
                                  width:
                                    (100 * (metrics.attempts ?? 0)) / max + "%",
                                }}
                              />
                            )}
                          </td>
                        ))}
                      </tr>
                    ),
                  )}
                </tbody>
              </table>
            </div>
          </section>
          <p>
            Mean recovery measures registration to first success for recovered
            transactions. Unsuccessful attempts include failures, timeouts and
            abandoned work.
          </p>
        </>
      )}
    </>
  );
}
