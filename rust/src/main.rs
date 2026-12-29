//! standby-cua Rust rewrite: server + stdio bridge + CLI.
//! Same wire protocol/state files as legacy Python/PowerShell:
//! POST /pair (6-digit one-time code -> per-agent token, X-CUA-Token),
//! POST /mcp JSON-RPC, GET /health. Locked by default; Guide/Control modes.
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

#[cfg(feature = "gui")]
mod gui;
#[cfg(target_os = "windows")]
mod win;

const VERSION: &str = env!("CARGO_PKG_VERSION");
const TOOLS_JSON: &str = include_str!("tools.json");
static LOCK: Mutex<()> = Mutex::new(());
const FREE: &[&str] = &["session_status","session_request","session_approve_chat","session_revoke","guide_status"];
const GUIDE_ALLOWED: &[&str] = &["session_status","session_request","session_approve_chat","session_revoke","guide_status","guide_show","guide_next","guide_close","screenshot","window_screenshot","screen_info","cursor_pos","window_list","wait"];
const INPUT: &[&str] = &["mouse_move","click","drag","scroll","type_text","key_press","hotkey","window_focus","uia_invoke","batch_actions"];
/// Owner Esc takeover pause blocks every acting tool; observation
/// (screenshot/session_status/window_list/uia_tree/file_read) stays allowed.
const PAUSE_BLOCKED: &[&str] = &["mouse_move","click","drag","scroll","type_text","key_press","hotkey",
    "window_focus","uia_invoke","batch_actions","open_app","shell_run","file_write","file_delete",
    "process_kill","clipboard_set","admin_request","admin_run","guide_show","guide_next","guide_close"];
fn paused() -> bool { read_json("pause.json", json!({}))["paused"] == true }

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
fn iso(epoch: i64) -> String { // civil-from-days (Howard Hinnant algorithm)
    let (days, secs) = (epoch.div_euclid(86400), epoch.rem_euclid(86400));
    let z = days + 719468; let era = z.div_euclid(146097); let doe = z.rem_euclid(146097);
    let yoe = (doe - doe/1460 + doe/36524 - doe/146096) / 365;
    let y = yoe + era*400; let doy = doe - (365*yoe + yoe/4 - yoe/100);
    let mp = (5*doy + 2)/153; let d = doy - (153*mp+2)/5 + 1;
    let m = if mp < 10 { mp+3 } else { mp-9 }; let y = if m <= 2 { y+1 } else { y };
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}+00:00", secs/3600, secs%3600/60, secs%60)
}
fn parse_iso(s: &str) -> Option<i64> { // accepts our iso + Z
    let b: Vec<i64> = s.split(|c: char| !c.is_ascii_digit()).filter(|x| !x.is_empty()).filter_map(|x| x.parse().ok()).collect();
    if b.len() < 6 { return None; }
    let (mut y, m, d) = (b[0], b[1], b[2]); if m <= 2 { y -= 1; }
    let era = y.div_euclid(400); let yoe = y.rem_euclid(400);
    let mp = if m > 2 { m-3 } else { m+9 };
    let doy = (153*mp+2)/5 + d - 1; let doe = yoe*365 + yoe/4 - yoe/100 + doy;
    Some((era*146097 + doe - 719468)*86400 + b[3]*3600 + b[4]*60 + b[5])
}
fn sha(t: &str) -> String { Sha256::digest(t.as_bytes()).iter().map(|b| format!("{b:02x}")).collect() }
fn rand_hex(n: usize) -> String {
    let mut buf = vec![0u8; n];
    #[cfg(unix)] { if let Ok(mut f) = fs::File::open("/dev/urandom") { let _ = f.read_exact(&mut buf); } }
    if buf.iter().all(|&b| b == 0) { let s = format!("{}-{}", now_s(), std::process::id()); buf = Sha256::digest(s.as_bytes())[..n.min(32)].to_vec(); buf.resize(n, 7); }
    buf.iter().map(|b| format!("{b:02x}")).collect()
}
fn read_json(name: &str, def: Value) -> Value {
    fs::read_to_string(home().join(name)).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or(def)
}
fn write_json(name: &str, v: &Value) {
    let _ = fs::create_dir_all(home());
    let p = home().join(name); let tmp = p.with_extension(format!("tmp{}", std::process::id())); // unique tmp: GUI+server write same files, shared tmp raced the rename
    if fs::write(&tmp, serde_json::to_string_pretty(v).unwrap_or_default()).is_ok() { let _ = fs::rename(&tmp, &p); }
}
fn agents() -> Vec<Value> { read_json("agents.json", json!([])).as_array().cloned().unwrap_or_default() }
fn audit(tool: &str, note: &str, agent: Option<&Value>) {
    let _ = fs::create_dir_all(home());
    let who = agent.map(|a| format!("agent={} ", a["name"].as_str().unwrap_or("?"))).unwrap_or_default();
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(home().join("cua-audit.log")) {
        let _ = writeln!(f, "{} {tool} {who}{note}", iso(now_s()));
    }
}
fn mode_of(a: &Value) -> &'static str { if a["mode"] == "guide" { "guide" } else { "control" } }
fn approved(a: &Value) -> bool {
    a["approvalMode"] == "forever" || a["approvedUntil"].as_str().and_then(parse_iso).map(|t| t > now_s()).unwrap_or(false)
}
fn resolve(token: &str) -> Option<Value> {
    if token.is_empty() { return None; }
    if let Ok(legacy) = std::env::var("CUA_TOKEN") {
        if token == legacy { let until = read_json("legacy-approved.json", json!({}))["until"].clone();
            return Some(json!({"id":"legacy","name":"legacy","approvalMode":"none","approvedUntil":until})); }
    }
    let h = sha(token);
    agents().into_iter().find(|a| a["tokenHash"].as_str() == Some(&h))
}
fn queue() -> Vec<Value> { read_json("queue.json", json!([])).as_array().cloned().unwrap_or_default() }
fn join_queue(id: &str) {
    let mut q: Vec<Value> = queue().into_iter().filter(|e| e["agentId"] != id).collect();
    q.push(json!({"agentId": id, "since": iso(now_s())})); write_json("queue.json", &json!(q));
}
fn controller() -> Option<String> {
    let list = agents();
    for e in queue() {
        let id = e["agentId"].as_str().unwrap_or("");
        if id == "legacy" { if std::env::var("CUA_TOKEN").ok().and_then(|t| resolve(&t)).map(|a| approved(&a)).unwrap_or(false) { return Some(id.into()); } }
        else if list.iter().any(|a| a["id"] == id && approved(a)) { return Some(id.into()); }
    } None
}
fn set_approval(id: &str, minutes: Option<i64>, forever: bool, mode: Option<&str>) {
    write_json("pause.json", &json!({"paused": false})); // fresh approval = handed back
    if id == "legacy" { write_json("legacy-approved.json", &json!({"until": if forever { Value::Null } else { json!(iso(now_s() + minutes.unwrap_or(120)*60)) }, "forever": forever})); return; }
    let mut list = agents();
    for a in &mut list { if a["id"] == id {
        if let Some(m) = mode { a["mode"] = json!(m); }
        if forever { a["approvalMode"] = json!("forever"); a["approvedUntil"] = Value::Null; }
        else { a["approvalMode"] = json!("duration"); a["approvedUntil"] = json!(iso(now_s() + minutes.unwrap_or(120)*60)); }
    }}
    write_json("agents.json", &json!(list));
}
fn revoke(id: &str) {
    if id == "legacy" { write_json("legacy-approved.json", &json!({})); }
    else { let mut list = agents(); for a in &mut list { if a["id"] == id { a["approvalMode"] = json!("none"); a["approvedUntil"] = Value::Null; } } write_json("agents.json", &json!(list)); }
    let q: Vec<Value> = queue().into_iter().filter(|e| e["agentId"] != id).collect();
    write_json("queue.json", &json!(q)); write_json("control.json", &json!({"active": false}));
    write_json("pause.json", &json!({"paused": false}));
}
fn tunnel_info() -> Value {
    let t = read_json("tunnel.json", Value::Null);
    if t.is_null() { return json!({"mode":"none","url":null,"stable":false,"note":"No tunnel recorded. A Quick Tunnel URL may change on restart; use a Named Tunnel for a stable URL."}); }
    let stable = t["mode"] == "named";
    json!({"mode": t["mode"], "url": t["url"], "stable": stable,
           "note": if stable { "Named Tunnel: stable URL." } else { "Quick Tunnel URL may change on restart; do not hard-code it." }})
}
fn unique_name(req: &str, existing: &[Value]) -> String {
    let base: String = req.trim().chars().take(60).collect();
    let base = if base.is_empty() { "agent".into() } else { base };
    if !existing.iter().any(|a| a["name"] == base.as_str()) { return base; }
    (2..).map(|n| format!("{base} {n}")).find(|c| !existing.iter().any(|a| a["name"] == c.as_str())).unwrap()
}
fn make_pairing_code() -> String {
    let code = format!("{:06}", u32::from_str_radix(&rand_hex(3), 16).unwrap_or(0) % 1_000_000);
    let salt = rand_hex(8);
    write_json("pairing.json", &json!({"salt": salt, "codeHash": sha(&format!("{salt}:{code}")),
        "expires": iso(now_s() + 600), "attempts": 0}));
    code
}
fn pair(body: &Value) -> Result<Value, String> {
    let code = body["code"].as_str().unwrap_or("");
    let mut p = read_json("pairing.json", json!({}));
    let exp = p["expires"].as_str().and_then(parse_iso).unwrap_or(0);
    if exp < now_s() { return Err("pairing code expired; owner generates a new one in the GUI/CLI".into()); }
    if p["attempts"].as_i64().unwrap_or(0) >= 5 { return Err("pairing code invalid after 5 wrong attempts".into()); }
    let salt = p["salt"].as_str().unwrap_or("");
    if sha(&format!("{salt}:{code}")) != p["codeHash"].as_str().unwrap_or("") {
        p["attempts"] = json!(p["attempts"].as_i64().unwrap_or(0) + 1); write_json("pairing.json", &p);
        return Err("wrong pairing code".into());
    }
    write_json("pairing.json", &json!({})); // one-time
    let mut list = agents();
    let name = unique_name(body["agent_name"].as_str().unwrap_or("agent"), &list);
    let token = rand_hex(32); let id = rand_hex(6);
    list.push(json!({"id": id, "name": name, "tokenHash": sha(&token),
        "approvalMode": "none", "approvedUntil": null, "mode": "control", "created": iso(now_s())}));
    write_json("agents.json", &json!(list));
    audit("pair", &name, None);
    // Pairing itself must pop the approval invite on the owner's PC
    // (Ethan paired Muse and saw nothing): the GUI watcher shows the
    // window + plays a sound for any fresh approval-request.json.
    write_json("approval-request.json", &json!({"agentId": id, "agentName": name,
        "purpose": "Just paired — approve Guide (AI points, you click) or Control?",
        "requested": iso(now_s())}));
    Ok(json!({"ok": true, "agent": name, "token": token, "approved": false,
        "note": "Paired but LOCKED. Approval popup is showing on the owner's PC now; also call session_request with your purpose. Owner must approve Guide or Control.",
        "tunnel": tunnel_info()}))
}

// ---------- desktop helpers (OS tools, clear unsupported errors) ----------
fn have(names: &[&str]) -> Option<String> {
    let path = std::env::var("PATH").unwrap_or_default();
    for n in names { for d in path.split(':') { let p = Path::new(d).join(n); if p.exists() { return Some(n.to_string()); } } }
    None
}
fn run(cmd: &[&str], input: Option<&str>) -> Result<(i32, String, String), String> {
    let mut c = Command::new(cmd[0]); c.args(&cmd[1..]).stdout(Stdio::piped()).stderr(Stdio::piped());
    if input.is_some() { c.stdin(Stdio::piped()); }
    let mut child: Child = c.spawn().map_err(|e| format!("{}: {e}", cmd[0]))?;
    if let Some(t) = input { let _ = child.stdin.take().unwrap().write_all(t.as_bytes()); }
    let o = child.wait_with_output().map_err(|e| e.to_string())?;
    Ok((o.status.code().unwrap_or(-1), String::from_utf8_lossy(&o.stdout).into(), String::from_utf8_lossy(&o.stderr).into()))
}
fn unsup(what: &str, hint: &str) -> String { format!("UNSUPPORTED on this machine: {what}. {hint}") }
fn is_mac() -> bool { cfg!(target_os = "macos") }
fn is_win() -> bool { cfg!(target_os = "windows") }
fn xdotool(args: &[&str]) -> Result<String, String> {
    if have(&["xdotool"]).is_none() { return Err(unsup("mouse/keyboard input", "install xdotool (X11). Wayland input is not supported yet.")); }
    let (rc, out, err) = run(&[&["xdotool"], args].concat(), None)?;
    if rc != 0 { return Err(format!("xdotool failed: {}", err.trim())); } Ok(out)
}
fn cliclick(args: &[&str]) -> Result<(), String> {
    if have(&["cliclick"]).is_none() { return Err(unsup("mouse input on macOS", "install cliclick (brew install cliclick) and grant Accessibility.")); }
    let (rc, _, err) = run(&[&["cliclick"], args].concat(), None)?;
    if rc != 0 { return Err(format!("cliclick failed: {}", err.trim())); } Ok(())
}
fn osa(script: &str) -> Result<String, String> {
    let (rc, out, err) = run(&["osascript", "-e", script], None)?;
    if rc != 0 { return Err(format!("osascript failed: {}", err.trim())); } Ok(out.trim().into())
}
fn b64(data: &[u8]) -> String {
    const T: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut s = String::new();
    for c in data.chunks(3) {
        let n = c.iter().fold(0u32, |a, &b| (a << 8) | b as u32) << (8 * (3 - c.len()));
        for i in 0..4 { s.push(if i <= c.len() { T[(n >> (18 - 6*i)) as usize & 63] as char } else { '=' }); }
    } s
}
fn screenshot(region: Option<(i64,i64,i64,i64)>) -> Result<Vec<u8>, String> { screenshot_opts(region, None, 55, 1024).map(|(b, _)| b) }
fn frame_hash(img: &[u8]) -> String { sha(&String::from_utf8_lossy(img))[..16].to_string() }
fn screenshot_opts(region: Option<(i64,i64,i64,i64)>, scale: Option<f64>, quality: i64, max_width: i64) -> Result<(Vec<u8>, &'static str), String> {
    #[cfg(target_os = "windows")]
    { return win::screenshot(region, scale, quality, max_width); }
    #[allow(unreachable_code)]
    let path = std::env::temp_dir().join(format!("cua-{}.jpg", rand_hex(4)));
    let p = path.to_string_lossy().to_string();
    let cmd: Vec<String> = if is_mac() {
        let mut c = vec!["screencapture".into(), "-x".into(), "-t".into(), "jpg".into()];
        if let Some((x,y,w,h)) = region { c.push("-R".into()); c.push(format!("{x},{y},{w},{h}")); }
        c.push(p.clone()); c
    } else {
        match have(&["gnome-screenshot","scrot","grim","import"]).as_deref() {
            Some("scrot") => { let mut c = vec!["scrot".into(),"-o".into()];
                if let Some((x,y,w,h)) = region { c.push("-a".into()); c.push(format!("{x},{y},{w},{h}")); } c.push(p.clone()); c }
            Some("grim") => { let mut c = vec!["grim".into(),"-t".into(),"jpeg".into()];
                if let Some((x,y,w,h)) = region { c.push("-g".into()); c.push(format!("{x},{y} {w}x{h}")); } c.push(p.clone()); c }
            Some(t) => vec![t.into(), "-f".into(), p.clone()],
            None => return Err(unsup("screenshot", "install gnome-screenshot, scrot, grim (Wayland) or ImageMagick.")),
        }
    };
    let refs: Vec<&str> = cmd.iter().map(|s| s.as_str()).collect();
    let (rc, _, err) = run(&refs, None)?;
    let data = fs::read(&path).unwrap_or_default(); let _ = fs::remove_file(&path);
    if rc != 0 || data.is_empty() { return Err(unsup("screenshot", &format!("capture failed (no display/permission?): {}", err.trim()))); }
    Ok((data, "image/jpeg"))
}
fn screen_size() -> Result<(i64,i64), String> {
    #[cfg(target_os = "windows")]
    { let (_, _, w, h, _) = win::screen(); return Ok((w, h)); }
    if !is_mac() { if let Ok(out) = xdotool(&["getdisplaygeometry"]) {
        let v: Vec<i64> = out.split_whitespace().filter_map(|x| x.parse().ok()).collect();
        if v.len() == 2 { return Ok((v[0], v[1])); } } }
    if is_mac() { let out = osa("tell application \"Finder\" to get bounds of window of desktop")?;
        let v: Vec<i64> = out.split(|c: char| !(c.is_ascii_digit() || c == '-')).filter_map(|x| x.parse().ok()).collect();
        if v.len() >= 4 { return Ok((v[2]-v[0], v[3]-v[1])); } }
    Err(unsup("screen_info", "install xdotool (Linux) or allow Finder automation (macOS)."))
}
fn window_list() -> Result<Value, String> {
    #[cfg(target_os = "windows")]
    { return Ok(win::windows()); }
    if is_mac() { let out = osa("tell application \"System Events\" to get {name, unix id} of (every process whose background only is false)")?;
        return Ok(json!({"windows": [], "apps_raw": out, "note": "macOS lists apps, not window bounds."})); }
    if have(&["wmctrl"]).is_some() {
        let (_, out, _) = run(&["wmctrl", "-lG"], None)?;
        let wins: Vec<Value> = out.lines().filter_map(|l| {
            let f: Vec<&str> = l.split_whitespace().collect();
            if f.len() < 8 { return None; }
            Some(json!({"hwnd": i64::from_str_radix(f[0].trim_start_matches("0x"), 16).unwrap_or(0),
                "x": f[2].parse::<i64>().unwrap_or(0), "y": f[3].parse::<i64>().unwrap_or(0),
                "w": f[4].parse::<i64>().unwrap_or(0), "h": f[5].parse::<i64>().unwrap_or(0),
                "title": f[7..].join(" ")}))
        }).collect();
        return Ok(json!({"windows": wins}));
    }
    Err(unsup("window_list", "install wmctrl (X11)."))
}
fn clipboard_get() -> Result<String, String> {
    #[cfg(target_os = "windows")]
    { return win::clipboard_get(); }
    if is_mac() { return Ok(run(&["pbpaste"], None)?.1); }
    match have(&["wl-paste","xclip","xsel"]).as_deref() {
        Some("wl-paste") => Ok(run(&["wl-paste","--no-newline"], None)?.1),
        Some("xclip") => Ok(run(&["xclip","-selection","clipboard","-o"], None)?.1),
        Some(_) => Ok(run(&["xsel","--clipboard","--output"], None)?.1),
        None => Err(unsup("clipboard", "install wl-clipboard (Wayland) or xclip/xsel (X11).")),
    }
}
fn clipboard_set(text: &str) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    { return win::clipboard_set(text); }
    if is_mac() { run(&["pbcopy"], Some(text))?; return Ok(()); }
    match have(&["wl-copy","xclip","xsel"]).as_deref() {
        Some("wl-copy") => { run(&["wl-copy"], Some(text))?; }
        Some("xclip") => { run(&["xclip","-selection","clipboard"], Some(text))?; }
        Some(_) => { run(&["xsel","--clipboard","--input"], Some(text))?; }
        None => return Err(unsup("clipboard", "install wl-clipboard (Wayland) or xclip/xsel (X11).")),
    } Ok(())
}
fn settings() -> Value {
    let mut d = json!({"clipboardMode":"controller","auditDays":30,
        "dangerousNeedles":["rm -rf /","rm -rf ~","mkfs","of=/dev/","shutdown","reboot","poweroff","chmod -R 777 /","> /dev/sd","diskutil erase","csrutil"]});
    if let Value::Object(s) = read_json("settings.json", json!({})) {
        for (k, v) in s { if !v.is_null() { d[k] = v; } }
    }
    if is_win() {
        let extra = ["format ", "diskpart", "bcdedit", "reg delete", "Remove-Item -Recurse -Force C:", "del /s /q C:", "cipher /w", "vssadmin delete"];
        if let Some(arr) = d["dangerousNeedles"].as_array_mut() {
            for e in extra { if !arr.iter().any(|x| x == e) { arr.push(json!(e)); } }
        }
    }
    d
}

// ---- Telegram own-bot phone approval ----
// Config telegram.json {botToken, chatId} local only, never returned.
// Only configured chatId may approve; buttons Guide/Control/Deny (2h).
fn telegram_cfg()->Option<(String,String)>{let c=read_json("telegram.json",json!({}));let tok=c["botToken"].as_str().unwrap_or("");let chat=c["chatId"].as_str().unwrap_or("");if tok.is_empty()||chat.is_empty(){None}else{Some((tok.into(),chat.into()))}}
fn tg_call(method:&str,body:Value)->Option<Value>{let (tok,_)=telegram_cfg()?;let url=format!("https://api.telegram.org/bot{tok}/{method}");
 let curl=if is_win(){"curl.exe"}else{"curl"};let mut c=Command::new(curl);c.args(["-s","-m","35","-X","POST",&url,"-H","Content-Type: application/json","-d",&body.to_string()]).stdout(Stdio::piped()).stderr(Stdio::null());
 #[cfg(target_os="windows")] {use std::os::windows::process::CommandExt;c.creation_flags(0x08000000);}
 let out=c.output().ok()?;serde_json::from_slice(&out.stdout).ok()}
fn telegram_notify(agent:&Value,purpose:&str){let Some((_,chat))=telegram_cfg() else{return};let id=agent["id"].as_str().unwrap_or("").to_string();
 let text=format!("standby-cua approval request\nAgent: {}\nPurpose: {purpose}\nApprove for 2 hours? Default is No.",agent["name"].as_str().unwrap_or("?"));
 std::thread::spawn(move||{tg_call("sendMessage",json!({"chat_id":chat,"text":text,"reply_markup":{"inline_keyboard":[[{"text":"Guide (AI points)","callback_data":format!("{id}:guide")},{"text":"Control","callback_data":format!("{id}:control")}],[{"text":"Deny","callback_data":format!("{id}:deny")}]]}}));});}
fn telegram_poller(){if telegram_cfg().is_none(){return}std::thread::spawn(||{let mut offset=read_json("telegram-offset.json",json!({}))["offset"].as_i64().unwrap_or(0);
 loop{let Some((_,chat))=telegram_cfg() else{std::thread::sleep(Duration::from_secs(10));continue};
  let Some(r)=tg_call("getUpdates",json!({"offset":offset,"timeout":25,"allowed_updates":["callback_query"]})) else{std::thread::sleep(Duration::from_secs(5));continue};
  for u in r["result"].as_array().cloned().unwrap_or_default(){offset=u["update_id"].as_i64().unwrap_or(offset)+1;write_json("telegram-offset.json",&json!({"offset":offset}));
   let cq=&u["callback_query"];if cq["message"]["chat"]["id"].to_string()!=chat{continue}
   let data=cq["data"].as_str().unwrap_or("");let mut it=data.rsplitn(2,':');let action=it.next().unwrap_or("");let id=it.next().unwrap_or("");
   if let Some(a)=agents().into_iter().find(|a|a["id"]==id){let req=read_json("approval-request.json",json!({}));
    if req["agentId"]==id{ if action=="deny"{write_json("approval-decision.json",&json!({"agentId":id,"choice":null,"mode":"control"}));}
     else if action=="guide"||action=="control"{set_approval(id,Some(120),false,Some(action));if action=="control"{join_queue(id);}
      write_json("approval-decision.json",&json!({"agentId":id,"choice":"already","mode":action}));}
     write_json("approval-request.json",&json!({}));audit("telegram",&format!("{} {action}",a["name"]),Some(&a));}}
   tg_call("answerCallbackQuery",json!({"callback_query_id":cq["id"],"text":"Done"}));}}});}

fn approval_dialog(agent: &Value, purpose: &str) -> (Value, &'static str) {
    // GUI popup (egui build) writes approval-decision.json; native dialogs fallback.
    write_json("approval-request.json", &json!({"agentId": agent["id"], "agentName": agent["name"],
        "purpose": purpose, "requested": iso(now_s())}));
    let _ = fs::remove_file(home().join("approval-decision.json")); telegram_notify(agent,purpose);
    if cfg!(feature = "gui") {
        if let Ok(exe) = std::env::current_exe() {
            let _ = Command::new(exe).arg("--approve-popup").spawn();
            for _ in 0..450 { std::thread::sleep(Duration::from_millis(200));
                let d = read_json("approval-decision.json", json!({}));
                if d["agentId"] == agent["id"] {
                    let mode = if d["mode"] == "guide" { "guide" } else { "control" };
                    return (d["choice"].clone(), mode);
                } }
            return (Value::Null, mode_of(agent)); // timeout = No
        }
    }
    let text = format!("standby-cua: agent '{}' wants access.\nPurpose: {purpose}\nGuide only = AI points, you click. Control = full desktop.", agent["name"].as_str().unwrap_or("?"));
    if is_mac() {
        if let Ok(out) = osa(&format!("display dialog {} with title \"standby-cua\" buttons {{\"No\", \"Guide only\", \"Control\"}} default button \"No\" giving up after 90", serde_json::to_string(&text).unwrap())) {
            if out.contains("gave up:true") || out.contains("button returned:No") { return (Value::Null, mode_of(agent)); }
            return (json!(120), if out.contains("Guide only") { "guide" } else { "control" });
        }
    } else if have(&["zenity"]).is_some() {
        if let Ok((rc, out, _)) = run(&["zenity","--list","--radiolist","--title=standby-cua",&format!("--text={text}"),
            "--column=","--column=Mode","FALSE","Guide only (2 hours)","FALSE","Control (2 hours)","--timeout=90"], None) {
            if rc == 0 { return (json!(120), if out.contains("Guide") { "guide" } else { "control" }); }
            return (Value::Null, mode_of(agent));
        }
    }
    // Windows / no native dialog: the Tauri GUI is the popup. Wait for
    // the owner to click there (decide_approval writes
    // approval-decision.json and sets approval in agents.json).
    // Previously this returned "pending" instantly and, if the GUI
    // window was hidden in the tray, the owner saw no popup at all.
    for _ in 0..450 { std::thread::sleep(Duration::from_millis(200));
        let d = read_json("approval-decision.json", json!({}));
        if d["agentId"] == agent["id"] {
            if d["choice"].is_null() { return (Value::Null, mode_of(agent)); }
            return (json!("already"), if d["mode"] == "guide" { "guide" } else { "control" });
        }
        if let Some(fresh) = agents().into_iter().find(|a| a["id"] == agent["id"]) {
            if approved(&fresh) { return (json!("already"), mode_of(&fresh)); }
        }
        // Request cleared without approval = Decline / expired.
        let req = read_json("approval-request.json", json!({}));
        if req["agentId"] != agent["id"] { return (Value::Null, mode_of(agent)); }
    }
    (json!("pending"), mode_of(agent))
}
fn dangerous_dialog(agent: &Value, cmd: &str) -> bool {
    #[cfg(target_os = "windows")]
    { return win::confirm_dialog("standby-cua — dangerous command",
        &format!("Agent '{}' wants to run a dangerous command:\n\n{cmd}\n\nAllow this once? (No is the default)", agent["name"].as_str().unwrap_or("?"))); }
    let text = format!("standby-cua: agent '{}' wants to run a dangerous command:\n\n{cmd}\n\nAllow this once?", agent["name"].as_str().unwrap_or("?"));
    if is_mac() { return osa(&format!("display dialog {} with title \"standby-cua\" buttons {{\"No\", \"Allow once\"}} default button \"No\" giving up after 90",
        serde_json::to_string(&text).unwrap())).map(|o| o.contains("Allow once")).unwrap_or(false); }
    if have(&["zenity"]).is_some() {
        return run(&["zenity","--question","--title=standby-cua",&format!("--text={text}"),"--ok-label=Allow once","--cancel-label=No","--timeout=90"], None).map(|(rc,_,_)| rc == 0).unwrap_or(false);
    } false
}
fn guide_show(a: &Value, agent: &Value) -> Result<Value, String> {
    let steps = a["steps"].as_array().ok_or("steps must be a list of 1-50 steps")?;
    if steps.is_empty() || steps.len() > 50 { return Err("steps must be a list of 1-50 steps".into()); }
    for (i, st) in steps.iter().enumerate() {
        for k in ["x","y","w","h"] { if !st[k].is_number() { return Err(format!("step {} needs integer x,y,w,h", i+1)); } }
        let action = st["action"].as_str().unwrap_or("click");
        if !["click","copy","paste","drag","type","look"].contains(&action) { return Err(format!("step {} bad action", i+1)); }
    }
    let gid = rand_hex(6);
    let headless = std::env::var("CUA_GUIDE_HEADLESS").as_deref() == Ok("1");
    write_json("guide.json", &json!({"id": gid, "agentId": agent["id"], "agentName": agent["name"],
        "title": a["title"].as_str().unwrap_or("Guide"), "steps": steps, "headless": headless, "created": iso(now_s())}));
    write_json("guide-command.json", &json!({"id": gid, "seq": 0, "action": "show"}));
    if headless { write_json("guide-progress.json", &json!({"id": gid, "index": 0, "total": steps.len(), "status": "showing"})); }
    else if cfg!(feature = "gui") {
        if let Ok(exe) = std::env::current_exe() { let _ = Command::new(exe).arg("--guide-overlay").spawn(); }
        write_json("guide-progress.json", &json!({"id": gid, "index": 0, "total": steps.len(), "status": "showing"}));
    } else if is_win() {
        write_json("guide-progress.json", &json!({"id": gid, "index": 0, "total": steps.len(), "status": "showing"}));
        #[cfg(target_os = "windows")] win::ensure_overlay();
    } else { return Err(unsup("guide_show", "build with --features gui for the overlay, or CUA_GUIDE_HEADLESS=1 for protocol tests.")); }
    audit("guide_show", &format!("{} steps", steps.len()), Some(agent));
    Ok(json!({"ok": true, "guide_id": gid, "index": 0, "total": steps.len(),
        "note": "guide only shows; owner clicks themselves. Poll guide_status."}))
}
fn guide_command(action: &str, agent: &Value) -> Result<Value, String> {
    let state = read_json("guide.json", json!({}));
    if state["id"].is_null() { return Err("no active guide".into()); }
    let prog = read_json("guide-progress.json", json!({}));
    let total = state["steps"].as_array().map(|s| s.len()).unwrap_or(0);
    if prog["id"] == state["id"] && ["done","closed"].contains(&prog["status"].as_str().unwrap_or("")) {
        return Ok(json!({"ok": true, "status": prog["status"], "index": prog["index"], "total": total}));
    }
    if state["headless"] == true {
        let idx = prog["index"].as_u64().unwrap_or(0) as usize;
        let p = if action == "close" { json!({"id": state["id"], "index": idx, "total": total, "status": "closed"}) }
            else if idx + 1 >= total { json!({"id": state["id"], "index": total, "total": total, "status": "done"}) }
            else { json!({"id": state["id"], "index": idx+1, "total": total, "status": "showing"}) };
        write_json("guide-progress.json", &p);
        let mut r = json!({"ok": true}); r.as_object_mut().unwrap().extend(p.as_object().unwrap().clone()); return Ok(r);
    }
    if is_win() {
        let idx = prog["index"].as_u64().unwrap_or(0) as usize;
        let p = if action == "close" { json!({"id": state["id"], "index": idx, "total": total, "status": "closed"}) }
            else if idx + 1 >= total { json!({"id": state["id"], "index": total, "total": total, "status": "done"}) }
            else { json!({"id": state["id"], "index": idx+1, "total": total, "status": "showing"}) };
        write_json("guide-progress.json", &p);
        audit(&format!("guide_{action}"), "", Some(agent));
        let mut r = json!({"ok": true}); r.as_object_mut().unwrap().extend(p.as_object().unwrap().clone()); return Ok(r);
    }
    let cmd = read_json("guide-command.json", json!({}));
    let seq = if cmd["id"] == state["id"] { cmd["seq"].as_i64().unwrap_or(0) + 1 } else { 1 };
    write_json("guide-command.json", &json!({"id": state["id"], "seq": seq, "action": action}));
    audit(&format!("guide_{action}"), "", Some(agent));
    Ok(json!({"ok": true, "sent": action, "note": "overlay applies it; poll guide_status"}))
}
fn expand(p: &str) -> PathBuf {
    let home_dir = if is_win() { std::env::var("USERPROFILE").unwrap_or_default() } else { std::env::var("HOME").unwrap_or_default() };
    PathBuf::from(p.replacen('~', &home_dir, 1))
}
fn assert_not_system(p: &str) -> Result<(), String> {
    let full = expand(p).to_string_lossy().to_string();
    if is_win() {
        let low = full.to_lowercase().replace('/', "\\");
        for root in ["systemroot", "programfiles", "programfiles(x86)"] {
            if let Ok(r) = std::env::var(root) {
                let r = r.to_lowercase();
                if low == r || low.starts_with(&format!("{r}\\")) {
                    return Err("system path blocked in file tools; use admin_request + admin_run for that exact target".into());
                }
            }
        }
        return Ok(());
    }
    for pre in ["/usr","/bin","/sbin","/etc","/System","/Library","/Applications"] {
        if full == pre || full.starts_with(&format!("{pre}/")) {
            return Err("system path blocked in file tools; owner must do this themselves".into()); } }
    Ok(())
}
fn gi(a: &Value, k: &str) -> i64 { a[k].as_i64().unwrap_or(0) }
fn gs<'a>(a: &'a Value, k: &str) -> &'a str { a[k].as_str().unwrap_or("") }

fn call_tool(name: &str, a: &Value, agent: &Value) -> Result<Value, String> {
    if !FREE.contains(&name) && !approved(agent) {
        return Err("LOCKED: owner approval required for this agent (session_request dialog showing agent name+purpose, default No)".into());
    }
    if paused() && PAUSE_BLOCKED.contains(&name) {
        return Err("PAUSED: owner pressed Esc and took over the computer. Do not act or retry rapidly; poll session_status (paused field) and wait until the owner clicks 'Hand back to AI'. Observation tools still work.".into());
    }
    if mode_of(agent) == "guide" && !GUIDE_ALLOWED.contains(&name) {
        return Err(format!("GUIDE MODE: this agent is Guide only (AI points, owner clicks); {name} is blocked. Owner can switch it to Control mode in settings/GUI."));
    }
    // Orange frame/cursor overlay: show for the whole approval, not only
    // during tool calls. Any approved call (incl. session_status polling)
    // re-asserts it, so a buried/killed overlay revives within one poll.
    if approved(agent) && name != "session_revoke" {
        write_json("control.json", &json!({"active": true, "agent": agent["name"], "mode": mode_of(agent), "since": iso(now_s())}));
        #[cfg(target_os = "windows")] win::ensure_overlay();
    }
    if INPUT.contains(&name) {
        let id = agent["id"].as_str().unwrap_or("");
        let ctl = controller().or_else(|| { join_queue(id); controller() });
        if ctl.as_deref() != Some(id) {
            return Err(format!("QUEUED: another agent controls the desktop; read-only/screenshot/shell allowed while waiting (controller={})", ctl.unwrap_or_default()));
        }
    }
    if name == "clipboard_get" || name == "clipboard_set" {
        let m = settings()["clipboardMode"].as_str().unwrap_or("controller").to_string();
        if m == "controller" && controller().as_deref() != agent["id"].as_str() {
            return Err("CLIPBOARD: only the controlling agent may use the clipboard (owner can change in settings.json)".into());
        }
        if m == "ask" && name == "clipboard_get" {
            return Err("CLIPBOARD: owner setting requires per-read approval; ask owner to change clipboardMode".into());
        }
    }
    match name {
        "session_status" => Ok(json!({"approved": approved(agent), "paused": paused(), "agent": agent["name"], "mode": mode_of(agent),
            "platform": std::env::consts::OS, "controller": controller(),
            "queue": queue().iter().map(|e| e["agentId"].clone()).collect::<Vec<_>>(), "tunnel": tunnel_info()})),
        "session_request" => {
            if approved(agent) { return Ok(json!({"pending": false, "approved": true, "mode": mode_of(agent),
                "note": "already approved by owner"})); }
            let purpose: String = a["purpose"].as_str().unwrap_or("see and control this computer").chars().take(300).collect();
            let (choice, mode) = approval_dialog(agent, &purpose);
            if choice == "already" { return Ok(json!({"pending": false, "approved": true, "mode": mode,
                "note": "owner approved in the standby-cua popup"})); }
            if choice == "pending" { return Ok(json!({"pending": true, "approved": approved(agent),
                "note": "approval popup timed out; ask owner to open standby-cua and approve, then call session_request again"})); }
            if choice.is_null() { audit(name, "dialog No/timeout", Some(agent));
                return Ok(json!({"pending": false, "approved": approved(agent), "note": "owner said No or dialog timed out (default No)"})); }
            let forever = choice == "forever";
            set_approval(agent["id"].as_str().unwrap_or(""), choice.as_i64(), forever, Some(mode));
            if mode == "control" { join_queue(agent["id"].as_str().unwrap_or("")); }
            write_json("control.json", &json!({"active": true, "agent": agent["name"], "mode": mode, "since": iso(now_s())}));
            #[cfg(target_os = "windows")] win::ensure_overlay();
            audit(name, &format!("dialog approved {choice} mode={mode}"), Some(agent));
            Ok(json!({"pending": false, "approved": true, "duration": choice, "mode": mode}))
        }
        "session_approve_chat" => {
            let mode = a["mode"].as_str().unwrap_or(mode_of(agent));
            if !["guide","control"].contains(&mode) { return Err("mode must be guide or control".into()); }
            if a["forever"] == true { set_approval(agent["id"].as_str().unwrap_or(""), None, true, Some(mode)); }
            else { let mins = a["duration_minutes"].as_i64().unwrap_or(120);
                if ![30,120,480].contains(&mins) { return Err("duration_minutes must be 30, 120 or 480 (or forever=true)".into()); }
                set_approval(agent["id"].as_str().unwrap_or(""), Some(mins), false, Some(mode)); }
            if mode == "control" { join_queue(agent["id"].as_str().unwrap_or("")); }
            write_json("control.json", &json!({"active": true, "agent": agent["name"], "mode": mode, "since": iso(now_s())}));
            #[cfg(target_os = "windows")] win::ensure_overlay();
            audit(name, &format!("chat-approved mode={mode}"), Some(agent));
            Ok(json!({"approved": true, "forever": a["forever"] == true, "mode": mode}))
        }
        "session_revoke" => { revoke(agent["id"].as_str().unwrap_or("")); audit(name, "", Some(agent)); Ok(json!({"approved": false})) }
        "guide_show" => guide_show(a, agent),
        "guide_next" => guide_command("next", agent),
        "guide_close" => guide_command("close", agent),
        "guide_status" => {
            let state = read_json("guide.json", json!({})); let prog = read_json("guide-progress.json", json!({}));
            if state["id"].is_null() { return Ok(json!({"active": false})); }
            Ok(json!({"active": prog["status"] == "showing", "guide_id": state["id"], "agent": state["agentName"],
                "index": prog["index"].as_u64().unwrap_or(0),
                "total": state["steps"].as_array().map(|s| s.len()).unwrap_or(0),
                "status": prog["status"].as_str().unwrap_or("unknown")}))
        }
        "screen_info" => {
            #[cfg(target_os = "windows")]
            { let (x, y, w, h, mons) = win::screen();
              return Ok(json!({"x":x,"y":y,"width":w,"height":h,"monitors":mons})); }
            #[allow(unreachable_code)]
            { let (w, h) = screen_size()?;
              Ok(json!({"x":0,"y":0,"width":w,"height":h,"monitors":[{"x":0,"y":0,"width":w,"height":h,"primary":true}]})) } }
        "screenshot" => {
            let region = if a["w"].is_number() && a["h"].is_number() { Some((gi(a,"x"), gi(a,"y"), gi(a,"w"), gi(a,"h"))) } else { None };
            let (img, mime) = screenshot_opts(region, a["scale"].as_f64(),
                a["quality"].as_i64().unwrap_or(55), a["max_width"].as_i64().unwrap_or(1024))?;
            let hash = frame_hash(&img);
            if a["if_hash"].as_str() == Some(hash.as_str()) {
                return Ok(json!({"unchanged": true, "frame_hash": hash, "mime": mime}));
            }
            Ok(json!({"image": b64(&img), "mime": mime, "frame_hash": hash, "bytes": img.len()}))
        }
        "window_screenshot" => {
            if is_mac() { return Err(unsup(name, "use screenshot (full/region) on macOS.")); }
            for w in window_list()?["windows"].as_array().cloned().unwrap_or_default() {
                if w["hwnd"].as_i64() == a["hwnd"].as_i64() {
                    let (img, mime) = screenshot_opts(Some((gi(&w,"x"), gi(&w,"y"), gi(&w,"w"), gi(&w,"h"))),
                        a["scale"].as_f64(), a["quality"].as_i64().unwrap_or(55), a["max_width"].as_i64().unwrap_or(1024))?;
                    return Ok(json!({"image": b64(&img), "mime": mime, "frame_hash": frame_hash(&img), "bytes": img.len(), "window": w}));
                } }
            Err("window not found".into())
        }
        "cursor_pos" => {
            #[cfg(target_os = "windows")]
            { let (x, y) = win::cursor(); return Ok(json!({"x": x, "y": y})); }
            if is_mac() { return Err(unsup(name, "install cliclick and use screenshot coordinates.")); }
            let out = xdotool(&["getmouselocation","--shell"])?;
            let get = |k: &str| out.lines().find_map(|l| l.strip_prefix(&format!("{k}="))).and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
            Ok(json!({"x": get("X"), "y": get("Y")}))
        }
        "mouse_move" => { let (x, y) = (gi(a,"x"), gi(a,"y"));
            #[cfg(target_os = "windows")] win::move_to(x, y)?;
            if is_mac() { cliclick(&[&format!("m:{x},{y}")])?; }
            else if !is_win() { xdotool(&["mousemove",&x.to_string(),&y.to_string()])?; }
            Ok(json!({"ok": true})) }
        "click" => {
            let btn = a["button"].as_str().unwrap_or("left");
            if !["left","right","middle"].contains(&btn) { return Err("button left/right/middle".into()); }
            let double = a["double"] == true;
            if is_win() {
                #[cfg(target_os = "windows")]
                { if a["x"].is_number() { win::move_to(gi(a,"x"), gi(a,"y"))?; std::thread::sleep(Duration::from_millis(10)); }
                  win::click(btn, double)?; }
            } else if is_mac() {
                if btn == "middle" { return Err(unsup("middle click on macOS", "cliclick has no middle click.")); }
                let pos = if a["x"].is_number() { format!(":{},{}", gi(a,"x"), gi(a,"y")) } else { String::new() };
                let verb = match (btn, double) { ("left", true) => "dc", ("right", _) => "rc", _ => "c" };
                cliclick(&[&format!("{verb}{pos}")])?;
            } else {
                if a["x"].is_number() { xdotool(&["mousemove",&gi(a,"x").to_string(),&gi(a,"y").to_string()])?; }
                xdotool(&["click","--repeat", if double {"2"} else {"1"}, match btn {"left"=>"1","middle"=>"2",_=>"3"}])?;
            }
            Ok(json!({"ok": true, "button": btn, "double": double}))
        }
        "drag" => { let (x1,y1,x2,y2) = (gi(a,"x1"),gi(a,"y1"),gi(a,"x2"),gi(a,"y2"));
            #[cfg(target_os = "windows")] win::drag(x1, y1, x2, y2)?;
            if is_mac() { cliclick(&[&format!("dd:{x1},{y1}"), &format!("du:{x2},{y2}")])?; }
            else if !is_win() { xdotool(&["mousemove",&x1.to_string(),&y1.to_string(),"mousedown","1","mousemove",&x2.to_string(),&y2.to_string(),"mouseup","1"])?; }
            Ok(json!({"ok": true})) }
        "scroll" => { let amount = gi(a,"amount");
            if is_win() {
                #[cfg(target_os = "windows")]
                { if a["x"].is_number() { win::move_to(gi(a,"x"), gi(a,"y"))?; } win::scroll(amount)?; }
            } else {
                if is_mac() { return Err(unsup(name, "use key_press pageup/pagedown or drag the scrollbar.")); }
                if a["x"].is_number() { xdotool(&["mousemove",&gi(a,"x").to_string(),&gi(a,"y").to_string()])?; }
                xdotool(&["click","--repeat",&amount.abs().to_string(), if amount > 0 {"4"} else {"5"}])?;
            }
            Ok(json!({"ok": true})) }
        "type_text" => { let text: String = gs(a,"text").chars().take(2000).collect();
            #[cfg(target_os = "windows")] win::type_text(&text)?;
            if is_mac() { osa(&format!("tell application \"System Events\" to keystroke {}", serde_json::to_string(&text).unwrap()))?; }
            else if !is_win() { xdotool(&["type","--delay","2","--",&text])?; }
            audit(name, &format!("len={}", text.len()), Some(agent)); Ok(json!({"ok": true})) }
        "key_press" => { let key = gs(a,"key").to_lowercase();
            if is_win() {
                #[cfg(target_os = "windows")]
                { let vk = win::vk_for(&key)?; win::key(vk, false)?; std::thread::sleep(Duration::from_millis(10)); win::key(vk, true)?; }
            } else if is_mac() {
                let codes = [("enter",36),("return",36),("esc",53),("escape",53),("tab",48),("space",49),("backspace",51),("delete",117),("home",115),("end",119),("pageup",116),("pagedown",121),("up",126),("down",125),("left",123),("right",124)];
                if let Some((_, c)) = codes.iter().find(|(k,_)| *k == key) {
                    osa(&format!("tell application \"System Events\" to key code {c}"))?;
                } else if key.chars().count() == 1 {
                    osa(&format!("tell application \"System Events\" to keystroke {}", serde_json::to_string(&key).unwrap()))?;
                } else { return Err(format!("unknown key: {key}")); }
            } else { xdotool(&["key", match key.as_str() {"esc"=>"Escape","enter"=>"Return",k=>k}])?; }
            Ok(json!({"ok": true})) }
        "hotkey" => {
            let keys: Vec<String> = a["keys"].as_array().cloned().unwrap_or_default().iter()
                .map(|k| k.as_str().unwrap_or("").to_lowercase()).collect();
            if is_win() {
                if keys.is_empty() || keys.len() > 5 { return Err("keys 1-5".into()); }
                #[cfg(target_os = "windows")]
                { let vks: Vec<u16> = keys.iter().map(|k| win::vk_for(k)).collect::<Result<_,_>>()?;
                  for v in &vks { win::key(*v, false)?; std::thread::sleep(Duration::from_millis(6)); }
                  for v in vks.iter().rev() { win::key(*v, true)?; } }
            } else if is_mac() {
                let mods = [("ctrl","control down"),("control","control down"),("alt","option down"),("option","option down"),("shift","shift down"),("cmd","command down"),("command","command down"),("win","command down")];
                let main: Vec<&String> = keys.iter().filter(|k| !mods.iter().any(|(m,_)| m == k)).collect();
                if main.len() != 1 { return Err("hotkey needs exactly one non-modifier key".into()); }
                let using: Vec<&str> = keys.iter().filter_map(|k| mods.iter().find(|(m,_)| m == k).map(|(_,v)| *v)).collect();
                osa(&format!("tell application \"System Events\" to keystroke {} using {{{}}}",
                    serde_json::to_string(main[0]).unwrap(), using.join(", ")))?;
            } else {
                let combo = keys.iter().map(|k| if k == "win" { "super" } else { k }).collect::<Vec<_>>().join("+");
                xdotool(&["key", &combo])?;
            }
            Ok(json!({"ok": true}))
        }
        "wait" => { std::thread::sleep(Duration::from_millis(gi(a,"ms").clamp(0, 30000) as u64)); Ok(json!({"ok": true})) }
        "window_list" => window_list(),
        "window_focus" => {
            #[cfg(target_os = "windows")] win::focus(gi(a,"hwnd"))?;
            if is_mac() { return Err(unsup(name, "use open_app with the app path/name on macOS.")); }
            else if is_win() {}
            else if have(&["wmctrl"]).is_some() { run(&["wmctrl","-i","-a",&format!("{:#x}", gi(a,"hwnd"))], None)?; }
            else { xdotool(&["windowactivate", &gi(a,"hwnd").to_string()])?; }
            Ok(json!({"ok": true}))
        }
        "uia_tree" => {
            #[cfg(target_os = "windows")]
            { return win::uia_tree(a["depth"].as_i64().unwrap_or(3)); }
            #[allow(unreachable_code)]
            Err(unsup(name, "UI Automation is Windows-only; use screenshot + coordinates."))
        }
        "uia_invoke" => {
            #[cfg(target_os = "windows")]
            { return win::uia_invoke(gs(a,"name")); }
            #[allow(unreachable_code)]
            Err(unsup(name, "UI Automation is Windows-only; use screenshot + coordinates."))
        }
        "wait_for_text" => {
            #[cfg(target_os = "windows")]
            { let timeout = a["timeout_ms"].as_i64().unwrap_or(10000).clamp(0, 60000) as u64;
              let end = std::time::Instant::now() + Duration::from_millis(timeout);
              while std::time::Instant::now() < end {
                  if win::uia_has_text(gs(a,"text")) { return Ok(json!({"found": true})); }
                  std::thread::sleep(Duration::from_millis(100));
              }
              return Ok(json!({"found": false})); }
            #[allow(unreachable_code)]
            Err(unsup(name, "UI Automation is Windows-only; use screenshot + coordinates."))
        }
        "clipboard_get" => Ok(json!({"text": clipboard_get()?})),
        "clipboard_set" => { clipboard_set(&gs(a,"text").chars().take(10000).collect::<String>())?; Ok(json!({"ok": true})) }
        "batch_actions" => {
            let mut results = Vec::new();
            for act in a["actions"].as_array().cloned().unwrap_or_default() {
                let t = act["tool"].as_str().unwrap_or("");
                if ["batch_actions","session_approve_chat","session_request","guide_show","admin_request","admin_approve_chat","admin_run"].contains(&t) {
                    return Err("nested/session/admin tool not allowed in batch".into());
                }
                results.push(call_tool(t, &act["arguments"], agent)?);
            }
            Ok(json!({"results": results}))
        }
        "wait_for_window" => {
            let title = gs(a,"title").to_lowercase();
            let timeout = a["timeout_ms"].as_i64().unwrap_or(10000).clamp(0, 60000) as u64;
            let end = std::time::Instant::now() + Duration::from_millis(timeout);
            while std::time::Instant::now() < end {
                if let Ok(wl) = window_list() {
                    for w in wl["windows"].as_array().cloned().unwrap_or_default() {
                        if w["title"].as_str().unwrap_or("").to_lowercase().contains(&title) {
                            return Ok(json!({"found": true, "window": w})); } }
                } else { break; }
                std::thread::sleep(Duration::from_millis(150));
            }
            Ok(json!({"found": false}))
        }
        "open_app" => { let path = gs(a,"path");
            if is_win() && !(path.len() > 2 && path.as_bytes()[1] == b':' ) { return Err("absolute exe/path only".into()); }
            #[cfg(target_os = "windows")] win::open_path(path)?;
            if !is_win() {
                let cmd = if is_mac() { "open" } else { "xdg-open" };
                Command::new(cmd).arg(path).stdout(Stdio::null()).stderr(Stdio::null()).spawn().map_err(|e| e.to_string())?;
            }
            audit(name, path, Some(agent)); Ok(json!({"ok": true})) }
        "shell_run" => {
            let cmd = gs(a,"command");
            let first = cmd.split(|c| c == ';' || c == '&' || c == '|').any(|seg| {
                let t = seg.trim_start(); t.starts_with("sudo ") || t == "sudo" || t.starts_with("doas ") });
            let lower = cmd.to_lowercase();
            if first || lower.contains("runas") { return Err("elevation blocked in shell_run; use admin_request + admin_run".into()); }
            let needles = settings()["dangerousNeedles"].as_array().cloned().unwrap_or_default();
            let dangerous = needles.iter().any(|n| n.as_str().map(|s| cmd.contains(s)).unwrap_or(false));
            if dangerous && agent["dangerousDontAsk"] != true {
                if !dangerous_dialog(agent, cmd) { return Err("dangerous command refused: owner said No / no dialog available".into()); }
                audit(name, "dangerous approved once", Some(agent));
            }
            audit(name, cmd, Some(agent));
            let timeout = Duration::from_millis(a["timeout_ms"].as_i64().unwrap_or(60000).clamp(0, 120000) as u64);
            let mut c = if cfg!(target_os="windows") { let mut c = Command::new("cmd"); c.args(["/C", cmd]);
                            #[cfg(target_os = "windows")]
                            { use std::os::windows::process::CommandExt; c.creation_flags(0x08000000); } // CREATE_NO_WINDOW
                            c }
                        else { let mut c = Command::new("/bin/sh"); c.args(["-c", cmd]); c };
            if let Some(cwd) = a["cwd"].as_str() { c.current_dir(cwd); }
            let mut child = c.stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(|e| e.to_string())?;
            let start = std::time::Instant::now();
            loop {
                match child.try_wait().map_err(|e| e.to_string())? {
                    Some(_) => { let o = child.wait_with_output().map_err(|e| e.to_string())?;
                        return Ok(json!({"exit": o.status.code(), "exit_code": o.status.code(), "stdout": String::from_utf8_lossy(&o.stdout).chars().take(20000).collect::<String>(),
                            "stderr": String::from_utf8_lossy(&o.stderr).chars().take(20000).collect::<String>()})); }
                    None if start.elapsed() > timeout => { let _ = child.kill();
                        return Ok(json!({"exit": null, "timeout": true, "stdout": ""})); }
                    None => std::thread::sleep(Duration::from_millis(50)),
                }
            }
        }
        "file_list" => { let p = expand(gs(a,"path"));
            let mut entries: Vec<Value> = fs::read_dir(&p).map_err(|e| e.to_string())?.flatten().take(500).map(|e| {
                let md = e.metadata().ok();
                json!({"name": e.file_name().to_string_lossy(), "dir": md.as_ref().map(|m| m.is_dir()).unwrap_or(false),
                       "size": md.filter(|m| m.is_file()).map(|m| m.len())})
            }).collect();
            entries.sort_by_key(|e| e["name"].as_str().unwrap_or("").to_string());
            Ok(json!({"path": p.to_string_lossy(), "entries": entries})) }
        "file_read" => { let p = expand(gs(a,"path"));
            let data = fs::read(&p).map_err(|e| e.to_string())?;
            let max = a["max_bytes"].as_i64().unwrap_or(1_000_000).clamp(0, 1_000_000) as usize;
            let data = &data[..data.len().min(max)];
            if data.contains(&0) { return Err("binary file refused".into()); }
            Ok(json!({"path": p.to_string_lossy(), "content": String::from_utf8_lossy(data)})) }
        "file_write" => { assert_not_system(gs(a,"path"))?; let p = expand(gs(a,"path"));
            if a["create_parent"] == true { if let Some(par) = p.parent() { fs::create_dir_all(par).map_err(|e| e.to_string())?; } }
            let content: String = gs(a,"content").chars().take(1_000_000).collect();
            if a["append"] == true {
                let mut f = fs::OpenOptions::new().create(true).append(true).open(&p).map_err(|e| e.to_string())?;
                f.write_all(content.as_bytes()).map_err(|e| e.to_string())?;
            } else { fs::write(&p, content).map_err(|e| e.to_string())?; }
            audit(name, &p.to_string_lossy(), Some(agent));
            Ok(json!({"ok": true, "path": p.to_string_lossy()})) }
        "file_delete" => { assert_not_system(gs(a,"path"))?; let p = expand(gs(a,"path"));
            if a["permanent"] == true {
                if p.is_dir() { fs::remove_dir_all(&p) } else { fs::remove_file(&p) }.map_err(|e| e.to_string())?;
            } else if is_win() {
                #[cfg(target_os = "windows")] win::recycle(&p.to_string_lossy())?;
            } else {
                let trash = expand(if is_mac() { "~/.Trash" } else { "~/.local/share/Trash/files" });
                fs::create_dir_all(&trash).map_err(|e| e.to_string())?;
                let base = p.file_name().unwrap_or_default().to_string_lossy().to_string();
                let mut dest = trash.join(&base); let mut n = 1;
                while dest.exists() { dest = trash.join(format!("{base}.{n}")); n += 1; }
                fs::rename(&p, &dest).map_err(|e| e.to_string())?;
            }
            audit(name, &p.to_string_lossy(), Some(agent)); Ok(json!({"ok": true})) }
        "process_list" => {
            #[cfg(target_os = "windows")]
            { return Ok(win::process_list()); }
            #[allow(unreachable_code)]
            let (_, out, _) = run(&["ps","-axo","pid=,rss=,comm="], None)?;
            let mut procs: Vec<Value> = out.lines().filter_map(|l| {
                let f: Vec<&str> = l.split_whitespace().collect();
                if f.len() < 3 { return None; }
                Some(json!({"pid": f[0].parse::<i64>().unwrap_or(0), "rss_kb": f[1].parse::<i64>().unwrap_or(0), "name": f[2..].join(" ")}))
            }).collect();
            procs.sort_by_key(|p| -p["rss_kb"].as_i64().unwrap_or(0)); procs.truncate(500);
            Ok(json!({"processes": procs}))
        }
        "process_kill" => { let pid = gi(a,"pid");
            if pid <= 1 || pid == std::process::id() as i64 { return Err("refusing to kill pid<=1 or the server itself".into()); }
            #[cfg(target_os = "windows")]
            { let pname = win::process_kill(pid)?;
              audit(name, &format!("pid={pid} name={pname}"), Some(agent));
              return Ok(json!({"ok": true, "pid": pid, "name": pname})); }
            #[allow(unreachable_code)]
            { run(&["kill", &pid.to_string()], None)?;
              audit(name, &pid.to_string(), Some(agent)); Ok(json!({"ok": true})) } }
        "admin_request" | "admin_approve_chat" | "admin_run" => {
            if !is_win() { return Err(unsup(name, "per-target admin flow is Windows-only; owner runs sudo themselves in their terminal.")); }
            let kind = gs(a, "kind"); let target = gs(a, "target"); let reason = gs(a, "reason");
            if !["app", "shell"].contains(&kind) { return Err("kind app|shell".into()); }
            if target.is_empty() || target.len() > 2000 { return Err("target required, cap 2000".into()); }
            if kind == "app" && !(target.len() > 2 && target.as_bytes()[1] == b':') { return Err("app target must be absolute path".into()); }
            let hash = sha(&format!("{kind}\n{target}"));
            let write_grant = |reason: &str| {
                let expires = iso(now_s() + 600);
                write_json("admin-grant.json", &json!({"hash": hash, "kind": kind, "target": target,
                    "reason": reason, "expires": expires}));
                expires
            };
            match name {
                "admin_request" => {
                    if reason.is_empty() || reason.len() > 500 { return Err("reason required, cap 500".into()); }
                    if agent["adminAlways"] == true {
                        let expires = write_grant(reason);
                        audit(name, &format!("adminAlways granted {kind} {target}"), Some(agent));
                        return Ok(json!({"pending": false, "granted": true, "hash": hash, "expires": expires,
                            "note": "owner setting: this agent admin always allowed (revocable in settings); UAC still owner"}));
                    }
                    write_json("admin-pending.json", &json!({"hash": hash, "kind": kind, "target": target,
                        "reason": reason, "agentId": agent["id"], "agentName": agent["name"], "requested": iso(now_s())}));
                    audit(name, &format!("{kind} {target} reason={reason}"), Some(agent));
                    // Native popup on the owner's PC, default No, exact target+reason.
                    #[cfg(target_os = "windows")]
                    {
                        let granted = win::confirm_dialog("standby-cua — administrator request",
                            &format!("Agent '{}' requests ADMINISTRATOR access.\n\nKind: {kind}\nTarget: {target}\nReason: {reason}\n\nYes = one-time grant (10 min, single use). UAC prompt is still yours. No is the default.",
                                agent["name"].as_str().unwrap_or("?")));
                        let _ = fs::remove_file(home().join("admin-pending.json"));
                        if granted {
                            let expires = write_grant(reason);
                            audit(name, "owner popup Yes", Some(agent));
                            return Ok(json!({"pending": false, "granted": true, "hash": hash, "expires": expires, "single_use": true}));
                        }
                        return Ok(json!({"pending": false, "granted": false, "hash": hash, "note": "owner said No (default)"}));
                    }
                    #[allow(unreachable_code)]
                    Ok(json!({"pending": true, "hash": hash}))
                }
                "admin_approve_chat" => {
                    if gs(a, "hash").to_lowercase() != hash { return Err("hash mismatch: chat approval must bind exact kind+target".into()); }
                    let expires = write_grant(reason);
                    audit(name, &format!("chat-approved {kind} {target}"), Some(agent));
                    Ok(json!({"granted": true, "hash": hash, "expires": expires, "single_use": true}))
                }
                _ => { // admin_run
                    let grant = read_json("admin-grant.json", json!({}));
                    if grant["hash"] != hash || grant["kind"] != kind || grant["target"] != target {
                        return Err("no admin grant for this exact target: admin_request popup Yes or chat approve first".into());
                    }
                    if grant["expires"].as_str().and_then(parse_iso).unwrap_or(0) <= now_s() {
                        let _ = fs::remove_file(home().join("admin-grant.json"));
                        return Err("admin grant expired (10min), request again".into());
                    }
                    let _ = fs::remove_file(home().join("admin-grant.json")); // single use
                    audit(name, &format!("CONSUMED grant {kind} {target}"), Some(agent));
                    #[cfg(target_os = "windows")]
                    {
                        if kind == "app" { win::run_elevated(target, "")?; }
                        else {
                            let script = std::env::temp_dir().join(format!("standby-cua-admin-{}.ps1", rand_hex(4)));
                            fs::write(&script, target).map_err(|e| e.to_string())?;
                            win::run_elevated("powershell.exe",
                                &format!("-NoProfile -ExecutionPolicy RemoteSigned -File \"{}\"", script.to_string_lossy()))?;
                        }
                    }
                    Ok(json!({"ok": true, "kind": kind, "target": target,
                        "note": "UAC prompt still the owner; grant consumed (single use)"}))
                }
            }
        }
        _ => Err(format!("unknown tool: {name}")),
    }
}
fn tools() -> Value { serde_json::from_str(TOOLS_JSON).unwrap_or(json!([])) }
fn mcp(req: &Value, agent: &Value) -> Value {
    let id = req["id"].clone();
    let ok = |result: Value| json!({"jsonrpc":"2.0","id":id,"result":result});
    match req["method"].as_str().unwrap_or("") {
        "initialize" => ok(json!({"protocolVersion":"2024-11-05","capabilities":{"tools":{}},
            "serverInfo":{"name":"standby-cua","version":VERSION},
            "instructions":"Locked by default. Call session_status, then session_request (owner approves Guide or Control on-screen, default No). Guide = AI points, owner clicks. Control = full desktop. session_revoke locks immediately. Tunnel URL may change on restart (Quick Tunnel); ask owner for the current URL."})),
        "ping" => ok(json!({})),
        "tools/list" => ok(json!({"tools": tools()})),
        "tools/call" => {
            let name = req["params"]["name"].as_str().unwrap_or("");
            match call_tool(name, &req["params"]["arguments"], agent) {
                Ok(r) => {
                    // Screenshot: send image ONCE as MCP image content (was duplicated
                    // base64 in text + structuredContent = 2x tunnel traffic).
                    if let Some(img) = r["image"].as_str() {
                        let mut meta = r.clone();
                        if let Some(o) = meta.as_object_mut() { o.remove("image"); }
                        return ok(json!({"content": [
                            {"type":"image","data": img, "mimeType": r["mime"].as_str().unwrap_or("image/jpeg")},
                            {"type":"text","text": meta.to_string()}],
                            "structuredContent": meta, "isError": false}));
                    }
                    let mut content = vec![json!({"type":"text","text": r.to_string()})];
                    // Verify every visible action by default (saves a round-trip);
                    // opt out with return_screenshot=false.
                    let verify = req["params"]["arguments"]["return_screenshot"].as_bool()
                        .unwrap_or(INPUT.contains(&name) || name == "open_app");
                    if verify && name != "screenshot" {
                        std::thread::sleep(Duration::from_millis(120)); // let UI settle
                        if let Ok((img, mime)) = screenshot_opts(None, None, 50, 960) {
                            content.push(json!({"type":"image","data": b64(&img), "mimeType": mime}));
                        }
                    }
                    ok(json!({"content": content, "structuredContent": r, "isError": false}))
                }
                Err(e) => ok(json!({"content":[{"type":"text","text": e}], "isError": true})),
            }
        }
        _ => json!({"jsonrpc":"2.0","id":id,"error":{"code":-32601,"message":"method not found"}}),
    }
}

// ---------- HTTP server ----------
fn handle(mut stream: TcpStream) {
    let mut reader = BufReader::new(match stream.try_clone() { Ok(s) => s, Err(_) => return });
    let mut line = String::new(); if reader.read_line(&mut line).is_err() { return; }
    let parts: Vec<&str> = line.split_whitespace().collect();
    if parts.len() < 2 { return; }
    let (method, path) = (parts[0], parts[1]);
    let (mut len, mut token) = (0usize, String::new());
    loop { let mut h = String::new(); if reader.read_line(&mut h).is_err() || h.trim().is_empty() { break; }
        let hl = h.to_lowercase();
        if let Some(v) = hl.strip_prefix("content-length:") { len = v.trim().parse().unwrap_or(0); }
        if let Some(v) = h.splitn(2, ':').nth(1) { if hl.starts_with("x-cua-token:") { token = v.trim().into(); } }
    }
    let mut body = vec![0u8; len.min(4_000_000)]; let _ = reader.read_exact(&mut body);
    if method == "GET" && path.starts_with("/stream") {
        // MJPEG video feedback for clients that can consume a stream.
        // Approved agents only; only changed frames are sent.
        let Some(agent) = resolve(&token) else {
            let _ = write!(stream, "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"); return; };
        if !approved(&agent) {
            let _ = write!(stream, "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"); return; }
        let q = |k: &str, d: i64| path.split(['?', '&']).find_map(|p| p.strip_prefix(&format!("{k}=")))
            .and_then(|v| v.parse().ok()).unwrap_or(d);
        let fps = q("fps", 5).clamp(1, 15) as u64;
        let width = q("max_width", 960).clamp(320, 1920);
        let quality = q("quality", 50).clamp(20, 85);
        if write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n").is_err() { return; }
        let mut last = String::new();
        loop {
            if !approved(&agent) { break; }
            match screenshot_opts(None, None, quality, width) {
                Ok((img, _)) => {
                    let h = frame_hash(&img);
                    if h != last {
                        last = h;
                        if write!(stream, "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: {}\r\n\r\n", img.len()).is_err() { break; }
                        if stream.write_all(&img).is_err() || write!(stream, "\r\n").is_err() || stream.flush().is_err() { break; }
                    }
                }
                Err(_) => break,
            }
            std::thread::sleep(Duration::from_millis(1000 / fps));
        }
        return;
    }
    let req: Value = serde_json::from_slice(&body).unwrap_or(json!({}));
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let (code, resp) = match (method, path) {
        ("GET", "/health") => (200, json!({"ok": true, "version": VERSION, "platform": std::env::consts::OS,
            "agents": agents().len(), "controller": controller(), "tunnel": tunnel_info()})),
        ("POST", "/pair") => match pair(&req) { Ok(r) => (200, r), Err(e) => (403, json!({"ok": false, "error": e})) },
        ("POST", "/mcp") => match resolve(&token) {
            Some(agent) => (200, mcp(&req, &agent)),
            None => (401, json!({"jsonrpc":"2.0","id":req["id"],"error":{"code":-32001,
                "message":"unauthorized: pair first (POST /pair with the owner's 6-digit code), then send X-CUA-Token"}})),
        },
        _ => (404, json!({"error": "not found: GET /health, GET /stream (MJPEG, approved token), POST /pair, POST /mcp"})),
    };
    let payload = resp.to_string();
    let _ = write!(stream, "HTTP/1.1 {code} OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{payload}", payload.len());
}
fn serve() { telegram_poller();
    let port: u16 = std::env::var("CUA_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(18766);
    let bind = std::env::var("CUA_BIND").unwrap_or_else(|_| "127.0.0.1".into());
    let listener = TcpListener::bind((bind.as_str(), port)).expect("bind failed");
    eprintln!("standby-cua {VERSION} (Rust) listening on {bind}:{port} — LOCKED by default");
    for s in listener.incoming().flatten() { std::thread::spawn(move || handle(s)); }
}
// ---------- stdio bridge (Glama/Docker/.mcpb) ----------
fn bridge() {
    let stdin = std::io::stdin();
    for line in stdin.lock().lines().map_while(Result::ok) {
        if line.trim().is_empty() { continue; }
        let req: Value = serde_json::from_str(&line).unwrap_or(json!({}));
        let id = req["id"].clone();
        let resp = match req["method"].as_str().unwrap_or("") {
            "initialize" => json!({"jsonrpc":"2.0","id":id,"result":{"protocolVersion":"2024-11-05",
                "capabilities":{"tools":{}},"serverInfo":{"name":"standby-cua","version":VERSION},
                "instructions":"Locked by default. session_status -> session_request (owner approves Guide/Control) -> tools -> session_revoke."}}),
            "ping" => json!({"jsonrpc":"2.0","id":id,"result":{}}),
            "tools/list" => json!({"jsonrpc":"2.0","id":id,"result":{"tools": tools()}}),
            "tools/call" => {
                let url = std::env::var("STANDBY_CUA_URL").unwrap_or_else(|_| "http://127.0.0.1:18766".into());
                let token = std::env::var("STANDBY_CUA_TOKEN").unwrap_or_default();
                match forward(&url, &token, &req) {
                    Ok(r) => r,
                    Err(e) => json!({"jsonrpc":"2.0","id":id,"result":{"content":[{"type":"text",
                        "text": format!("LOCKED/UNAVAILABLE: local standby-cua server not reachable ({e}). Install/run standby-cua, pair, and set STANDBY_CUA_URL/STANDBY_CUA_TOKEN.")}],"isError":true}}),
                }
            }
            _ => json!({"jsonrpc":"2.0","id":id,"error":{"code":-32601,"message":"method not found"}}),
        };
        println!("{resp}");
    }
}
fn forward(url: &str, token: &str, req: &Value) -> Result<Value, String> {
    let hostport = url.trim_start_matches("http://").trim_end_matches('/');
    let mut stream = TcpStream::connect(hostport).map_err(|e| e.to_string())?;
    let body = req.to_string();
    write!(stream, "POST /mcp HTTP/1.1\r\nHost: {hostport}\r\nContent-Type: application/json\r\nX-CUA-Token: {token}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len())
        .map_err(|e| e.to_string())?;
    let mut raw = String::new(); stream.read_to_string(&mut raw).map_err(|e| e.to_string())?;
    let json_part = raw.split("\r\n\r\n").nth(1).ok_or("bad HTTP response")?;
    serde_json::from_str(json_part).map_err(|e| e.to_string())
}
// ---------- owner CLI ----------
fn find_agent(q: &str) -> Option<Value> { agents().into_iter().find(|a| a["name"] == q || a["id"] == q) }
fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(|s| s.as_str()) {
        None | Some("serve") => serve(),
        Some("bridge") => bridge(),
        Some("pair-code") => println!("{}", make_pairing_code()),
        Some("agents") => { for a in agents() { println!("{} [{}] mode={} approved={}", a["name"], a["id"], mode_of(&a), approved(&a)); } }
        Some("approve") => {
            let Some(a) = args.get(1).and_then(|q| find_agent(q)) else { eprintln!("agent not found"); std::process::exit(1); };
            let arg2 = args.get(2).map(|s| s.as_str()).unwrap_or("120");
            let mode = args.iter().find(|s| *s == "guide" || *s == "control").map(|s| s.as_str());
            if arg2 == "forever" { set_approval(a["id"].as_str().unwrap_or(""), None, true, mode); }
            else { set_approval(a["id"].as_str().unwrap_or(""), arg2.parse().ok(), false, mode); }
            if mode != Some("guide") { join_queue(a["id"].as_str().unwrap_or("")); }
            println!("approved {}", a["name"]);
        }
        Some("mode") => {
            let (Some(a), Some(m)) = (args.get(1).and_then(|q| find_agent(q)), args.get(2)) else { eprintln!("usage: mode <agent> guide|control"); std::process::exit(1); };
            let mut list = agents(); for x in &mut list { if x["id"] == a["id"] { x["mode"] = json!(m); } }
            write_json("agents.json", &json!(list)); println!("{} mode={m}", a["name"]);
        }
        Some("revoke") => {
            let Some(a) = args.get(1).and_then(|q| find_agent(q)) else { eprintln!("agent not found"); std::process::exit(1); };
            revoke(a["id"].as_str().unwrap_or("")); println!("revoked {}", a["name"]);
        }
        Some("rename") => {
            let (Some(a), Some(new)) = (args.get(1).and_then(|q| find_agent(q)), args.get(2)) else { eprintln!("usage: rename <agent> <new>"); std::process::exit(1); };
            let mut list = agents();
            let others: Vec<Value> = list.iter().filter(|x| x["id"] != a["id"]).cloned().collect();
            let name = unique_name(new, &others);
            for x in &mut list { if x["id"] == a["id"] { x["name"] = json!(name); } }
            write_json("agents.json", &json!(list)); println!("renamed to {name}");
        }
        Some("remove") => {
            let Some(a) = args.get(1).and_then(|q| find_agent(q)) else { eprintln!("agent not found"); std::process::exit(1); };
            revoke(a["id"].as_str().unwrap_or(""));
            let list: Vec<Value> = agents().into_iter().filter(|x| x["id"] != a["id"]).collect();
            write_json("agents.json", &json!(list)); println!("removed {}", a["name"]);
        }
        Some("reduce-animations") => {
            let on = args.get(1).map(|s| s == "on").unwrap_or(false);
            let mut cfg = read_json("config.json", json!({})); cfg["reduceAnimations"] = json!(on);
            write_json("config.json", &cfg); println!("reduceAnimations={on}");
        }
        Some("telegram") => { match (args.get(1),args.get(2)) { (Some(tok),Some(chat))=>{write_json("telegram.json",&json!({"botToken":tok,"chatId":chat}));println!("telegram approval configured for chat {chat} (token stored locally only)");} _=>{println!("telegram configured: {}",telegram_cfg().is_some());eprintln!("usage: telegram <bot-token> <chat-id>");} } }
        Some("tunnel") => println!("{}", tunnel_info()),
        Some("--gui") | Some("gui") => {
            #[cfg(feature = "gui")] gui::run_gui();
            #[cfg(not(feature = "gui"))] eprintln!("build with --features gui");
        }
        Some("--approve-popup") => {
            #[cfg(feature = "gui")] gui::run_approve_popup();
            #[cfg(not(feature = "gui"))] eprintln!("build with --features gui");
        }
        Some("--guide-overlay") => {
            #[cfg(feature = "gui")] gui::run_guide_overlay();
            #[cfg(not(feature = "gui"))] eprintln!("build with --features gui");
        }
        Some("--overlay") => {
            #[cfg(feature = "gui")] gui::run_control_overlay();
            #[cfg(not(feature = "gui"))] eprintln!("build with --features gui");
        }
        Some("--version") | Some("-V") => println!("standby-cua {VERSION}"),
        Some(other) => { eprintln!("unknown command {other}\nusage: serve|bridge|pair-code|agents|approve|mode|revoke|rename|remove|reduce-animations|tunnel|gui"); std::process::exit(2); }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn iso_roundtrip() { for t in [0, 1_700_000_000, 1_798_512_000] { assert_eq!(parse_iso(&iso(t)), Some(t)); } }
    #[test] fn forty_tools() {
        let t = tools(); let arr = t.as_array().unwrap();
        assert_eq!(arr.len(), 40);
        for tool in arr { assert!(tool["description"].as_str().unwrap().len() > 250, "{}", tool["name"]); }
    }
    #[test] fn b64_known() { assert_eq!(b64(b"hello"), "aGVsbG8="); assert_eq!(b64(b"hi"), "aGk="); }
    #[test] fn unique_names() {
        let ex = vec![json!({"name":"Muse"}), json!({"name":"Muse 2"})];
        assert_eq!(unique_name("Muse", &ex), "Muse 3");
    }
}
