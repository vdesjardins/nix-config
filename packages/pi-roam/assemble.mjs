// Run from the repository root: what scripts/release-local.ts does, minus its
// all-eight-daemons requirement and release test.
import { execFileSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync } from "node:fs";
import { join, relative, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const [out, lockFile] = process.argv.slice(2);
const load = (file) => import(pathToFileURL(resolve("apps/roam/scripts", file)));
const { buildRelease, ROAM, REPOSITORY } = await load("build-release.ts");
const { workspaceDependencies } = await load("release-local.ts");
const { releaseLock } = await load("release-lock.ts");

const manifest = JSON.parse(readFileSync(join(ROAM, "package.json"), "utf8"));
const workspace = await workspaceDependencies(manifest.dependencies);
for (const { directory, scripts } of workspace) {
  const script = Object.hasOwn(scripts, "build:offline") ? "build:offline" : "build";
  execFileSync("npm", ["run", script], { cwd: directory, stdio: "inherit" });
}
await buildRelease();

const tarballs = join(out, "tarballs");
mkdirSync(tarballs, { recursive: true });
const pack = (directory) => {
  const [packed] = JSON.parse(
    execFileSync("npm", ["pack", "--json", "--ignore-scripts", "--pack-destination", tarballs], {
      cwd: directory,
      encoding: "utf8",
    })
  );
  return [
    packed.name,
    { spec: `file:${join(tarballs, packed.filename)}`, integrity: packed.integrity },
  ];
};
const own = new Map([ROAM, ...workspace.map(({ directory }) => directory)].map(pack));
const lock = JSON.parse(readFileSync(lockFile, "utf8"));
const { packages } = releaseLock(lock, relative(REPOSITORY, ROAM), own);

// Not `npm ci`: on this lock it re-resolves the tarballs and asks the registry
// for metadata. Copy each locked package from the installed checkout instead.
const installed = new Map();
for (const [place, { version }] of Object.entries(lock.packages)) {
  if (!place.includes("node_modules/") || !existsSync(join(place, "package.json"))) continue;
  installed.set(`${place.split("node_modules/").at(-1)}@${version}`, place);
}
// Parents sort before the packages nested in them.
for (const [at, entry] of Object.entries(packages)) {
  if (at === "") continue;
  const name = at.split("node_modules/").at(-1);
  const to = join(out, "install", at);
  mkdirSync(to, { recursive: true });
  if (own.has(name)) {
    execFileSync("tar", [
      "-xzf",
      own.get(name).spec.slice("file:".length),
      "-C",
      to,
      "--strip-components=1",
    ]);
    continue;
  }
  const from = installed.get(`${name}@${entry.version}`);
  if (from === undefined) {
    if (!entry.optional) throw new Error(`not installed: ${name}@${entry.version}`);
    rmSync(to, { recursive: true });
    continue;
  }
  const nested = join(from, "node_modules");
  cpSync(from, to, { recursive: true, filter: (path) => path !== nested });
}
