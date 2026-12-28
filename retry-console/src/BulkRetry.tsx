import { useState } from "react";
import type { Dashboard } from "./api";

export const emptyFilters = {
  service: "",
  group: "",
  state: "",
  search: "",
  offset: 0,
  failureCode: "",
  dateField: "",
  fromTime: "",
  toTime: "",
  minAttempts: "",
  maxAttempts: "",
};
export type Filters = typeof emptyFilters;
export type Preview = {
  previewId: string;
  matched: number;
  eligible: number;
  pending: number;
  exhausted: number;
  expiresAt: string;
};
export type Row = Dashboard["rows"][number];
export function identity({ service, group, transaction }: Row) {
  return {
    service,
    group,
    transactionUUID: transaction.transactionUUID,
    revision: transaction.revision,
  };
}
export const rowKey = (r: Row) => JSON.stringify(identity(r));
export type Selection = Record<string, ReturnType<typeof identity>>;
export function criteria({ offset: _, ...filter }: Filters) {
  return Object.fromEntries(
    Object.entries(filter)
      .filter(([, v]) => v !== "")
      .map(([k, v]) => [
        k,
        k === "minAttempts" || k === "maxAttempts" ? Number(v) : v,
      ]),
  );
}

function localTime(value: string) {
  if (!value) return "";
  const d = new Date(value);
  return new Date(+d - d.getTimezoneOffset() * 60000)
    .toISOString()
    .slice(0, 23);
}

export function AdvancedFilters({
  filters,
  editing,
  apply,
}: {
  filters: Filters;
  editing: () => void;
  apply: (values: Partial<Filters>) => void;
}) {
  const [range, setRange] = useState(
    filters.fromTime || filters.toTime ? "custom" : "",
  );
  const [error, setError] = useState("");
  return (
    <form
      className="advanced"
      onChange={editing}
      onSubmit={(e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        const value = (name: string) => String(f.get(name) ?? "").trim();
        const minAttempts = value("minAttempts"),
          maxAttempts = value("maxAttempts");
        if (
          minAttempts &&
          maxAttempts &&
          Number(minAttempts) > Number(maxAttempts)
        )
          return setError("Minimum attempts exceeds maximum.");
        const now = Date.now();
        const date = (name: string) =>
          value(name) ? new Date(value(name)).toISOString() : "";
        const fromTime =
          range === "custom"
            ? date("fromTime")
            : range
              ? new Date(now - Number(range) * 3600000).toISOString()
              : "";
        const toTime =
          range === "custom"
            ? date("toTime")
            : range
              ? new Date(now).toISOString()
              : "";
        if (range === "custom" && !fromTime && !toTime)
          return setError("Choose a start or end time.");
        if (fromTime && toTime && fromTime >= toTime)
          return setError("End time must follow start time.");
        setError("");
        apply({
          failureCode: value("failureCode"),
          dateField: range ? value("dateField") : "",
          minAttempts,
          maxAttempts,
          fromTime,
          toTime,
        });
      }}
    >
      <label>
        Date field
        <select name="dateField" defaultValue={filters.dateField || "occurred"}>
          <option value="occurred">Occurred</option>
          <option value="attempted">Last attempted</option>
        </select>
      </label>
      <label>
        Time range
        <select value={range} onChange={(e) => setRange(e.target.value)}>
          <option value="">All time</option>
          <option value="1">Last hour</option>
          <option value="24">Last 24 hours</option>
          <option value="168">Last 7 days</option>
          <option value="720">Last 30 days</option>
          <option value="custom">Custom</option>
        </select>
      </label>
      {range === "custom" && (
        <>
          <label>
            From (local)
            <input
              type="datetime-local"
              step="any"
              name="fromTime"
              defaultValue={localTime(filters.fromTime)}
            />
          </label>
          <label>
            Before (local)
            <input
              type="datetime-local"
              step="any"
              name="toTime"
              defaultValue={localTime(filters.toTime)}
            />
          </label>
        </>
      )}
      <label>
        Failure code
        <input
          name="failureCode"
          placeholder="Any code"
          defaultValue={filters.failureCode}
        />
      </label>
      <label>
        Min attempts
        <input
          type="number"
          min="0"
          max="2147483647"
          name="minAttempts"
          defaultValue={filters.minAttempts}
        />
      </label>
      <label>
        Max attempts
        <input
          type="number"
          min="0"
          max="2147483647"
          name="maxAttempts"
          defaultValue={filters.maxAttempts}
        />
      </label>
      <button>Apply filters</button>
      {error && <small role="alert">{error}</small>}
    </form>
  );
}

export function BulkConfirmation({
  preview,
  filters,
  all,
  confirm,
  cancel,
}: {
  preview: Preview;
  filters: Filters;
  all: boolean;
  confirm: (reason: string, size: number, delay: number) => void;
  cancel: () => void;
}) {
  const [reason, setReason] = useState("");
  const labels: Record<string, string> = {
    service: "Service",
    group: "Group",
    search: "Search",
    state: "State",
    dateField: "Date field",
    fromTime: "From",
    toTime: "Before",
    failureCode: "Failure code",
    minAttempts: "Min attempts",
    maxAttempts: "Max attempts",
  };
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        const values = new FormData(e.currentTarget);
        if (reason.trim() && preview.eligible)
          confirm(
            reason.trim(),
            Number(values.get("size")),
            Number(values.get("delay")),
          );
      }}
    >
      <div>
        <strong>
          {all
            ? "All matching transactions across all pages"
            : "Selected transactions"}
        </strong>
        {Object.entries(criteria(filters)).map(([k, v]) => (
          <small key={k}>
            {labels[k]} ·{" "}
            {k.endsWith("Time") ? new Date(v).toLocaleString() : String(v)}
          </small>
        ))}
        <p>
          {preview.matched} matched · {preview.eligible} eligible ·{" "}
          {preview.matched - preview.eligible} excluded
        </p>
        <ul>
          <li>
            Release {preview.pending} pending or manual transactions at the next
            eligible time
          </li>
          <li>
            Grant one extra attempt to {preview.exhausted} exhausted
            transactions
          </li>
        </ul>
        <small>
          Dispatch requires a running scheduler. Changed or locked records will
          be skipped. Preview expires at{" "}
          {new Date(preview.expiresAt).toLocaleTimeString()}.
        </small>
      </div>
      <div className="pair">
        <label>
          Batch size
          <input
            name="size"
            type="number"
            required
            min="1"
            max="1000"
            defaultValue={500}
          />
        </label>
        <label>
          Batch delay (ms)
          <input
            name="delay"
            type="number"
            required
            min="0"
            max="60000"
            defaultValue={250}
          />
        </label>
      </div>
      <label>
        Reason for every retry
        <textarea
          maxLength={500}
          required
          value={reason}
          onChange={(e) => setReason(e.target.value)}
          placeholder="Describe the fix or incident reference"
        />
      </label>
      <div className="actions">
        <button type="button" onClick={cancel}>
          Cancel
        </button>
        <button
          className="primary"
          disabled={!reason.trim() || !preview.eligible}
        >
          Queue {preview.eligible} retries
        </button>
      </div>
    </form>
  );
}
