//! Switchblade PluginKv CBOR secret-store provisioning and regular-file plugin install.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const O_NOFOLLOW: i32 = 0x20000; // Linux O_NOFOLLOW
const LOCK_EX: i32 = 2;
const MANAGED_MARKER_FILE: &str = ".switchblade-picker-managed";
const MANAGED_SECRET_KEY: &str = "managed_by";
const MANAGED_SECRET_VALUE: &[u8] = b"switchblade-picker";

extern "C" {
    fn flock(fd: i32, operation: i32) -> i32;
    fn geteuid() -> u32;
}

fn cbor_encode_head(out: &mut Vec<u8>, major: u8, n: u64) {
    let tag = major << 5;
    if n < 24 {
        out.push(tag | (n as u8));
    } else if n <= 0xff {
        out.push(tag | 24);
        out.push(n as u8);
    } else if n <= 0xffff {
        out.push(tag | 25);
        out.extend_from_slice(&(n as u16).to_be_bytes());
    } else if n <= 0xffff_ffff {
        out.push(tag | 26);
        out.extend_from_slice(&(n as u32).to_be_bytes());
    } else {
        out.push(tag | 27);
        out.extend_from_slice(&n.to_be_bytes());
    }
}

pub fn hex_encode(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

/// Encode Switchblade's `PluginKv` CBOR format as lowercase hex.
pub fn encode_plugin_kv_hex(entries: &[(&str, &[u8])], rev: u64) -> String {
    let mut sorted: Vec<(&str, &[u8])> = entries.to_vec();
    sorted.sort_by(|a, b| a.0.as_bytes().cmp(b.0.as_bytes()));

    let mut buf = Vec::with_capacity(96);
    cbor_encode_head(&mut buf, 5, 2); // map(2)
    cbor_encode_head(&mut buf, 3, 1);
    buf.push(b'r');
    cbor_encode_head(&mut buf, 0, rev);
    cbor_encode_head(&mut buf, 3, 1);
    buf.push(b'e');
    cbor_encode_head(&mut buf, 4, sorted.len() as u64);
    for (key, value) in sorted {
        cbor_encode_head(&mut buf, 4, 2);
        cbor_encode_head(&mut buf, 3, key.len() as u64);
        buf.extend_from_slice(key.as_bytes());
        cbor_encode_head(&mut buf, 2, value.len() as u64);
        buf.extend_from_slice(value);
    }
    hex_encode(&buf)
}

pub fn is_valid_token(token: &str) -> bool {
    token.len() == 64
        && token
            .bytes()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn generate_token_hex() -> Result<String, String> {
    let mut bytes = [0u8; 32];
    let mut f = File::open("/dev/urandom").map_err(|e| format!("open /dev/urandom: {e}"))?;
    f.read_exact(&mut bytes)
        .map_err(|e| format!("read /dev/urandom: {e}"))?;
    Ok(hex_encode(&bytes))
}

fn current_euid() -> u32 {
    // SAFETY: geteuid() has no preconditions and never fails.
    unsafe { geteuid() }
}

/// Open an existing private regular file with `O_NOFOLLOW` and validate via `fstat`.
pub fn read_private_regular_text(path: &Path) -> Result<Option<(String, u32)>, String> {
    let file = match OpenOptions::new()
        .read(true)
        .custom_flags(O_NOFOLLOW)
        .open(path)
    {
        Ok(f) => f,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(format!("open {} (O_NOFOLLOW): {e}", path.display())),
    };
    let meta = file
        .metadata()
        .map_err(|e| format!("fstat {}: {e}", path.display()))?;
    if !meta.file_type().is_file() {
        return Err(format!("expected regular file: {}", path.display()));
    }
    if meta.uid() != current_euid() {
        return Err(format!("file not owned by current user: {}", path.display()));
    }
    if meta.nlink() != 1 {
        return Err(format!("refusing hard-linked private file: {}", path.display()));
    }
    let mode = meta.permissions().mode() & 0o777;
    let mut text = String::new();
    let mut limited = file.take(1024 * 1024);
    limited
        .read_to_string(&mut text)
        .map_err(|e| format!("read {}: {e}", path.display()))?;
    Ok(Some((text, mode)))
}

fn unique_tmp_path(target: &Path) -> PathBuf {
    let parent = target.parent().unwrap_or_else(|| Path::new("."));
    let name = target
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("file");
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    parent.join(format!(".{name}.{}.{nanos}.tmp", std::process::id()))
}

pub fn atomic_write_private(path: &Path, content: &[u8], mode: u32) -> Result<(), String> {
    if let Ok(meta) = fs::symlink_metadata(path) {
        if meta.file_type().is_symlink() {
            return Err(format!("refusing to overwrite symlink: {}", path.display()));
        }
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
    }
    let tmp = unique_tmp_path(path);
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(mode)
        .open(&tmp)
        .map_err(|e| format!("create temp file {}: {e}", tmp.display()))?;
    let write_res = (|| -> std::io::Result<()> {
        file.set_permissions(fs::Permissions::from_mode(mode))?;
        file.write_all(content)?;
        file.sync_all()?;
        Ok(())
    })();
    drop(file);
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp);
        return Err(format!("write {}: {e}", path.display()));
    }
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("rename {}: {e}", path.display()));
    }
    Ok(())
}

fn acquire_lock(lock_path: &Path) -> Result<File, String> {
    if let Some(parent) = lock_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
    }
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .open(lock_path)
        .map_err(|e| format!("open lock {}: {e}", lock_path.display()))?;
    // SAFETY: valid file descriptor owned by `file`.
    let rc = unsafe { flock(file.as_raw_fd(), LOCK_EX) };
    if rc != 0 {
        return Err(format!(
            "flock {}: {}",
            lock_path.display(),
            std::io::Error::last_os_error()
        ));
    }
    Ok(file)
}

fn secrets_store_is_managed(raw_hex: &str) -> bool {
    if raw_hex.trim().is_empty() {
        return true;
    }
    // Our managed CBOR hex always includes the entry ["managed_by", b"switchblade-picker"].
    let marker = {
        let mut buf = Vec::new();
        cbor_encode_head(&mut buf, 4, 2);
        cbor_encode_head(&mut buf, 3, MANAGED_SECRET_KEY.len() as u64);
        buf.extend_from_slice(MANAGED_SECRET_KEY.as_bytes());
        cbor_encode_head(&mut buf, 2, MANAGED_SECRET_VALUE.len() as u64);
        buf.extend_from_slice(MANAGED_SECRET_VALUE);
        hex_encode(&buf)
    };
    raw_hex.contains(&marker)
}

pub fn provision_secrets(
    token_file: &Path,
    secrets_file: &Path,
    secret_key: &str,
) -> Result<(), String> {
    let lock_path = token_file.with_extension("lock");
    let _lock = acquire_lock(&lock_path)?;

    // Refuse to clobber an existing unmanaged plugin secret store.
    if let Some((existing_secrets, _mode)) = read_private_regular_text(secrets_file)? {
        if !secrets_store_is_managed(&existing_secrets) {
            return Err(format!(
                "refusing to overwrite unmanaged secret store: {}",
                secrets_file.display()
            ));
        }
    }

    let existing = read_private_regular_text(token_file)?;
    let token = match existing {
        Some((text, mode)) if (mode & 0o077) == 0 && is_valid_token(text.trim()) => {
            text.trim().to_string()
        }
        _ => {
            // Missing, malformed, or overly permissive token: rotate to a fresh 256-bit token.
            let fresh = generate_token_hex()?;
            atomic_write_private(token_file, format!("{fresh}\n").as_bytes(), 0o600)?;
            fresh
        }
    };

    let encoded = encode_plugin_kv_hex(
        &[
            (MANAGED_SECRET_KEY, MANAGED_SECRET_VALUE),
            (secret_key, token.as_bytes()),
        ],
        1,
    );
    let current = read_private_regular_text(secrets_file)?;
    match current {
        Some((ref text, mode)) if text == &encoded && mode == 0o600 => {}
        _ => atomic_write_private(secrets_file, encoded.as_bytes(), 0o600)?,
    }
    Ok(())
}

fn dir_is_nonempty(dir: &Path) -> Result<bool, String> {
    let mut entries = fs::read_dir(dir).map_err(|e| format!("readdir {}: {e}", dir.display()))?;
    Ok(entries.next().is_some())
}

fn install_regular_file(src: &Path, dest: &Path, mode: u32) -> Result<(), String> {
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
    }
    let data = fs::read(src).map_err(|e| format!("read {}: {e}", src.display()))?;
    let tmp = unique_tmp_path(dest);
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(mode)
        .open(&tmp)
        .map_err(|e| format!("create temp file {}: {e}", tmp.display()))?;
    let write_res = (|| -> std::io::Result<()> {
        file.set_permissions(fs::Permissions::from_mode(mode))?;
        file.write_all(&data)?;
        file.sync_all()?;
        Ok(())
    })();
    drop(file);
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp);
        return Err(format!("write {}: {e}", dest.display()));
    }
    if let Err(e) = fs::rename(&tmp, dest) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("rename {}: {e}", dest.display()));
    }
    Ok(())
}

pub fn install_plugin(manifest: &Path, wasm: &Path, dest_dir: &Path) -> Result<(), String> {
    let marker_path = dest_dir.join(MANAGED_MARKER_FILE);
    match fs::symlink_metadata(dest_dir) {
        Ok(meta) => {
            if meta.file_type().is_symlink() {
                return Err(format!(
                    "refusing to overwrite symlinked extension directory: {}",
                    dest_dir.display()
                ));
            }
            if !meta.file_type().is_dir() {
                return Err(format!(
                    "expected directory for extension destination: {}",
                    dest_dir.display()
                ));
            }
            if dir_is_nonempty(dest_dir)? && !marker_path.is_file() {
                return Err(format!(
                    "refusing to overwrite unmanaged extension directory: {}",
                    dest_dir.display()
                ));
            }
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            fs::create_dir_all(dest_dir)
                .map_err(|e| format!("mkdir {}: {e}", dest_dir.display()))?;
        }
        Err(e) => return Err(format!("stat {}: {e}", dest_dir.display())),
    }

    atomic_write_private(&marker_path, b"managed-by=switchblade-picker\n", 0o644)?;
    install_regular_file(manifest, &dest_dir.join("switchblade.toml"), 0o644)?;
    install_regular_file(wasm, &dest_dir.join("plugin.wasm"), 0o644)?;
    Ok(())
}

pub fn uninstall_plugin(dest_dir: &Path, secrets_file: &Path) -> Result<(), String> {
    let marker_path = dest_dir.join(MANAGED_MARKER_FILE);
    if marker_path.is_file() {
        for name in ["switchblade.toml", "plugin.wasm", MANAGED_MARKER_FILE] {
            let p = dest_dir.join(name);
            if p.exists() || fs::symlink_metadata(&p).is_ok() {
                let _ = fs::remove_file(&p);
            }
        }
        let _ = fs::remove_dir(dest_dir);
    }

    if let Some((existing_secrets, _)) = read_private_regular_text(secrets_file)? {
        if secrets_store_is_managed(&existing_secrets) {
            let _ = fs::remove_file(secrets_file);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    #[test]
    fn encodes_expected_plugin_kv_cbor_hex() {
        // map(2) { "r": 1, "e": [["token", h'616263']] }
        let hex = encode_plugin_kv_hex(&[("token", b"abc")], 1);
        assert_eq!(hex, "a26172016165818265746f6b656e43616263");
    }

    #[test]
    fn provision_secrets_refuses_unmanaged_store_and_rotates_bad_token() {
        let dir = std::env::temp_dir().join(format!("sb-sec-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();

        let token_file = dir.join("token");
        let secrets_file = dir.join("plugin-picker.secrets");

        // Unmanaged existing secret store must be refused.
        let other_store = encode_plugin_kv_hex(&[("api_key", b"supersecret")], 1);
        atomic_write_private(&secrets_file, other_store.as_bytes(), 0o600).unwrap();
        assert!(provision_secrets(&token_file, &secrets_file, "token").is_err());
        assert_eq!(fs::read_to_string(&secrets_file).unwrap(), other_store);
        fs::remove_file(&secrets_file).unwrap();

        // World-readable or weak existing token is rotated to a valid 64-hex 0600 token.
        fs::write(&token_file, "weak-token\n").unwrap();
        fs::set_permissions(&token_file, fs::Permissions::from_mode(0o644)).unwrap();
        provision_secrets(&token_file, &secrets_file, "token").unwrap();

        let mode_tok = fs::metadata(&token_file).unwrap().permissions().mode() & 0o777;
        let mode_sec = fs::metadata(&secrets_file).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode_tok, 0o600);
        assert_eq!(mode_sec, 0o600);

        let first_token = fs::read_to_string(&token_file).unwrap();
        assert!(is_valid_token(first_token.trim()));

        // Idempotent on second run.
        provision_secrets(&token_file, &secrets_file, "token").unwrap();
        assert_eq!(fs::read_to_string(&token_file).unwrap(), first_token);

        // Symlinked token file is refused.
        let bad_link = dir.join("symlink-token");
        symlink(&token_file, &bad_link).unwrap();
        assert!(provision_secrets(&bad_link, &secrets_file, "token").is_err());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn install_plugin_refuses_unmanaged_dir_and_handles_managed_lifecycle() {
        let dir = std::env::temp_dir().join(format!("sb-inst-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("src")).unwrap();
        fs::create_dir_all(dir.join("unmanaged")).unwrap();

        let src_manifest = dir.join("src/switchblade.toml");
        let src_wasm = dir.join("src/plugin.wasm");
        fs::write(&src_manifest, "schema = 2\n").unwrap();
        fs::write(&src_wasm, b"\0asm\x01\0\0\0").unwrap();

        // Non-empty directory without marker is refused.
        fs::write(dir.join("unmanaged/other.toml"), "other").unwrap();
        assert!(install_plugin(&src_manifest, &src_wasm, &dir.join("unmanaged")).is_err());

        // Symlinked destination directory is refused.
        symlink(dir.join("unmanaged"), dir.join("link-dest")).unwrap();
        assert!(install_plugin(&src_manifest, &src_wasm, &dir.join("link-dest")).is_err());

        // Fresh destination installs cleanly with marker.
        let dest = dir.join("managed");
        install_plugin(&src_manifest, &src_wasm, &dest).unwrap();
        assert!(dest.join(MANAGED_MARKER_FILE).is_file());
        assert!(fs::symlink_metadata(dest.join("switchblade.toml"))
            .unwrap()
            .file_type()
            .is_file());

        // Replaces symlinks inside an already-managed directory.
        fs::remove_file(dest.join("plugin.wasm")).unwrap();
        symlink("/dev/null", dest.join("plugin.wasm")).unwrap();
        install_plugin(&src_manifest, &src_wasm, &dest).unwrap();
        assert!(fs::symlink_metadata(dest.join("plugin.wasm"))
            .unwrap()
            .file_type()
            .is_file());

        // Uninstall removes managed files and managed secret store.
        let secrets_file = dir.join("plugin-picker.secrets");
        let token_file = dir.join("token");
        provision_secrets(&token_file, &secrets_file, "token").unwrap();
        uninstall_plugin(&dest, &secrets_file).unwrap();
        assert!(!dest.exists());
        assert!(!secrets_file.exists());

        let _ = fs::remove_dir_all(&dir);
    }
}
