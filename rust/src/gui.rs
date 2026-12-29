//! egui GUI: main window, game-invite approval popup, orange control
//! frame/cursor overlay, guide step card, tray icon. Rounded, orange accent.
use crate::*;
use eframe::egui;
use serde_json::json;

const ORANGE: egui::Color32 = egui::Color32::from_rgb(249, 115, 22);
const GUIDE_BLUE: egui::Color32 = egui::Color32::from_rgb(37, 99, 235);
const GREY: egui::Color32 = egui::Color32::from_rgb(156, 163, 175);

fn reduce_animations() -> bool {
    read_json("config.json", json!({}))["reduceAnimations"] == true
}
fn rounded(ui: &mut egui::Ui) {
    let r = egui::Rounding::same(14.0);
    ui.visuals_mut().window_rounding = r;
    ui.visuals_mut().widgets.inactive.rounding = egui::Rounding::same(10.0);
    ui.visuals_mut().widgets.hovered.rounding = egui::Rounding::same(10.0);
    ui.visuals_mut().widgets.active.rounding = egui::Rounding::same(10.0);
    ui.visuals_mut().selection.bg_fill = ORANGE;
}
fn pill(ui: &mut egui::Ui, label: &str, fill: egui::Color32) -> bool {
    ui.add(egui::Button::new(egui::RichText::new(label).color(egui::Color32::WHITE).strong())
        .fill(fill).rounding(egui::Rounding::same(18.0))
        .min_size(egui::vec2(110.0, 36.0))).clicked()
}
fn avatar(ui: &mut egui::Ui, name: &str, ring: egui::Color32) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(56.0, 56.0), egui::Sense::hover());
    let p = ui.painter();
    p.circle_stroke(rect.center(), 26.0, egui::Stroke::new(4.0_f32, ring));
    p.circle_filled(rect.center(), 21.0, ring);
    p.text(rect.center(), egui::Align2::CENTER_CENTER,
           name.chars().next().unwrap_or('A').to_uppercase().to_string(),
           egui::FontId::proportional(22.0), egui::Color32::WHITE);
}

// ---------- main window + tray ----------
struct MainApp { pair_code: String, #[cfg(any(target_os="windows",target_os="macos"))] _tray: Option<tray_icon::TrayIcon> }
impl eframe::App for MainApp {
    fn update(&mut self, ctx: &egui::Context, _f: &mut eframe::Frame) {
        ctx.request_repaint_after(Duration::from_millis(500));
        egui::CentralPanel::default().show(ctx, |ui| {
            rounded(ui);
            ui.horizontal(|ui| {
                avatar(ui, "s", ORANGE);
                ui.vertical(|ui| {
                    ui.heading("standby-cua");
                    let ctl = controller();
                    ui.label(match &ctl { Some(c) => format!("Controlling: {c}"), None => "Locked standby".into() });
                });
            });
            ui.separator();
            if pill(ui, "Add agent (pairing code)", ORANGE) { self.pair_code = make_pairing_code(); }
            if !self.pair_code.is_empty() {
                ui.label(egui::RichText::new(format!("Pairing code: {}  (10 min, one-time)", self.pair_code)).size(20.0).strong());
            }
            ui.separator(); ui.heading("Agents");
            for a in agents() {
                ui.horizontal(|ui| {
                    let ring = if !approved(&a) { GREY } else if mode_of(&a) == "guide" { GUIDE_BLUE } else { ORANGE };
                    avatar(ui, a["name"].as_str().unwrap_or("?"), ring);
                    ui.vertical(|ui| {
                        ui.strong(a["name"].as_str().unwrap_or("?"));
                        ui.label(format!("{} · {}", mode_of(&a), if approved(&a) { "approved" } else { "locked" }));
                    });
                    let id = a["id"].as_str().unwrap_or("").to_string();
                    if ui.button("Guide").clicked() { set_approval(&id, Some(120), false, Some("guide")); }
                    if ui.button("Control").clicked() { set_approval(&id, Some(120), false, Some("control")); join_queue(&id); }
                    if ui.button("Revoke").clicked() { revoke(&id); }
                    if ui.button("Remove").clicked() {
                        revoke(&id);
                        let list: Vec<Value> = agents().into_iter().filter(|x| x["id"] != id).collect();
                        write_json("agents.json", &json!(list));
                    }
                });
            }
            ui.separator();
            let t = tunnel_info();
            ui.label(format!("Tunnel: {} {}", t["mode"].as_str().unwrap_or("none"), t["url"].as_str().unwrap_or("")));
            if t["stable"] != true { ui.label("Tip: use a long-term Named Cloudflare Tunnel for a stable URL."); }
            let mut red = reduce_animations();
            if ui.checkbox(&mut red, "Settings > General > Reduce animations").changed() {
                let mut cfg = read_json("config.json", json!({})); cfg["reduceAnimations"] = json!(red);
                write_json("config.json", &cfg);
            }
            if pill(ui, "Lock all", GREY) { for a in agents() { revoke(a["id"].as_str().unwrap_or("")); } }
        });
    }
}
pub fn run_gui() {
    #[cfg(any(target_os = "windows", target_os = "macos"))]
    let tray = tray_icon::TrayIconBuilder::new()
        .with_tooltip("standby-cua — locked standby")
        .build().ok();
    let opts = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_inner_size([520.0, 640.0]).with_title("standby-cua"),
        ..Default::default()
    };
    let _ = eframe::run_native("standby-cua", opts, Box::new(|_| Ok(Box::new(MainApp { pair_code: String::new(), #[cfg(any(target_os="windows",target_os="macos"))] _tray: tray }))));
}

// ---------- game-invite approval popup ----------
struct ApproveApp { agent_id: String, agent_name: String, purpose: String,
                    mode: String, minutes: i64, started: std::time::Instant, done: bool }
impl ApproveApp {
    fn decide(&mut self, ctx: &egui::Context, choice: Value) {
        write_json("approval-decision.json", &json!({"agentId": self.agent_id, "choice": choice, "mode": self.mode}));
        self.done = true; ctx.send_viewport_cmd(egui::ViewportCommand::Close);
    }
}
impl eframe::App for ApproveApp {
    fn update(&mut self, ctx: &egui::Context, _f: &mut eframe::Frame) {
        ctx.request_repaint_after(Duration::from_millis(100));
        let left = 90.0 - self.started.elapsed().as_secs_f32();
        if left <= 0.0 && !self.done { self.decide(ctx, Value::Null); return; } // timeout = No
        // slide/fade in (unless reduce animations)
        let p = if reduce_animations() { 1.0 } else { (self.started.elapsed().as_secs_f32() / 0.4).min(1.0) };
        let e = 1.0 - (1.0 - p).powi(3);
        if let Some(mon) = ctx.input(|i| i.viewport().monitor_size) {
            ctx.send_viewport_cmd(egui::ViewportCommand::OuterPosition(
                egui::pos2(mon.x - 416.0 + (1.0 - e) * 440.0, mon.y - 336.0)));
        }
        egui::CentralPanel::default().show(ctx, |ui| {
            rounded(ui);
            ui.painter().rect_filled(egui::Rect::from_min_size(ui.min_rect().min, egui::vec2(ui.available_width(), 6.0)), 3.0, ORANGE);
            ui.add_space(10.0);
            ui.horizontal(|ui| {
                avatar(ui, &self.agent_name, if self.mode == "guide" { GUIDE_BLUE } else { ORANGE });
                ui.vertical(|ui| {
                    ui.heading(format!("{} wants to connect", self.agent_name));
                    ui.label(&self.purpose);
                });
            });
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                for (m, label) in [("guide", "Guide · AI points, I click"), ("control", "Control · full desktop")] {
                    let fill = if self.mode == m { if m == "guide" { GUIDE_BLUE } else { ORANGE } } else { GREY };
                    if pill(ui, label, fill) { self.mode = m.into(); }
                }
            });
            ui.horizontal(|ui| {
                for (mins, label) in [(30, "30m"), (120, "2h"), (480, "8h"), (0, "Forever")] {
                    if pill(ui, label, if self.minutes == mins { ORANGE } else { GREY }) { self.minutes = mins; }
                }
            });
            ui.add_space(8.0);
            // countdown ring
            let (rect, _) = ui.allocate_exact_size(egui::vec2(44.0, 44.0), egui::Sense::hover());
            ui.painter().circle_stroke(rect.center(), 19.0, egui::Stroke::new(4.0_f32, GREY));
            ui.painter().text(rect.center(), egui::Align2::CENTER_CENTER, format!("{}", left.max(0.0) as i32),
                              egui::FontId::proportional(13.0), ORANGE);
            ui.horizontal(|ui| {
                if pill(ui, "Decline", GREY) { self.decide(ctx, Value::Null); }
                if pill(ui, "Accept", ORANGE) {
                    let choice = if self.minutes == 0 { json!("forever") } else { json!(self.minutes) };
                    self.decide(ctx, choice);
                }
            });
            ui.label("Default is No — timeout declines.");
        });
        if ctx.input(|i| i.key_pressed(egui::Key::Escape) || i.key_pressed(egui::Key::Enter)) && !self.done {
            self.decide(ctx, Value::Null);
        }
    }
}
pub fn run_approve_popup() {
    let req = read_json("approval-request.json", json!({}));
    let app = ApproveApp {
        agent_id: req["agentId"].as_str().unwrap_or("").into(),
        agent_name: req["agentName"].as_str().unwrap_or("agent").into(),
        purpose: req["purpose"].as_str().unwrap_or("see and control this computer").into(),
        mode: "guide".into(), minutes: 120, started: std::time::Instant::now(), done: false,
    };
    let opts = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_inner_size([400.0, 320.0])
            .with_decorations(false).with_always_on_top().with_transparent(true).with_title("standby-cua approval"),
        ..Default::default()
    };
    let _ = eframe::run_native("standby-cua approval", opts, Box::new(|_| Ok(Box::new(app))));
}

// ---------- orange control frame + floating pill ----------
struct OverlayApp;
impl eframe::App for OverlayApp {
    fn update(&mut self, ctx: &egui::Context, _f: &mut eframe::Frame) {
        ctx.request_repaint_after(Duration::from_millis(250));
        let ctl = read_json("control.json", json!({}));
        if ctl["active"] != true { ctx.send_viewport_cmd(egui::ViewportCommand::Close); return; }
        egui::CentralPanel::default().frame(egui::Frame::none()).show(ctx, |ui| {
            let r = ui.max_rect(); let p = ui.painter();
            // orange screen frame, like WhatsApp screen sharing
            for i in 0..3 { p.rect_stroke(r.shrink(i as f32), 0.0, egui::Stroke::new(2.0_f32, ORANGE)); }
            // orange AI cursor at pointer + agent pill (top)
            if let Some(pos) = ctx.pointer_latest_pos() {
                p.circle_filled(pos, 9.0, ORANGE);
                p.circle_stroke(pos, 13.0, egui::Stroke::new(2.0_f32, ORANGE));
            }
            let pill_rect = egui::Rect::from_center_size(egui::pos2(r.center().x, 26.0), egui::vec2(340.0, 36.0));
            p.rect_filled(pill_rect, 18.0, egui::Color32::from_rgba_unmultiplied(17, 24, 39, 230));
            p.text(pill_rect.center(), egui::Align2::CENTER_CENTER,
                   format!("{} is controlling — Lock in GUI/chat", ctl["agent"].as_str().unwrap_or("agent")),
                   egui::FontId::proportional(14.0), egui::Color32::WHITE);
        });
    }
}
pub fn run_control_overlay() {
    let opts = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_fullscreen(true)
            .with_decorations(false).with_always_on_top().with_transparent(true)
            .with_mouse_passthrough(true).with_title("standby-cua overlay"),
        ..Default::default()
    };
    let _ = eframe::run_native("standby-cua overlay", opts, Box::new(|_| Ok(Box::new(OverlayApp))));
}

// ---------- guide overlay: target box + step card ----------
struct GuideApp { index: usize }
impl eframe::App for GuideApp {
    fn update(&mut self, ctx: &egui::Context, _f: &mut eframe::Frame) {
        ctx.request_repaint_after(Duration::from_millis(200));
        let state = read_json("guide.json", json!({}));
        let steps = state["steps"].as_array().cloned().unwrap_or_default();
        let cmd = read_json("guide-command.json", json!({}));
        if cmd["action"] == "close" { ctx.send_viewport_cmd(egui::ViewportCommand::Close); return; }
        if self.index >= steps.len() {
            write_json("guide-progress.json", &json!({"id": state["id"], "index": steps.len(), "total": steps.len(), "status": "done"}));
            ctx.send_viewport_cmd(egui::ViewportCommand::Close); return;
        }
        let st = &steps[self.index];
        let color = match st["action"].as_str().unwrap_or("click") {
            "copy" => egui::Color32::from_rgb(22, 163, 74), "paste" => egui::Color32::from_rgb(202, 138, 4),
            "drag" => egui::Color32::from_rgb(234, 88, 12), "type" => egui::Color32::from_rgb(147, 51, 234),
            "look" => GREY, _ => GUIDE_BLUE,
        };
        egui::CentralPanel::default().frame(egui::Frame::none()).show(ctx, |ui| {
            let p = ui.painter();
            let r = ui.max_rect();
            for i in 0..3 { p.rect_stroke(r.shrink(i as f32), 0.0, egui::Stroke::new(2.0_f32, ORANGE)); }
            let (x, y, w, h) = (st["x"].as_f64().unwrap_or(0.0) as f32, st["y"].as_f64().unwrap_or(0.0) as f32,
                                st["w"].as_f64().unwrap_or(0.0) as f32, st["h"].as_f64().unwrap_or(0.0) as f32);
            let target = egui::Rect::from_min_size(egui::pos2(x, y), egui::vec2(w, h));
            // breathing halo (static if reduce animations)
            let halo = if reduce_animations() { 4.0 } else { 4.0 + 3.0 * (ctx.input(|i| i.time) as f32 * 3.0).sin().abs() };
            p.rect_stroke(target.expand(halo), 8.0, egui::Stroke::new(3.0_f32, color));
            p.rect_stroke(target, 8.0, egui::Stroke::new(3.0_f32, color));
            // ghost cursor at target centre
            p.circle_filled(target.center(), 8.0, ORANGE);
            p.circle_stroke(target.center(), 12.0, egui::Stroke::new(2.0_f32, ORANGE));
        });
        egui::Window::new(state["title"].as_str().unwrap_or("Guide"))
            .anchor(egui::Align2::RIGHT_BOTTOM, egui::vec2(-16.0, -16.0))
            .resizable(false).show(ctx, |ui| {
                rounded(ui);
                ui.label(format!("Step {}/{}: {}", self.index + 1, steps.len(), st["label"].as_str().unwrap_or("")));
                if let Some(why) = st["why"].as_str() { if !why.is_empty() { ui.label(why); } }
                ui.horizontal(|ui| {
                    if pill(ui, "Next", ORANGE) {
                        self.index += 1;
                        let status = if self.index >= steps.len() { "done" } else { "showing" };
                        write_json("guide-progress.json", &json!({"id": state["id"], "index": self.index, "total": steps.len(), "status": status}));
                    }
                    if pill(ui, "Close", GREY) {
                        write_json("guide-progress.json", &json!({"id": state["id"], "index": self.index, "total": steps.len(), "status": "closed"}));
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                });
                ui.label("You click — AI only points.");
            });
    }
}
pub fn run_guide_overlay() {
    let opts = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_fullscreen(true)
            .with_decorations(false).with_always_on_top().with_transparent(true).with_title("standby-cua guide"),
        ..Default::default()
    };
    let _ = eframe::run_native("standby-cua guide", opts, Box::new(|_| Ok(Box::new(GuideApp { index: 0 }))));
}
