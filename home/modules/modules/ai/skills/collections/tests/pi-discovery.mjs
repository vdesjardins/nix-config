// Pass Pi's dist/core/skills.js path and a built collection bundle.
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync, mkdirSync, symlinkSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [loaderPath, bundle] = process.argv.slice(2);
const { loadSkills, formatSkillsForPrompt } = await import(pathToFileURL(loaderPath).href);
const manifest = JSON.parse(readFileSync(join(bundle, "manifest.json"), "utf8"));
const expected = manifest.map((entry) => entry.name).sort();
const temporary = mkdtempSync(join(tmpdir(), "skill-collections-"));
try {
  const agentDir = join(temporary, ".pi", "agent");
  mkdirSync(agentDir, { recursive: true });
  symlinkSync(join(bundle, "skills"), join(agentDir, "skills"));
  const result = loadSkills({
    cwd: temporary,
    agentDir,
    // Simulate the same files also being visible through Codex's discovery path.
    skillPaths: [join(bundle, "skills")],
    includeDefaults: true,
  });
  assert.deepEqual(result.skills.map((skill) => skill.name).sort(), expected);
  assert.deepEqual(result.diagnostics, []);
  const prompt = formatSkillsForPrompt(result.skills);
  assert(prompt.includes("<name>diagnosing-bugs</name>"));
  assert(!prompt.includes("<name>grill-with-docs</name>"));
  assert(result.skills.find((skill) => skill.name === "grill-with-docs").disableModelInvocation);
  const principles = expected.filter((name) => name.startsWith("principle-"));
  assert.equal(principles.length, 24);
  for (const name of [
    "handoff",
    "to-questionnaire",
    "wayfinder",
    "sharpen",
    "reframe",
    "in-your-own-words",
    "statechart",
    ...principles,
  ]) {
    assert(!prompt.includes(`<name>${name}</name>`));
    assert(result.skills.find((skill) => skill.name === name).disableModelInvocation);
  }
  const architecture = result.skills.find(
    (skill) => skill.name === "improve-codebase-architecture"
  );
  assert(architecture.disableModelInvocation);
  assert(!prompt.includes("<name>improve-codebase-architecture</name>"));
  assert.match(readFileSync(join(architecture.baseDir, "HTML-REPORT.md"), "utf8"), /Mermaid/);
  const design = result.skills.find((skill) => skill.name === "codebase-design");
  assert(readFileSync(join(design.baseDir, "DESIGN-IT-TWICE.md"), "utf8").includes("interface"));
  console.log(
    `Pi discovered ${expected.length} skills without diagnostics; explicit-only flags and local resources passed`
  );
} finally {
  rmSync(temporary, { recursive: true, force: true });
}
