import { App } from "aws-cdk-lib";
import { Component, Layer, loadConfig } from "./config";
import { PrerequisiteStack } from "./stack";
import { RuntimeStack } from "./runtime";
export const root = (component: Component) =>
  component === "onprem" ? "onprem" : "saas/" + component;
export function launch(component: Component, layer: Layer) {
  const app = new App();
  const path =
    process.env.RA_CONFIG || root(component) + "/" + layer + "/config/dev.json";
  const config = loadConfig(component, layer, path);
  const name =
    "RetryAgain-" + component + "-" + layer + "-" + config.environment;
  if ("network" in config) new PrerequisiteStack(app, name, config);
  else {
    const assets = process.env.RA_ASSETS;
    if (config.console.enabled && !assets)
      throw Error("Build the console with the runtime Make target");
    new RuntimeStack(app, name, config, assets);
  }
}
