# Dependencies are required skill invocations, not every conceptual cross-reference.
# Audit local resources and invocations when adding an entry or updating a pin.
{
  mattpocock = {
    diagnosing-bugs.path = "skills/engineering/diagnosing-bugs";
    codebase-design.path = "skills/engineering/codebase-design";
    grill-with-docs = {
      path = "skills/engineering/grill-with-docs";
      requires = ["grilling" "domain-modeling"];
    };
    grilling.path = "skills/productivity/grilling";
    domain-modeling.path = "skills/engineering/domain-modeling";
    retro = {
      path = "skills/engineering/retro";
      requires = ["writing-for-agents"];
    };
    writing-for-agents.path = "skills/productivity/writing-for-agents";
  };

  pstack = {
    # Audited optional skills: select these without changing the package pin.
    how.path = "skills/how";
    unslop.path = "skills/unslop";
    bro.path = "skills/bro";
    why.path = "skills/why";
    benchmark-checklist.path = "skills/benchmark-checklist";
    teach = {
      path = "skills/teach";
      requires = ["how" "why" "unslop"];
    };
    technical-writing = {
      path = "skills/technical-writing";
      requires = ["unslop"];
    };
    blast-radius = {
      path = "skills/blast-radius";
      requires = ["how" "why" "unslop"];
    };
    tdd.path = "skills/tdd";
    correct.path = "skills/correct";
    sharpen.path = "skills/sharpen";
    reframe.path = "skills/reframe";
    in-your-own-words.path = "skills/in-your-own-words";
  };

  addy = {
    source-driven-development = {
      path = "skills/source-driven-development";
      requires = ["security-and-hardening"];
    };
    security-and-hardening.path = "skills/security-and-hardening";
  };
}
