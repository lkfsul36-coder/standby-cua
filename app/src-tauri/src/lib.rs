//! standby-cua Tauri GUI backend.
//! Reads/writes the SAME state files as the Rust server (rust/src/main.rs)
//! and legacy Python/PowerShell: agents.json, pairing.json, queue.json,
//! tunnel.json, config.json, approval-request.json, cua-audit.log.
//! Locked by default; approval is explicit, default No, 90s auto-decline
//! is enforced in the invite UI and re-checked here by request age.
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};


// No console window may flash on Windows: GUI subsystem for us
// (main.rs windows_subsystem) + CREATE_NO_WINDOW for child console
// tools like cloudflared.
fn hide_console(cmd: &mut std::process::Command) {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    #[cfg(not(target_os = "windows"))]
    { let _ = cmd; }
}
fn home() -> PathBuf {
    if let Ok(h) = std::env::var("CUA_HOME") { return PathBuf::from(h); }
    let h = std::env::var("HOME").unwrap_or_else(|_| ".".into());
    #[cfg(target_os = "macos")]
    { return PathBuf::from(h).join("Library/Application Support/standby-cua"); }
    #[cfg(target_os = "windows")]
    { let la = std::env::var("LOCALAPPDATA").unwrap_or(h); return PathBuf::from(la).join("standby-cua"); }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    { let x = std::env::var("XDG_DATA_HOME").unwrap_or_else(|_| format!("{h}/.local/share")); PathBuf::from(x).join("standby-cua") }
}
fn now_s() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0) }
fn iso(epoch: i64) -> String {
    let (days, secs) = (epoch.div_euclid(86400), epoch.rem_euclid(86400));
    let z = days + 719468; let era = z.div_euclid(146097); let doe = z.rem_euclid(146097);
    let yoe = (doe - doe/1460 + doe/36524 - doe/146096) / 365;
    let y = yoe + era*400; let doy = doe - (365*yoe + yoe/4 - yoe/100);
    let mp = (5*doy + 2)/153; let d = doy - (153*mp+2)/5 + 1;
    let m = if mp < 10 { mp+3 } else { mp-9 }; let y = if m <= 2 { y+1 } else { y };
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}+00:00", secs/3600, secs%3600/60, secs%60)
}
fn parse_iso(s: &str) -> Option<i64> {
    let b: Vec<i64> = s.split(|c: char| !c.is_ascii_digit()).filter(|x| !x.is_empty()).filter_map(|x| x.parse().ok()).collect();
    if b.len() < 6 { return None; }
    let (mut y, m, d) = (b[0], b[1], b[2]); if m <= 2 { y -= 1; }
    let era = y.div_euclid(400); let yoe = y.rem_euclid(400);
    let mp = if m > 2 { m-3 } else { m+9 };
    let doy = (153*mp+2)/5 + d - 1; let doe = yoe*365 + yoe/4 - yoe/100 + doy;
    Some((era*146097 + doe - 719468)*86400 + b[3]*3600 + b[4]*60 + b[5])
}
fn sha(t: &str) -> String { Sha256::digest(t.as_bytes()).iter().map(|b| format!("{b:02x}")).collect() }
fn read_json(name: &str, def: Value) -> Value {
    fs::read_to_string(home().join(name)).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or(def)
}
fn write_json(name: &str, v: &Value) {
    let _ = fs::create_dir_all(home());
    let p = home().join(name); let tmp = p.with_extension(format!("tmp{}", std::process::id())); // unique tmp: GUI+server write same files, shared tmp raced the rename
    if fs::write(&tmp, serde_json::to_string_pretty(v).unwrap_or_default()).is_ok() { let _ = fs::rename(&tmp, &p); }
}
fn agents() -> Vec<Value> { read_json("agents.json", json!([])).as_array().cloned().unwrap_or_default() }
fn approved(a: &Value) -> bool {
    a["approvalMode"] == "forever" || a["approvedUntil"].as_str().and_then(parse_iso).map(|t| t > now_s()).unwrap_or(false)
}
fn audit(tool: &str, note: &str) {
    let _ = fs::create_dir_all(home());
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(home().join("cua-audit.log")) {
        let _ = writeln!(f, "{} {tool} gui {note}", iso(now_s()));
    }
}
fn revoke(id: &str) {
    let mut list = agents();
    for a in &mut list { if a["id"] == id { a["approvalMode"] = json!("none"); a["approvedUntil"] = Value::Null; } }
    write_json("agents.json", &json!(list));
    let q: Vec<Value> = read_json("queue.json", json!([])).as_array().cloned().unwrap_or_default()
        .into_iter().filter(|e| e["agentId"] != id).collect();
    write_json("queue.json", &json!(q));
    write_json("control.json", &json!({"active": false}));
    write_json("pause.json", &json!({"paused": false}));
}

#[tauri::command]
fn get_state() -> Value {
    let list = agents();
    let queue: Vec<Value> = read_json("queue.json", json!([])).as_array().cloned().unwrap_or_default();
    let controller = queue.iter().find_map(|e| {
        let id = e["agentId"].as_str().unwrap_or("");
        list.iter().any(|a| a["id"] == id && approved(a) && a["mode"] != "guide").then(|| id.to_string())
    });
    let t = read_json("tunnel.json", Value::Null);
    let pending_raw = read_json("approval-request.json", Value::Null);
    // Stale requests (>90s) are dead: default No.
    let pending = if pending_raw.is_null() { Value::Null } else {
        let age = now_s() - pending_raw["requested"].as_str().and_then(parse_iso).unwrap_or(0);
        if age > 90 { write_json("approval-request.json", &json!({})); Value::Null } else { pending_raw }
    };
    let telegram_configured = { let c=read_json("telegram.json",json!({})); !c["botToken"].as_str().unwrap_or("").is_empty() && !c["chatId"].as_str().unwrap_or("").is_empty() };
    let update_status = read_json("update.json", json!({"status":"idle","progress":null,"message":null,"version":null}));
    json!({
        "version": env!("CARGO_PKG_VERSION"),
        "agents": list.iter().map(|a| json!({
            "id": a["id"], "name": a["name"],
            "mode": if a["mode"] == "guide" { "guide" } else { "control" },
            "approved": approved(a), "approvalMode": a["approvalMode"],
            "approvedUntil": a["approvedUntil"],
        })).collect::<Vec<_>>(),
        "controller": controller,
        "queue": queue.iter().filter_map(|e| e["agentId"].as_str().map(String::from)).collect::<Vec<_>>(),
        "tunnel": if t.is_null() { json!({"mode":"none","url":null,"stable":false,"status":"idle","message":null,"progress":null}) }
                  else { json!({"mode":t["mode"],"url":t["url"],"stable":t["mode"]=="named",
                      // Legacy tunnel.json had no status: never claim connected unverified.
                      "status": t["status"].as_str().unwrap_or(if t["url"].is_null() {"idle"} else {"unknown"}),
                      "message": t["message"], "progress": t["progress"]}) },
        "reduceAnimations": read_json("config.json", json!({}))["reduceAnimations"] == true,
        "tunnelChoice": read_json("config.json", json!({}))["tunnelChoice"],
        "firstRunDone": read_json("config.json", json!({}))["firstRunDone"] == true,
        "autoCheckUpdates": read_json("config.json", json!({}))["autoCheckUpdates"] != false,
        "soundNotifications": read_json("config.json", json!({}))["soundNotifications"] != false,
        "updateStatus": update_status,
        "telegramConfigured": telegram_configured,
        "pending": if pending.is_null() || pending["agentId"].is_null() { Value::Null } else { pending },
    })
}

#[tauri::command]
fn pair_code() -> String {
    // Same scheme as server: salted hash, 10 min, one-time, 5 wrong attempts.
    let seed = format!("{}-{}", now_s(), std::process::id());
    let h = sha(&seed);
    let code = format!("{:06}", u32::from_str_radix(&h[..6], 16).unwrap_or(0) % 1_000_000);
    let salt = &h[6..22];
    write_json("pairing.json", &json!({"salt": salt, "codeHash": sha(&format!("{salt}:{code}")),
        "expires": iso(now_s() + 600), "attempts": 0}));
    audit("pair-code", "generated in GUI");
    code
}

#[tauri::command]
fn decide_approval(id: String, accept: bool, mode: String, minutes: i64) {
    write_json("approval-request.json", &json!({}));
    // Wake a session_request waiting in the server (approval_dialog).
    write_json("approval-decision.json", &json!({"agentId": id,
        "choice": if accept { json!(if minutes <= 0 { json!("forever") } else { json!(minutes) }) } else { Value::Null },
        "mode": mode}));
    if !accept { audit("approval", &format!("declined {id}")); return; }
    let mut list = agents();
    for a in &mut list { if a["id"] == id {
        a["mode"] = json!(if mode == "guide" { "guide" } else { "control" });
        if minutes <= 0 { a["approvalMode"] = json!("forever"); a["approvedUntil"] = Value::Null; }
        else { a["approvalMode"] = json!("duration"); a["approvedUntil"] = json!(iso(now_s() + minutes * 60)); }
    }}
    write_json("agents.json", &json!(list));
    if mode != "guide" {
        let mut q: Vec<Value> = read_json("queue.json", json!([])).as_array().cloned().unwrap_or_default()
            .into_iter().filter(|e| e["agentId"] != id).collect();
        q.push(json!({"agentId": id, "since": iso(now_s())}));
        write_json("queue.json", &json!(q));
    }
    audit("approval", &format!("accepted {id} mode={mode} minutes={minutes}"));
}

#[tauri::command]
fn lock_all() { for a in agents() { revoke(a["id"].as_str().unwrap_or("")); } audit("lock-all", ""); }
#[tauri::command]
fn revoke_agent(id: String) { revoke(&id); audit("revoke", &id); }
#[tauri::command]
fn remove_agent(id: String) {
    revoke(&id);
    let list: Vec<Value> = agents().into_iter().filter(|a| a["id"] != id).collect();
    write_json("agents.json", &json!(list)); audit("remove", &id);
}
#[tauri::command]
fn rename_agent(id: String, name: String) {
    let mut list = agents();
    let base: String = name.trim().chars().take(60).collect();
    if base.is_empty() { return; }
    let taken: Vec<String> = list.iter().filter(|a| a["id"] != id)
        .filter_map(|a| a["name"].as_str().map(String::from)).collect();
    let mut final_name = base.clone(); let mut n = 2;
    while taken.contains(&final_name) { final_name = format!("{base} {n}"); n += 1; }
    for a in &mut list { if a["id"] == id { a["name"] = json!(final_name); } }
    write_json("agents.json", &json!(list));
}
#[tauri::command]
fn set_mode(id: String, mode: String) {
    let mut list = agents();
    for a in &mut list { if a["id"] == id { a["mode"] = json!(if mode == "guide" { "guide" } else { "control" }); } }
    write_json("agents.json", &json!(list));
}
#[tauri::command]
fn set_reduce_animations(on: bool) {
    let mut cfg = read_json("config.json", json!({})); cfg["reduceAnimations"] = json!(on);
    write_json("config.json", &cfg);
}
#[tauri::command]
fn set_tunnel_choice(choice: String) {
    // Mark down Try (quick) vs Long-term (named) from the first-start guide.
    let mut cfg = read_json("config.json", json!({}));
    cfg["tunnelChoice"] = json!(choice); cfg["firstRunDone"] = json!(true);
    write_json("config.json", &cfg); audit("tunnel-choice", &choice);
}


// Tunnel status is explicit so the GUI never guesses: downloading
// (only while cloudflared really downloads, with progress) -> starting
// -> connected (only after cloudflared logs "Registered tunnel
// connection") or error (with the real reason).
fn set_tunnel(mode: &str, url: Option<&str>, status: &str, message: &str, progress: Option<u64>) {
    write_json("tunnel.json", &json!({"mode":mode,"url":url,"status":status,
        "message":message,"progress":progress,"started":iso(now_s())}));
}
fn update_tunnel(patch: Value) {
    let mut t = read_json("tunnel.json", json!({}));
    if !t.is_object() { t = json!({}); }
    if let (Some(obj), Some(p)) = (t.as_object_mut(), patch.as_object()) {
        for (k, v) in p { obj.insert(k.clone(), v.clone()); }
    }
    write_json("tunnel.json", &t);
}
fn watch_tunnel(mut child: std::process::Child, mode: &'static str, mut url: Option<String>) {
    std::thread::spawn(move || {
        let mut connected = false;
        if let Some(stderr) = child.stderr.take() {
            for line in BufReader::new(stderr).lines().map_while(Result::ok) {
                if mode == "quick" && url.is_none() {
                    if let Some(i) = line.find("https://") {
                        let u: String = line[i..].chars().take_while(|c| c.is_ascii_alphanumeric() || "-.:/".contains(*c)).collect();
                        if u.contains(".trycloudflare.com") {
                            url = Some(u.clone());
                            if !connected {
                                update_tunnel(json!({"url":u,"status":"starting","message":"Tunnel URL ready — connecting to Cloudflare…","progress":null}));
                            }
                        }
                    }
                }
                if line.contains("Registered tunnel connection") && !connected {
                    connected = true;
                    update_tunnel(json!({"url":url.clone(),"status":"connected",
                        "message":"Connected ✓ Cloudflare registered this tunnel connection.","progress":null}));
                    audit("tunnel", &format!("{mode} connected (registered)"));
                }
            }
        }
        let _ = child.wait();
        // Process ended: say so plainly instead of leaving a stale URL.
        update_tunnel(json!({"status":"error","progress":null,
            "message": if connected { "Tunnel disconnected — cloudflared stopped. Start it again." }
                       else { "Tunnel failed to connect — cloudflared stopped before registering. Check hostname/token, then try again." }}));
        audit("tunnel", &format!("{mode} cloudflared exited connected={connected}"));
    });
}

// cloudflared is NOT assumed installed: Ethan hit "cloudflared not
// found" on a clean Windows PC. Find it beside the exe / in the app
// data dir / on PATH, otherwise download the official Cloudflare
// release into the app data dir automatically on tunnel start.
fn cf_name() -> &'static str { if cfg!(target_os = "windows") { "cloudflared.exe" } else { "cloudflared" } }
fn cf_works(path: &std::path::Path) -> bool {
    if !path.is_file() { return false; }
    let mut cmd = std::process::Command::new(path);
    cmd.arg("--version").stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
    hide_console(&mut cmd);
    cmd.status().map(|s| s.success()).unwrap_or(false)
}
fn cf_download_url() -> Result<String, String> {
    let arch = if cfg!(target_arch = "aarch64") { "arm64" } else { "amd64" };
    // No windows-arm64 asset upstream; amd64 runs under emulation.
    let asset = if cfg!(target_os = "windows") { "cloudflared-windows-amd64.exe".to_string() }
        else if cfg!(target_os = "macos") { format!("cloudflared-darwin-{arch}.tgz") }
        else { format!("cloudflared-linux-{arch}") };
    Ok(format!("https://github.com/cloudflare/cloudflared/releases/latest/download/{asset}"))
}
fn ensure_cloudflared(mode: &str, url: Option<&str>) -> Result<PathBuf, String> {
    // 1) Beside the exe (bundled/manual), 2) app data dir (downloaded
    // earlier), 3) PATH.
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let p = dir.join(cf_name());
            if cf_works(&p) { return Ok(p); }
        }
    }
    let dest = home().join(cf_name());
    if cf_works(&dest) { return Ok(dest); }
    if let Some(paths) = std::env::var_os("PATH") {
        for dir in std::env::split_paths(&paths) {
            let p = dir.join(cf_name());
            if cf_works(&p) { return Ok(p); }
        }
    }
    // 4) Download official release. curl.exe ships with Windows 10+;
    // no console window (CREATE_NO_WINDOW via hide_console).
    let _ = fs::create_dir_all(home());
    let dl_url = cf_download_url()?;
    let tmp = home().join(format!(".cloudflared-download-{}", std::process::id()));
    let _ = fs::remove_file(&tmp);
    let curl = if cfg!(target_os = "windows") { "curl.exe" } else { "curl" };
    // Only now is a download really happening: show progress. If
    // cloudflared already existed we returned above and no progress
    // bar ever appears.
    set_tunnel(mode, url, "downloading", "Downloading cloudflared (one-time, ~56 MB)…", Some(0));
    // Total size for a real percentage (last Content-Length after redirects).
    let total: u64 = {
        let mut head = std::process::Command::new(curl);
        head.args(["-sI", "-L", "--max-time", "15"]).arg(&dl_url);
        hide_console(&mut head);
        head.output().ok().and_then(|o| {
            String::from_utf8_lossy(&o.stdout).lines()
                .filter_map(|l| l.to_ascii_lowercase().strip_prefix("content-length:").and_then(|v| v.trim().parse::<u64>().ok()))
                .last()
        }).unwrap_or(0)
    };
    let mut cmd = std::process::Command::new(curl);
    cmd.args(["-L", "--fail", "--retry", "2", "-o"]).arg(&tmp).arg(&dl_url)
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
    hide_console(&mut cmd);
    let mut child = cmd.spawn().map_err(|e| format!("downloading cloudflared failed: {e}"))?;
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break st,
            Ok(None) => {
                if total > 0 {
                    let got = fs::metadata(&tmp).map(|m| m.len()).unwrap_or(0);
                    let pct = ((got * 100) / total).min(99);
                    set_tunnel(mode, url, "downloading",
                        &format!("Downloading cloudflared (one-time)… {} / {} MB", got / 1_000_000, total / 1_000_000),
                        Some(pct));
                }
                std::thread::sleep(std::time::Duration::from_millis(300));
            }
            Err(e) => return Err(format!("downloading cloudflared failed: {e}")),
        }
    };
    if !status.success() {
        let _ = fs::remove_file(&tmp);
        return Err(format!("downloading cloudflared failed (curl exit {status}). Check your internet connection and try again."));
    }
    if cfg!(target_os = "macos") {
        // Asset is a .tgz containing the cloudflared binary.
        let mut tar = std::process::Command::new("tar");
        tar.arg("-xzf").arg(&tmp).arg("-C").arg(home());
        hide_console(&mut tar);
        let st = tar.status().map_err(|e| format!("extracting cloudflared failed: {e}"))?;
        let _ = fs::remove_file(&tmp);
        if !st.success() { return Err("extracting cloudflared failed".into()); }
    } else {
        let size = fs::metadata(&tmp).map(|m| m.len()).unwrap_or(0);
        if size < 1_000_000 {
            let _ = fs::remove_file(&tmp);
            return Err("downloading cloudflared failed (file too small). Check your internet connection and try again.".into());
        }
        let _ = fs::remove_file(&dest);
        fs::rename(&tmp, &dest).map_err(|e| format!("saving cloudflared failed: {e}"))?;
    }
    #[cfg(unix)]
    { use std::os::unix::fs::PermissionsExt; let _ = fs::set_permissions(&dest, fs::Permissions::from_mode(0o755)); }
    if !cf_works(&dest) {
        return Err("cloudflared was downloaded but did not run. Check antivirus/antimalware, then try again.".into());
    }
    audit("tunnel", "cloudflared downloaded automatically");
    set_tunnel(mode, url, "starting", "cloudflared downloaded ✓ Starting tunnel…", None);
    Ok(dest)
}

#[tauri::command]
async fn start_quick_tunnel() -> Result<(), String> {
    set_tunnel("quick", None, "starting", "Starting Quick Tunnel…", None);
    let cf = ensure_cloudflared("quick", None)
        .map_err(|e| { set_tunnel("quick", None, "error", &e, None); e })?;
    let mut cmd = std::process::Command::new(&cf);
    cmd.args(["tunnel", "--url", "http://127.0.0.1:18766"])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::piped());
    hide_console(&mut cmd);
    let child = cmd.spawn().map_err(|e| {
        let m = format!("starting cloudflared failed: {e}");
        set_tunnel("quick", None, "error", &m, None); m
    })?;
    set_tunnel("quick", None, "starting", "Starting Quick Tunnel — waiting for Cloudflare to register…", None);
    watch_tunnel(child, "quick", None);
    audit("tunnel", "quick started from GUI");
    Ok(())
}
#[tauri::command]
async fn save_named_tunnel(token: String, hostname: String) -> Result<(), String> {
    let token = token.trim().to_string();
    if token.is_empty() { return Err("paste the tunnel token first".into()); }
    let host = hostname.trim().trim_start_matches("https://").trim_start_matches("http://")
        .split('/').next().unwrap_or("").trim().to_string();
    if !host.contains('.') || host.contains(char::is_whitespace) {
        return Err("enter your hostname first, e.g. cua.your-domain.com".into());
    }
    let _ = fs::create_dir_all(home());
    fs::write(home().join("token.txt"), &token).map_err(|e| e.to_string())?;
    let url = format!("https://{host}");
    set_tunnel("named", Some(&url), "starting", "Starting Named Tunnel…", None);
    let cf = ensure_cloudflared("named", Some(&url))
        .map_err(|e| { set_tunnel("named", Some(&url), "error", &e, None); e })?;
    let mut cmd = std::process::Command::new(&cf);
    cmd.args(["tunnel", "run", "--token", &token])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::piped());
    hide_console(&mut cmd);
    let child = cmd.spawn().map_err(|e| {
        let m = format!("starting cloudflared failed: {e}");
        set_tunnel("named", Some(&url), "error", &m, None); m
    })?;
    // Not "connected" yet: watch_tunnel flips it only when Cloudflare
    // registers the connection, or to error if cloudflared exits.
    set_tunnel("named", Some(&url), "starting",
        "Starting Named Tunnel — waiting for Cloudflare to register…", None);
    watch_tunnel(child, "named", Some(url));
    audit("tunnel", "named started from GUI");
    Ok(())
}
#[tauri::command]
fn set_sound_notifications(on: bool) {
    let mut cfg = read_json("config.json", json!({})); cfg["soundNotifications"] = json!(on);
    write_json("config.json", &cfg);
    if on { play_sound("connected"); }
}
#[tauri::command]
fn set_auto_check_updates(on: bool) {
    let mut cfg = read_json("config.json", json!({})); cfg["autoCheckUpdates"] = json!(on);
    write_json("config.json", &cfg);
}
#[tauri::command]
fn set_telegram(bot_token: String, chat_id: String) -> Result<(), String> {
    if bot_token.trim().is_empty() && chat_id.trim().is_empty() { write_json("telegram.json",&json!({})); return Ok(()); }
    if bot_token.trim().is_empty() || chat_id.trim().is_empty() { return Err("Enter both bot token and chat ID".into()); }
    write_json("telegram.json",&json!({"botToken":bot_token.trim(),"chatId":chat_id.trim()}));
    audit("telegram","configured in GUI"); Ok(())
}
fn set_update_status(status: &str, progress: Option<u64>, message: &str, version: &str) {
    write_json("update.json", &json!({"status":status,"progress":progress,"message":message,"version":version}));
}
// Detached, hidden relaunch watchdog for silent updates. Waits for the
// setup.exe to appear and finish, then starts the GUI again if (and
// only if) it is not already running, retrying for a few minutes.
// No console window: CREATE_NO_WINDOW + -WindowStyle Hidden, and the
// GUI itself is a windows-subsystem binary. Logs to
// <home>/update-relaunch.log so a failed reopen is diagnosable.
#[cfg(target_os = "windows")]
fn spawn_relaunch_helper(setup_file: &std::path::Path) {
    let exe = std::env::current_exe().unwrap_or_default();
    let setup_name = setup_file.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let log = home().join("update-relaunch.log");
    let q = |p: &std::path::Path| p.display().to_string().replace('\'', "''");
    let script = format!(r#"$ErrorActionPreference='SilentlyContinue'
$exe='{exe}'; $setupName='{setup}'; $log='{log}'
function Log($m){{ Add-Content -LiteralPath $log -Value "$(Get-Date -Format o) $m" }}
Log 'relaunch helper started; waiting for installer to finish'
$start=Get-Date; $seen=$false
while(((Get-Date)-$start).TotalMinutes -lt 10){{
  $setup=@(Get-CimInstance Win32_Process | Where-Object {{ $_.Name -eq $setupName }})
  if($setup.Count -gt 0){{ $seen=$true }}
  elseif($seen){{ break }}
  elseif(((Get-Date)-$start).TotalSeconds -gt 90){{ Log 'installer never appeared; checking app anyway'; break }}
  Start-Sleep -Seconds 2
}}
Start-Sleep -Seconds 3
for($i=1; $i -le 5; $i++){{
  $running=@(Get-CimInstance Win32_Process | Where-Object {{ $_.ExecutablePath -eq $exe }})
  if($running.Count -gt 0){{ Log "app already running (pid $($running[0].ProcessId)); done"; exit 0 }}
  if(Test-Path -LiteralPath $exe){{ Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe); Log "relaunched app (attempt $i)" }}
  else{{ Log "exe not found yet: $exe" }}
  Start-Sleep -Seconds 8
}}
Log 'relaunch helper giving up after retries'
"#, exe = q(&exe), setup = setup_name.replace('\'', "''"), log = q(&log));
    let script_path = std::env::temp_dir().join("scu-relaunch.ps1");
    if fs::write(&script_path, script).is_err() { return; }
    let mut cmd = std::process::Command::new("powershell.exe");
    cmd.args(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
              "-ExecutionPolicy", "Bypass", "-File"])
        .arg(&script_path)
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
    {
        use std::os::windows::process::CommandExt;
        // CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP: hidden and
        // independent of this process, which is about to exit.
        cmd.creation_flags(0x0800_0000 | 0x0000_0200);
    }
    match cmd.spawn() {
        Ok(_) => audit("update", "relaunch helper spawned"),
        Err(e) => audit("update", &format!("relaunch helper failed to spawn: {e}")),
    }
}
#[cfg(not(target_os = "windows"))]
fn spawn_relaunch_helper(_setup_file: &std::path::Path) {}

// Is OUR cloudflared already running (e.g. orphaned by a GUI quit, so
// the tunnel never actually went down)? Match by our local port, our
// named-tunnel token (read inside PowerShell, never put on a command
// line here), or an exe path inside our data dir. Other apps'
// cloudflared processes must not block resuming ours.
fn our_cloudflared_running() -> bool {
    #[cfg(target_os = "windows")]
    {
        let home_q = home().display().to_string().replace('\'', "''");
        let script = format!(
            "$tok=''; if(Test-Path -LiteralPath '{home_q}\\token.txt'){{ $tok=(Get-Content -Raw -LiteralPath '{home_q}\\token.txt').Trim() }}; \
             $n=@(Get-CimInstance Win32_Process -Filter \"Name='cloudflared.exe'\" | Where-Object {{ \
               $_.CommandLine -match '127\\.0\\.0\\.1:18766' -or ($tok -and $_.CommandLine.Contains($tok)) \
               -or $_.ExecutablePath -like '{home_q}\\*' }}).Count; Write-Output $n");
        let mut cmd = std::process::Command::new("powershell.exe");
        cmd.args(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", &script])
            .stderr(std::process::Stdio::null());
        hide_console(&mut cmd);
        cmd.output().map(|o| String::from_utf8_lossy(&o.stdout).trim().parse::<u64>().unwrap_or(0) > 0)
            .unwrap_or(false)
    }
    #[cfg(not(target_os = "windows"))]
    {
        std::process::Command::new("pgrep").args(["-f", "cloudflared.*18766"])
            .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null())
            .status().map(|s| s.success()).unwrap_or(false)
    }
}

// After a silent update the installer kills the GUI, sidecar and
// cloudflared; reopening the GUI alone left the tunnel offline
// (Cloudflare 1033). On startup: clear any stale update status (it
// otherwise wedges the Update button on "Installing…" forever) and,
// if the tunnel was connected/starting when we last ran and our
// cloudflared is not still running, resume the same tunnel mode.
// Quick tunnels get a fresh trycloudflare URL (the old one died with
// the old cloudflared); named tunnels reconnect on the same hostname.
fn resume_after_restart() {
    let u = read_json("update.json", json!({}));
    if matches!(u["status"].as_str(), Some("downloading") | Some("installing")) {
        set_update_status("idle", None,
            &format!("Updated to v{} ✓", env!("CARGO_PKG_VERSION")),
            u["version"].as_str().unwrap_or(""));
        audit("update", &format!("startup after update; now v{}", env!("CARGO_PKG_VERSION")));
    }
    let t = read_json("tunnel.json", json!({}));
    let status = t["status"].as_str().unwrap_or("");
    let mode = t["mode"].as_str().unwrap_or("").to_string();
    if !matches!(status, "connected" | "starting" | "downloading") { return; }
    if !matches!(mode.as_str(), "quick" | "named") { return; }
    if our_cloudflared_running() {
        audit("tunnel", "startup: our cloudflared already running, not resuming a second one");
        return;
    }
    audit("tunnel", &format!("startup: resuming {mode} tunnel (was {status} before restart/update)"));
    if mode == "quick" {
        tauri::async_runtime::spawn(async { let _ = start_quick_tunnel().await; });
    } else {
        let token = fs::read_to_string(home().join("token.txt")).unwrap_or_default();
        let host = t["url"].as_str().unwrap_or("").to_string();
        if token.trim().is_empty() || host.is_empty() {
            set_tunnel("named", t["url"].as_str(), "error",
                "Tunnel was on before the restart but the saved token/hostname is missing. Start it again from the Tunnel page.", None);
            return;
        }
        tauri::async_runtime::spawn(async move { let _ = save_named_tunnel(token, host).await; });
    }
}
#[tauri::command]
async fn install_update(app: tauri::AppHandle, url: String, version: String) -> Result<(), String> {
    // One click in-app update (Ethan 2026-12-29): download the native
    // installer here with progress, then install it directly and
    // relaunch — no browser, no manual download/run. Only our own
    // GitHub release native setup.exe is ever fetched or executed.
    let ok = url.starts_with("https://github.com/lkfsul36-coder/standby-cua/releases/download/")
        && url.ends_with("_x64-setup.exe") && !url.contains(char::is_whitespace);
    if !ok { return Err("update URL not allowed".into()); }
    #[cfg(not(target_os = "windows"))]
    { let _ = &app; return Err("In-app update install is Windows-only for now; use the release page on this platform.".into()); }
    #[cfg(target_os = "windows")]
    {
        let ver = version.clone();
        let result = tauri::async_runtime::spawn_blocking(move || -> Result<PathBuf, String> {
            let dir = std::env::temp_dir().join("standby-cua-update");
            fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
            let file = dir.join(format!("standby-cua_{ver}_x64-setup.exe"));
            set_update_status("downloading", Some(0), &format!("Downloading v{ver}…"), &ver);
            let mut cmd = std::process::Command::new("curl.exe");
            cmd.args(["-L", "--fail", "--progress-bar", "-o"])
                .arg(&file).arg(&url)
                .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::piped());
            hide_console(&mut cmd);
            let mut child = cmd.spawn().map_err(|e| format!("starting download failed: {e}"))?;
            if let Some(err) = child.stderr.take() {
                let mut reader = BufReader::new(err);
                let mut buf = [0u8; 512]; let mut last = 0u64;
                use std::io::Read;
                loop {
                    match reader.read(&mut buf) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => {
                            let text = String::from_utf8_lossy(&buf[..n]);
                            // curl progress bar ends each update with "NN.N%"
                            for part in text.split('%') {
                                if let Some(num) = part.rsplit(|c: char| !(c.is_ascii_digit() || c == '.')).next() {
                                    if let Ok(v) = num.parse::<f64>() {
                                        let pct = v.min(100.0) as u64;
                                        if pct != last { last = pct;
                                            set_update_status("downloading", Some(pct), &format!("Downloading v{ver}… {pct}%"), &ver); }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            let status = child.wait().map_err(|e| e.to_string())?;
            if !status.success() { return Err(format!("download failed (curl exit {})", status.code().unwrap_or(-1))); }
            let bytes = fs::read(&file).map_err(|e| e.to_string())?;
            if bytes.len() < 1_000_000 || &bytes[..2] != b"MZ" {
                return Err("downloaded file is not a valid installer".into());
            }
            audit("update", &format!("downloaded v{ver} installer ({} bytes), installing", bytes.len()));
            Ok(file)
        }).await.map_err(|e| e.to_string())?;
        let file = match result {
            Ok(f) => f,
            Err(e) => { set_update_status("error", None, &e, &version); return Err(e); }
        };
        set_update_status("installing", Some(100),
            &format!("Installing v{version}… standby-cua will close and reopen itself."), &version);
        // Relaunch insurance (Ethan 2026-12-31: "The update can't
        // reopen its self", tunnel stayed offline/1033). Three layers:
        // 1) "/S /R": Tauri's NSIS template relaunches the app in
        //    .onInstSuccess via RunAsUser when /R is present in silent
        //    mode. We used to pass only /S and rely on our POSTINSTALL
        //    hook, which Exec'd a non-existent standby-cua.exe (the
        //    installed GUI is standby-cua-app.exe), so nothing reopened.
        // 2) The fixed POSTINSTALL hook (hooks.nsh) relaunches when /R
        //    is absent (updates started by older app versions).
        // 3) This detached hidden helper waits for the installer to
        //    finish and relaunches the GUI if it is not running, in
        //    case the installer-side relaunch fails for any reason.
        //    Its script name/command line deliberately contains no
        //    "standby-cua" so the installer's PREINSTALL process kill
        //    cannot match it (hooks.nsh also excludes scu-relaunch).
        spawn_relaunch_helper(&file);
        // Detached silent install after this app exits so files unlock.
        let mut cmd = std::process::Command::new("cmd");
        cmd.arg("/C").arg(format!("timeout /t 2 /nobreak >nul & \"{}\" /S /R", file.display()))
            .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
        hide_console(&mut cmd);
        cmd.spawn().map_err(|e| { set_update_status("error", None, &e.to_string(), &version); e.to_string() })?;
        audit("update", &format!("installing v{version} silently (/S /R + relaunch helper), app exiting to update"));
        std::thread::spawn(move || { std::thread::sleep(std::time::Duration::from_millis(800)); app.exit(0); });
        Ok(())
    }
}
#[tauri::command]
fn open_update(url: String) -> Result<(), String> {
    // Fallback only (release page); normal path is install_update.
    let ok = url.starts_with("https://github.com/lkfsul36-coder/standby-cua/releases/")
        && !url.contains(char::is_whitespace);
    if !ok { return Err("update URL not allowed".into()); }
    #[cfg(target_os = "windows")]
    { let mut c = std::process::Command::new("cmd"); c.args(["/C", "start", "", &url]); hide_console(&mut c);
      c.spawn().map_err(|e| e.to_string())?; }
    #[cfg(target_os = "macos")]
    { std::process::Command::new("open").arg(&url).spawn().map_err(|e| e.to_string())?; }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    { std::process::Command::new("xdg-open").arg(&url).spawn().map_err(|e| e.to_string())?; }
    audit("update", &format!("opened {url}"));
    Ok(())
}
#[tauri::command]
fn open_audit_log() {
    let p = home().join("cua-audit.log");
    #[cfg(target_os = "windows")] { let _ = std::process::Command::new("notepad").arg(&p).spawn(); }
    #[cfg(target_os = "macos")] { let _ = std::process::Command::new("open").arg(&p).spawn(); }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    { let _ = std::process::Command::new("xdg-open").arg(&p).spawn(); }
}


// ---- sound + tray status + approval popup watcher ----
// Ethan paired Muse and saw no popup: the invite only rendered
// inside the main window, which may be hidden in the tray, with no
// sound and no tray indication. This watcher polls the shared state
// files and, on a fresh approval request, forces the window to the
// front (always-on-top while pending) and plays a sound. Tunnel
// status drives the tray icon colour + tooltip, with a sound on
// Connected / error.
fn sound_enabled() -> bool { read_json("config.json", json!({}))["soundNotifications"] != false }
fn play_sound(kind: &str) {
    if !sound_enabled() { return; }
    let notes: &[(u32, u32)] = match kind {
        "approval" => &[(880, 180), (1175, 180), (880, 260)],
        "connected" => &[(784, 140), (1047, 220)],
        _ => &[(392, 300)],
    };
    #[cfg(target_os = "windows")]
    {
        let script = notes.iter().map(|(f, d)| format!("[console]::beep({f},{d})"))
            .collect::<Vec<_>>().join(";Start-Sleep -Milliseconds 60;");
        let mut cmd = std::process::Command::new("powershell.exe");
        cmd.args(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", &script])
            .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
        hide_console(&mut cmd);
        let _ = cmd.spawn();
    }
    #[cfg(target_os = "macos")]
    {
        let f = if kind == "error" { "/System/Library/Sounds/Basso.aiff" } else { "/System/Library/Sounds/Glass.aiff" };
        let _ = std::process::Command::new("afplay").arg(f)
            .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn();
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    {
        let _ = notes;
        for player in ["paplay", "aplay"] {
            if std::process::Command::new(player)
                .arg("/usr/share/sounds/freedesktop/stereo/bell.oga")
                .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null())
                .spawn().is_ok() { break; }
        }
    }
}
fn tray_icon(status: &str) -> tauri::image::Image<'static> {
    // Standby ring in status colour + white bar, drawn as raw RGBA so
    // no extra image assets are needed: green connected, amber
    // starting/downloading/approval, red error, grey idle/locked.
    let color: [u8; 4] = match status {
        "connected" => [34, 197, 94, 255],
        "starting" | "downloading" | "approval" => [245, 158, 11, 255],
        "error" => [239, 68, 68, 255],
        _ => [161, 161, 170, 255],
    };
    let size = 32i32;
    let mut rgba = Vec::with_capacity((size * size * 4) as usize);
    for y in 0..size { for x in 0..size {
        let (dx, dy) = (x - 16, y - 16);
        let dist = ((dx * dx + dy * dy) as f32).sqrt();
        let ring = (10.0..=14.0).contains(&dist) && !(dx.abs() <= 3 && dy < -6);
        let bar = dx.abs() <= 2 && (-14..=-2).contains(&dy);
        if bar { rgba.extend_from_slice(&[255, 255, 255, 255]); }
        else if ring { rgba.extend_from_slice(&color); }
        else { rgba.extend_from_slice(&[0, 0, 0, 0]); }
    }}
    tauri::image::Image::new_owned(rgba, size as u32, size as u32)
}
fn spawn_status_watcher(app: tauri::AppHandle) {
    std::thread::spawn(move || {
        use tauri::Manager;
        let mut prev_tunnel = String::new();
        let mut prev_pending = String::new();
        let mut first = true;
        loop {
            std::thread::sleep(std::time::Duration::from_millis(500));
            let t = read_json("tunnel.json", json!({}));
            let status = t["status"].as_str().unwrap_or("idle").to_string();
            let url = t["url"].as_str().unwrap_or("").to_string();
            let req = read_json("approval-request.json", json!({}));
            let pending_key = if req["agentId"].is_null() { String::new() }
                else { format!("{}:{}", req["agentId"].as_str().unwrap_or(""), req["requested"].as_str().unwrap_or("")) };
            let pending_fresh = !pending_key.is_empty()
                && now_s() - req["requested"].as_str().and_then(parse_iso).unwrap_or(0) <= 90;
            // Tray icon + tooltip always reflect real status.
            let (icon_status, tip) = if pending_fresh {
                ("approval", format!("standby-cua — APPROVAL WAITING: {} wants in. Click to decide.",
                    req["agentName"].as_str().unwrap_or("agent")))
            } else { match status.as_str() {
                "connected" => ("connected", format!("standby-cua — Tunnel Connected ✓ {url}")),
                "downloading" => ("downloading", format!("standby-cua — Downloading cloudflared… {}%",
                    t["progress"].as_u64().unwrap_or(0))),
                "starting" => ("starting", "standby-cua — Tunnel starting…".to_string()),
                "error" => ("error", format!("standby-cua — Tunnel NOT connected: {}",
                    t["message"].as_str().unwrap_or("see app"))),
                _ => ("idle", "standby-cua — locked by default, no tunnel".to_string()),
            }};
            if let Some(tray) = app.tray_by_id("standby-cua") {
                let _ = tray.set_icon(Some(tray_icon(icon_status)));
                let _ = tray.set_tooltip(Some(tip.as_str()));
                #[cfg(target_os = "macos")]
                let _ = tray.set_title(Some(match icon_status {
                    "connected" => "Connected ✓", "approval" => "Approval?",
                    "starting" | "downloading" => "Starting…", "error" => "Not connected", _ => "",
                }));
            }
            if pending_fresh && pending_key != prev_pending {
                // MUST appear: show, unminimize, focus, stay on top.
                if let Some(w) = app.get_webview_window("main") {
                    let _ = w.show(); let _ = w.unminimize();
                    let _ = w.set_always_on_top(true); let _ = w.set_focus();
                }
                play_sound("approval");
                // OS popup notification for new incoming agent, on
                // top of forcing the approval window to the front.
                {
                    use tauri_plugin_notification::NotificationExt;
                    let _ = app.notification().builder()
                        .title("standby-cua — new agent wants in")
                        .body(format!("{}: {}. Click the tray icon to Allow or Deny.",
                            req["agentName"].as_str().unwrap_or("agent"),
                            req["purpose"].as_str().unwrap_or("Control this desktop")))
                        .show();
                }
                audit("approval", "popup forced to front + sound + OS notification");
            }
            if !pending_fresh && !prev_pending.is_empty() {
                if let Some(w) = app.get_webview_window("main") { let _ = w.set_always_on_top(false); }
            }
            if !first && status != prev_tunnel {
                if status == "connected" { play_sound("connected"); }
                else if status == "error" { play_sound("error"); }
            }
            prev_pending = if pending_fresh { pending_key } else { String::new() };
            prev_tunnel = status;
            first = false;
        }
    });
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_notification::init())
        .setup(|app| {
            // Start bundled native Rust server sidecar (locked by default).
            if let Ok(exe) = std::env::current_exe() {
                if let Some(dir) = exe.parent() {
                    let name = if cfg!(target_os = "windows") { "standby-cua-server.exe" } else { "standby-cua-server" };
                    let server = dir.join(name);
                    if server.exists() {
                        let mut cmd = std::process::Command::new(server);
                        cmd.arg("serve").env("CUA_HOME", home());
                        hide_console(&mut cmd);
                        let _ = cmd.spawn();
                    }
                }
            }
            // Own tray icon, like WARP: colour = tunnel/approval
            // status (watcher updates it), click shows the window,
            // right-click menu Open / Lock all / Quit. Closing the
            // window hides to tray so approval popups can still appear.
            use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
            use tauri::tray::TrayIconBuilder;
            use tauri::Manager;
            let open = MenuItem::with_id(app, "open", "Open standby-cua", true, None::<&str>)?;
            let add = MenuItem::with_id(app, "add", "Add agent…", true, None::<&str>)?;
            let quick = MenuItem::with_id(app, "quick", "Start Quick Tunnel", true, None::<&str>)?;
            let lock = MenuItem::with_id(app, "lock", "Lock all agents", true, None::<&str>)?;
            let audit_item = MenuItem::with_id(app, "audit", "Open audit log", true, None::<&str>)?;
            let sep = PredefinedMenuItem::separator(app)?;
            let quit = MenuItem::with_id(app, "quit", "Quit standby-cua", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&open, &add, &quick, &lock, &audit_item, &sep, &quit])?;
            TrayIconBuilder::with_id("standby-cua")
                .icon(tray_icon("idle"))
                .tooltip("standby-cua - locked by default")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" => { if let Some(w) = app.get_webview_window("main") {
                        let _ = w.show(); let _ = w.unminimize(); let _ = w.set_focus(); } }
                    "add" => { if let Some(w) = app.get_webview_window("main") {
                        let _ = w.show(); let _ = w.unminimize(); let _ = w.set_focus(); } }
                    "quick" => { tauri::async_runtime::spawn(async { let _ = start_quick_tunnel().await; }); }
                    "audit" => open_audit_log(),
                    "lock" => { for a in agents() { revoke(a["id"].as_str().unwrap_or("")); }
                        audit("lock-all", "from tray"); }
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    // Left click reopens the GUI; right click shows
                    // the quick-options menu only.
                    if let tauri::tray::TrayIconEvent::Click {
                        button: tauri::tray::MouseButton::Left,
                        button_state: tauri::tray::MouseButtonState::Up, .. } = event {
                        if let Some(w) = tray.app_handle().get_webview_window("main") {
                            let _ = w.show(); let _ = w.unminimize(); let _ = w.set_focus();
                        }
                    }
                })
                .build(app)?;
            spawn_status_watcher(app.handle().clone());
            // Clear stale update status + resume a tunnel that was on
            // before an update/restart (off-thread: process check).
            std::thread::spawn(resume_after_restart);
            Ok(())
        })
        .on_window_event(|window, event| {
            // Standby means standby: close hides to tray, watcher and
            // approval popups keep working. Quit is in the tray menu.
            if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .invoke_handler(tauri::generate_handler![
            get_state, pair_code, decide_approval, lock_all, revoke_agent,
            remove_agent, rename_agent, set_mode, set_reduce_animations,
            set_tunnel_choice, start_quick_tunnel, save_named_tunnel, open_audit_log,
            set_auto_check_updates, open_update, install_update, set_sound_notifications, set_telegram
        ])
        .run(tauri::generate_context!())
        .expect("error while running standby-cua GUI");
}
