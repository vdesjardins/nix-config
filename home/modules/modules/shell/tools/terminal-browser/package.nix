{terminal-browser}:
terminal-browser.overrideAttrs (old: {
  # Upstream derives the profile directory from the install path, runs an
  # unprompted setup that edits agent and editor configuration, and updates
  # itself; none of that suits a store install.
  postInstall =
    (old.postInstall or "")
    + ''
      cli=$out/lib/terminal-browser/cli/dist/main.js
      browser=$out/lib/terminal-browser/browser/dist/main.js
      identity='replace(/^\/nix\/store\/[^/]+/, "/nix/store/terminal-browser")'

      substituteInPlace "$cli" \
        --replace-fail 'function stableIdentity(root) {' \
          "function stableIdentity(root) { root = root.$identity;" \
        --replace-fail 'if (command !== "setup") ensureSetup();' "" \
        --replace-fail 'async function upgradeCommand2() {' \
          'async function upgradeCommand2() { throw new Error("terminal-browser is managed by Nix; update the llm-agents flake input");'
      substituteInPlace "$browser" \
        --replace-fail 'function stableIdentity(root7) {' \
          "function stableIdentity(root7) { root7 = root7.$identity;" \
        --replace-fail 'this.settings.get("updates.check") === "off") return;' 'true) return;'
    '';
})
