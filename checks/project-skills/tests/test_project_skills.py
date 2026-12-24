import importlib.util
import os
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("checker", os.environ["CHECKER"])
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)

SKILL = """---
name: demo
description: Use when testing.
---

Edit `home/modules/<name>.nix`, run `make hm/generate`.
[README](../../../home/modules/README.md)
"""


class ProjectSkillsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.write("home/modules/demo.nix", "{}")
        self.write("home/modules/README.md", "# Demo")
        self.write("Makefile", "hm/generate:\n\ttrue\n")
        self.write("AGENTS.md", "- `.agents/skills/demo/SKILL.md`\n")
        self.skill(SKILL)
        (self.root / ".claude/skills").mkdir(parents=True)
        (self.root / ".claude/skills/demo").symlink_to("../../.agents/skills/demo")

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def skill(self, text):
        self.write(".agents/skills/demo/SKILL.md", text)

    def assert_error(self, fragment):
        errors = checker.check(self.root)
        self.assertTrue(any(fragment in e for e in errors), errors)

    def test_matching_tree_passes(self):
        self.assertEqual(checker.check(self.root), [])

    def test_removed_path(self):
        (self.root / "home/modules/demo.nix").unlink()
        self.assert_error("missing path home/modules/<name>.nix")

    def test_removed_path_in_fenced_block(self):
        self.skill(SKILL + "\n```sh\nPYTHONPATH=scripts/gone pytest\n```\n")
        self.assert_error("missing path scripts/gone")

    def test_broken_link(self):
        self.skill(SKILL + "\n[gone](../../../docs/gone.md#part)\n")
        self.assert_error("broken link")

    def test_broken_agents_link(self):
        self.write("AGENTS.md", "`.agents/skills/demo/SKILL.md` [x](docs/gone.md)\n")
        self.assert_error("AGENTS.md: broken link")

    def test_unknown_make_target(self):
        self.skill(SKILL + "\nRun `make hm/gone`.\n")
        self.assert_error("unknown make target hm/gone")

    def test_wrong_name(self):
        self.skill(SKILL.replace("name: demo", "name: other"))
        self.assert_error("frontmatter name must be demo")

    def test_unlinked_readme(self):
        self.write("packages/new/README.md", "# New")
        self.assert_error("packages/new/README.md: not linked")

    def test_adr_area_without_skill(self):
        self.write("docs/adr/0001-a.md", "---\narea: demo\n---\n")
        self.skill(SKILL + "\n[why](../../../docs/adr/0001-a.md)\n")
        self.assertEqual(checker.check(self.root), [])
        self.write("docs/adr/0002-b.md", "---\narea: other\n---\n")
        self.assert_error("0002-b.md: no skill for area other")

    def test_unlinked_adr(self):
        self.write("docs/adr/0001-a.md", "---\narea: demo\n---\n")
        self.assert_error("0001-a.md: not linked from skill demo")

    def test_unlisted_in_agents(self):
        self.write("AGENTS.md", "")
        self.assert_error("does not list")

    def test_missing_claude_link(self):
        (self.root / ".claude/skills/demo").unlink()
        self.assert_error("must link to")

    def test_dangling_claude_link(self):
        (self.root / ".claude/skills/old").symlink_to("../../.agents/skills/old")
        self.assert_error("old: dangling link")


if __name__ == "__main__":
    unittest.main()
