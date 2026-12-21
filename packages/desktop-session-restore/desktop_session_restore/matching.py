"""Fail-closed window matching between saved snapshot windows and live compositor windows."""

from __future__ import annotations

import os
from collections import Counter
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field

from .backend import CompositorBackend, IdentityProvider
from .models import WindowState


def read_process_ancestors(pid: int, max_depth: int = 16) -> set[int]:
    """Return the set of PIDs including `pid` and its ancestors from /proc."""
    ancestors: set[int] = set()
    cur = pid
    for _ in range(max_depth):
        if cur <= 1 or cur in ancestors:
            break
        ancestors.add(cur)
        try:
            with open(f"/proc/{cur}/stat", encoding="utf-8", errors="replace") as fh:
                stat = fh.read()
            rparen = stat.rfind(")")
            if rparen == -1:
                break
            fields = stat[rparen + 2 :].split()
            if len(fields) < 2:
                break
            ppid = int(fields[1])
        except (OSError, ValueError):
            break
        cur = ppid
    return ancestors


@dataclass
class MatchResult:
    """Result of fail-closed matching for one app_id."""

    matched: dict[int | str, WindowState] = field(default_factory=dict)
    failures: list[tuple[WindowState, str]] = field(default_factory=list)


def match_app_windows(
    app_id: str,
    saved: Sequence[WindowState],
    live: Sequence[WindowState],
    *,
    backend: CompositorBackend | None = None,
    identity_providers: Sequence[IdentityProvider] = (),
    pid_to_saved_index: dict[int, int] | None = None,
    ancestors_fn: Callable[[int], set[int]] = read_process_ancestors,
) -> MatchResult:
    """Match saved windows of a single app_id to live windows fail-closed.

    Refuses ambiguous matches (e.g. colliding titles without unique PID/cwd/identity)
    rather than guessing and misplacing windows.
    """
    saved_list = list(saved)
    live_list = list(live)
    result = MatchResult()

    if not saved_list:
        return result

    # 1. Delegate to a registered IdentityProvider (e.g. Firefox extension) if present.
    for provider in identity_providers:
        if provider.handles_app(app_id):
            if backend is None:
                for win in saved_list:
                    result.failures.append((win, "identity_provider_no_backend"))
                return result
            matched, failures = provider.match_windows(backend, saved_list, live_list)
            result.matched.update(matched)
            result.failures.extend(failures)
            return result

    unmatched_saved: dict[int, WindowState] = dict(enumerate(saved_list))
    unmatched_live: dict[int | str, WindowState] = {w.window_id: w for w in live_list}

    # 2. Exact identity_token match if both saved and live already carry tokens.
    saved_tokens = [
        (idx, w.identity_token)
        for idx, w in unmatched_saved.items()
        if w.identity_token
    ]
    live_tokens = [
        (wid, w.identity_token) for wid, w in unmatched_live.items() if w.identity_token
    ]
    if saved_tokens and live_tokens:
        saved_tok_counts = Counter(tok for _, tok in saved_tokens)
        live_tok_counts = Counter(tok for _, tok in live_tokens)
        live_by_tok = {
            tok: wid for wid, tok in live_tokens if live_tok_counts[tok] == 1
        }
        for idx, tok in list(saved_tokens):
            if saved_tok_counts[tok] == 1 and tok in live_by_tok:
                wid = live_by_tok[tok]
                if wid in unmatched_live and idx in unmatched_saved:
                    result.matched[wid] = unmatched_saved.pop(idx)
                    unmatched_live.pop(wid)

    # 3. Exact launch-PID correlation (unique 1-to-1 between launched PID and live window).
    if pid_to_saved_index and unmatched_saved and unmatched_live:
        candidate_live_for_saved: dict[int, list[int | str]] = {}
        candidate_saved_for_live: dict[int | str, list[int]] = {}
        for wid, lwin in unmatched_live.items():
            if lwin.pid is None:
                continue
            ancestors = ancestors_fn(lwin.pid)
            matched_indices = [
                s_idx
                for lpid, s_idx in pid_to_saved_index.items()
                if lpid in ancestors and s_idx in unmatched_saved
            ]
            if matched_indices:
                candidate_saved_for_live[wid] = matched_indices
                for s_idx in matched_indices:
                    candidate_live_for_saved.setdefault(s_idx, []).append(wid)

        for s_idx, wids in candidate_live_for_saved.items():
            if len(wids) == 1:
                wid = wids[0]
                if (
                    len(candidate_saved_for_live.get(wid, [])) == 1
                    and s_idx in unmatched_saved
                    and wid in unmatched_live
                ):
                    result.matched[wid] = unmatched_saved.pop(s_idx)
                    unmatched_live.pop(wid)

    # 4. Unique single-window match (1 saved, 1 live remaining).
    if len(unmatched_saved) == 1 and len(unmatched_live) == 1:
        s_idx, swin = next(iter(unmatched_saved.items()))
        wid, _ = next(iter(unmatched_live.items()))
        result.matched[wid] = swin
        unmatched_saved.pop(s_idx)
        unmatched_live.pop(wid)
        return result

    # 5. Unique non-empty cwd match (e.g. multiple terminals in distinct directories).
    if unmatched_saved and unmatched_live:
        saved_cwds = {
            idx: os.path.normpath(w.cwd) for idx, w in unmatched_saved.items() if w.cwd
        }
        live_cwds = {
            wid: os.path.normpath(w.cwd) for wid, w in unmatched_live.items() if w.cwd
        }
        if saved_cwds and live_cwds:
            saved_cwd_counts = Counter(saved_cwds.values())
            live_cwd_counts = Counter(live_cwds.values())
            live_by_cwd = {
                cwd: wid for wid, cwd in live_cwds.items() if live_cwd_counts[cwd] == 1
            }
            for idx, cwd in list(saved_cwds.items()):
                if saved_cwd_counts[cwd] == 1 and cwd in live_by_cwd:
                    wid = live_by_cwd[cwd]
                    if idx in unmatched_saved and wid in unmatched_live:
                        result.matched[wid] = unmatched_saved.pop(idx)
                        unmatched_live.pop(wid)

    # 6. Unique non-empty title match (zero collisions on both sides).
    if unmatched_saved and unmatched_live:
        saved_titles = {idx: w.title for idx, w in unmatched_saved.items() if w.title}
        live_titles = {wid: w.title for wid, w in unmatched_live.items() if w.title}
        if saved_titles and live_titles:
            saved_title_counts = Counter(saved_titles.values())
            live_title_counts = Counter(live_titles.values())
            live_by_title = {
                title: wid
                for wid, title in live_titles.items()
                if live_title_counts[title] == 1
            }
            for idx, title in list(saved_titles.items()):
                if saved_title_counts[title] == 1 and title in live_by_title:
                    wid = live_by_title[title]
                    if idx in unmatched_saved and wid in unmatched_live:
                        result.matched[wid] = unmatched_saved.pop(idx)
                        unmatched_live.pop(wid)

    # 7. Final 1-to-1 check after eliminating uniquely matched siblings.
    if len(unmatched_saved) == 1 and len(unmatched_live) == 1:
        s_idx, swin = next(iter(unmatched_saved.items()))
        wid, _ = next(iter(unmatched_live.items()))
        result.matched[wid] = swin
        unmatched_saved.pop(s_idx)
        unmatched_live.pop(wid)
        return result

    # 8. Fail closed for everything still unmatched.
    for swin in unmatched_saved.values():
        reason = "ambiguous_match" if unmatched_live else "window_not_found"
        result.failures.append((swin, reason))

    return result
