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
  }
