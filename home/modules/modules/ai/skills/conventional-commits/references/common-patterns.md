# Common Conventional Commits Patterns

This file provides practical patterns and formatting examples for
Conventional Commits. Apply them with whichever VCS (Git or Jujutsu)
the current repository uses.

## Practical Patterns

### Breaking Changes

Breaking changes are API changes that require consumers to update
their code. Always mark them clearly.

#### Method 1: Breaking change marker in type

```text
feat(api)!: change response structure

Response format changed from {data: [...]} to {items: [...], meta: {...}}
```

#### Method 2: Breaking change footer

When you want to be explicit or have multiple footers:

```text
feat: upgrade to new API

Added support for OAuth2 authentication.

BREAKING CHANGE: session-based auth no longer supported
Fixes #123
```

### Reverting Commits

When you need to undo a previous commit:

```text
revert: remove experimental feature flag

Refs: abc123d, def456e
```

### Multiple Scopes

If your change touches multiple areas:

```text
refactor(api,auth): consolidate authentication

Extract shared validation logic from API and auth modules
into dedicated validator service.
```

### Co-authored Changes

When working with others:

```text
feat(ui): add dark mode toggle

Co-authored-by: Alice <alice@example.com>
Co-authored-by: Bob <bob@example.com>
```

### Complex Multi-Line Messages

For comprehensive descriptions:

```text
feat(database): implement connection pooling

Implement efficient connection pooling for PostgreSQL to
reduce latency and improve throughput.

Key improvements:
- Reuses idle connections
- Reduces connection overhead by 60%
- Automatically closes stale connections after 5 minutes
- Adds monitoring metrics

Performance impact:
- Query latency: -45%
- Connection time: -70%
- Memory usage: +15% (acceptable)

Fixes #456
```

## Scope Naming Conventions

Scopes should represent logical sections of your codebase. Here are
common patterns:

### By Module

```text
feat(auth): add two-factor authentication
fix(ui): resolve button alignment issue
docs(api): update rate limiting docs
```

### By Feature

```text
feat(search): add full-text search support
refactor(cache): extract cache layer
test(payments): add integration tests
```

### By Layer

```text
fix(frontend): resolve CSS specificity issue
fix(backend): fix race condition in worker
fix(database): optimize slow query
```

### By Domain

```text
feat(billing): add invoice generation
fix(notifications): resolve email delivery
perf(analytics): optimize event processing
```

**Best Practice**: Be consistent within your project. Document your
scope naming convention in CONTRIBUTING.md.

## Issue References

Different issue trackers require different formats:

### GitHub

```text
Fixes #123
Closes #123
Resolves #123
```

### GitLab

```text
Fixes #123
Closes #123
Resolves #123
```

### Jira

```text
PROJ-123: description
Fixes PROJ-123
```

### Multiple Issues

```text
fix: resolve user authentication issue

Fixes #123, #124
Related to #125
```

## Troubleshooting

### Problem: Commit message wraps incorrectly

Always wrap at 72 characters for body and footer text:

**Correct (47 chars):**

```text
feat(api): add feature that improves performance
```

**Incorrect (86 chars):**

```text
feat(api): add feature that does something really important to our system
```

Use a text editor that shows line length or configure your editor
for markdown line wrapping.

## Best Practices Checklist

Before committing, verify:

- [ ] Type is one of: feat, fix, docs, style, refactor, perf,
  test, build, ci, chore, revert
- [ ] Type (and scope if used) is lowercase
- [ ] Scope is meaningful and project-consistent
- [ ] Description is under 50 characters
- [ ] Description uses imperative mood ("add" not "added")
- [ ] Breaking changes marked with `!` or BREAKING CHANGE footer
- [ ] Body wrapped at 72 characters (if present)
- [ ] Issue references accurate and correct format
- [ ] No period at end of description

## Emoji Reference

Many teams add optional emojis to commit messages for visual clarity:

| Type     | Emoji | Example                                        |
| -------- | ----- | ---------------------------------------------- |
| feat     | ✨    | `✨ feat(auth): add OAuth2 support`           |
| fix      | 🐛    | `🐛 fix(api): resolve race condition`         |
| docs     | 📝    | `📝 docs(readme): update installation`        |
| style    | 🎨    | `🎨 style(ui): improve button appearance`     |
| refactor | ♻️    | `♻️ refactor(parser): simplify logic`         |
| perf     | ⚡️    | `⚡️ perf(query): optimize database lookup`    |
| test     | ✅    | `✅ test(auth): add integration tests`        |
| build    | 🏗️    | `🏗️ build(deps): update dependencies`        |
| ci       | 👷    | `👷 ci(github): add linting workflow`         |
| chore    | 🧑‍💻    | `🧑‍💻 chore(lint): configure eslint`         |
| revert   | ⏮️    | `⏮️ revert: remove experimental feature`      |

**Note**: Emojis are optional and should be consistent if used.
