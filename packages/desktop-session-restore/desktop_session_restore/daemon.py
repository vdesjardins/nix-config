"""Compositor-agnostic session-restore core: checkpointing, login restore, and app-restart re-placement."""

from __future__ import annotations

import logging
import signal
import subprocess
import threading
import time
from collections.abc import Callable, Sequence

from .backend import CompositorBackend, CompositorEvent, IdentityProvider
from .config import Config
from .launcher import (
    TERMINAL_APPS,
    inspect_window_launch,
    launch_window,
    resolve_terminal_cwd,
)
from .matching import match_app_windows
from .models import (
    AppExitSnapshot,
    RestoreReport,
    Snapshot,
    WindowRestoreOutcome,
    WindowState,
    compute_topology_key,
    select_primary_output,
)
from .notifier import confirm_login_restore, notify_problems
from .store import SessionStore

logger = logging.getLogger(__name__)


def system_is_stopping() -> bool:
    """Return True while systemd is shutting the machine down."""
    try:
        proc = subprocess.run(
            ["systemctl", "is-system-running"],
            capture_output=True,
            text=True,
            timeout=2,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return proc.stdout.strip() == "stopping"


class SessionRestoreDaemon:
    """Orchestrates continuous checkpointing, login auto-restore, and in-session app re-placement."""

    def __init__(
        self,
        backend: CompositorBackend,
        store: SessionStore,
        config: Config,
        *,
        identity_providers: Sequence[IdentityProvider] = (),
        launch_fn: Callable[[WindowState], int | None] = launch_window,
        inspect_launch_fn: Callable[[WindowState], object] | None = None,
        confirm_fn: Callable[[Config, Snapshot], bool] = confirm_login_restore,
        notify_fn: Callable[[RestoreReport], bool] | None = None,
        sleep_fn: Callable[[float], None] = time.sleep,
        clock_fn: Callable[[], float] = time.time,
        shutting_down_fn: Callable[[], bool] = system_is_stopping,
    ) -> None:
        self.backend = backend
        self.store = store
        self.config = config
        self.identity_providers = list(identity_providers)
        self._launch_fn = launch_fn
        self._inspect_launch_fn = inspect_launch_fn
        self._confirm_fn = confirm_fn
        self._notify_fn = notify_fn or (
            lambda report: notify_problems(
                report, enabled=self.config.notify_on_problems
            )
        )
        self._sleep = sleep_fn
        self._clock = clock_fn
        self._shutting_down = shutting_down_fn

        self._lock = threading.RLock()
        self._stop_event = threading.Event()
        self._restoring = False
        self._debounce_timer: threading.Timer | None = None
        self._app_restart_timers: dict[str, threading.Timer] = {}
        # Track previous non-excluded windows by lowercase app_id to detect
        # single-window close vs full-app exit.
        self._known_windows_by_app: dict[str, list[WindowState]] = {}
        self._known_topology_key: str = "none"

    def _filter_windows(self, windows: Sequence[WindowState]) -> list[WindowState]:
        return [w for w in windows if not self.config.is_excluded(w.app_id)]

    def _enrich_snapshot(self, snapshot: Snapshot) -> Snapshot:
        """Filter excluded apps and attach launch specs and identity tokens."""
        filtered = self._filter_windows(snapshot.windows)
        for win in filtered:
            if win.launch is None:
                if self._inspect_launch_fn is not None:
                    win.launch = self._inspect_launch_fn(win)  # type: ignore[assignment]
                else:
                    win.launch = inspect_window_launch(win)

        for provider in self.identity_providers:
            matching = [w for w in filtered if provider.handles_app(w.app_id)]
            if matching:
                try:
                    tokens = provider.capture_identities(self.backend, matching)
                    for win in matching:
                        if win.window_id in tokens:
                            win.identity_token = tokens[win.window_id]
                except Exception as exc:
                    logger.warning(
                        "IdentityProvider capture failed for %s: %s",
                        type(provider).__name__,
                        exc,
                    )

        return Snapshot(
            compositor=snapshot.compositor,
            topology_key=snapshot.topology_key,
            timestamp=self._clock(),
            outputs=snapshot.outputs,
            workspaces=snapshot.workspaces,
            windows=filtered,
            focused_output=snapshot.focused_output,
            focused_workspace=snapshot.focused_workspace,
            schema_version=snapshot.schema_version,
        )

    def _update_known_windows(self, snapshot: Snapshot) -> None:
        by_app: dict[str, list[WindowState]] = {}
        for win in snapshot.windows:
            by_app.setdefault(win.app_id.lower(), []).append(win)
        self._known_windows_by_app = by_app
        self._known_topology_key = snapshot.topology_key

    def capture_and_save_checkpoint(
        self,
        *,
        force: bool = False,
        detect_app_exit: bool = False,
    ) -> Snapshot | None:
        """Capture current desktop state and persist checkpoint (unless protected)."""
        with self._lock:
            if self._restoring and not force:
                return None
            raw = self.backend.capture_snapshot()
            # Shutdown closes windows one by one; saving those states would
            # erase the layout that login restore needs. Checked after the
            # capture so a shutdown starting during it is still seen.
            if not force and self._shutting_down():
                return None
            snap = self._enrich_snapshot(raw)

            if detect_app_exit and self._known_windows_by_app:
                current_by_app: dict[str, list[WindowState]] = {}
                for win in snap.windows:
                    current_by_app.setdefault(win.app_id.lower(), []).append(win)

                for app_key, prev_windows in list(self._known_windows_by_app.items()):
                    cur_windows = current_by_app.get(app_key, [])
                    if prev_windows and not cur_windows:
                        # Full-app exit: preserve per-app pre-exit snapshot!
                        app_snap = AppExitSnapshot(
                            app_id=prev_windows[0].app_id,
                            topology_key=self._known_topology_key,
                            timestamp=self._clock(),
                            windows=[
                                WindowState.from_dict(w.to_dict()) for w in prev_windows
                            ],
                        )
                        self.store.save_app_exit_snapshot(app_snap)
                        logger.info(
                            "Saved pre-exit snapshot for app=%s (%d window(s))",
                            app_snap.app_id,
                            len(app_snap.windows),
                        )
                    elif cur_windows:
                        # Single-window close or normal activity: drop any stale pre-exit snapshot.
                        self.store.clear_app_exit_snapshot(app_key)

            self._update_known_windows(snap)
            saved = self.store.save_checkpoint(snap, force=force)
            if not saved:
                logger.debug("Skipped checkpoint save while login target is protected")
            return snap

    def build_output_map(
        self,
        target_outputs: Sequence[str],
        live_outputs: list,
    ) -> tuple[dict[str, str], dict[str, str]]:
        """Map saved output names to currently connected outputs with primary fallback.

        Returns (output_map, fallback_outputs) where fallback_outputs contains only
        remapped missing outputs.
        """
        connected_names = {o.name for o in live_outputs}
        primary = select_primary_output(live_outputs)
        output_map: dict[str, str] = {}
        fallback_outputs: dict[str, str] = {}

        for out_name in target_outputs:
            if out_name in connected_names:
                output_map[out_name] = out_name
            elif primary is not None:
                output_map[out_name] = primary
                fallback_outputs[out_name] = primary
        return (output_map, fallback_outputs)

    def run_login_restore(self) -> RestoreReport | None:
        """Run login auto-restore at most once per compositor instance."""
        instance_id = self.backend.instance_id()
        live_outputs = self.backend.get_outputs()
        current_topology = compute_topology_key(live_outputs)

        if self.store.has_handled_instance(instance_id):
            logger.info(
                "Login restore already handled for instance %s (%s)",
                instance_id,
                self.store.instance_status(instance_id),
            )
            return None

        target = self.store.protect_login_target(instance_id, current_topology)
        if target is None:
            logger.info("No saved checkpoint to restore for instance %s", instance_id)
            return None

        if not self._confirm_fn(self.config, target):
            logger.info("Login restore dismissed by user for instance %s", instance_id)
            self.store.dismiss_login_restore(instance_id)
            return RestoreReport(
                mode="login",
                topology_key=current_topology,
                source_topology_key=target.topology_key,
                dismissed=True,
                skipped_reason="dismissed_by_user",
            )

        try:
            report = self.restore_snapshot(target, mode="login")
        finally:
            self.store.complete_login_restore(instance_id)

        # Seed known windows from post-restore state so subsequent close/exit
        # tracking works accurately without overwriting the restored layout prematurely.
        live_snap = self._enrich_snapshot(self.backend.capture_snapshot())
        self._update_known_windows(live_snap)
        return report

    def restore_snapshot(
        self,
        target: Snapshot,
        *,
        mode: str = "manual",
        launch_missing: bool = True,
        restore_saved_focus: bool = True,
    ) -> RestoreReport:
        """Restore a saved Snapshot onto the live compositor."""
        with self._lock:
            self._restoring = True
        try:
            return self._restore_snapshot_impl(
                target,
                mode=mode,
                launch_missing=launch_missing,
                restore_saved_focus=restore_saved_focus,
            )
        finally:
            with self._lock:
                self._restoring = False

    def _enrich_live_cwds(self, windows: Sequence[WindowState]) -> None:
        for win in windows:
            if win.cwd is None and win.pid and win.app_id.lower() in TERMINAL_APPS:
                win.cwd = resolve_terminal_cwd(win.pid)

    def _restore_snapshot_impl(
        self,
        target: Snapshot,
        *,
        mode: str,
        launch_missing: bool,
        restore_saved_focus: bool,
    ) -> RestoreReport:
        live_outputs = self.backend.get_outputs()
        current_topology = compute_topology_key(live_outputs)
        saved_output_names = sorted(
            {
                *(o.name for o in target.outputs),
                *(ws.output for ws in target.workspaces if ws.output),
                *(w.output for w in target.windows if w.output),
            }
        )
        output_map, fallback_outputs = self.build_output_map(
            saved_output_names, live_outputs
        )

        report = RestoreReport(
            mode=mode,
            topology_key=current_topology,
            source_topology_key=target.topology_key,
            fallback_outputs=fallback_outputs,
        )

        saved_windows = self._filter_windows(target.windows)
        if not saved_windows:
            report.skipped_reason = "no_windows"
            return report

        # Capture user's current focus before in-session restore if we want to preserve it.
        pre_restore_workspaces = self.backend.get_workspaces()
        pre_active_by_output = {
            ws.output: ws.reference for ws in pre_restore_workspaces if ws.is_active
        }
        pre_focused_ws = next(
            (ws for ws in pre_restore_workspaces if ws.is_focused), None
        )

        # Ensure named workspaces exist on mapped target outputs before moving windows.
        self.backend.ensure_workspaces(target.workspaces, output_map)

        # Group saved windows by lowercase app_id.
        saved_by_app: dict[str, list[WindowState]] = {}
        for win in saved_windows:
            saved_by_app.setdefault(win.app_id.lower(), []).append(win)

        steam_saved = saved_by_app.get("steam", [])
        restoring_steam_main = len(steam_saved) == 1 and steam_saved[0].title == "Steam"

        def live_candidates() -> list[WindowState]:
            windows = self._filter_windows(self.backend.get_windows())
            if not restoring_steam_main:
                return windows
            # Steam's updater uses the same app ID as the main window.
            return [
                w for w in windows if w.app_id.lower() != "steam" or w.title == "Steam"
            ]

        # Inspect currently open windows for duplicate-safe already_open detection.
        initial_live = live_candidates()
        self._enrich_live_cwds(initial_live)
        initial_live_ids = {w.window_id for w in initial_live}
        live_by_app_initial: dict[str, list[WindowState]] = {}
        for win in initial_live:
            live_by_app_initial.setdefault(win.app_id.lower(), []).append(win)

        # Launch missing applications without duplicating already-open windows.
        pid_map_by_app: dict[str, dict[int, int]] = {}
        expected_counts: dict[str, int] = {}

        def prepare(windows: list[WindowState]) -> None:
            self.backend.prepare_launch(
                [
                    (w, output_map.get(w.output, w.output), w.workspace_ref)
                    for w in windows
                ],
                self.config.launch_timeout_seconds,
            )

        if launch_missing:
            for app_key, app_saved in saved_by_app.items():
                initial_app_live = live_by_app_initial.get(app_key, [])
                already_count = len(initial_app_live)
                if already_count >= len(app_saved):
                    continue

                is_single = any(
                    (w.launch and w.launch.single_instance) for w in app_saved
                )
                if is_single:
                    if already_count == 0:
                        prepare(app_saved)
                        pid = self._launch_fn(app_saved[0])
                        if pid is not None:
                            pid_map_by_app.setdefault(app_key, {})[pid] = 0
                            expected_counts[app_key] = len(app_saved)
                    continue

                # Multi-process app: pre-match already-open windows so we launch only
                # the genuinely missing saved windows (never duplicating an already-open one).
                already_matched_indices: set[int] = set()
                if initial_app_live:
                    pre_match = match_app_windows(
                        app_saved[0].app_id,
                        app_saved,
                        initial_app_live,
                        backend=self.backend,
                        identity_providers=self.identity_providers,
                    )
                    matched_objs = set(id(w) for w in pre_match.matched.values())
                    for idx, swin in enumerate(app_saved):
                        if id(swin) in matched_objs:
                            already_matched_indices.add(idx)

                deficit = len(app_saved) - already_count
                unmatched_indices = [
                    idx
                    for idx in range(len(app_saved))
                    if idx not in already_matched_indices
                ]
                prepare([app_saved[i] for i in unmatched_indices[:deficit]])
                launched_count = 0
                for s_idx in unmatched_indices[:deficit]:
                    pid = self._launch_fn(app_saved[s_idx])
                    if pid is not None:
                        pid_map_by_app.setdefault(app_key, {})[pid] = s_idx
                        launched_count += 1
                if launched_count > 0:
                    expected_counts[app_key] = already_count + launched_count

            if expected_counts:
                self._wait_for_windows(expected_counts, live_candidates)
            self.backend.finish_launch()

        # Re-read live windows after launches settle.
        live_now = live_candidates()
        self._enrich_live_cwds(live_now)
        live_by_app_now: dict[str, list[WindowState]] = {}
        for win in live_now:
            live_by_app_now.setdefault(win.app_id.lower(), []).append(win)

        # Fail-closed matching per app_id, best-effort across the desktop.
        placements_by_workspace: dict[
            tuple[str, str | None, int | None],
            tuple[str, list[tuple[int | str, WindowState]]],
        ] = {}

        for app_key, app_saved in saved_by_app.items():
            app_live = live_by_app_now.get(app_key, [])
            match_result = match_app_windows(
                app_saved[0].app_id,
                app_saved,
                app_live,
                backend=self.backend,
                identity_providers=self.identity_providers,
                pid_to_saved_index=pid_map_by_app.get(app_key),
            )

            for live_id, target_win in match_result.matched.items():
                mapped_out = output_map.get(target_win.output, target_win.output)
                ws_ref = target_win.workspace_ref
                ws_bucket = (
                    mapped_out,
                    target_win.workspace_name,
                    None if target_win.workspace_name else target_win.workspace_idx,
                )
                is_fallback = target_win.output in fallback_outputs
                was_already_open = live_id in initial_live_ids
                try:
                    self.backend.apply_window_placement(
                        live_id, target_win, mapped_out, ws_ref
                    )
                    placements_by_workspace.setdefault(ws_bucket, (ws_ref, []))[
                        1
                    ].append((live_id, target_win))
                    report.outcomes.append(
                        WindowRestoreOutcome(
                            app_id=target_win.app_id,
                            title=target_win.title,
                            status="already_open" if was_already_open else "restored",
                            reason="already_open" if was_already_open else "",
                            target_output=mapped_out,
                            target_workspace=ws_ref,
                            live_window_id=live_id,
                            fallback_output=is_fallback,
                        )
                    )
                except Exception as exc:
                    logger.warning(
                        "Failed placing window %s (%s): %s",
                        live_id,
                        target_win.app_id,
                        exc,
                    )
                    report.outcomes.append(
                        WindowRestoreOutcome(
                            app_id=target_win.app_id,
                            title=target_win.title,
                            status="failed",
                            reason=f"placement_error: {exc}",
                            target_output=mapped_out,
                            target_workspace=ws_ref,
                            live_window_id=live_id,
                            fallback_output=is_fallback,
                        )
                    )

            for failed_win, reason in match_result.failures:
                mapped_out = output_map.get(failed_win.output, failed_win.output)
                report.outcomes.append(
                    WindowRestoreOutcome(
                        app_id=failed_win.app_id,
                        title=failed_win.title,
                        status="skipped",
                        reason=reason,
                        target_output=mapped_out,
                        target_workspace=failed_win.workspace_ref,
                        fallback_output=failed_win.output in fallback_outputs,
                    )
                )

        # Apply per-workspace column/stack order, widths, and floating geometry.
        for (mapped_out, _, _), (ws_ref, placements) in placements_by_workspace.items():
            try:
                self.backend.apply_workspace_layout(mapped_out, ws_ref, placements)
            except Exception as exc:
                logger.warning(
                    "Failed applying layout on %s/%s: %s", mapped_out, ws_ref, exc
                )

        if restore_saved_focus:
            saved_active_ids = {
                ws.active_window_id
                for ws in target.workspaces
                if ws.active_window_id is not None
            }
            self.backend.restore_workspace_window_focus(
                [
                    live_id
                    for _, placements in placements_by_workspace.values()
                    for live_id, saved in placements
                    if saved.window_id in saved_active_ids or saved.is_focused
                ]
            )
            active_by_output: dict[str, str] = {}
            for ws in target.workspaces:
                if ws.is_active:
                    mapped = output_map.get(ws.output, ws.output)
                    active_by_output.setdefault(mapped, ws.reference)
            focused_out = (
                output_map.get(target.focused_output, target.focused_output)
                if target.focused_output
                else None
            )
            self.backend.restore_focus(
                active_by_output, focused_out, target.focused_workspace
            )
        else:
            self.backend.restore_focus(
                pre_active_by_output,
                pre_focused_ws.output if pre_focused_ws else None,
                pre_focused_ws.reference if pre_focused_ws else None,
            )

        self._notify_fn(report)
        return report

    def _wait_for_windows(
        self,
        expected_counts: dict[str, int],
        live_candidates: Callable[[], list[WindowState]],
    ) -> None:
        deadline = self._clock() + self.config.launch_timeout_seconds
        poll_interval = 0.25
        while self._clock() < deadline:
            live = live_candidates()
            counts: dict[str, int] = {}
            for win in live:
                key = win.app_id.lower()
                counts[key] = counts.get(key, 0) + 1
            if all(
                counts.get(app_key, 0) >= need
                for app_key, need in expected_counts.items()
            ):
                # Brief extra settle so late initial resizes/titles complete.
                self._sleep(min(0.3, max(0.0, deadline - self._clock())))
                return
            self._sleep(poll_interval)

    def handle_app_restart(self, app_id: str) -> RestoreReport | None:
        """Re-place windows of an app that restarted in-session from its pre-exit snapshot."""
        app_snap = self.store.get_app_exit_snapshot(
            app_id,
            max_age_seconds=self.config.app_snapshot_ttl_seconds,
            now=self._clock(),
        )
        if app_snap is None or not app_snap.windows:
            return None

        self.store.clear_app_exit_snapshot(app_id)
        synthetic = Snapshot(
            compositor=self.backend.name,
            topology_key=app_snap.topology_key,
            timestamp=app_snap.timestamp,
            outputs=[],
            workspaces=[],
            windows=app_snap.windows,
        )
        logger.info(
            "Auto-replacing restarted app=%s (%d saved window(s))",
            app_id,
            len(app_snap.windows),
        )
        report = self.restore_snapshot(
            synthetic,
            mode="app_restart",
            launch_missing=False,
            restore_saved_focus=False,
        )
        # Update checkpoint after re-placement completes.
        self.capture_and_save_checkpoint(detect_app_exit=False)
        return report

    def _schedule_debounced_checkpoint(self) -> None:
        with self._lock:
            if self._stop_event.is_set() or self._restoring or self.store.is_protected:
                return
            if self._debounce_timer is not None:
                self._debounce_timer.cancel()
            timer = threading.Timer(
                self.config.debounce_seconds,
                self._on_debounce_fired,
            )
            timer.daemon = True
            self._debounce_timer = timer
            timer.start()

    def _on_debounce_fired(self) -> None:
        if self._stop_event.is_set():
            return
        try:
            self.capture_and_save_checkpoint(detect_app_exit=False)
        except Exception as exc:
            logger.warning("Debounced checkpoint failed: %s", exc)

    def _schedule_app_restart_replace(self, app_id: str) -> None:
        key = app_id.lower()
        with self._lock:
            if self._stop_event.is_set() or self._restoring or self.store.is_protected:
                return
            if key in self._app_restart_timers:
                return
            timer = threading.Timer(
                self.config.app_restart_settle_seconds,
                self._on_app_restart_timer,
                args=(app_id,),
            )
            timer.daemon = True
            self._app_restart_timers[key] = timer
            timer.start()

    def _on_app_restart_timer(self, app_id: str) -> None:
        key = app_id.lower()
        with self._lock:
            self._app_restart_timers.pop(key, None)
        if self._stop_event.is_set():
            return
        try:
            self.handle_app_restart(app_id)
        except Exception as exc:
            logger.warning(
                "In-session app restart restore failed for %s: %s", app_id, exc
            )

    def handle_event(self, event: CompositorEvent) -> None:
        """Process a single normalized compositor event."""
        if self._restoring:
            return

        if event.kind == "window_closed":
            # Immediate checkpoint update on window close (no zombies) + full-app exit detection.
            with self._lock:
                if self._debounce_timer is not None:
                    self._debounce_timer.cancel()
                    self._debounce_timer = None
            self.capture_and_save_checkpoint(detect_app_exit=True)
            return

        if event.kind == "window_opened" and event.app_id:
            if not self.config.is_excluded(event.app_id):
                key = event.app_id.lower()
                if (
                    self.config.auto_replace_on_app_restart
                    and key not in self._known_windows_by_app
                    and self.store.get_app_exit_snapshot(
                        event.app_id,
                        max_age_seconds=self.config.app_snapshot_ttl_seconds,
                        now=self._clock(),
                    )
                    is not None
                ):
                    self._schedule_app_restart_replace(event.app_id)
                    return

        if event.kind in (
            "window_opened",
            "layout_changed",
            "workspace_changed",
            "outputs_changed",
        ):
            self._schedule_debounced_checkpoint()

    def stop(self) -> None:
        """Cancel pending timers and stop the daemon cleanly without overwriting state."""
        self._stop_event.set()
        self.backend.close()
        with self._lock:
            if self._debounce_timer is not None:
                self._debounce_timer.cancel()
                self._debounce_timer = None
            for timer in self._app_restart_timers.values():
                timer.cancel()
            self._app_restart_timers.clear()

    def run(self) -> None:
        """Main daemon loop: optional login restore followed by IPC event subscription."""

        def _handle_signal(signum: int, _frame: object) -> None:
            logger.info("Received signal %d; shutting down cleanly", signum)
            self.stop()

        if threading.current_thread() is threading.main_thread():
            signal.signal(signal.SIGTERM, _handle_signal)
            signal.signal(signal.SIGINT, _handle_signal)

        if self.config.auto_restore_on_login:
            try:
                self.run_login_restore()
            except Exception as exc:
                logger.error("Login auto-restore failed: %s", exc)

        # Initialize known windows for close/exit tracking.
        try:
            initial = self._enrich_snapshot(self.backend.capture_snapshot())
            self._update_known_windows(initial)
            if initial.windows and not self.store.is_protected:
                self.store.save_checkpoint(initial)
        except Exception as exc:
            logger.warning("Initial snapshot capture failed: %s", exc)

        logger.info("Subscribed to %s event stream", self.backend.name)
        try:
            for event in self.backend.iter_events():
                if self._stop_event.is_set():
                    break
                try:
                    self.handle_event(event)
                except Exception as exc:
                    logger.warning("Error handling event %s: %s", event.kind, exc)
        finally:
            self.stop()
