export type Scope = {
  transactionServiceName: string;
  transactionGroupName: string;
};
export const label = (s: Scope) =>
  s.transactionServiceName + " / " + s.transactionGroupName;
export const key = (s: Scope) =>
  [s.transactionServiceName, s.transactionGroupName]
    .map(encodeURIComponent)
    .join("/");
export const recovery = (s: Scope) => "/recovery/" + key(s);
export type Summary = {
  transactionUUID: string;
  state: string;
  status: string;
  attempts: number;
  retryLimit: number;
  revision: number;
  paused: boolean;
  correlationId?: string;
  due?: string;
  expiresAt?: string;
};
export type Dashboard = {
  backlog: number;
  resolved: number;
  expired: number;
  exhausted: number;
  total: number;
  rows: {
    service: string;
    group: string;
    updatedAt: string;
    transaction: Summary;
  }[];
};
export type Attempt = {
  attemptNumber: number;
  executionUUID: string;
  callbackType: string;
  startedAt: string;
  completedAt?: string;
  outcome: string;
  httpStatus?: number;
};
export type Detail = {
  purgedAt?: string;
  transaction: Summary;
  history: Attempt[];
  transactionPayload?: string;
  payloadIsJson?: boolean;
};
export type Audit = {
  entries: {
    action: string;
    actor: string;
    reason: string;
    recordedAt: string;
    transactionUUID?: string;
  }[];
};
export type Callback = {
  id: string;
  callback: { name: string; endpoint: Record<string, Record<string, string>> };
};
export type Policy = {
  version: number;
  paused: boolean;
  definition: Scope & {
    retryCount: number;
    retryExpirySeconds?: number;
    callbackId: string;
    businessCalendar?: {
      timeZone: string;
      weekdays: number[];
      opensAt: string;
      closesAt: string;
      holidays?: string[];
    };
    retryInterval: {
      sequence?: { delaysSeconds: number[] };
      manual?: Record<string, never>;
      fixed?: { intervalSeconds: number };
      backoff?: {
        initialDelaySeconds: number;
        multiplier: number;
        maxDelaySeconds: number;
      };
    };
  };
};
export type Scheduler = {
  id: string;
  name: string;
  running: boolean;
  policies: Scope[];
};
export type Catalog = {
  credentials: { alias: string; transport: string; mechanism: string }[];
  callbacks: Callback[];
  policies: Policy[];
  schedulers: Scheduler[];
};
export type Edit =
  | { type: "callback"; item?: Callback }
  | { type: "policy"; item?: Policy }
  | { type: "scheduler"; item?: Scheduler }
  | { type: "assign"; item: Scheduler };
export type Action = {
  type:
    | "pause"
    | "resume"
    | "replay"
    | "quarantine"
    | "release"
    | "override-expiry"
    | "delete"
    | "start"
    | "stop";
  path: string;
  title: string;
  revision?: number;
};
export type Modal =
  | Edit
  | Action
  | { type: "trace"; scope: Scope; detail: Detail; audit: Audit }
  | { type: "audit"; scope: Scope; audit: Audit };
export function api(token: string, onDenied: () => void) {
  return async function request<T = void>(
    path: string,
    method = "GET",
    body?: unknown,
  ): Promise<T> {
    const res = await fetch("/management" + path, {
      method,
      headers: {
        Authorization: "Bearer " + token,
        Accept: "application/json",
        "Content-Type": "application/json; version=1.0",
      },
      body: body == null ? undefined : JSON.stringify(body),
      cache: "no-store",
      redirect: "error",
    });
    if (res.status === 401) onDenied();
    if (!res.ok)
      throw Error(
        (
          {
            400: "Review required fields and destination settings.",
            401: "Missing, invalid or expired access token.",
            403: path.startsWith("/api-clients")
              ? "Client administration requires retryagain.clients."
              : "Your account does not have access to this action.",
            404: "Record not found. Refresh and try again.",
            409: "State changed or this operation conflicts with an existing record. Refresh before retrying.",
            503: "Client provisioning is unavailable. For external authentication, manage clients in your identity provider.",
            502: "Management service is unavailable.",
          } as Record<number, string>
        )[res.status] || "Request failed (" + res.status + ").",
      );
    const text = await res.text();
    return (text ? JSON.parse(text) : undefined) as T;
  };
}
export const date = (v?: string) =>
  v
    ? new Date(v).toLocaleString(undefined, {
        month: "short",
        day: "numeric",
        hour: "2-digit",
        minute: "2-digit",
        second: "2-digit",
      })
    : "—";
