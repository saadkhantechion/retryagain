import { App } from "aws-cdk-lib";
import { Layer, loadConfig } from "./config";
import { FoundationStack } from "../foundation/src/stack";
import { RuntimeStack } from "../runtime/src/runtime";
import { stackName } from "./names";
export function launch(layer: Layer) {
  const app = new App();
  const config = loadConfig(layer);
  const name = stackName(config.pod, layer);
  if ("network" in config) new FoundationStack(app, name, config);
  else {
    const assets = process.env.RA_ASSETS;
    if (config.console.enabled && !assets)
      throw Error("Build the console with the runtime Make target");
    new RuntimeStack(app, name, config, assets);
  }
}
