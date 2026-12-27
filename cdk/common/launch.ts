const target = process.env.RA_TARGET ?? "onprem-prerequisite";
const parts =
  /^(saas-platform|saas-tenant|onprem)-(prerequisite|runtime)$/.exec(target);
if (!parts) throw Error("Unknown CDK app: " + target);
require("../" + parts[1].replace("-", "/") + "/" + parts[2] + "/src/app");
