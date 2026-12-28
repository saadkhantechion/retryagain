import { useState, useEffect, useRef } from "react";
import { type api } from "./api";

type Operation = {
  operationId: string;
  status: string;
  actor: string;
  reason: string;
  requestedAt: string;
  matched: number;
  eligible: number;
  processed: number;
  scheduled: number;
  revision: number;
  batchSize: number;
  delayMillis: number;
  filters: Record<string, string | number>;
};
type Item = {
  service: string;
  group: string;
  transactionUUID: string;
  outcome: string;
};
type Letter = {
  letterId: string;
  source: string;
  reason: string;
  status: string;
  receivedAt: string;
  replayedBy?: string;
  replayReason?: string;
};
type View =
  | { type: "jobs"; items: Operation[] }
  | { type: "letters"; items: Letter[] }
  | { type: "detail"; operation: Operation; items: Item[] };
type Action = {
  label: string;
  path: string;
  description: string;
  command?: string;
  revision?: number;
};

function Progress({ job }: { job: Operation }) {
  return (
    <div>
      <progress
        aria-label="Processed"
        value={job.processed}
        max={job.eligible || 1}
      />
      <small>
        {job.processed} / {job.eligible} processed
      </small>
    </div>
  );
}

export function BulkOperations({
  request,
  writable,
  initial,
}: {
  request: ReturnType<typeof api>;
  writable: boolean;
  initial?: string;
}) {
  const [id, setId] = useState(initial);
  const [letters, setLetters] = useState(false);
  const [offset, setOffset] = useState(0);
  const [view, setView] = useState<View>();
  const [error, setError] = useState("");
  const [action, setAction] = useState<Action>();
  const [busy, setBusy] = useState(false);
  const [reason, setReason] = useState("");
  const [refresh, setRefresh] = useState(0);
  const dialog = useRef<HTMLDialogElement>(null);
  const client = useRef(request);
  client.current = request;
  useEffect(() => {
    if (action) dialog.current?.showModal();
    else dialog.current?.close();
    setReason("");
    setError("");
  }, [action]);
  useEffect(() => {
    let live = true;
    let timer: number;
    const update = async () => {
      try {
        const path = letters
          ? "/dead-letters"
          : "/bulk-retries" + (id ? "/" + id : "");
        const result = await client.current<View>(path + "?offset=" + offset);
        if (live) {
          setView({
            ...result,
            type: letters ? "letters" : id ? "detail" : "jobs",
          } as View);
          setError("");
        }
      } catch (e) {
        if (live) setError((e as Error).message);
      }
      if (live) timer = window.setTimeout(update, 2500);
    };
    if (!action) void update();
    return () => {
      live = false;
      clearTimeout(timer);
    };
  }, [id, letters, offset, action, refresh]);
  const show = (dead: boolean, job?: string, start = 0) => {
    setView(undefined);
    setLetters(dead);
    setId(job);
    setOffset(start);
    setError("");
    setRefresh((n) => n + 1);
  };
  const op = view?.type === "detail" ? view.operation : undefined;
  function control(job: Operation, command: string) {
    setAction({
      label: command[0] + command.slice(1).toLowerCase(),
      command,
      revision: job.revision,
      path: "/bulk-retries/" + job.operationId + "/control",
      description:
        command === "CANCEL"
          ? "Cancel remaining work permanently. Already scheduled retries will still run."
          : command === "PAUSE"
            ? "Pause future batches. Scheduled retries will still run."
            : "Continue from the next unprocessed item.",
    });
  }
  async function submit() {
    if (!action || !reason.trim() || busy) return;
    setBusy(true);
    setError("");
    try {
      await request(action.path, "POST", {
        reason: reason.trim(),
        command: action.command,
        revision: action.revision,
      });
      setAction(undefined);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <div className="operations">
      <div className="bar">
        <div>
          <h1>Bulk operations</h1>
          <p>Track scheduling progress and inspect rejected Kafka messages.</p>
        </div>
        <div className="actions">
          <button aria-pressed={!letters} onClick={() => show(false)}>
            Retry history
          </button>
          <button aria-pressed={letters} onClick={() => show(true)}>
            Dead letters
          </button>
        </div>
      </div>
      {error && !action && <div role="alert">{error}</div>}
      {!view && !error && <p>Loading…</p>}
      {op && (
        <section className="panel job-summary">
          <button className="link" onClick={() => show(false)}>
            ← All operations
          </button>
          <div className="bar">
            <h2>{op.status}</h2>
            {writable && (
              <div className="actions">
                {["QUEUED", "PROCESSING"].includes(op.status) && (
                  <button onClick={() => control(op, "PAUSE")}>Pause</button>
                )}
                {op.status === "PAUSED" && (
                  <button onClick={() => control(op, "RESUME")}>Resume</button>
                )}
                {["QUEUED", "PROCESSING", "PAUSED"].includes(op.status) && (
                  <button onClick={() => control(op, "CANCEL")}>Cancel</button>
                )}
              </div>
            )}
          </div>
          <code>{op.operationId}</code>
          <p>
            {op.actor} · {new Date(op.requestedAt).toLocaleString()}
          </p>
          <p>{op.reason}</p>
          <small>
            {Object.entries(op.filters)
              .map(([k, v]) => k + " = " + v)
              .join(" · ") || "All filters"}{" "}
            · Batch size {op.batchSize} · Delay {op.delayMillis} ms
          </small>
          <Progress job={op} />
          <p>
            {op.matched} matched · {op.matched - op.eligible} excluded at
            preview · {op.scheduled} scheduled · {op.processed - op.scheduled}{" "}
            skipped · {op.eligible - op.processed}{" "}
            {op.status === "CANCELLED" ? "cancelled" : "remaining"}
          </p>
          <small>
            Completion means scheduling finished. Check Overview for callback
            results.
          </small>
          {op.status === "FAILED" && (
            <p>Inspect Dead letters to requeue the interrupted operation.</p>
          )}
        </section>
      )}
      {view && (
        <section className="panel">
          <div className="scroll">
            <table>
              <thead>
                <tr>
                  {(view.type === "jobs"
                    ? [
                        "Requested",
                        "Operator / reason",
                        "State",
                        "Progress",
                        "Scheduled",
                        "Skipped",
                      ]
                    : view.type === "letters"
                      ? ["Received", "Source", "Reason", "State", "Action"]
                      : ["Service", "Group", "Transaction UUID", "Outcome"]
                  ).map((label) => (
                    <th key={label}>{label}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {view.type === "jobs" &&
                  view.items.map((j) => (
                    <tr
                      key={j.operationId}
                      className="click"
                      onClick={() => show(false, j.operationId)}
                    >
                      <td>
                        <button className="link">
                          {new Date(j.requestedAt).toLocaleString()}
                        </button>
                        <small>{j.operationId.slice(0, 8)}</small>
                      </td>
                      <td>
                        {j.actor}
                        <small>{j.reason}</small>
                      </td>
                      <td>{j.status}</td>
                      <td>
                        <Progress job={j} />
                      </td>
                      <td>{j.scheduled}</td>
                      <td>{j.processed - j.scheduled}</td>
                    </tr>
                  ))}
                {view.type === "detail" &&
                  view.items.map((i) => (
                    <tr
                      key={JSON.stringify([
                        i.service,
                        i.group,
                        i.transactionUUID,
                      ])}
                    >
                      <td>{i.service}</td>
                      <td>{i.group}</td>
                      <td>
                        <code>{i.transactionUUID}</code>
                      </td>
                      <td>{i.outcome}</td>
                    </tr>
                  ))}
                {view.type === "letters" &&
                  view.items.map((l) => (
                    <tr key={l.letterId}>
                      <td>{new Date(l.receivedAt).toLocaleString()}</td>
                      <td>
                        <code>{l.source}</code>
                      </td>
                      <td>{l.reason}</td>
                      <td>{l.status}</td>
                      <td>
                        {writable && l.status === "READY" ? (
                          <button
                            onClick={() =>
                              setAction({
                                label: "Reprocess",
                                path:
                                  "/dead-letters/" + l.letterId + "/redrive",
                                description:
                                  "Requeue " +
                                  l.source +
                                  " after fixing " +
                                  l.reason +
                                  ". This action is recorded.",
                              })
                            }
                          >
                            Reprocess
                          </button>
                        ) : l.replayedBy ? (
                          <>
                            {l.replayedBy}
                            <small>{l.replayReason}</small>
                          </>
                        ) : (
                          "—"
                        )}
                      </td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
          {!view.items.length && (
            <p className="empty">
              {id
                ? "No item snapshots on this page."
                : "No records on this page."}
            </p>
          )}
          <footer>
            Page {1 + offset / 25}
            <div className="actions">
              <button
                disabled={!offset}
                onClick={() => show(letters, id, offset - 25)}
              >
                Previous
              </button>
              <button
                disabled={view.items.length < 25}
                onClick={() => show(letters, id, offset + 25)}
              >
                Next
              </button>
            </div>
          </footer>
        </section>
      )}
      <dialog
        ref={dialog}
        onCancel={(e) => {
          e.preventDefault();
          if (!busy) setAction(undefined);
        }}
      >
        {action && (
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void submit();
            }}
          >
            <h2>{action.label}</h2>
            <p>{action.description}</p>
            {error && <div role="alert">{error}</div>}
            <label>
              Reason
              <textarea
                required
                maxLength={500}
                value={reason}
                onChange={(e) => setReason(e.target.value)}
              />
            </label>
            <div className="actions">
              <button
                type="button"
                disabled={busy}
                onClick={() => setAction(undefined)}
              >
                Back
              </button>
              <button className="primary" disabled={busy || !reason.trim()}>
                {action.label}
              </button>
            </div>
          </form>
        )}
      </dialog>
    </div>
  );
}
