{lib}: let
  resolve = import ../resolve.nix {inherit lib;};
  catalog = {
    first = {
      root = {
        path = "root";
        requires = ["leaf"];
      };
      leaf.path = "leaf";
      cycle-a = {
        path = "a";
        requires = ["cycle-b"];
      };
      cycle-b = {
        path = "b";
        requires = ["cycle-a"];
      };
    };
    second.leaf.path = "other-leaf";
  };
  run = selections: resolve {inherit catalog selections;};
  names = selections: map (item: item.name) (run selections);
  # Companion expansion declared by the audited catalog.
  audited = selections:
    lib.sort lib.lessThan (map (item: item.name) (resolve {
      catalog = import ../catalog.nix;
      inherit selections;
    }));
  fails = selections: !(builtins.tryEval (builtins.deepSeq (run selections) true)).success;
in
  lib.runTests {
    testClosure = {
      expr = names {first = ["root"];};
      expected = ["root" "leaf"];
    };
    testDeduplication = {
      expr = names {first = ["root" "leaf" "root"];};
      expected = ["root" "leaf"];
    };
    testEmpty = {
      expr = names {};
      expected = [];
    };
    testCycleTerminates = {
      expr = names {first = ["cycle-a"];};
      expected = ["cycle-a" "cycle-b"];
    };
    testUnknownCollection = {
      expr = fails {missing = ["root"];};
      expected = true;
    };
    testUnknownEmptyCollection = {
      expr = fails {missing = [];};
      expected = true;
    };
    testUnknownSkill = {
      expr = fails {first = ["missing"];};
      expected = true;
    };
    testUnknownDependency = {
      expr =
        !(builtins.tryEval (builtins.deepSeq (resolve {
            catalog.first.root = {
              path = "root";
              requires = ["missing"];
            };
            selections.first = ["root"];
          })
          true)).success;
      expected = true;
    };
    testCollision = {
      expr = fails {
        first = ["root"];
        second = ["leaf"];
      };
      expected = true;
    };
    testTransitiveAndSharedCompanions = {
      expr = audited {pstack = ["teach" "ketchup-video"];};
      expected = ["bro" "how" "ketchup" "ketchup-video" "teach" "unslop" "why"];
    };
    testArchitectureCompanions = {
      expr = audited {mattpocock = ["improve-codebase-architecture"];};
      expected = ["codebase-design" "domain-modeling" "grilling" "improve-codebase-architecture"];
    };
    testWayfinderCompanions = {
      expr = audited {mattpocock = ["wayfinder"];};
      expected = ["domain-modeling" "grilling" "prototype" "wayfinder"];
    };
    testTriageCompanions = {
      expr = audited {mattpocock = ["triage"];};
      expected = ["domain-modeling" "grilling" "triage"];
    };
    testPrincipleCompanion = {
      expr = audited {pstack = ["principle-explain-the-number"];};
      expected = ["benchmark-checklist" "principle-explain-the-number"];
    };
    testVerificationCompanions = {
      expr = audited {pstack = ["create-verification-skill" "create-formal-verification-skill"];};
      expected = [
        "create-formal-verification-skill"
        "create-verification-skill"
        "maintain-formal-verification-skill"
        "maintain-verification-skill"
        "statechart"
      ];
    };
    testTypescriptNotOffered = {
      expr = (import ../catalog.nix).pstack ? typescript-best-practices;
      expected = false;
    };
  }
