// Local development only. Each mutation atomically replaces the provider snapshot.
import {createHash, randomBytes, timingSafeEqual} from "node:crypto";
import {existsSync, readFileSync, renameSync, writeFileSync} from "node:fs";

const file = "/home/node/clients.json";
const digest = secret => createHash("sha256").update(secret).digest();
const generate = () => randomBytes(32).toString("base64url");
const metadata = ({current, previous, tenantId, ...client}) => ({...client, rotationPending: Boolean(previous)});

export function directory(issue, admin, consoleTenant) {
  let state = existsSync(file) ? JSON.parse(readFileSync(file, "utf8")) : {clients: [], events: []};
  // Existing demo records predate tenant claims and belong only to the bootstrap tenant.
  for (const row of [...state.clients, ...state.events]) row.tenantId ??= "00000000-0000-0000-0000-000000000001";
  function save(next) {
    writeFileSync(file + ".tmp", JSON.stringify(next), {mode: 0o600});
    renameSync(file + ".tmp", file);
    state = next;
  }
  function issueForConsole(clientId) {
    const next = structuredClone(state);
    const client = next.clients.find(c => c.clientId === clientId);
    if (!client?.enabled || client.tenantId !== consoleTenant) return null;
    const token = issue(client.transactionServiceName, client.clientId, false, client.tenantId);
    const recordedAt = new Date().toISOString();
    client.lastIssuedAt = recordedAt;
    next.events.push({tenantId:consoleTenant,actor:"demo",clientId,action:"GENERATE_TOKEN",recordedAt});
    save(next);
    return {token,transactionServiceName:client.transactionServiceName};
  }
  const handle = async (req, res, end) => {
    res.setHeader("Content-Type", "application/json");
    const reply = (status, body) => end(status, JSON.stringify(body));
    const oauth = req.url === "/oauth/token";
    if (!oauth && req.headers.authorization !== "Bearer " + admin) return end(403);
    const tenantId = req.headers["x-tenant-id"];
    if (!oauth && !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(tenantId)) return end(403);
    const belongs = row => row.tenantId === tenantId;
    const base = "/management/api-clients";
    if (req.method === "GET" && req.url === base)
      return reply(200, {clients: state.clients.filter(belongs).map(metadata), events: state.events.filter(belongs).slice(-100).reverse().map(({tenantId,...event}) => event)});
    if (req.method !== "POST") return end(405);
    let body = "";
    req.setEncoding("utf8");
    for await (const part of req) {
      body += part;
      if (body.length > 4096) return end(413);
    }
    const next = structuredClone(state);
    const recordedAt = new Date().toISOString();
    if (oauth) {
      if (req.headers["content-type"]?.split(";")[0] !== "application/x-www-form-urlencoded") return end(415);
      const params = new URLSearchParams(body);
      if (params.get("grant_type") !== "client_credentials") return reply(400,{error:"unsupported_grant_type"});
      if (params.has("scope") && params.get("scope") !== "retryagain.submit") return reply(400,{error:"invalid_scope"});
      const basic = /^Basic ([A-Za-z0-9+/=]+)$/i.exec(req.headers.authorization || "");
      const credential = basic && Buffer.from(basic[1], "base64").toString().match(/^([A-Za-z0-9_-]+):([A-Za-z0-9_-]+)$/);
      const client = credential && next.clients.find(c => c.clientId === credential[1]);
      if (!client?.enabled || ![client.current,client.previous].some(hash =>
          hash && timingSafeEqual(Buffer.from(hash,"hex"),digest(credential[2])))) {
        res.setHeader("WWW-Authenticate", 'Basic realm="local"');
        return reply(401,{error:"invalid_client"});
      }
      const access_token = issue(client.transactionServiceName, client.clientId, false, client.tenantId);
      client.lastIssuedAt = recordedAt;
      save(next);
      return reply(200,{access_token,token_type:"Bearer",expires_in:900,scope:"retryagain.submit"});
    }
    const actor = Buffer.from(req.headers["x-actor"] || "", "base64url").toString();
    if (!actor) return end(403);
    const input = JSON.parse(body);
    const create = req.url === base;
    const clientId = create ? input.clientId : req.url.slice(base.length + 1);
    if (!/^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$/.test(clientId) || clientId === "local-console") return end(400);
    let client = next.clients.find(c => c.clientId === clientId);
    let clientSecret;
    if (create) {
      if (typeof input.transactionServiceName !== "string" || !input.transactionServiceName.trim()) return end(400);
      if (client) return end(409);
      clientSecret = generate();
      client = {clientId, tenantId, transactionServiceName: input.transactionServiceName,
        enabled:true, revision:1, current:digest(clientSecret).toString("hex")};
      next.clients.push(client);
    } else {
      if (!client || !belongs(client)) return end(404);
      if (input.revision !== client.revision) return end(409);
      switch (input.action) {
        case "DISABLE": case "ENABLE":
          if (client.enabled === (input.action === "ENABLE")) return end(409);
          client.enabled = !client.enabled;
          break;
        case "ROTATE":
          if (client.previous) return end(409);
          clientSecret = generate();
          client.previous = client.current;
          client.current = digest(clientSecret).toString("hex");
          break;
        case "RETIRE":
          if (!client.previous) return end(409);
          delete client.previous;
          break;
        default: return end(400);
      }
      client.revision++;
    }
    next.events.push({tenantId,actor,clientId,action:create ? "REGISTER" : input.action,recordedAt});
    save(next);
    return reply(create ? 201 : 200,{client:metadata(client),clientSecret});
  };
  return {handle, issueForConsole};
}
