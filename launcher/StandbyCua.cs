// standby-cua native launcher (interim until Tauri exe ships): own exe,
// own embedded logo icon + AppUserModelID, so taskbar/tray show
// standby-cua, never PowerShell/wscript. Launches the GUI script hidden.
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;
static class Program {
  [DllImport("shell32.dll")] static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
  [STAThread] static int Main(string[] args) {
    try { SetCurrentProcessExplicitAppUserModelID("Ethanforyou.standby-cua"); } catch {}
    string baseDir = AppDomain.CurrentDomain.BaseDirectory;
    string mode = args.Length > 0 ? args[0].ToLowerInvariant() : "gui";
    // Prefer the Tauri native GUI when present beside us.
    string tauri = Path.Combine(baseDir, "standby-cua-app.exe");
    if (mode == "gui" && File.Exists(tauri)) {
      Process.Start(new ProcessStartInfo(tauri) { WorkingDirectory = baseDir, UseShellExecute = true });
      return 0;
    }
    string vbs = Path.Combine(baseDir, "launch-hidden.vbs");
    var psi = new ProcessStartInfo("wscript.exe", "\"" + vbs + "\" " + mode) {
      WorkingDirectory = baseDir, UseShellExecute = false, CreateNoWindow = true,
      WindowStyle = ProcessWindowStyle.Hidden };
    var p = Process.Start(psi);
    if (mode == "gui") { p.WaitForExit(); return p.ExitCode; }
    return 0;
  }
}
