//! Native Windows backend: real Win32 capture/input/windows/clipboard/UIA.
//! Pure FFI, no extra crates, no PowerShell. All 40 tools work natively.
#![allow(non_snake_case, dead_code)]
use serde_json::{json, Value};
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU64, Ordering};
use std::sync::OnceLock;

type H = *mut c_void;
const NULL: H = std::ptr::null_mut();

#[repr(C)] #[derive(Clone, Copy, Default)] struct Point { x: i32, y: i32 }
#[repr(C)] #[derive(Clone, Copy, Default)] struct Rect { l: i32, t: i32, r: i32, b: i32 }
#[repr(C)] struct Msg { hwnd: H, message: u32, w: usize, l: isize, time: u32, pt: Point, private: u32 }

#[link(name = "user32")] extern "system" {
    fn SetProcessDpiAwarenessContext(v: isize) -> i32;
    fn GetSystemMetrics(i: i32) -> i32;
    fn GetDC(h: H) -> H; fn ReleaseDC(h: H, dc: H) -> i32;
    fn GetCursorPos(p: *mut Point) -> i32; fn SetCursorPos(x: i32, y: i32) -> i32;
    fn SendInput(n: u32, inputs: *const Input, size: i32) -> u32;
    fn EnumWindows(cb: extern "system" fn(H, isize) -> i32, l: isize) -> i32;
    fn IsWindowVisible(h: H) -> i32; fn IsIconic(h: H) -> i32;
    fn GetWindowTextW(h: H, buf: *mut u16, n: i32) -> i32;
    fn GetWindowRect(h: H, r: *mut Rect) -> i32;
    fn GetWindowThreadProcessId(h: H, pid: *mut u32) -> u32;
    fn GetForegroundWindow() -> H; fn SetForegroundWindow(h: H) -> i32;
    fn ShowWindow(h: H, cmd: i32) -> i32; fn BringWindowToTop(h: H) -> i32;
    fn AttachThreadInput(a: u32, b: u32, attach: i32) -> i32;
    fn EnumDisplayMonitors(dc: H, clip: *const Rect, cb: extern "system" fn(H, H, *mut Rect, isize) -> i32, l: isize) -> i32;
    fn GetMonitorInfoW(mon: H, info: *mut MonitorInfo) -> i32;
    fn OpenClipboard(h: H) -> i32; fn CloseClipboard() -> i32; fn EmptyClipboard() -> i32;
    fn GetClipboardData(fmt: u32) -> H; fn SetClipboardData(fmt: u32, h: H) -> H;
    fn MessageBoxW(h: H, text: *const u16, cap: *const u16, ty: u32) -> i32;
    fn RegisterClassExW(c: *const WndClassEx) -> u16;
    fn CreateWindowExW(ex: u32, cls: *const u16, name: *const u16, style: u32, x: i32, y: i32, w: i32, h: i32, parent: H, menu: H, inst: H, param: H) -> H;
    fn DefWindowProcW(h: H, m: u32, w: usize, l: isize) -> isize;
    fn GetMessageW(m: *mut Msg, h: H, min: u32, max: u32) -> i32;
    fn TranslateMessage(m: *const Msg) -> i32; fn DispatchMessageW(m: *const Msg) -> isize;
    fn PostQuitMessage(code: i32); fn DestroyWindow(h: H) -> i32;
    fn SetTimer(h: H, id: usize, ms: u32, cb: H) -> usize;
    fn InvalidateRect(h: H, r: *const Rect, erase: i32) -> i32;
    fn BeginPaint(h: H, ps: *mut PaintStruct) -> H; fn EndPaint(h: H, ps: *const PaintStruct) -> i32;
    fn SetLayeredWindowAttributes(h: H, key: u32, alpha: u8, flags: u32) -> i32;
    fn SetWindowPos(h: H, after: H, x: i32, y: i32, w: i32, ht: i32, flags: u32) -> i32;
    fn GetClientRect(h: H, r: *mut Rect) -> i32;
    fn MessageBeep(ty: u32) -> i32; fn UpdateWindow(h: H) -> i32;
    fn GetAsyncKeyState(vk: i32) -> i16; fn LoadCursorW(inst: H, name: usize) -> H;
}
#[link(name = "gdi32")] extern "system" {
    fn CreateCompatibleDC(dc: H) -> H; fn CreateCompatibleBitmap(dc: H, w: i32, h: i32) -> H;
    fn SelectObject(dc: H, o: H) -> H; fn DeleteObject(o: H) -> i32; fn DeleteDC(dc: H) -> i32;
    fn BitBlt(dst: H, x: i32, y: i32, w: i32, h: i32, src: H, sx: i32, sy: i32, rop: u32) -> i32;
    fn CreatePen(style: i32, width: i32, color: u32) -> H;
    fn GetStockObject(i: i32) -> H;
    fn Rectangle(dc: H, l: i32, t: i32, r: i32, b: i32) -> i32;
    fn CreateSolidBrush(color: u32) -> H; fn FillRect(dc: H, r: *const Rect, brush: H) -> i32;
    fn SetTextColor(dc: H, c: u32) -> u32; fn SetBkMode(dc: H, m: i32) -> i32;
    fn DrawTextW(dc: H, text: *const u16, n: i32, r: *mut Rect, fmt: u32) -> i32;
    fn CreateFontW(h: i32, w: i32, esc: i32, orient: i32, weight: i32, italic: u32, ul: u32, so: u32, cs: u32, op: u32, cp: u32, q: u32, pf: u32, face: *const u16) -> H;
    fn Polygon(dc: H, pts: *const Point, n: i32) -> i32; fn Ellipse(dc: H, l: i32, t: i32, r: i32, b: i32) -> i32;
}
#[link(name = "kernel32")] extern "system" {
    fn GetModuleHandleW(name: *const u16) -> H;
    fn GlobalAlloc(flags: u32, bytes: usize) -> H; fn GlobalLock(h: H) -> *mut c_void;
    fn GlobalUnlock(h: H) -> i32; fn GlobalFree(h: H) -> H; fn GlobalSize(h: H) -> usize;
    fn OpenProcess(access: u32, inherit: i32, pid: u32) -> H;
    fn TerminateProcess(h: H, code: u32) -> i32; fn CloseHandle(h: H) -> i32;
    fn QueryFullProcessImageNameW(h: H, flags: u32, buf: *mut u16, size: *mut u32) -> i32;
    fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> H;
    fn Process32FirstW(snap: H, e: *mut ProcessEntry) -> i32;
    fn Process32NextW(snap: H, e: *mut ProcessEntry) -> i32;
    fn GetCurrentThreadId() -> u32; fn Sleep(ms: u32);
    fn GetLastError() -> u32;
}
#[link(name = "psapi")] extern "system" { fn GetProcessMemoryInfo(h: H, counters: *mut u8, cb: u32) -> i32; }
#[link(name = "shell32")] extern "system" {
    fn ShellExecuteW(h: H, op: *const u16, file: *const u16, params: *const u16, dir: *const u16, show: i32) -> H;
    fn SHFileOperationW(op: *mut ShFileOp) -> i32;
}
#[link(name = "ole32")] extern "system" {
    fn CoInitializeEx(reserved: H, coinit: u32) -> i32; fn CoUninitialize();
    fn CoCreateInstance(clsid: *const Guid, outer: H, ctx: u32, iid: *const Guid, out: *mut H) -> i32;
    fn CreateStreamOnHGlobal(h: H, delete_on_release: i32, stream: *mut H) -> i32;
    fn GetHGlobalFromStream(stream: H, h: *mut H) -> i32;
}
#[link(name = "oleaut32")] extern "system" {
    fn SysAllocString(s: *const u16) -> *mut u16; fn SysFreeString(s: *mut u16);
    fn VariantClear(v: *mut Variant) -> i32;
}
#[link(name = "gdiplus")] extern "system" {
    fn GdiplusStartup(token: *mut usize, input: *const GdiplusStartupInput, output: H) -> i32;
    fn GdipCreateBitmapFromHBITMAP(hbmp: H, hpal: H, bitmap: *mut H) -> i32;
    fn GdipCreateBitmapFromScan0(w: i32, h: i32, stride: i32, fmt: i32, scan0: *mut u8, bitmap: *mut H) -> i32;
    fn GdipGetImageGraphicsContext(image: H, graphics: *mut H) -> i32;
    fn GdipSetInterpolationMode(g: H, mode: i32) -> i32;
    fn GdipDrawImageRectI(g: H, image: H, x: i32, y: i32, w: i32, h: i32) -> i32;
    fn GdipDeleteGraphics(g: H) -> i32; fn GdipDisposeImage(image: H) -> i32;
    fn GdipGetImageEncodersSize(num: *mut u32, size: *mut u32) -> i32;
    fn GdipGetImageEncoders(num: u32, size: u32, encoders: *mut u8) -> i32;
    fn GdipSaveImageToStream(image: H, stream: H, clsid: *const Guid, params: *const EncoderParams) -> i32;
}

#[repr(C)] #[derive(Clone, Copy)] struct Guid { d1: u32, d2: u16, d3: u16, d4: [u8; 8] }
#[repr(C)] struct MonitorInfo { size: u32, monitor: Rect, work: Rect, flags: u32 }
#[repr(C)] struct ProcessEntry { size: u32, usage: u32, pid: u32, heap: usize, module: u32, threads: u32, parent: u32, pri: i32, flags: u32, exe: [u16; 260] }
#[repr(C)] struct ShFileOp { hwnd: H, func: u32, from: *const u16, to: *const u16, flags: u16, aborted: i32, mappings: H, progress: *const u16 }
#[repr(C)] struct GdiplusStartupInput { version: u32, callback: H, suppress_bg: i32, suppress_ext: i32 }
#[repr(C)] struct EncoderParam { guid: Guid, count: u32, ty: u32, value: H }
#[repr(C)] struct EncoderParams { count: u32, param: [EncoderParam; 1] }
#[repr(C)] struct Variant { vt: u16, r1: u16, r2: u16, r3: u16, val: usize, pad: usize }
#[repr(C)] struct WndClassEx { size: u32, style: u32, proc_: H, cls_extra: i32, wnd_extra: i32, inst: H, icon: H, cursor: H, bg: H, menu: *const u16, class: *const u16, icon_sm: H }
#[repr(C)] struct PaintStruct { dc: H, erase: i32, paint: Rect, restore: i32, inc_update: i32, reserved: [u8; 32] }

#[repr(C)] #[derive(Clone, Copy, Default)]
struct MouseInput { dx: i32, dy: i32, data: u32, flags: u32, time: u32, extra: usize }
#[repr(C)] #[derive(Clone, Copy, Default)]
struct KeyInput { vk: u16, scan: u16, flags: u32, time: u32, extra: usize }
#[repr(C)] #[derive(Clone, Copy)]
union InputUnion { mi: MouseInput, ki: KeyInput, pad: [u64; 4] }
#[repr(C)] #[derive(Clone, Copy)]
struct Input { ty: u32, u: InputUnion }

fn wide(s: &str) -> Vec<u16> { s.encode_utf16().chain([0]).collect() }
fn from_wide(buf: &[u16]) -> String { String::from_utf16_lossy(&buf[..buf.iter().position(|&c| c == 0).unwrap_or(buf.len())]) }
static DPI: AtomicBool = AtomicBool::new(false);
fn dpi() { if !DPI.swap(true, Ordering::SeqCst) { unsafe { SetProcessDpiAwarenessContext(-4); } } }
fn err(what: &str) -> String { format!("{what} failed (Win32 error {})", unsafe { GetLastError() }) }

// ---------- screen / screenshot ----------
pub fn screen() -> (i64, i64, i64, i64, Value) {
    dpi();
    unsafe {
        let (x, y) = (GetSystemMetrics(76), GetSystemMetrics(77));
        let (w, h) = (GetSystemMetrics(78), GetSystemMetrics(79));
        let mut mons: Vec<Value> = Vec::new();
        extern "system" fn cb(mon: H, _dc: H, _r: *mut Rect, l: isize) -> i32 {
            let mons = unsafe { &mut *(l as *mut Vec<Value>) };
            let mut info = MonitorInfo { size: std::mem::size_of::<MonitorInfo>() as u32, monitor: Rect::default(), work: Rect::default(), flags: 0 };
            if unsafe { GetMonitorInfoW(mon, &mut info) } != 0 {
                mons.push(json!({"x": info.monitor.l, "y": info.monitor.t,
                    "width": info.monitor.r - info.monitor.l, "height": info.monitor.b - info.monitor.t,
                    "primary": info.flags & 1 != 0}));
            }
            1
        }
        EnumDisplayMonitors(NULL, std::ptr::null(), cb, &mut mons as *mut _ as isize);
        if mons.is_empty() { mons.push(json!({"x": x, "y": y, "width": w, "height": h, "primary": true})); }
        (x as i64, y as i64, w as i64, h as i64, json!(mons))
    }
}
static BOUNDS: [AtomicI64; 4] = [AtomicI64::new(0), AtomicI64::new(0), AtomicI64::new(0), AtomicI64::new(0)];
static BOUNDS_AT: AtomicU64 = AtomicU64::new(0);
pub fn screen_bounds() -> (i64, i64, i64, i64) {
    dpi();
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0);
    if BOUNDS[2].load(Ordering::Relaxed) > 0 && now.saturating_sub(BOUNDS_AT.load(Ordering::Relaxed)) < 2000 {
        return (BOUNDS[0].load(Ordering::Relaxed), BOUNDS[1].load(Ordering::Relaxed), BOUNDS[2].load(Ordering::Relaxed), BOUNDS[3].load(Ordering::Relaxed));
    }
    let b = unsafe { (GetSystemMetrics(76) as i64, GetSystemMetrics(77) as i64, GetSystemMetrics(78) as i64, GetSystemMetrics(79) as i64) };
    for (i, v) in [b.0, b.1, b.2, b.3].iter().enumerate() { BOUNDS[i].store(*v, Ordering::Relaxed); }
    BOUNDS_AT.store(now, Ordering::Relaxed); b
}
pub fn screenshot(region: Option<(i64, i64, i64, i64)>, scale: Option<f64>, quality: i64, max_width: i64) -> Result<(Vec<u8>, &'static str), String> {
    let (sx, sy, sw, sh) = screen_bounds();
    let (x, y, w, h) = region.unwrap_or((sx, sy, sw, sh));
    if w <= 0 || h <= 0 || w > 16384 || h > 16384 { return Err("bad region".into()); }
    let mut sc = scale.unwrap_or(0.0);
    if sc == 0.0 && max_width > 0 && w > max_width { sc = max_width as f64 / w as f64; }
    if sc != 0.0 && !(0.1..=2.0).contains(&sc) { return Err("scale 0.1-2".into()); }
    unsafe {
        let screen_dc = GetDC(NULL); if screen_dc.is_null() { return Err(err("GetDC")); }
        let mem_dc = CreateCompatibleDC(screen_dc);
        let bmp = CreateCompatibleBitmap(screen_dc, w as i32, h as i32);
        let old = SelectObject(mem_dc, bmp);
        // CAPTUREBLT (0x40000000) so layered windows are included.
        let ok = BitBlt(mem_dc, 0, 0, w as i32, h as i32, screen_dc, x as i32, y as i32, 0x00CC0020 | 0x40000000);
        SelectObject(mem_dc, old); DeleteDC(mem_dc); ReleaseDC(NULL, screen_dc);
        if ok == 0 { DeleteObject(bmp); return Err(err("BitBlt screenshot")); }
        let result = encode_jpeg(bmp, w as i32, h as i32, sc, quality.clamp(10, 95) as u32);
        DeleteObject(bmp);
        result.map(|b| (b, "image/jpeg"))
    }
}
static JPEG_CLSID: OnceLock<Guid> = OnceLock::new();
unsafe fn jpeg_clsid() -> Guid {
    *JPEG_CLSID.get_or_init(|| unsafe {
        let mut token: usize = 0;
        let input = GdiplusStartupInput { version: 1, callback: NULL, suppress_bg: 0, suppress_ext: 0 };
        GdiplusStartup(&mut token, &input, NULL); // token intentionally kept for process life
        let (mut num, mut size) = (0u32, 0u32);
        GdipGetImageEncodersSize(&mut num, &mut size);
        let mut buf = vec![0u8; size as usize];
        GdipGetImageEncoders(num, size, buf.as_mut_ptr());
        let mut clsid = Guid { d1: 0xb96b3caf, d2: 0x0728, d3: 0x11d3, d4: [0x9d, 0x7b, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e] };
        for i in 0..num as usize {
            let base = buf.as_ptr().add(i * 104);
            let mime_ptr = *(base.add(16 + 16 + 8 * 4) as *const *const u16);
            if !mime_ptr.is_null() {
                let mime: Vec<u16> = (0..32).map(|k| *mime_ptr.add(k)).take_while(|&c| c != 0).collect();
                if String::from_utf16_lossy(&mime) == "image/jpeg" { clsid = *(base as *const Guid); break; }
            }
        }
        clsid
    })
}
unsafe fn encode_jpeg(hbmp: H, w: i32, h: i32, scale: f64, quality: u32) -> Result<Vec<u8>, String> {
    let clsid = jpeg_clsid();
    let mut image: H = NULL;
    if GdipCreateBitmapFromHBITMAP(hbmp, NULL, &mut image) != 0 { return Err("GdipCreateBitmapFromHBITMAP failed".into()); }
    let mut scaled: H = NULL;
    if scale != 0.0 && (scale - 1.0).abs() > 0.001 {
        let (nw, nh) = (((w as f64) * scale) as i32, ((h as f64) * scale) as i32);
        if GdipCreateBitmapFromScan0(nw.max(1), nh.max(1), 0, 2498570, std::ptr::null_mut(), &mut scaled) == 0 {
            let mut g: H = NULL;
            if GdipGetImageGraphicsContext(scaled, &mut g) == 0 {
                GdipSetInterpolationMode(g, 3); // Bilinear (fast)
                GdipDrawImageRectI(g, image, 0, 0, nw.max(1), nh.max(1));
                GdipDeleteGraphics(g);
            }
        }
    }
    let use_image = if scaled.is_null() { image } else { scaled };
    let mut stream: H = NULL;
    if CreateStreamOnHGlobal(NULL, 1, &mut stream) != 0 { return Err("CreateStreamOnHGlobal failed".into()); }
    let q = quality;
    let params = EncoderParams { count: 1, param: [EncoderParam {
        guid: Guid { d1: 0x1d5be4b5, d2: 0xfa4a, d3: 0x452d, d4: [0x9c, 0xdd, 0x5d, 0xb3, 0x51, 0x05, 0xe7, 0xeb] },
        count: 1, ty: 4, value: &q as *const u32 as H }] }; // EncoderParameterValueTypeLong=4
    let st = GdipSaveImageToStream(use_image, stream, &clsid, &params);
    let mut bytes = Vec::new();
    if st == 0 {
        let mut hg: H = NULL;
        if GetHGlobalFromStream(stream, &mut hg) == 0 && !hg.is_null() {
            let n = GlobalSize(hg);
            let p = GlobalLock(hg) as *const u8;
            if !p.is_null() { bytes = std::slice::from_raw_parts(p, n).to_vec(); GlobalUnlock(hg); }
        }
    }
    // IStream::Release = vtable[2]
    let vtbl = *(stream as *const *const usize);
    let release: extern "system" fn(H) -> u32 = std::mem::transmute(*vtbl.add(2));
    release(stream);
    if !scaled.is_null() { GdipDisposeImage(scaled); }
    GdipDisposeImage(image);
    if bytes.is_empty() { Err(format!("JPEG encode failed (GDI+ status {st})")) } else { Ok(bytes) }
}

// ---------- input ----------
fn send(inputs: &[Input]) -> Result<(), String> {
    let n = unsafe { SendInput(inputs.len() as u32, inputs.as_ptr(), std::mem::size_of::<Input>() as i32) };
    if n as usize == inputs.len() { Ok(()) } else { Err(err("SendInput (blocked by UIPI/elevated window?)")) }
}
fn mouse(flags: u32, data: u32) -> Input { Input { ty: 0, u: InputUnion { mi: MouseInput { dx: 0, dy: 0, data, flags, time: 0, extra: 0 } } } }
fn key_in(vk: u16, scan: u16, flags: u32) -> Input { Input { ty: 1, u: InputUnion { ki: KeyInput { vk, scan, flags, time: 0, extra: 0 } } } }
pub fn cursor() -> (i64, i64) { dpi(); let mut p = Point::default(); unsafe { GetCursorPos(&mut p); } (p.x as i64, p.y as i64) }
fn set_cursor(x: i64, y: i64) -> Result<(), String> {
    let (sx, sy, sw, sh) = screen_bounds();
    if x < sx || y < sy || x >= sx + sw || y >= sy + sh { return Err(format!("coordinates out of screen: {x},{y}")); }
    if unsafe { SetCursorPos(x as i32, y as i32) } == 0 { Err(err("SetCursorPos")) } else { Ok(()) }
}
/// Smooth interpolated move (ease-in-out, ~60fps) so the owner can SEE
/// where the AI cursor goes instead of it teleporting.
pub fn move_to(x: i64, y: i64) -> Result<(), String> {
    let (x0, y0) = cursor();
    let dist = (((x - x0) as f64).powi(2) + ((y - y0) as f64).powi(2)).sqrt();
    if dist < 3.0 { return set_cursor(x, y); }
    let dur_ms = (dist * 0.22).clamp(70.0, 320.0);
    let steps = ((dur_ms / 16.0).ceil() as i64).max(4);
    for i in 1..=steps {
        let t = i as f64 / steps as f64;
        let e = if t < 0.5 { 4.0 * t * t * t } else { 1.0 - (-2.0 * t + 2.0).powi(3) / 2.0 };
        set_cursor(x0 + ((x - x0) as f64 * e).round() as i64, y0 + ((y - y0) as f64 * e).round() as i64)?;
        if i < steps { unsafe { Sleep(16); } }
    }
    set_cursor(x, y)
}
pub fn click(button: &str, double: bool) -> Result<(), String> {
    let (down, up) = match button { "left" => (0x0002, 0x0004), "right" => (0x0008, 0x0010), "middle" => (0x0020, 0x0040), _ => return Err("button left/right/middle".into()) };
    for _ in 0..if double { 2 } else { 1 } {
        send(&[mouse(down, 0)])?; unsafe { Sleep(15); } send(&[mouse(up, 0)])?; unsafe { Sleep(25); }
    } Ok(())
}
pub fn drag(x1: i64, y1: i64, x2: i64, y2: i64) -> Result<(), String> {
    move_to(x1, y1)?; unsafe { Sleep(25); } send(&[mouse(0x0002, 0)])?;
    let steps = ((((x2-x1) as f64).powi(2) + ((y2-y1) as f64).powi(2)).sqrt() / 40.0).clamp(8.0, 24.0) as i64;
    for i in 1..=steps { set_cursor(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps)?; unsafe { Sleep(9); } }
    send(&[mouse(0x0004, 0)])
}
pub fn scroll(amount: i64) -> Result<(), String> {
    if amount.abs() > 50 { return Err("amount -50..50".into()); }
    send(&[mouse(0x0800, (amount * 120) as i32 as u32)])
}
pub fn type_text(text: &str) -> Result<(), String> {
    // Batch 16 UTF-16 units per SendInput (visible typing, far fewer syscalls).
    let units: Vec<u16> = text.encode_utf16().collect();
    for chunk in units.chunks(16) {
        let mut inputs = Vec::with_capacity(chunk.len() * 2);
        for &unit in chunk { inputs.push(key_in(0, unit, 0x0004)); inputs.push(key_in(0, unit, 0x0004 | 0x0002)); }
        send(&inputs)?;
        if units.len() > 16 { unsafe { Sleep(6); } }
    } Ok(())
}
pub fn vk_for(key: &str) -> Result<u16, String> {
    let k = key.to_lowercase();
    let vk = match k.as_str() {
        "enter" | "return" => 0x0D, "esc" | "escape" => 0x1B, "tab" => 0x09, "space" => 0x20,
        "backspace" => 0x08, "delete" | "del" => 0x2E, "home" => 0x24, "end" => 0x23,
        "pageup" | "pgup" => 0x21, "pagedown" | "pgdn" => 0x22,
        "up" => 0x26, "down" => 0x28, "left" => 0x25, "right" => 0x27,
        "ctrl" | "control" => 0x11, "alt" => 0x12, "shift" => 0x10,
        "win" | "cmd" | "command" | "super" | "meta" => 0x5B,
        "capslock" => 0x14, "insert" => 0x2D, "printscreen" => 0x2C,
        _ if k.len() == 2 && k.starts_with('f') && k[1..].parse::<u16>().map(|n| (1..=12).contains(&n)).unwrap_or(false) =>
            0x70 + k[1..].parse::<u16>().unwrap() - 1,
        _ if k.chars().count() == 1 => k.to_uppercase().chars().next().unwrap() as u16,
        _ => return Err(format!("unknown key: {key}")),
    };
    Ok(vk)
}
pub fn key(vk: u16, up: bool) -> Result<(), String> {
    // AI-sent Esc must not trigger the owner's Esc takeover pause.
    if vk == 0x1B { AI_ESC_AT.store(now_ms(), Ordering::Relaxed); }
    send(&[key_in(vk, 0, if up { 0x0002 } else { 0 })])
}
static AI_ESC_AT: AtomicU64 = AtomicU64::new(0);
static PAUSED: AtomicBool = AtomicBool::new(false);
static BTN: [AtomicI64; 4] = [AtomicI64::new(0), AtomicI64::new(0), AtomicI64::new(0), AtomicI64::new(0)];
fn now_ms() -> u64 { std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0) }
fn set_paused(paused: bool) {
    PAUSED.store(paused, Ordering::Relaxed);
    crate::write_json("pause.json", &json!({"paused": paused, "since": crate::iso(crate::now_s())}));
    crate::audit(if paused { "esc_pause" } else { "hand_back" }, "owner", None);
}

// ---------- windows ----------
fn process_name(pid: u32) -> String {
    unsafe {
        let h = OpenProcess(0x1000, 0, pid); // PROCESS_QUERY_LIMITED_INFORMATION
        if h.is_null() { return String::new(); }
        let mut buf = [0u16; 1024]; let mut n = 1024u32;
        let ok = QueryFullProcessImageNameW(h, 0, buf.as_mut_ptr(), &mut n);
        CloseHandle(h);
        if ok == 0 { return String::new(); }
        let path = from_wide(&buf[..n as usize]);
        path.rsplit('\\').next().unwrap_or("").trim_end_matches(".exe").to_string()
    }
}
pub fn windows() -> Value {
    dpi();
    let mut list: Vec<Value> = Vec::new();
    extern "system" fn cb(h: H, l: isize) -> i32 {
        let list = unsafe { &mut *(l as *mut Vec<Value>) };
        unsafe {
            if IsWindowVisible(h) != 0 {
                let mut buf = [0u16; 512];
                let n = GetWindowTextW(h, buf.as_mut_ptr(), 512);
                if n > 0 {
                    let title = from_wide(&buf[..n as usize]);
                    let mut r = Rect::default(); GetWindowRect(h, &mut r);
                    let mut pid = 0u32; GetWindowThreadProcessId(h, &mut pid);
                    list.push(json!({"hwnd": h as i64, "title": title, "process": process_name(pid), "pid": pid,
                        "x": r.l, "y": r.t, "w": r.r - r.l, "h": r.b - r.t}));
                }
            }
        }
        1
    }
    unsafe { EnumWindows(cb, &mut list as *mut _ as isize); }
    json!({"windows": list})
}
pub fn focus(hwnd: i64) -> Result<(), String> {
    unsafe {
        let h = hwnd as H;
        if IsIconic(h) != 0 { ShowWindow(h, 9); } // SW_RESTORE
        let fg = GetForegroundWindow();
        let mut pid = 0u32;
        let fg_thread = GetWindowThreadProcessId(fg, &mut pid);
        let my_thread = GetCurrentThreadId();
        if fg_thread != my_thread { AttachThreadInput(my_thread, fg_thread, 1); }
        BringWindowToTop(h);
        let ok = SetForegroundWindow(h);
        if fg_thread != my_thread { AttachThreadInput(my_thread, fg_thread, 0); }
        if ok == 0 && GetForegroundWindow() != h { Err(err("SetForegroundWindow")) } else { Ok(()) }
    }
}

// ---------- clipboard ----------
pub fn clipboard_get() -> Result<String, String> {
    unsafe {
        if OpenClipboard(NULL) == 0 { return Err(err("OpenClipboard")); }
        let h = GetClipboardData(13); // CF_UNICODETEXT
        let text = if h.is_null() { String::new() } else {
            let p = GlobalLock(h) as *const u16;
            if p.is_null() { String::new() } else {
                let n = GlobalSize(h) / 2;
                let s = from_wide(std::slice::from_raw_parts(p, n.min(1_000_000)));
                GlobalUnlock(h); s
            }
        };
        CloseClipboard(); Ok(text)
    }
}
pub fn clipboard_set(text: &str) -> Result<(), String> {
    unsafe {
        let units: Vec<u16> = text.encode_utf16().chain([0]).collect();
        let h = GlobalAlloc(0x0002, units.len() * 2); // GMEM_MOVEABLE
        if h.is_null() { return Err(err("GlobalAlloc")); }
        let p = GlobalLock(h) as *mut u16;
        std::ptr::copy_nonoverlapping(units.as_ptr(), p, units.len());
        GlobalUnlock(h);
        if OpenClipboard(NULL) == 0 { GlobalFree(h); return Err(err("OpenClipboard")); }
        EmptyClipboard();
        let ok = SetClipboardData(13, h);
        CloseClipboard();
        if ok.is_null() { GlobalFree(h); Err(err("SetClipboardData")) } else { Ok(()) }
    }
}

// ---------- processes ----------
pub fn process_list() -> Value {
    let mut procs: Vec<Value> = Vec::new();
    unsafe {
        let snap = CreateToolhelp32Snapshot(0x00000002, 0); // TH32CS_SNAPPROCESS
        if snap as isize == -1 { return json!({"processes": procs, "count": 0}); }
        let mut e: ProcessEntry = std::mem::zeroed();
        e.size = std::mem::size_of::<ProcessEntry>() as u32;
        let mut more = Process32FirstW(snap, &mut e);
        while more != 0 {
            let mut mem_mb = 0.0f64;
            let h = OpenProcess(0x1000, 0, e.pid);
            if !h.is_null() {
                let mut counters = [0u8; 80];
                // PROCESS_MEMORY_COUNTERS: cb, PageFaultCount, PeakWorkingSetSize, WorkingSetSize...
                if GetProcessMemoryInfo(h, counters.as_mut_ptr(), 72) != 0 {
                    let ws = *(counters.as_ptr().add(24) as *const usize);
                    mem_mb = (ws as f64 / 1048576.0 * 10.0).round() / 10.0;
                }
                CloseHandle(h);
            }
            procs.push(json!({"name": from_wide(&e.exe).trim_end_matches(".exe"), "pid": e.pid, "memory_mb": mem_mb}));
            more = Process32NextW(snap, &mut e);
        }
        CloseHandle(snap);
    }
    procs.sort_by(|a, b| b["memory_mb"].as_f64().partial_cmp(&a["memory_mb"].as_f64()).unwrap_or(std::cmp::Ordering::Equal));
    procs.truncate(500);
    let count = procs.len();
    json!({"processes": procs, "count": count})
}
pub fn process_kill(pid: i64) -> Result<String, String> {
    if pid <= 4 || pid == std::process::id() as i64 { return Err("cannot kill system/server itself".into()); }
    let name = process_name(pid as u32);
    if ["System", "Registry", "smss", "csrss", "wininit", "winlogon", "services", "lsass", "svchost", "dwm", "explorer"]
        .iter().any(|c| c.eq_ignore_ascii_case(&name)) { return Err("critical system process refused".into()); }
    unsafe {
        let h = OpenProcess(0x0001, 0, pid as u32); // PROCESS_TERMINATE
        if h.is_null() { return Err(err("OpenProcess")); }
        let ok = TerminateProcess(h, 1); CloseHandle(h);
        if ok == 0 { Err(err("TerminateProcess")) } else { Ok(name) }
    }
}

// ---------- dialogs / shell / admin ----------
pub fn confirm_dialog(title: &str, text: &str) -> bool {
    // MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2 (default No) | MB_TOPMOST | MB_SETFOREGROUND
    unsafe { MessageBeep(0x30); MessageBoxW(NULL, wide(text).as_ptr(), wide(title).as_ptr(), 0x04 | 0x30 | 0x100 | 0x40000 | 0x10000) == 6 }
}
pub fn open_path(path: &str) -> Result<(), String> {
    let r = unsafe { ShellExecuteW(NULL, wide("open").as_ptr(), wide(path).as_ptr(), std::ptr::null(), std::ptr::null(), 1) };
    if r as isize > 32 { Ok(()) } else { Err(format!("ShellExecute failed ({})", r as isize)) }
}
pub fn run_elevated(file: &str, params: &str) -> Result<(), String> {
    let r = unsafe { ShellExecuteW(NULL, wide("runas").as_ptr(), wide(file).as_ptr(), wide(params).as_ptr(), std::ptr::null(), 1) };
    if r as isize > 32 { Ok(()) } else { Err("UAC declined or launch failed".into()) }
}
pub fn recycle(path: &str) -> Result<(), String> {
    let mut from = wide(path); from.push(0);
    let mut op = ShFileOp { hwnd: NULL, func: 0x0003, from: from.as_ptr(), to: std::ptr::null(),
        flags: 0x0040 | 0x0010 | 0x0004, aborted: 0, mappings: NULL, progress: std::ptr::null() }; // ALLOWUNDO|NOCONFIRMATION|SILENT
    let rc = unsafe { SHFileOperationW(&mut op) };
    if rc == 0 && op.aborted == 0 { Ok(()) } else { Err(format!("recycle failed ({rc})")) }
}

// ---------- UIA (COM vtable FFI) ----------
struct Com(H);
impl Drop for Com { fn drop(&mut self) { if !self.0.is_null() { unsafe { call::<extern "system" fn(H) -> u32>(self.0, 2)(self.0); } } } }
unsafe fn call<F>(obj: H, idx: usize) -> F { let vtbl = *(obj as *const *const usize); std::mem::transmute_copy(&*vtbl.add(idx)) }
struct Uia { automation: Com }
impl Uia {
    fn new() -> Result<Uia, String> {
        unsafe {
            CoInitializeEx(NULL, 2); // COINIT_APARTMENTTHREADED (may already be init)
            let clsid = Guid { d1: 0xff48dba4, d2: 0x60ef, d3: 0x4201, d4: [0xaa, 0x87, 0x54, 0x10, 0x3e, 0xef, 0x59, 0x4e] };
            let iid = Guid { d1: 0x30cbe57d, d2: 0xd9d0, d3: 0x452a, d4: [0xab, 0x13, 0x7a, 0xc5, 0xac, 0x48, 0x25, 0xee] };
            let mut obj: H = NULL;
            let hr = CoCreateInstance(&clsid, NULL, 1, &iid, &mut obj); // CLSCTX_INPROC_SERVER
            if hr < 0 || obj.is_null() { return Err(format!("UIAutomation unavailable (HRESULT {hr:#x})")); }
            Ok(Uia { automation: Com(obj) })
        }
    }
    fn foreground(&self) -> Result<Com, String> {
        unsafe {
            let mut el: H = NULL;
            // IUIAutomation::ElementFromHandle = vtable 6
            let hr = call::<extern "system" fn(H, H, *mut H) -> i32>(self.automation.0, 6)(self.automation.0, GetForegroundWindow(), &mut el);
            if hr < 0 || el.is_null() { Err("no foreground window element".into()) } else { Ok(Com(el)) }
        }
    }
    fn true_condition(&self) -> Result<Com, String> {
        unsafe {
            let mut c: H = NULL;
            let hr = call::<extern "system" fn(H, *mut H) -> i32>(self.automation.0, 27)(self.automation.0, &mut c);
            if hr < 0 || c.is_null() { Err("CreateTrueCondition failed".into()) } else { Ok(Com(c)) }
        }
    }
}
unsafe fn el_bstr(el: H, idx: usize) -> String {
    let mut s: *mut u16 = std::ptr::null_mut();
    let hr = call::<extern "system" fn(H, *mut *mut u16) -> i32>(el, idx)(el, &mut s);
    if hr < 0 || s.is_null() { return String::new(); }
    let mut n = 0; while *s.add(n) != 0 && n < 4096 { n += 1; }
    let out = from_wide(std::slice::from_raw_parts(s, n));
    SysFreeString(s); out
}
unsafe fn el_rect(el: H) -> (i64, i64, i64, i64) {
    #[repr(C)] struct DRect { l: f64, t: f64, r: f64, b: f64 }
    let mut r = DRect { l: 0.0, t: 0.0, r: 0.0, b: 0.0 };
    // get_CurrentBoundingRectangle = vtable 42 (tagRECT of doubles)
    let hr = call::<extern "system" fn(H, *mut DRect) -> i32>(el, 42)(el, &mut r);
    if hr < 0 { (0, 0, 0, 0) } else { (r.l as i64, r.t as i64, (r.r - r.l) as i64, (r.b - r.t) as i64) }
}
const CONTROL_TYPES: &[(i32, &str)] = &[(50000,"Button"),(50001,"Calendar"),(50002,"CheckBox"),(50003,"ComboBox"),(50004,"Edit"),(50005,"Hyperlink"),(50006,"Image"),(50007,"ListItem"),(50008,"List"),(50009,"Menu"),(50010,"MenuBar"),(50011,"MenuItem"),(50012,"ProgressBar"),(50013,"RadioButton"),(50014,"ScrollBar"),(50015,"Slider"),(50016,"Spinner"),(50017,"StatusBar"),(50018,"Tab"),(50019,"TabItem"),(50020,"Text"),(50021,"ToolBar"),(50022,"ToolTip"),(50023,"Tree"),(50024,"TreeItem"),(50025,"Custom"),(50026,"Group"),(50027,"Thumb"),(50028,"DataGrid"),(50029,"DataItem"),(50030,"Document"),(50031,"SplitButton"),(50032,"Window"),(50033,"Pane"),(50034,"Header"),(50035,"HeaderItem"),(50036,"Table"),(50037,"TitleBar"),(50038,"Separator")];
unsafe fn el_info(el: H, depth: i64) -> Value {
    let mut ct = 0i32;
    call::<extern "system" fn(H, *mut i32) -> i32>(el, 20)(el, &mut ct); // CurrentControlType
    let (x, y, w, h) = el_rect(el);
    json!({"depth": depth, "name": el_bstr(el, 22), // CurrentName
        "type": CONTROL_TYPES.iter().find(|(id, _)| *id == ct).map(|(_, n)| *n).unwrap_or("Custom"),
        "x": x, "y": y, "w": w, "h": h})
}
pub fn uia_tree(depth: i64) -> Result<Value, String> {
    if !(1..=6).contains(&depth) { return Err("depth 1-6".into()); }
    let uia = Uia::new()?;
    let root = uia.foreground()?;
    unsafe {
        let mut walker: H = NULL;
        // get_ControlViewWalker = vtable 14
        let hr = call::<extern "system" fn(H, *mut H) -> i32>(uia.automation.0, 14)(uia.automation.0, &mut walker);
        if hr < 0 || walker.is_null() { return Err("ControlViewWalker unavailable".into()); }
        let walker = Com(walker);
        let mut out: Vec<Value> = Vec::new();
        fn walk(walker: H, el: H, d: i64, max: i64, out: &mut Vec<Value>) {
            if d > max || out.len() >= 300 { return; }
            out.push(unsafe { el_info(el, d) });
            if d == max { return; }
            unsafe {
                let mut child: H = NULL;
                // IUIAutomationTreeWalker::GetFirstChildElement = 4, GetNextSiblingElement = 6
                if call::<extern "system" fn(H, H, *mut H) -> i32>(walker, 4)(walker, el, &mut child) < 0 { return; }
                while !child.is_null() && out.len() < 300 {
                    walk(walker, child, d + 1, max, out);
                    let mut next: H = NULL;
                    let hr = call::<extern "system" fn(H, H, *mut H) -> i32>(walker, 6)(walker, child, &mut next);
                    Com(child);
                    if hr < 0 { break; }
                    child = next;
                }
                if !child.is_null() { Com(child); }
            }
        }
        walk(walker.0, root.0, 0, depth, &mut out);
        Ok(json!({"elements": out}))
    }
}
fn uia_find(name: &str, substring: bool) -> Result<Option<Com>, String> {
    let uia = Uia::new()?;
    let root = uia.foreground()?;
    unsafe {
        if !substring {
            // CreatePropertyCondition(UIA_NamePropertyId=30005, VARIANT BSTR) = vtable 29
            let bstr = SysAllocString(wide(name).as_ptr());
            let mut var = Variant { vt: 8, r1: 0, r2: 0, r3: 0, val: bstr as usize, pad: 0 };
            let mut cond: H = NULL;
            let hr = call::<extern "system" fn(H, i32, *const Variant, *mut H) -> i32>(uia.automation.0, 29)
                (uia.automation.0, 30005, &var, &mut cond);
            VariantClear(&mut var);
            if hr >= 0 && !cond.is_null() {
                let cond = Com(cond);
                let mut el: H = NULL;
                // IUIAutomationElement::FindFirst(TreeScope_Descendants=4, cond) = vtable 5
                let hr = call::<extern "system" fn(H, i32, H, *mut H) -> i32>(root.0, 5)(root.0, 4, cond.0, &mut el);
                if hr >= 0 && !el.is_null() { return Ok(Some(Com(el))); }
            }
        }
        // Substring fallback: FindAll descendants, match CurrentName contains.
        let cond = uia.true_condition()?;
        let mut arr: H = NULL;
        let hr = call::<extern "system" fn(H, i32, H, *mut H) -> i32>(root.0, 6)(root.0, 4, cond.0, &mut arr);
        if hr < 0 || arr.is_null() { return Ok(None); }
        let arr = Com(arr);
        let mut len = 0i32;
        call::<extern "system" fn(H, *mut i32) -> i32>(arr.0, 3)(arr.0, &mut len);
        let needle = name.to_lowercase();
        for i in 0..len.min(2000) {
            let mut el: H = NULL;
            if call::<extern "system" fn(H, i32, *mut H) -> i32>(arr.0, 4)(arr.0, i, &mut el) < 0 || el.is_null() { continue; }
            let el = Com(el);
            if el_bstr(el.0, 22).to_lowercase().contains(&needle) { return Ok(Some(el)); }
        }
        Ok(None)
    }
}
pub fn uia_invoke(name: &str) -> Result<Value, String> {
    let el = uia_find(name, true)?.ok_or("element not found by name")?;
    unsafe {
        let mut pat: H = NULL;
        // GetCurrentPattern(UIA_InvokePatternId=10000) = vtable 16
        let hr = call::<extern "system" fn(H, i32, *mut H) -> i32>(el.0, 16)(el.0, 10000, &mut pat);
        if hr >= 0 && !pat.is_null() {
            let pat = Com(pat);
            let hr = call::<extern "system" fn(H) -> i32>(pat.0, 3)(pat.0); // Invoke
            if hr >= 0 { return Ok(json!({"ok": true, "via": "invoke"})); }
        }
        let (x, y, w, h) = el_rect(el.0);
        let (cx, cy) = (x + w / 2, y + h / 2);
        move_to(cx, cy)?; click("left", false)?;
        Ok(json!({"ok": true, "via": "click", "x": cx, "y": cy}))
    }
}
pub fn uia_has_text(text: &str) -> bool { uia_find(text, true).map(|o| o.is_some()).unwrap_or(false) }

// ---------- Guide / control overlay (orange frame + step card) ----------
static OVERLAY_RUNNING: AtomicBool = AtomicBool::new(false);
pub fn ensure_overlay() {
    if OVERLAY_RUNNING.swap(true, Ordering::SeqCst) { return; }
    std::thread::spawn(|| { overlay_loop(); OVERLAY_RUNNING.store(false, Ordering::SeqCst); });
}
fn read_home_json(name: &str) -> Value {
    read_home_json_opt(name).unwrap_or(json!({}))
}
/// None = file missing/unreadable/mid-rename (transient), NOT "inactive".
/// The overlay must never destroy itself on a transient read failure:
/// control.json is rewritten on every tool call, so a read landing in the
/// rename window used to make the orange frame vanish mid-session.
fn read_home_json_opt(name: &str) -> Option<Value> {
    std::fs::read_to_string(crate::home().join(name)).ok()
        .and_then(|s| serde_json::from_str(&s).ok())
}
fn overlay_loop() {
    dpi();
    unsafe {
        let class = wide("standby-cua-overlay");
        let wc = WndClassEx { size: std::mem::size_of::<WndClassEx>() as u32, style: 0,
            proc_: overlay_proc as H, cls_extra: 0, wnd_extra: 0, inst: GetModuleHandleW(std::ptr::null()),
            icon: NULL, cursor: LoadCursorW(NULL, 32512), bg: NULL, // IDC_ARROW
            menu: std::ptr::null(), class: class.as_ptr(), icon_sm: NULL };
        RegisterClassExW(&wc);
        let (sx, sy, sw, sh, _) = screen();
        // WS_POPUP | WS_VISIBLE; layered + topmost + toolwindow + NOACTIVATE.
        // No WS_EX_TRANSPARENT: WM_NCHITTEST passes clicks through everywhere
        // except the paused "Hand back to AI" button.
        let hwnd = CreateWindowExW(0x00080000 | 0x00000008 | 0x00000080 | 0x08000000,
            class.as_ptr(), wide("standby-cua").as_ptr(), 0x80000000 | 0x10000000,
            sx as i32, sy as i32, sw as i32, sh as i32, NULL, NULL, GetModuleHandleW(std::ptr::null()), NULL);
        if hwnd.is_null() {
            let _ = std::fs::write(crate::home().join("overlay-error.txt"), err("CreateWindowExW overlay"));
            return;
        }
        SetLayeredWindowAttributes(hwnd, 0x000000, 255, 0x00000001); // color key black = transparent
        ShowWindow(hwnd, 5); // SW_SHOW
        SetWindowPos(hwnd, -1isize as H, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); // TOPMOST|NOMOVE|NOSIZE|NOACTIVATE
        UpdateWindow(hwnd);
        SetTimer(hwnd, 1, 33, NULL); // ~30fps cursor follow, partial repaint only
        let mut msg: Msg = std::mem::zeroed();
        while GetMessageW(&mut msg, NULL, 0, 0) > 0 { TranslateMessage(&msg); DispatchMessageW(&msg); }
    }
}
extern "system" fn overlay_proc(hwnd: H, message: u32, w: usize, l: isize) -> isize {
    unsafe {
        match message {
            0x0113 => { // WM_TIMER ~30fps: follow cursor (partial repaint), check state 2x/s
                static TICK: AtomicU64 = AtomicU64::new(0);
                static LAST: [AtomicI64; 2] = [AtomicI64::new(-9999), AtomicI64::new(-9999)];
                static STATE_HASH: AtomicU64 = AtomicU64::new(0);
                let tick = TICK.fetch_add(1, Ordering::Relaxed);
                { // Owner Esc = human takeover pause (edge-triggered, ~30fps).
                  // AI-sent Esc is ignored for 700ms (see key()).
                    static ESC_DOWN: AtomicBool = AtomicBool::new(false);
                    let down = GetAsyncKeyState(0x1B) as u16 & 0x8000 != 0;
                    if down && !ESC_DOWN.swap(true, Ordering::Relaxed)
                        && !PAUSED.load(Ordering::Relaxed)
                        && now_ms().saturating_sub(AI_ESC_AT.load(Ordering::Relaxed)) > 700 {
                        set_paused(true);
                        InvalidateRect(hwnd, std::ptr::null(), 0);
                    }
                    if !down { ESC_DOWN.store(false, Ordering::Relaxed); }
                }
                if tick % 15 == 0 { // ~2x/s: persist topmost/visible, check state
                    static INACTIVE: AtomicU64 = AtomicU64::new(0);
                    // Re-assert topmost + visible every check: other topmost
                    // windows, focus changes, Win+D etc. used to bury/hide the
                    // frame and nothing ever brought it back.
                    if IsWindowVisible(hwnd) == 0 { ShowWindow(hwnd, 8); } // SW_SHOWNOACTIVATE
                    SetWindowPos(hwnd, -1isize as H, 0, 0, 0, 0,
                        0x0001 | 0x0002 | 0x0010 | 0x0040); // NOSIZE|NOMOVE|NOACTIVATE|SHOWWINDOW, HWND_TOPMOST
                    // Full repaint 1x/s so frame/pill can never stay erased
                    // by a partial-repaint/clip glitch.
                    if tick % 30 == 0 { InvalidateRect(hwnd, std::ptr::null(), 0); }
                    let guide = read_home_json_opt("guide.json");
                    let prog = read_home_json_opt("guide-progress.json");
                    let control = read_home_json_opt("control.json");
                    let guide_active = guide.as_ref().map(|g| g["id"].is_string()).unwrap_or(false)
                        && prog.as_ref().map(|p| p["status"] == "showing").unwrap_or(false);
                    let control_active = control.as_ref().map(|c| c["active"] == true).unwrap_or(false);
                    // Explicitly inactive = a state file was read successfully
                    // and says so. Missing/corrupt (mid-rename) = unknown, keep
                    // showing. Destroy only after ~3s of explicit inactivity
                    // (revoke/lock/expiry), never on one bad read.
                    // Approval expiry: control.json stays active=true after the
                    // 2h approval lapses if no tool is called; agents.json is
                    // the truth. No approved agent + no guide = frame goes.
                    let agents = read_home_json_opt("agents.json");
                    let any_approved = agents.as_ref().and_then(|a| a.as_array())
                        .map(|list| list.iter().any(|a| crate::approved(a)));
                    let expired = any_approved == Some(false) && !guide_active;
                    let explicit_inactive = expired || (!guide_active && !control_active
                        && (control.is_some() || (guide.is_some() && prog.is_some())));
                    if (guide_active || control_active) && !expired { INACTIVE.store(0, Ordering::Relaxed); }
                    else if explicit_inactive && INACTIVE.fetch_add(1, Ordering::Relaxed) + 1 >= 6 {
                        DestroyWindow(hwnd); return 0;
                    }
                    let pause = read_home_json_opt("pause.json");
                    if let Some(p) = &pause { PAUSED.store(p["paused"] == true, Ordering::Relaxed); }
                    let h = format!("{:?}{:?}{:?}{:?}", guide, prog, control, pause).bytes().fold(1469598103934665603u64, |a, b| (a ^ b as u64).wrapping_mul(1099511628211));
                    if STATE_HASH.swap(h, Ordering::Relaxed) != h { InvalidateRect(hwnd, std::ptr::null(), 0); }
                }
                let (cx, cy) = cursor();
                let (lx, ly) = (LAST[0].load(Ordering::Relaxed), LAST[1].load(Ordering::Relaxed));
                if (cx - lx).abs() > 1 || (cy - ly).abs() > 1 {
                    let (sx, sy, _, _) = screen_bounds();
                    let r = Rect { l: (lx.min(cx) - sx - 56) as i32, t: (ly.min(cy) - sy - 56) as i32,
                                   r: (lx.max(cx) - sx + 72) as i32, b: (ly.max(cy) - sy + 84) as i32 };
                    LAST[0].store(cx, Ordering::Relaxed); LAST[1].store(cy, Ordering::Relaxed);
                    InvalidateRect(hwnd, &r, 1);
                }
                0
            }
            0x0084 => { // WM_NCHITTEST: click-through except Hand-back button
                if !PAUSED.load(Ordering::Relaxed) { return -1; } // HTTRANSPARENT
                let (x, y) = ((l & 0xFFFF) as i16 as i64, ((l >> 16) & 0xFFFF) as i16 as i64);
                let mut wr = Rect::default(); GetWindowRect(hwnd, &mut wr);
                let (cx, cy) = (x - wr.l as i64, y - wr.t as i64);
                if cx >= BTN[0].load(Ordering::Relaxed) && cx < BTN[2].load(Ordering::Relaxed)
                    && cy >= BTN[1].load(Ordering::Relaxed) && cy < BTN[3].load(Ordering::Relaxed) { 1 } else { -1 }
            }
            0x0201 => { // WM_LBUTTONDOWN (client coords): Hand back to AI
                if PAUSED.load(Ordering::Relaxed) {
                    let (x, y) = ((l & 0xFFFF) as i16 as i64, ((l >> 16) & 0xFFFF) as i16 as i64);
                    if x >= BTN[0].load(Ordering::Relaxed) && x < BTN[2].load(Ordering::Relaxed)
                        && y >= BTN[1].load(Ordering::Relaxed) && y < BTN[3].load(Ordering::Relaxed) {
                        set_paused(false);
                        InvalidateRect(hwnd, std::ptr::null(), 0);
                    }
                }
                0
            }
            0x000F => { // WM_PAINT
                let mut ps: PaintStruct = std::mem::zeroed();
                let dc = BeginPaint(hwnd, &mut ps);
                let (sx, sy, sw, sh, _) = screen();
                let mut client = Rect::default(); GetClientRect(hwnd, &mut client);
                let black = CreateSolidBrush(0x000000);
                FillRect(dc, &client, black); DeleteObject(black);
                // Orange frame (COLORREF BGR: orange = 0x00007FFF approx FF7F00 -> 0x00007FFF)
                let pen = CreatePen(0, 4, 0x00007FFF);
                let old_pen = SelectObject(dc, pen);
                let old_brush = SelectObject(dc, GetStockObject(5)); // NULL_BRUSH
                Rectangle(dc, 2, 2, client.r - 2, client.b - 2);
                let guide = read_home_json("guide.json");
                let prog = read_home_json("guide-progress.json");
                if guide["id"].is_string() && prog["status"] == "showing" {
                    let idx = prog["index"].as_u64().unwrap_or(0) as usize;
                    if let Some(step) = guide["steps"].as_array().and_then(|s| s.get(idx)) {
                        let (x, y) = (step["x"].as_i64().unwrap_or(0) - sx, step["y"].as_i64().unwrap_or(0) - sy);
                        let (w2, h2) = (step["w"].as_i64().unwrap_or(0), step["h"].as_i64().unwrap_or(0));
                        Rectangle(dc, x as i32, y as i32, (x + w2) as i32, (y + h2) as i32);
                        // Step card
                        let label = step["label"].as_str().or(step["title"].as_str()).unwrap_or("Step");
                        let total = guide["steps"].as_array().map(|s| s.len()).unwrap_or(0);
                        let text = format!("standby-cua Guide {}/{total}: {label}\nYou click the orange box. Agent advances with guide_next.", idx + 1);
                        let card_w = 520.min(sw as i32 - 40);
                        let mut card = Rect { l: 24, t: (sh as i32 - 130).max(24), r: 24 + card_w, b: sh as i32 - 24 };
                        let brush = CreateSolidBrush(0x00202020);
                        FillRect(dc, &card, brush); DeleteObject(brush);
                        let font = CreateFontW(-20, 0, 0, 0, 600, 0, 0, 0, 0, 0, 0, 0, 0, wide("Segoe UI").as_ptr());
                        let old_font = SelectObject(dc, font);
                        SetTextColor(dc, 0x00FFFFFF); SetBkMode(dc, 1);
                        card.l += 16; card.t += 12; card.r -= 16; card.b -= 8;
                        let t = wide(&text);
                        DrawTextW(dc, t.as_ptr(), -1, &mut card, 0x0010 | 0x0000); // DT_WORDBREAK
                        SelectObject(dc, old_font); DeleteObject(font);
                    }
                }
                // Agent pill (top centre) + big orange AI cursor at the real pointer.
                {
                    let control = read_home_json("control.json");
                    let agent = control["agent"].as_str().unwrap_or("AI");
                    let mode = control["mode"].as_str().unwrap_or("control");
                    let paused = read_home_json("pause.json")["paused"] == true;
                    let label = if paused { format!("⏸ {agent} paused — you have control") }
                                else { format!("● {agent} · {mode} · Esc = pause") };
                    let pw = (if paused { 460 } else { 380 }).min(client.r - 40);
                    let mut pill = Rect { l: (client.r - pw) / 2, t: 14, r: (client.r + pw) / 2, b: 54 };
                    let brush = CreateSolidBrush(0x00007FFF);
                    FillRect(dc, &pill, brush); DeleteObject(brush);
                    let font = CreateFontW(-19, 0, 0, 0, 700, 0, 0, 0, 0, 0, 0, 0, 0, wide("Segoe UI").as_ptr());
                    let old_font = SelectObject(dc, font);
                    SetTextColor(dc, 0x00FFFFFF); SetBkMode(dc, 1);
                    let t = wide(&label);
                    DrawTextW(dc, t.as_ptr(), -1, &mut pill, 0x0001 | 0x0004 | 0x0020); // CENTER|VCENTER|SINGLELINE
                    SelectObject(dc, old_font); DeleteObject(font);
                    if paused { // Hand back to AI button (only clickable spot)
                        let bw = 280.min(client.r - 40);
                        let mut btn = Rect { l: (client.r - bw) / 2, t: 66, r: (client.r + bw) / 2, b: 118 };
                        BTN[0].store(btn.l as i64, Ordering::Relaxed); BTN[1].store(btn.t as i64, Ordering::Relaxed);
                        BTN[2].store(btn.r as i64, Ordering::Relaxed); BTN[3].store(btn.b as i64, Ordering::Relaxed);
                        let brush = CreateSolidBrush(0x00FFFFFF);
                        FillRect(dc, &btn, brush); DeleteObject(brush);
                        let font = CreateFontW(-22, 0, 0, 0, 700, 0, 0, 0, 0, 0, 0, 0, 0, wide("Segoe UI").as_ptr());
                        let old_font = SelectObject(dc, font);
                        SetTextColor(dc, 0x00007FFF); SetBkMode(dc, 1);
                        let t = wide("▶  Hand back to AI");
                        DrawTextW(dc, t.as_ptr(), -1, &mut btn, 0x0001 | 0x0004 | 0x0020);
                        SelectObject(dc, old_font); DeleteObject(font);
                    } else { for b in &BTN { b.store(0, Ordering::Relaxed); } }
                    let (cx, cy) = cursor();
                    let (px, py) = ((cx - sx) as i32, (cy - sy) as i32);
                    let ring_pen = CreatePen(0, 2, 0x00007FFF);
                    let op = SelectObject(dc, ring_pen);
                    Ellipse(dc, px - 10, py - 10, px + 10, py + 10);
                    let fill = CreateSolidBrush(0x00007FFF);
                    let ob = SelectObject(dc, fill);
                    let white = CreatePen(0, 1, 0x00FFFFFF);
                    let op2 = SelectObject(dc, white);
                    let pts = [Point{x:px,y:py}, Point{x:px,y:py+19}, Point{x:px+6,y:py+14},
                               Point{x:px+9,y:py+23}, Point{x:px+13,y:py+21}, Point{x:px+10,y:py+13},
                               Point{x:px+16,y:py+13}];
                    Polygon(dc, pts.as_ptr(), pts.len() as i32);
                    SelectObject(dc, op2); DeleteObject(white);
                    SelectObject(dc, ob); DeleteObject(fill);
                    SelectObject(dc, op); DeleteObject(ring_pen);
                }
                SelectObject(dc, old_pen); SelectObject(dc, old_brush); DeleteObject(pen);
                EndPaint(hwnd, &ps);
                0
            }
            0x0002 => { PostQuitMessage(0); 0 } // WM_DESTROY
            _ => DefWindowProcW(hwnd, message, w, l),
        }
    }
}
