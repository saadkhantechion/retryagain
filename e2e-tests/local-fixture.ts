import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { resolve } from "node:path";
import { expect } from "@playwright/test";

// Only a dedicated Compose project with a fresh database may run the lifecycle.
export function invoice(origin: string) {
  const project = process.env.E2E_DISPOSABLE_PROJECT || "";
  if (!/^ra-pw-[a-z0-9-]+$/.test(project))
    throw Error("Expected dedicated ra-pw- project");
  const compose = (args: string[], input?: string) =>
    execFileSync(
      "docker",
      ["compose", "-p", project, "-f", "../local-compose.yaml", ...args],
      {
        cwd: resolve(import.meta.dirname, "../scala-services"),
        encoding: "utf8",
        input,
      },
    ).trim();
  expect("http://" + compose(["port", "retry-console", "8080"])).toBe(origin);
  expect(new URL(origin).hostname).toBe("127.0.0.1");
  const sql = (input: string) =>
    compose(
      [
        "exec",
        "-T",
        "db",
        "psql",
        "-XqAt",
        "-v",
        "ON_ERROR_STOP=1",
        "-U",
        "postgres",
      ],
      "set search_path=retryagain; " + input,
    );
  expect(sql("select count(*) from transactions")).toBe("0");
  const id = randomUUID();
  const scope = `service='BrowserTest' and grp='Invoices' and id='${id}'`;
  const key = `select retry_management_id from retry_management where ${scope}`;
  sql(`begin;
 insert into callbacks(id,name,endpoint) values ('${id}','BrowserTest','{"http":{"url":"https://example.org"}}');
 insert into policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
 values ('BrowserTest','Invoices',1,30,'${id}',3,'{"fixed":{"intervalSeconds":30}}');
 insert into transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
 values ('BrowserTest','Invoices','${id}','opaque',false,'{"contractVersion":"1.0"}',now()-interval '41 days','SUCCESS');
 insert into retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision,updated_at)
 select service,grp,'${id}',policy_id,version,3,'RESOLVED',4,now()-interval '40 days'
 from policies where service='BrowserTest' and grp='Invoices' and version=1;
 insert into retry_outbox(retry_management_id,revision,created_at,published_at)
 select retry_management_id,3,updated_at,updated_at from retry_management where ${scope};
 insert into retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
 select execution_id,retry_management_id,1,'http',created_at,published_at,'DELIVERED',200 from retry_outbox where retry_management_id=(${key});
 commit;`);
  return {
    ageArchive() {
      expect(
        sql(
          `update archive_entries set archived_at=now()-interval '181 days' where retry_management_id=(${key}) returning 1`,
        ),
      ).toBe("1");
    },
    verify() {
      expect(
        sql(`select status from transactions where ${scope};
 select state from retry_management where ${scope};
 select count(*) from archive_entries where retry_management_id=(${key}) and purged_at is not null and purge_run_id is not null;
 select count(*) from archived_attempts where retry_management_id=(${key});
 select count(*) from archived_outbox where retry_management_id=(${key});`),
      ).toBe("SUCCESS\nRESOLVED\n1\n0\n0");
    },
  };
}
