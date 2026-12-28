const target = process.env.RA_TARGET ?? "onprem-prerequisite";
const parts = /^(onprem)-(prerequisite|runtime)$/.exec(target);
if (!parts) throw Error("Unknown CDK app: " + target);
require("../" + parts[2] + "/src/app");
