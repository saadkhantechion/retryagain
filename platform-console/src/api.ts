export function api(token: string, onDenied: () => void) {
  return async function request<T = void>(
    path: string,
    method = "GET",
    body?: unknown,
  ): Promise<T> {
    const res = await fetch("/platform" + path, {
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
    if (res.status === 401 || res.status === 403) onDenied();
    if (!res.ok) {
      const messages: Record<number, string> = {
        400: "Review the customer name and subdomain.",
        401: "Missing, invalid or expired platform token.",
        403: "Use a platform token without a tenant claim. Shared installations require the admin hostname.",
        404: "Registration no longer exists. Refresh the directory.",
        409: path.endsWith("/activate")
          ? "Activation blocked. Check migration readiness and refresh the registration."
          : method === "PUT" || path === "/tenants"
            ? "This subdomain is already reserved."
            : "Registration changed. Refresh before trying again.",
      };
      throw Error(
        messages[res.status] ??
          "Tenant registry unavailable (HTTP " + res.status + ").",
      );
    }
    const text = await res.text();
    return (text ? JSON.parse(text) : undefined) as T;
  };
}
