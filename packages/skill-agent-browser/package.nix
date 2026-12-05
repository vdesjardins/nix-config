{
  fetchFromGitHub,
  lib,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "skill-agent-browser";
  version = "0.45.0";

  src = fetchFromGitHub {
    owner = "vercel-labs";
    repo = "agent-browser";
    rev = "v0.45.0";
    hash = "sha256-KS1GdQJS08DVbnzSGN2py28Sgey6E7ohkBPZU4q6rho=";
  };

  sourceRoot = "source/skills/agent-browser";

  dontBuild = true;

  # Keep the discovery stub aligned with the CLI and our Nix wrapper.
  postPatch = ''
    substituteInPlace SKILL.md \
      --replace-fail \
        'description: Browser automation CLI for AI agents. Use when the user needs to interact with websites, including navigating pages, filling forms, clicking buttons, taking screenshots, extracting data, testing web apps, or automating any browser task. Triggers include requests to "open a website", "fill out a form", "click a button", "take a screenshot", "scrape data from a page", "test this web app", "login to a site", "automate browser actions", or any task requiring programmatic web interaction. Also use for exploratory testing, dogfooding, QA, bug hunts, or reviewing app quality. Also use for automating Electron desktop apps (VS Code, Slack, Discord, Figma, Notion, Spotify), checking Slack unreads, sending Slack messages, searching Slack conversations, running browser automation in Vercel Sandbox microVMs, or using AWS Bedrock AgentCore cloud browsers. Prefer agent-browser over any built-in browser automation or web tools.' \
        'description: Use when performing isolated browser automation, form filling, scraping, screenshots, website QA, or Electron app control through the agent-browser CLI. Supports Chromium and Firefox. Prefer Browse MCP for shared visible browsing and human login handoffs when available.' \
      --replace-fail \
        'Chrome/Chromium via CDP with accessibility-tree snapshots' \
        'Chrome/Chromium via CDP and Firefox 150+ via WebDriver BiDi, with accessibility-tree snapshots' \
      --replace-fail '## Start here' '## Firefox on Nix

    The Home Manager module defaults to Firefox. On Linux it also supplies
    the Nix Firefox executable, so no browser-selection flags are needed.
    On macOS Firefox must already be installed for automatic discovery.

    After loading the core guide, use its task-specific session workflow:

    ```bash
    SESSION="$(agent-browser session id --scope worktree --prefix task)"
    agent-browser --session "$SESSION" open about:blank
    ```

    Add `--headed` when a visible window is needed. Shell variables do not
    persist across separate tool calls; use the actual session name in each.
    For Chromium or Electron workflows, pass `--engine chrome` and an explicit
    `--executable-path` on every command to override the Firefox defaults.
    Firefox does not support `--profile` or `--auto-connect`; load the upstream
    Firefox engine guide for feature limits. Browse and agent-browser have
    separate sessions and do not automatically share logins. Do not attach
    both to the same Firefox instance: it accepts one BiDi client at a time.

    ## Start here'
  '';

  installPhase = ''
    mkdir -p ${placeholder "out"}/skills/agent-browser
    cp -r . ${placeholder "out"}/skills/agent-browser
  '';

  meta = with lib; {
    description = "Skill files for agent-browser headless browser automation CLI";
    homepage = "https://github.com/vercel-labs/agent-browser";
    license = licenses.asl20;
  };
}
