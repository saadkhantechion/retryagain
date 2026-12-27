// Only mounted by local-saas-compose. The private key never leaves this process.
import { generateKeyPairSync, randomUUID, sign } from "node:crypto";
import { directory } from "./local-clients.mjs";
import { createServer } from "node:http";
import { writeFileSync } from "node:fs";

const tenantId = (process.env.RETRYAGAIN_TENANT_ID || "00000000-0000-0000-0000-000000000001").toLowerCase();
const enabled = process.env.MODE === "demo";
const keypair = () => ({...generateKeyPairSync("rsa", {modulusLength:2048}), kid:randomUUID()});
let keys = enabled && keypair();
const jwk = () => ({...keys.publicKey.export({format:"jwk"}),kid:keys.kid,alg:"RS256",use:"sig"});
const published = enabled ? [jwk()] : [];
if (enabled) process.on("SIGUSR2", () => {
  keys = keypair();
  published.push(jwk());
});
const encode = value => Buffer.from(JSON.stringify(value)).toString("base64url");
function issue(service, clientId = "local-console", platform = false, tenant = tenantId) {
  if (!service && clientId !== "local-console") throw Error("Missing service");
  const iat = Math.floor(Date.now() / 1000);
  const claims = {
    iss: "https://demo.invalid", aud: "retryagain-demo", sub: clientId === "local-console" ? "demo" : clientId,
    client_id: clientId, jti: randomUUID(), iat, exp: iat + 900,
    scope: service ? "retryagain.submit" : platform ? "retryagain.platform" : "retryagain.manage retryagain.clients retryagain.users",
    tenantId: platform ? undefined : tenant,
    transactionServiceName: service
  };
  const body = encode({alg: "RS256", typ: "at+jwt",kid:keys.kid}) + "." + encode(claims);
  return body + "." + sign("sha256", Buffer.from(body), keys.privateKey).toString("base64url");
}
const admin = enabled && randomUUID();
const clients = enabled && directory(issue, admin, tenantId);
const operator = enabled && issue();
const deadline = enabled && JSON.parse(Buffer.from(operator.split(".")[1], "base64url")).exp;
if (enabled) {
  const save = (file, data) => writeFileSync("/run/local/" + file, data, {mode: 0o600});
  save("admin", admin);
  save("public", keys.publicKey.export({type:"spki", format:"der"}).toString("base64"));
  save("operator", operator);
  save("platform", issue(undefined, "local-console", true));
  save("sender", issue(process.env.LOCAL_SENDER_SERVICE || "Billing"));
}
createServer(async (req, res) => {
  res.setHeader("Cache-Control", "no-store");
  const end = (status, body) => { res.writeHead(status); res.end(body); };
  if (!enabled) return end(404);
  if (req.url === "/jwks" && req.method === "GET") {
    res.setHeader("Content-Type","application/json");
    return end(200,JSON.stringify({keys:published}));
  }
  if (req.url === "/oauth/token" || req.url.startsWith("/management/api-clients")) {
    try {return await clients.handle(req,res,end);} catch {return end(500);}
  }
  if (req.url !== "/local/test-token") return end(404);
  if (req.headers.authorization !== "Bearer " + operator || Date.now() >= deadline * 1000)
    return end(401);
  if (req.method === "GET") return end(204);
  if (req.method !== "POST") return end(405);
  if (req.headers["content-type"] !== "application/json") return end(415);
  try {
    let body = "";
    req.setEncoding("utf8");
    for await (const part of req) {
      body += part;
      if (body.length > 4096) return end(413);
    }
    const input = JSON.parse(body);
    if (Object.hasOwn(input, "clientId")) {
      const result = clients.issueForConsole(input.clientId);
      if (!result) return end(403);
      res.setHeader("Content-Type", "application/json");
      return end(200, JSON.stringify(result));
    }
    const service = input.transactionServiceName;
    if (typeof service !== "string" || !service.trim()) return end(400);
    res.setHeader("Content-Type", "application/json");
    end(200, JSON.stringify({token: issue(service)}));
  } catch { end(400); }
}).listen(8082);
