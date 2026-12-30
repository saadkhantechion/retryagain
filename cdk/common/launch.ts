const target = process.env.RA_TARGET;
if (target !== "foundation" && target !== "runtime")
  throw Error("Unknown CDK app");
require("../" + target + "/src/app");
