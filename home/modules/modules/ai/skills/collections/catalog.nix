# Dependencies are required skill invocations, not every conceptual cross-reference.
# Audit local resources and invocations when adding an entry or updating a pin.
{
  mattpocock = {
    diagnosing-bugs.path = "skills/engineering/diagnosing-bugs";
    codebase-design.path = "skills/engineering/codebase-design";
    improve-codebase-architecture = {
      path = "skills/engineering/improve-codebase-architecture";
      requires = ["codebase-design" "grilling" "domain-modeling"];
    };
    grill-with-docs = {
      path = "skills/engineering/grill-with-docs";
      requires = ["grilling" "domain-modeling"];
    };
    grilling.path = "skills/productivity/grilling";
    handoff.path = "skills/productivity/handoff";
    domain-modeling.path = "skills/engineering/domain-modeling";
    prototype.path = "skills/engineering/prototype";
    retro = {
      path = "skills/engineering/retro";
      requires = ["writing-for-agents"];
    };
    to-questionnaire.path = "skills/productivity/to-questionnaire";
    wayfinder = {
      path = "skills/engineering/wayfinder";
      requires = ["grilling" "domain-modeling" "prototype"];
    };
    writing-for-agents.path = "skills/productivity/writing-for-agents";
    wizard.path = "skills/engineering/wizard";
    ask-matt.path = "skills/engineering/ask-matt";
    research.path = "skills/engineering/research";
    to-spec.path = "skills/engineering/to-spec";
    to-tickets.path = "skills/engineering/to-tickets";
    # Both also invoke tdd (another collection) and code-review (not cataloged).
    implement.path = "skills/engineering/implement";
    implement-spec.path = "skills/engineering/implement-spec";
    triage = {
      path = "skills/engineering/triage";
      requires = ["grilling" "domain-modeling"];
    };
  };

  pstack = {
    # Audited optional skills: select these without changing the package pin.
    how.path = "skills/how";
    unslop.path = "skills/unslop";
    bro.path = "skills/bro";
    ketchup = {
      path = "skills/ketchup";
      requires = ["bro"];
    };
    ketchup-video = {
      path = "skills/ketchup-video";
      requires = ["ketchup" "bro"];
    };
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
    create-verification-skill = {
      path = "skills/create-verification-skill";
      requires = ["maintain-verification-skill"];
    };
    maintain-verification-skill.path = "skills/maintain-verification-skill";
    create-formal-verification-skill = {
      path = "skills/create-formal-verification-skill";
      requires = ["maintain-formal-verification-skill" "statechart"];
    };
    maintain-formal-verification-skill.path = "skills/maintain-formal-verification-skill";
    statechart.path = "skills/statechart";
    tdd.path = "skills/tdd";
    correct.path = "skills/correct";
    sharpen.path = "skills/sharpen";
    reframe.path = "skills/reframe";
    in-your-own-words.path = "skills/in-your-own-words";
    principle-attack-the-premise.path = "skills/principle-attack-the-premise";
    principle-boundary-discipline.path = "skills/principle-boundary-discipline";
    principle-build-the-lever.path = "skills/principle-build-the-lever";
    principle-encode-lessons-in-structure.path = "skills/principle-encode-lessons-in-structure";
    principle-exhaust-the-design-space.path = "skills/principle-exhaust-the-design-space";
    principle-experience-first.path = "skills/principle-experience-first";
    principle-explain-the-number = {
      path = "skills/principle-explain-the-number";
      requires = ["benchmark-checklist"];
    };
    principle-fix-root-causes.path = "skills/principle-fix-root-causes";
    principle-foundational-thinking.path = "skills/principle-foundational-thinking";
    principle-guard-the-context-window.path = "skills/principle-guard-the-context-window";
    principle-laziness-protocol.path = "skills/principle-laziness-protocol";
    principle-make-operations-idempotent.path = "skills/principle-make-operations-idempotent";
    principle-migrate-callers-then-delete-legacy-apis.path = "skills/principle-migrate-callers-then-delete-legacy-apis";
    principle-minimize-reader-load.path = "skills/principle-minimize-reader-load";
    principle-model-the-domain.path = "skills/principle-model-the-domain";
    principle-never-block-on-the-human.path = "skills/principle-never-block-on-the-human";
    principle-outcome-oriented-execution.path = "skills/principle-outcome-oriented-execution";
    principle-prove-it-works.path = "skills/principle-prove-it-works";
    principle-redesign-from-first-principles.path = "skills/principle-redesign-from-first-principles";
    principle-separate-before-serializing-shared-state.path = "skills/principle-separate-before-serializing-shared-state";
    principle-sequence-verifiable-units.path = "skills/principle-sequence-verifiable-units";
    principle-subtract-before-you-add.path = "skills/principle-subtract-before-you-add";
    principle-test-behavior-not-implementation.path = "skills/principle-test-behavior-not-implementation";
    principle-type-system-discipline.path = "skills/principle-type-system-discipline";
  };

  addy = {
    source-driven-development = {
      path = "skills/source-driven-development";
      requires = ["security-and-hardening"];
    };
    security-and-hardening.path = "skills/security-and-hardening";
  };
}
