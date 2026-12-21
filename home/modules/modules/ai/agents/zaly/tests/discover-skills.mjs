// Prints the skill files zaly's own resource scan resolves for $HOME.
import { join } from "node:path";

const [modules] = process.argv.slice(2);
const { ConfigManager } = await import(join(modules, "config/dist/index.mjs"));
const logger = { child: () => logger };
for (const level of ["debug", "info", "warn", "error"]) logger[level] = () => {};
const config = await ConfigManager.load({ cwd: process.env.HOME, logger });
for (const path of await config.resources.skills()) console.log(path);
