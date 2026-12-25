# Tokscale quota mapping

Contract for picking a dispatch agent from
`tokscale usage --json --no-spinner`. Verified against Tokscale 4.27.2, Pi
1.11.0 and agy 1.6.2. Synthetic examples are in
[`fixtures/tokscale-usage.json`](fixtures/tokscale-usage.json).

Anything not matched below is **unknown**: never full, never zero.

## Feed

A JSON array with one row per provider account or quota group. Use `provider`,
`account.id`, `metrics[].label`, `metrics[].remaining_percent` and
`metrics[].resets_at`. Row order carries no meaning.

- A provider that has no credentials or fails to fetch is left out. The command
  still exits 0 with an empty stderr.
- Only Claude rows have `freshness`. Treat other rows as observed when the
  command ran.
- `resets_at: null` does not mean unlimited; `remaining_percent` still applies.
- The output holds emails and account identifiers. Do not log or store it.

## Rows

| Target | Row | Required metric labels |
| --- | --- | --- |
| claude | the only `provider == "Claude"` row | `Session`, `Weekly` |
| pi, codex | the only `provider == "Codex"` row | `5h`, `Weekly` |
| agy | `Antigravity` row by `account.id` | `5h`, `weekly` |

Labels are case-sensitive.

### Claude

The row has no identity. It belongs to the login Tokscale finds through `HOME`
and `CLAUDE_CONFIG_DIR`, so the launched `claude` must see the same values.

- A metric labelled with a model's display name (`Opus`, `Sonnet`, `Fable`) is
  an extra cap. Apply it when the launch uses that model.
- Unknown: `freshness.stale` is true, more than one Claude row, or Claude
  launched through an API key or a cloud provider.

### Pi and Codex

`pi` and `codex` are alternatives drawing on one pool: the only
`provider == "Codex"` row. Pi launches with its default model, which is assumed
to stay on `openai-codex`. Do not read Pi's settings or credentials.

This assumes both are logged in to the same ChatGPT account, which the row
cannot show. It held on 2026-12-25. Revisit it if Pi's default provider or
either login changes.

- Unknown: no `Codex` row, more than one, or `credential_source` is set (an
  OpenCode login).
- Score only the unprefixed `5h` and `Weekly`. Prefixed labels are separate
  limits with no verified model mapping.

`usage` can refresh a rejected token in Tokscale's own store.

### Antigravity

`account` holds the model group, not an account:

| `account.id` | Models | Native bucket ids |
| --- | --- | --- |
| `gemini-models` | Gemini Neon, Carbon, Helium, Hydrogen; Orchestrator (Neon, Carbon) | `gemini-weekly`, `gemini-5h` |
| `claude-and-gpt-models` | Claude Opus 5.5, Claude Sonnet 5.5 | `3p-weekly`, `3p-5h` |

The model is `--model`, else `model` in
`~/.gemini/antigravity-cli/settings.json`. Drop the effort suffix, such as
`(Medium)`, before the lookup. A model not listed is unknown.

Membership comes from the group description in
`agy -p /usage --output-format json`, which Tokscale drops. Check it again when
`agy models` changes.

## Launch environment

`agy` must be on `PATH`, or have a running language server; otherwise both
Antigravity rows disappear. Claude, Codex and OpenRouter rows do not need it.

The Chief of Staff loop (`scripts/dispatch-next.sh`, run from a Claude Code
session) returned all rows. A timer or service with a smaller `PATH` would not.
