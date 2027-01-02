//! Local loopback HTTP bridge and setup helper for the Switchblade picker plugin.

mod json;
mod secrets;

use json::JsonValue;
use std::collections::{BTreeMap, HashMap};
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::os::unix::io::FromRawFd;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const MAX_BODY_BYTES: usize = 65_536;
const MAX_HEADER_LINES: usize = 64;
const MAX_LINE_BYTES: usize = 4_096;
const MAX_HEADER_BYTES: usize = 16_384;
const MAX_CONCURRENT_CONNS: usize = 16;
const REQUEST_IO_DEADLINE: Duration = Duration::from_secs(5);
const DEFAULT_TIMEOUT_SECS: f64 = 10.0;

// Bounds aligned with Switchblade v0.1.39's 4 MiB ABI and 16,384 CBOR item limits.
const MAX_STDOUT_BYTES: u64 = 1024 * 1024;
const MAX_STDERR_BYTES: u64 = 64 * 1024;
const MAX_ITEMS: usize = 500;
const MAX_KEYWORDS_PER_ITEM: usize = 16;
const MAX_FIELD_BYTES: usize = 256;
const MAX_DETAIL_BYTES: usize = 4_096;

const F_SETFD: i32 = 2;
const FD_CLOEXEC: i32 = 1;
const SIGKILL: i32 = 9;

extern "C" {
    fn fcntl(fd: i32, cmd: i32, ...) -> i32;
    fn setsid() -> i32;
    fn kill(pid: i32, sig: i32) -> i32;
}

#[derive(Debug, Clone)]
struct PickerConfig {
    title: String,
    placeholder: String,
    list_command: Vec<String>,
    run_command: Vec<String>,
    timeout: Duration,
}

#[derive(Debug, Clone, Default)]
struct PickerSnapshot {
    generation: u64,
    /// Maps safe ASCII handle (e.g. "i0") -> original provider item ID.
    handles: HashMap<String, String>,
}

struct SharedState {
    pickers: HashMap<String, PickerConfig>,
    token: String,
    allowed_host: String,
    state_file: Option<PathBuf>,
    snapshots: Mutex<HashMap<String, PickerSnapshot>>,
    next_gen: Mutex<HashMap<String, u64>>,
    active_conns: AtomicUsize,
    last_activity: Mutex<Instant>,
}

struct ActiveConnGuard {
    state: Arc<SharedState>,
    authenticated: bool,
}

impl Drop for ActiveConnGuard {
    fn drop(&mut self) {
        if self.authenticated {
            self.state.touch();
        }
        self.state.active_conns.fetch_sub(1, Ordering::AcqRel);
    }
}

impl SharedState {
    fn touch(&self) {
        if let Ok(mut guard) = self.last_activity.lock() {
            *guard = Instant::now();
        }
    }

    fn idle_elapsed(&self) -> Duration {
        self.last_activity
            .lock()
            .map(|g| g.elapsed())
            .unwrap_or_default()
    }

    fn begin_list_generation(&self, picker: &str) -> u64 {
        let mut gens = self.next_gen.lock().unwrap();
        let entry = gens.entry(picker.to_string()).or_insert(0);
        *entry += 1;
        *entry
    }

    fn commit_snapshot(&self, picker: &str, generation: u64, handles: HashMap<String, String>) -> bool {
        let mut snaps = self.snapshots.lock().unwrap();
        let current_gen = snaps.get(picker).map(|s| s.generation).unwrap_or(0);
        if generation < current_gen {
            return false;
        }
        snaps.insert(
            picker.to_string(),
            PickerSnapshot {
                generation,
                handles,
            },
        );
        self.persist_snapshots_locked(&snaps);
        true
    }

    fn clear_snapshot_if_current(&self, picker: &str, generation: u64) {
        let mut snaps = self.snapshots.lock().unwrap();
        let current_gen = snaps.get(picker).map(|s| s.generation).unwrap_or(0);
        if generation >= current_gen {
            snaps.insert(
                picker.to_string(),
                PickerSnapshot {
                    generation,
                    handles: HashMap::new(),
                },
            );
            self.persist_snapshots_locked(&snaps);
        }
    }

    fn resolve_handle(&self, picker: &str, handle: &str) -> Option<String> {
        let snaps = self.snapshots.lock().ok()?;
        snaps.get(picker)?.handles.get(handle).cloned()
    }

    fn persist_snapshots_locked(&self, snaps: &HashMap<String, PickerSnapshot>) {
        let Some(ref path) = self.state_file else {
            return;
        };
        let mut root = BTreeMap::new();
        for (picker, snap) in snaps {
            let mut hmap = BTreeMap::new();
            for (handle, orig_id) in &snap.handles {
                hmap.insert(handle.clone(), JsonValue::String(orig_id.clone()));
            }
            root.insert(picker.clone(), JsonValue::Object(hmap));
        }
        let encoded = JsonValue::Object(root).to_json_string();
        let _ = secrets::atomic_write_private(path, encoded.as_bytes(), 0o600);
    }
}

fn load_persisted_snapshots(
    path: &Path,
    registered_pickers: &HashMap<String, PickerConfig>,
) -> HashMap<String, PickerSnapshot> {
    let mut out = HashMap::new();
    let Ok(Some((text, mode))) = secrets::read_private_regular_text(path) else {
        return out;
    };
    if (mode & 0o077) != 0 {
        return out;
    }
    let Ok(parsed) = json::parse(&text) else {
        return out;
    };
    let Some(root) = parsed.as_object() else {
        return out;
    };
    for (picker, val) in root {
        if !registered_pickers.contains_key(picker) {
            continue;
        }
        let Some(hmap) = val.as_object() else {
            continue;
        };
        let mut handles = HashMap::new();
        for (handle, orig) in hmap.iter().take(MAX_ITEMS) {
            if let Some(orig_id) = orig.as_str() {
                if !handle.is_empty() && !orig_id.is_empty() {
                    handles.insert(handle.clone(), orig_id.to_string());
                }
            }
        }
        out.insert(
            picker.clone(),
            PickerSnapshot {
                generation: 0,
                handles,
            },
        );
    }
    out
}

fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff: u8 = 0;
    for (&x, &y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

fn truncate_utf8(s: &str, max_bytes: usize) -> &str {
    if s.len() <= max_bytes {
        return s;
    }
    let mut cut = max_bytes;
    while cut > 0 && !s.is_char_boundary(cut) {
        cut -= 1;
    }
    &s[..cut]
}

fn build_run_argv(run_command: &[String], item_id: &str) -> Result<Vec<String>, String> {
    if run_command.is_empty() {
        return Err("runCommand is empty".to_string());
    }
    if run_command.iter().any(|arg| arg == "{id}") {
        Ok(run_command
            .iter()
            .map(|arg| {
                if arg == "{id}" {
                    item_id.to_string()
                } else {
                    arg.clone()
                }
            })
            .collect())
    } else {
        let mut argv = run_command.to_vec();
        argv.push(item_id.to_string());
        Ok(argv)
    }
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Ok(h), Ok(l)) = (
                std::str::from_utf8(&bytes[i + 1..i + 2]),
                std::str::from_utf8(&bytes[i + 2..i + 3]),
            ) {
                if let Ok(v) = u8::from_str_radix(&format!("{h}{l}"), 16) {
                    out.push(v);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parse_picker_route(path: &str) -> Option<(String, &str)> {
    let path_only = path.split('?').next().unwrap_or(path);
    let parts: Vec<&str> = path_only.split('/').filter(|p| !p.is_empty()).collect();
    if parts.len() == 3 && parts[0] == "pickers" {
        Some((percent_decode(parts[1]), parts[2]))
    } else {
        None
    }
}

/// Normalize provider items, bounding counts/sizes and assigning safe ASCII handles (`i0`, `i1`, ...)
/// so Switchblade's host-side ID sanitization cannot collapse or alter provider identifiers.
fn normalize_items(
    raw: &JsonValue,
    default_title: &str,
    default_placeholder: &str,
) -> Result<(JsonValue, HashMap<String, String>), String> {
    let mut title = truncate_utf8(default_title, MAX_FIELD_BYTES).to_string();
    let mut placeholder = truncate_utf8(default_placeholder, MAX_FIELD_BYTES).to_string();

    let raw_items = if let Some(arr) = raw.as_array() {
        arr
    } else if let Some(obj) = raw.as_object() {
        if let Some(t) = obj.get("title").and_then(JsonValue::as_str) {
            if !t.is_empty() {
                title = truncate_utf8(t, MAX_FIELD_BYTES).to_string();
            }
        }
        if let Some(p) = obj.get("placeholder").and_then(JsonValue::as_str) {
            if !p.is_empty() {
                placeholder = truncate_utf8(p, MAX_FIELD_BYTES).to_string();
            }
        }
        obj.get("items")
            .and_then(JsonValue::as_array)
            .ok_or("listCommand must emit a JSON array or {items: [...]}")?
    } else {
        return Err("listCommand must emit a JSON array or {items: [...]}".to_string());
    };

    let mut items = Vec::new();
    let mut seen_orig_ids = std::collections::HashSet::new();
    let mut handles = HashMap::new();

    for entry in raw_items {
        if items.len() >= MAX_ITEMS {
            break;
        }
        let Some(obj) = entry.as_object() else {
            continue;
        };
        let Some(orig_id) = obj.get("id").and_then(JsonValue::as_str) else {
            continue;
        };
        let Some(item_title) = obj.get("title").and_then(JsonValue::as_str) else {
            continue;
        };
        if orig_id.is_empty() || item_title.is_empty() || !seen_orig_ids.insert(orig_id.to_string())
        {
            continue;
        }
        let handle = format!("i{}", items.len());
        handles.insert(handle.clone(), orig_id.to_string());

        let str_field = |k: &str, fallback: &str, max_len: usize| -> String {
            obj.get(k)
                .and_then(JsonValue::as_str)
                .filter(|s| !s.is_empty())
                .map(|s| truncate_utf8(s, max_len))
                .unwrap_or(fallback)
                .to_string()
        };
        let keywords: Vec<JsonValue> = obj
            .get("keywords")
            .and_then(JsonValue::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(JsonValue::as_str)
                    .filter(|s| !s.is_empty())
                    .take(MAX_KEYWORDS_PER_ITEM)
                    .map(|s| JsonValue::String(truncate_utf8(s, MAX_FIELD_BYTES).to_string()))
                    .collect()
            })
            .unwrap_or_default();

        let mut item = BTreeMap::new();
        item.insert("id".to_string(), JsonValue::String(handle));
        item.insert(
            "title".to_string(),
            JsonValue::String(truncate_utf8(item_title, MAX_FIELD_BYTES).to_string()),
        );
        item.insert(
            "subtitle".to_string(),
            JsonValue::String(str_field("subtitle", "", MAX_FIELD_BYTES)),
        );
        item.insert(
            "icon".to_string(),
            JsonValue::String(str_field("icon", "", MAX_FIELD_BYTES)),
        );
        item.insert(
            "tint".to_string(),
            JsonValue::String(str_field("tint", "", MAX_FIELD_BYTES)),
        );
        item.insert(
            "accessory".to_string(),
            JsonValue::String(str_field("accessory", "", MAX_FIELD_BYTES)),
        );
        item.insert("keywords".to_string(), JsonValue::Array(keywords));
        item.insert(
            "detail".to_string(),
            JsonValue::String(str_field("detail", "", MAX_DETAIL_BYTES)),
        );
        item.insert(
            "action_title".to_string(),
            JsonValue::String(str_field("action_title", "Select", MAX_FIELD_BYTES)),
        );
        items.push(JsonValue::Object(item));
    }

    let mut root = BTreeMap::new();
    root.insert("title".to_string(), JsonValue::String(title));
    root.insert("placeholder".to_string(), JsonValue::String(placeholder));
    root.insert("items".to_string(), JsonValue::Array(items));
    Ok((JsonValue::Object(root), handles))
}

fn kill_process_group(pgid: u32) {
    if pgid > 0 && pgid <= i32::MAX as u32 {
        // SAFETY: sends SIGKILL to the isolated session/process group created via setsid().
        unsafe {
            kill(-(pgid as i32), SIGKILL);
        }
    }
}

fn run_command_with_timeout(
    argv: &[String],
    timeout: Duration,
) -> Result<(i32, String, String), String> {
    if argv.is_empty() {
        return Err("command argv is empty".to_string());
    }
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .env_remove("LISTEN_PID")
        .env_remove("LISTEN_FDS")
        .env_remove("LISTEN_FDNAMES");
    // SAFETY: setsid() is async-signal-safe and isolates the child into its own process group.
    unsafe {
        cmd.pre_exec(|| {
            setsid();
            Ok(())
        });
    }

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("spawn {}: {e}", argv[0]))?;
    let pgid = child.id();

    let stdout_pipe = child.stdout.take();
    let stderr_pipe = child.stderr.take();

    let out_done = Arc::new(AtomicBool::new(false));
    let err_done = Arc::new(AtomicBool::new(false));
    let out_done_c = Arc::clone(&out_done);
    let err_done_c = Arc::clone(&err_done);

    let out_handle = thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(pipe) = stdout_pipe {
            let _ = pipe.take(MAX_STDOUT_BYTES + 1).read_to_end(&mut buf);
        }
        out_done_c.store(true, Ordering::Release);
        buf
    });
    let err_handle = thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(pipe) = stderr_pipe {
            let _ = pipe.take(MAX_STDERR_BYTES).read_to_end(&mut buf);
        }
        err_done_c.store(true, Ordering::Release);
        buf
    });

    let deadline = Instant::now() + timeout;
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break st,
            Ok(None) => {
                if Instant::now() >= deadline {
                    kill_process_group(pgid);
                    let _ = child.kill();
                    let _ = child.wait();
                    let _ = out_handle.join();
                    let _ = err_handle.join();
                    return Err(format!("command timed out after {}s", timeout.as_secs()));
                }
                thread::sleep(Duration::from_millis(10));
            }
            Err(e) => {
                kill_process_group(pgid);
                let _ = child.wait();
                let _ = out_handle.join();
                let _ = err_handle.join();
                return Err(format!("wait {}: {e}", argv[0]));
            }
        }
    };

    // Wait for pipes to drain within the same combined deadline; kill lingering descendants if not.
    while !(out_done.load(Ordering::Acquire) && err_done.load(Ordering::Acquire)) {
        if Instant::now() >= deadline {
            kill_process_group(pgid);
            let _ = out_handle.join();
            let _ = err_handle.join();
            return Err("command descendants held output pipes past timeout".to_string());
        }
        thread::sleep(Duration::from_millis(10));
    }

    let stdout_bytes = out_handle.join().unwrap_or_default();
    if stdout_bytes.len() as u64 > MAX_STDOUT_BYTES {
        return Err("command stdout exceeded 1 MiB limit".to_string());
    }
    let stderr_bytes = err_handle.join().unwrap_or_default();
    let stdout = String::from_utf8(stdout_bytes)
        .map_err(|_| "command stdout is not valid UTF-8".to_string())?;
    let stderr = String::from_utf8_lossy(&stderr_bytes).into_owned();
    let code = status.code().unwrap_or(1);
    Ok((code, stdout, stderr))
}

fn status_reason(code: u16) -> &'static str {
    match code {
        200 => "OK",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        431 => "Request Header Fields Too Large",
        500 => "Internal Server Error",
        501 => "Not Implemented",
        _ => "Error",
    }
}

fn send_json(stream: &mut TcpStream, status: u16, payload: &JsonValue) {
    let body = payload.to_json_string();
    let resp = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{}",
        status,
        status_reason(status),
        body.len(),
        body
    );
    let _ = stream.write_all(resp.as_bytes());
    let _ = stream.flush();
}

fn json_err(message: &str) -> JsonValue {
    let mut map = BTreeMap::new();
    map.insert("ok".to_string(), JsonValue::Bool(false));
    map.insert("error".to_string(), JsonValue::String(message.to_string()));
    JsonValue::Object(map)
}

fn json_ok() -> JsonValue {
    let mut map = BTreeMap::new();
    map.insert("ok".to_string(), JsonValue::Bool(true));
    JsonValue::Object(map)
}

fn read_bounded_line(
    reader: &mut BufReader<TcpStream>,
    max_bytes: usize,
    deadline: Instant,
) -> Result<Option<String>, (u16, &'static str)> {
    let mut buf = Vec::new();
    loop {
        if Instant::now() >= deadline {
            return Err((400, "request timeout"));
        }
        let remaining = deadline.saturating_duration_since(Instant::now());
        let _ = reader.get_ref().set_read_timeout(Some(remaining));
        let available = match reader.fill_buf() {
            Ok([]) => {
                if buf.is_empty() {
                    return Ok(None);
                }
                return Err((400, "unexpected EOF in headers"));
            }
            Ok(b) => b,
            Err(_) => return Err((400, "header read failed")),
        };
        if let Some(pos) = available.iter().position(|&b| b == b'\n') {
            let take = pos + 1;
            if buf.len() + take > max_bytes {
                return Err((431, "header line too long"));
            }
            buf.extend_from_slice(&available[..take]);
            reader.consume(take);
            break;
        }
        let take = available.len();
        if buf.len() + take > max_bytes {
            return Err((431, "header line too long"));
        }
        buf.extend_from_slice(available);
        reader.consume(take);
    }
    String::from_utf8(buf)
        .map(Some)
        .map_err(|_| (400, "invalid utf-8 in headers"))
}

fn handle_connection(mut stream: TcpStream, mut guard: ActiveConnGuard) {
    let state = Arc::clone(&guard.state);
    let io_deadline = Instant::now() + REQUEST_IO_DEADLINE;
    let _ = stream.set_read_timeout(Some(REQUEST_IO_DEADLINE));
    let _ = stream.set_write_timeout(Some(REQUEST_IO_DEADLINE));

    let Ok(reader_stream) = stream.try_clone() else {
        return;
    };
    let mut reader = BufReader::new(reader_stream);

    let request_line = match read_bounded_line(&mut reader, MAX_LINE_BYTES, io_deadline) {
        Ok(Some(line)) => line,
        Ok(None) => return,
        Err((code, msg)) => {
            send_json(&mut stream, code, &json_err(msg));
            return;
        }
    };
    let parts: Vec<&str> = request_line
        .trim_end_matches(['\r', '\n'])
        .split_whitespace()
        .collect();
    if parts.len() != 3 || !matches!(parts[2], "HTTP/1.1" | "HTTP/1.0") {
        send_json(&mut stream, 400, &json_err("malformed request line"));
        return;
    }
    let method = parts[0];
    let path = parts[1];

    let mut headers: HashMap<String, String> = HashMap::new();
    let mut total_header_bytes: usize = request_line.len();
    let mut terminated = false;

    for _ in 0..=MAX_HEADER_LINES {
        let line = match read_bounded_line(&mut reader, MAX_LINE_BYTES, io_deadline) {
            Ok(Some(l)) => l,
            Ok(None) => {
                send_json(&mut stream, 400, &json_err("incomplete headers"));
                return;
            }
            Err((code, msg)) => {
                send_json(&mut stream, code, &json_err(msg));
                return;
            }
        };
        total_header_bytes += line.len();
        if total_header_bytes > MAX_HEADER_BYTES {
            send_json(&mut stream, 431, &json_err("headers too large"));
            return;
        }
        let trimmed = line.trim_end_matches(['\r', '\n']);
        if trimmed.is_empty() {
            terminated = true;
            break;
        }
        let Some((k, v)) = trimmed.split_once(':') else {
            send_json(&mut stream, 400, &json_err("malformed header"));
            return;
        };
        let key = k.trim().to_ascii_lowercase();
        if key.is_empty() || key.bytes().any(|b| b <= 0x20 || b >= 0x7f) {
            send_json(&mut stream, 400, &json_err("invalid header name"));
            return;
        }
        let val = v.trim().to_string();
        if matches!(
            key.as_str(),
            "host" | "authorization" | "content-length" | "transfer-encoding"
        ) && headers.contains_key(&key)
        {
            send_json(&mut stream, 400, &json_err("duplicate sensitive header"));
            return;
        }
        headers.insert(key, val);
    }

    if !terminated {
        send_json(&mut stream, 431, &json_err("too many headers"));
        return;
    }
    if headers.contains_key("transfer-encoding") {
        send_json(
            &mut stream,
            501,
            &json_err("transfer-encoding not supported"),
        );
        return;
    }

    if headers.get("host").map(String::as_str) != Some(state.allowed_host.as_str()) {
        send_json(&mut stream, 403, &json_err("invalid host header"));
        return;
    }

    let auth = headers.get("authorization").map(String::as_str).unwrap_or("");
    let Some(provided) = auth.strip_prefix("Bearer ") else {
        send_json(&mut stream, 401, &json_err("missing bearer token"));
        return;
    };
    if !ct_eq(provided.as_bytes(), state.token.as_bytes()) {
        send_json(&mut stream, 401, &json_err("invalid bearer token"));
        return;
    }

    // Only authenticated requests extend idle lifetime.
    guard.authenticated = true;
    state.touch();

    let Some((picker_name, action)) = parse_picker_route(path) else {
        send_json(&mut stream, 404, &json_err("not found"));
        return;
    };

    match (method, action) {
        ("GET", "items") => {
            let Some(picker) = state.pickers.get(&picker_name) else {
                send_json(&mut stream, 404, &json_err("unknown picker"));
                return;
            };
            let gen = state.begin_list_generation(&picker_name);
            let (code, stdout, stderr) =
                match run_command_with_timeout(&picker.list_command, picker.timeout) {
                    Ok(res) => res,
                    Err(err) => {
                        state.clear_snapshot_if_current(&picker_name, gen);
                        send_json(&mut stream, 500, &json_err(&err));
                        return;
                    }
                };
            if code != 0 {
                state.clear_snapshot_if_current(&picker_name, gen);
                let msg = if stderr.trim().is_empty() {
                    format!("listCommand exited with {code}")
                } else {
                    stderr.trim().to_string()
                };
                send_json(&mut stream, 500, &json_err(&msg));
                return;
            }
            let raw = match json::parse(&stdout) {
                Ok(v) => v,
                Err(err) => {
                    state.clear_snapshot_if_current(&picker_name, gen);
                    send_json(
                        &mut stream,
                        500,
                        &json_err(&format!("invalid list output: {err}")),
                    );
                    return;
                }
            };
            let (normalized, handles) = match normalize_items(&raw, &picker.title, &picker.placeholder) {
                Ok(res) => res,
                Err(err) => {
                    state.clear_snapshot_if_current(&picker_name, gen);
                    send_json(
                        &mut stream,
                        500,
                        &json_err(&format!("invalid list output: {err}")),
                    );
                    return;
                }
            };
            state.commit_snapshot(&picker_name, gen, handles);
            send_json(&mut stream, 200, &normalized);
        }
        ("POST", "run") => {
            let Some(picker) = state.pickers.get(&picker_name) else {
                send_json(&mut stream, 404, &json_err("unknown picker"));
                return;
            };
            let content_len: usize = match headers
                .get("content-length")
                .and_then(|v| v.parse::<usize>().ok())
            {
                Some(n) if n > 0 && n <= MAX_BODY_BYTES => n,
                _ => {
                    send_json(&mut stream, 400, &json_err("invalid content-length"));
                    return;
                }
            };
            let remaining = io_deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                send_json(&mut stream, 400, &json_err("request timeout"));
                return;
            }
            let _ = reader.get_ref().set_read_timeout(Some(remaining));
            let mut body_bytes = vec![0u8; content_len];
            if reader.read_exact(&mut body_bytes).is_err() {
                send_json(&mut stream, 400, &json_err("truncated body"));
                return;
            }
            let Ok(body_str) = String::from_utf8(body_bytes) else {
                send_json(&mut stream, 400, &json_err("invalid utf-8 body"));
                return;
            };
            let Ok(body_json) = json::parse(&body_str) else {
                send_json(&mut stream, 400, &json_err("invalid json body"));
                return;
            };
            let Some(handle) = body_json.get("id").and_then(JsonValue::as_str) else {
                send_json(&mut stream, 400, &json_err("missing item id"));
                return;
            };
            if handle.is_empty() {
                send_json(&mut stream, 400, &json_err("missing item id"));
                return;
            }
            let Some(orig_item_id) = state.resolve_handle(&picker_name, handle) else {
                send_json(&mut stream, 403, &json_err("unknown item id"));
                return;
            };
            let argv = match build_run_argv(&picker.run_command, &orig_item_id) {
                Ok(a) => a,
                Err(err) => {
                    send_json(&mut stream, 500, &json_err(&err));
                    return;
                }
            };
            let (code, _stdout, stderr) =
                match run_command_with_timeout(&argv, picker.timeout) {
                    Ok(res) => res,
                    Err(err) => {
                        send_json(&mut stream, 500, &json_err(&err));
                        return;
                    }
                };
            if code != 0 {
                let msg = if stderr.trim().is_empty() {
                    format!("runCommand exited with {code}")
                } else {
                    stderr.trim().to_string()
                };
                send_json(&mut stream, 500, &json_err(&msg));
                return;
            }
            send_json(&mut stream, 200, &json_ok());
        }
        ("GET", _) | ("POST", _) => send_json(&mut stream, 404, &json_err("not found")),
        _ => send_json(&mut stream, 405, &json_err("method not allowed")),
    }
}

fn load_config(path: &Path, default_timeout: f64) -> Result<HashMap<String, PickerConfig>, String> {
    let text = fs::read_to_string(path).map_err(|e| format!("read {}: {e}", path.display()))?;
    let root = json::parse(&text)?;
    let pickers_obj = root
        .get("pickers")
        .and_then(JsonValue::as_object)
        .ok_or("config.pickers must be an object")?;

    let mut out = HashMap::new();
    for (name, val) in pickers_obj {
        let obj = val
            .as_object()
            .ok_or_else(|| format!("picker '{name}' must be an object"))?;
        let parse_cmd = |field: &str| -> Result<Vec<String>, String> {
            let arr = obj
                .get(field)
                .and_then(JsonValue::as_array)
                .ok_or_else(|| format!("picker '{name}' missing {field}"))?;
            let mut cmd = Vec::with_capacity(arr.len());
            for item in arr {
                let s = item
                    .as_str()
                    .ok_or_else(|| format!("picker '{name}' {field} entries must be strings"))?;
                cmd.push(s.to_string());
            }
            if cmd.is_empty() {
                return Err(format!("picker '{name}' {field} cannot be empty"));
            }
            Ok(cmd)
        };
        let title = obj
            .get("title")
            .and_then(JsonValue::as_str)
            .filter(|s| !s.is_empty())
            .unwrap_or(name)
            .to_string();
        let placeholder = obj
            .get("placeholder")
            .and_then(JsonValue::as_str)
            .filter(|s| !s.is_empty())
            .unwrap_or("Filter items…")
            .to_string();
        let timeout_secs = obj
            .get("timeout")
            .and_then(JsonValue::as_f64)
            .filter(|t| *t > 0.0)
            .unwrap_or(default_timeout);

        out.insert(
            name.clone(),
            PickerConfig {
                title,
                placeholder,
                list_command: parse_cmd("listCommand")?,
                run_command: parse_cmd("runCommand")?,
                timeout: Duration::from_secs_f64(timeout_secs),
            },
        );
    }
    Ok(out)
}

fn adopt_systemd_socket() -> Result<Option<TcpListener>, String> {
    let Ok(pid) = env::var("LISTEN_PID") else {
        return Ok(None);
    };
    let Ok(fds_raw) = env::var("LISTEN_FDS") else {
        return Ok(None);
    };
    if pid != std::process::id().to_string() {
        return Ok(None);
    }
    let fds: usize = fds_raw
        .parse()
        .map_err(|_| "invalid LISTEN_FDS value".to_string())?;
    if fds != 1 {
        return Err(format!("expected LISTEN_FDS=1, got {fds}"));
    }
    // SAFETY: set FD_CLOEXEC so provider child processes never inherit the listening socket.
    let rc = unsafe { fcntl(3, F_SETFD, FD_CLOEXEC) };
    if rc != 0 {
        return Err(format!(
            "fcntl(3, FD_CLOEXEC): {}",
            std::io::Error::last_os_error()
        ));
    }
    // SAFETY: systemd passes the single listening socket on fd 3 when LISTEN_PID matches.
    let listener = unsafe { TcpListener::from_raw_fd(3) };
    let addr = listener
        .local_addr()
        .map_err(|e| format!("inherited socket local_addr: {e}"))?;
    if !addr.ip().is_loopback() {
        return Err(format!(
            "refusing non-loopback inherited socket: {}",
            addr.ip()
        ));
    }
    Ok(Some(listener))
}

fn serve(args: &[String]) -> Result<(), String> {
    let mut config_path = None::<PathBuf>;
    let mut token_path = None::<PathBuf>;
    let mut state_file = None::<PathBuf>;
    let mut host = "127.0.0.1".to_string();
    let mut port: u16 = 47391;
    let mut idle_timeout: f64 = 60.0;
    let mut default_timeout: f64 = DEFAULT_TIMEOUT_SECS;
    let mut ready_file = None::<PathBuf>;

    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let next = |idx: usize| -> Result<&str, String> {
            args.get(idx + 1)
                .map(String::as_str)
                .ok_or_else(|| format!("{flag} requires a value"))
        };
        match flag {
            "--config" => {
                config_path = Some(PathBuf::from(next(i)?));
                i += 2;
            }
            "--token-file" => {
                token_path = Some(PathBuf::from(next(i)?));
                i += 2;
            }
            "--state-file" => {
                let val = next(i)?;
                if !val.is_empty() {
                    state_file = Some(PathBuf::from(val));
                }
                i += 2;
            }
            "--host" => {
                host = next(i)?.to_string();
                i += 2;
            }
            "--port" => {
                port = next(i)?.parse().map_err(|_| "invalid --port")?;
                i += 2;
            }
            "--idle-timeout" => {
                idle_timeout = next(i)?.parse().map_err(|_| "invalid --idle-timeout")?;
                i += 2;
            }
            "--timeout" => {
                default_timeout = next(i)?.parse().map_err(|_| "invalid --timeout")?;
                i += 2;
            }
            "--ready-file" => {
                let val = next(i)?;
                if !val.is_empty() {
                    ready_file = Some(PathBuf::from(val));
                }
                i += 2;
            }
            other => return Err(format!("unknown option: {other}")),
        }
    }

    let config_path = config_path.ok_or("--config is required")?;
    let token_path = token_path.ok_or("--token-file is required")?;
    let pickers = load_config(&config_path, default_timeout)?;
    let (token_raw, token_mode) = secrets::read_private_regular_text(&token_path)?
        .ok_or_else(|| format!("token file is missing: {}", token_path.display()))?;
    if (token_mode & 0o077) != 0 {
        return Err(format!(
            "token file permissions too open ({:o}): {}",
            token_mode,
            token_path.display()
        ));
    }
    let token = token_raw.trim().to_string();
    if !secrets::is_valid_token(&token) {
        return Err(format!(
            "token file does not contain a valid 64-hex token: {}",
            token_path.display()
        ));
    }

    let initial_snapshots = state_file
        .as_deref()
        .map(|p| load_persisted_snapshots(p, &pickers))
        .unwrap_or_default();

    let listener = match adopt_systemd_socket()? {
        Some(sock) => sock,
        None => TcpListener::bind((host.as_str(), port))
            .map_err(|e| format!("bind {host}:{port}: {e}"))?,
    };
    let local_addr = listener
        .local_addr()
        .map_err(|e| format!("local_addr: {e}"))?;
    let allowed_host = format!("{}:{}", local_addr.ip(), local_addr.port());

    listener
        .set_nonblocking(true)
        .map_err(|e| format!("set_nonblocking: {e}"))?;

    if let Some(ref ready) = ready_file {
        let mut info = BTreeMap::new();
        info.insert(
            "host".to_string(),
            JsonValue::String(local_addr.ip().to_string()),
        );
        info.insert(
            "port".to_string(),
            JsonValue::Number(local_addr.port() as f64),
        );
        fs::write(
            ready,
            format!("{}\n", JsonValue::Object(info).to_json_string()),
        )
        .map_err(|e| format!("write ready file: {e}"))?;
    }

    let state = Arc::new(SharedState {
        pickers,
        token,
        allowed_host,
        state_file,
        snapshots: Mutex::new(initial_snapshots),
        next_gen: Mutex::new(HashMap::new()),
        active_conns: AtomicUsize::new(0),
        last_activity: Mutex::new(Instant::now()),
    });

    let idle_limit = if idle_timeout > 0.0 {
        Some(Duration::from_secs_f64(idle_timeout))
    } else {
        None
    };

    loop {
        match listener.accept() {
            Ok((stream, _addr)) => {
                let prev = state.active_conns.fetch_add(1, Ordering::AcqRel);
                if prev >= MAX_CONCURRENT_CONNS {
                    state.active_conns.fetch_sub(1, Ordering::AcqRel);
                    drop(stream);
                    continue;
                }
                let _ = stream.set_nonblocking(false);
                let guard = ActiveConnGuard {
                    state: Arc::clone(&state),
                    authenticated: false,
                };
                thread::spawn(move || handle_connection(stream, guard));
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                if let Some(limit) = idle_limit {
                    if state.active_conns.load(Ordering::Acquire) == 0
                        && state.idle_elapsed() >= limit
                    {
                        break;
                    }
                }
                thread::sleep(Duration::from_millis(25));
            }
            Err(e) => {
                eprintln!("switchblade-picker-helper: accept error: {e}");
                thread::sleep(Duration::from_millis(50));
            }
        }
    }
    Ok(())
}

fn run_cli(args: &[String]) -> Result<(), String> {
    let Some(cmd) = args.first().map(String::as_str) else {
        return Err(
            "usage: switchblade-picker-helper <provision-secrets|install-plugin|uninstall-plugin|serve> ..."
                .to_string(),
        );
    };
    let rest = &args[1..];
    match cmd {
        "--version" | "-V" => {
            println!("switchblade-picker-helper {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        "--help" | "-h" => {
            println!(
                "usage: switchblade-picker-helper <provision-secrets|install-plugin|uninstall-plugin|serve> [options]"
            );
            Ok(())
        }
        "provision-secrets" => {
            let mut token_file = None::<PathBuf>;
            let mut secrets_file = None::<PathBuf>;
            let mut secret_key = "token".to_string();
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--token-file" => {
                        token_file = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--token-file requires value")?,
                        ));
                        i += 2;
                    }
                    "--secrets-file" => {
                        secrets_file = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--secrets-file requires value")?,
                        ));
                        i += 2;
                    }
                    "--secret-key" => {
                        secret_key = rest
                            .get(i + 1)
                            .ok_or("--secret-key requires value")?
                            .clone();
                        i += 2;
                    }
                    other => return Err(format!("unknown option: {other}")),
                }
            }
            secrets::provision_secrets(
                &token_file.ok_or("--token-file is required")?,
                &secrets_file.ok_or("--secrets-file is required")?,
                &secret_key,
            )
        }
        "install-plugin" => {
            let mut manifest = None::<PathBuf>;
            let mut wasm = None::<PathBuf>;
            let mut dest = None::<PathBuf>;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--manifest" => {
                        manifest = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--manifest requires value")?,
                        ));
                        i += 2;
                    }
                    "--wasm" => {
                        wasm = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--wasm requires value")?,
                        ));
                        i += 2;
                    }
                    "--dest" => {
                        dest = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--dest requires value")?,
                        ));
                        i += 2;
                    }
                    other => return Err(format!("unknown option: {other}")),
                }
            }
            secrets::install_plugin(
                &manifest.ok_or("--manifest is required")?,
                &wasm.ok_or("--wasm is required")?,
                &dest.ok_or("--dest is required")?,
            )
        }
        "uninstall-plugin" => {
            let mut dest = None::<PathBuf>;
            let mut secrets_file = None::<PathBuf>;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--dest" => {
                        dest = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--dest requires value")?,
                        ));
                        i += 2;
                    }
                    "--secrets-file" => {
                        secrets_file = Some(PathBuf::from(
                            rest.get(i + 1).ok_or("--secrets-file requires value")?,
                        ));
                        i += 2;
                    }
                    other => return Err(format!("unknown option: {other}")),
                }
            }
            secrets::uninstall_plugin(
                &dest.ok_or("--dest is required")?,
                &secrets_file.ok_or("--secrets-file is required")?,
            )
        }
        "serve" => serve(rest),
        other => Err(format!("unknown subcommand: {other}")),
    }
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if let Err(err) = run_cli(&args) {
        eprintln!("switchblade-picker-helper: {err}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ct_eq_matches_and_rejects() {
        assert!(ct_eq(b"secret", b"secret"));
        assert!(!ct_eq(b"secret", b"secreT"));
        assert!(!ct_eq(b"secret", b"short"));
    }

    #[test]
    fn build_run_argv_substitutes_or_appends() {
        let with_placeholder = vec!["cmd".into(), "--id".into(), "{id}".into()];
        assert_eq!(
            build_run_argv(&with_placeholder, "a;rm -rf /").unwrap(),
            vec!["cmd", "--id", "a;rm -rf /"]
        );
        let without_placeholder = vec!["cmd".into(), "--focus".into()];
        assert_eq!(
            build_run_argv(&without_placeholder, "42").unwrap(),
            vec!["cmd", "--focus", "42"]
        );
    }

    #[test]
    fn normalize_items_assigns_safe_handles_and_deduplicates() {
        let raw = json::parse(
            r#"[{"id":"a\u202Eb","title":"Bidi"},{"id":"ab","title":"Plain"},{"id":"ab","title":"Dup"},{"id":"","title":"Empty"}]"#,
        )
        .unwrap();
        let (val, handles) = normalize_items(&raw, "Default", "Search").unwrap();
        assert_eq!(handles.len(), 2);
        assert_eq!(handles.get("i0").map(String::as_str), Some("a\u{202E}b"));
        assert_eq!(handles.get("i1").map(String::as_str), Some("ab"));
        let items = val.get("items").and_then(JsonValue::as_array).unwrap();
        assert_eq!(items.len(), 2);
        assert_eq!(items[0].get("id").and_then(JsonValue::as_str), Some("i0"));
        assert_eq!(items[1].get("id").and_then(JsonValue::as_str), Some("i1"));
        assert_eq!(
            items[0].get("action_title").and_then(JsonValue::as_str),
            Some("Select")
        );
    }

    #[test]
    fn parse_picker_route_handles_valid_and_invalid() {
        assert_eq!(
            parse_picker_route("/pickers/windows/items?arg=1"),
            Some(("windows".to_string(), "items"))
        );
        assert_eq!(
            parse_picker_route("/pickers/windows/run"),
            Some(("windows".to_string(), "run"))
        );
        assert_eq!(parse_picker_route("/other/windows/items"), None);
        assert_eq!(parse_picker_route("/pickers/windows"), None);
    }

    #[test]
    fn out_of_order_generation_cannot_overwrite_newer_snapshot() {
        let state = SharedState {
            pickers: HashMap::new(),
            token: "0".repeat(64),
            allowed_host: "127.0.0.1:47391".to_string(),
            state_file: None,
            snapshots: Mutex::new(HashMap::new()),
            next_gen: Mutex::new(HashMap::new()),
            active_conns: AtomicUsize::new(0),
            last_activity: Mutex::new(Instant::now()),
        };
        let gen1 = state.begin_list_generation("p");
        let gen2 = state.begin_list_generation("p");
        assert!(state.commit_snapshot("p", gen2, HashMap::from([("i0".into(), "new".into())])));
        assert!(!state.commit_snapshot("p", gen1, HashMap::from([("i0".into(), "old".into())])));
        assert_eq!(state.resolve_handle("p", "i0").as_deref(), Some("new"));
    }
}
