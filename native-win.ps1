# standby-cua Windows native input/window interop (user32 P/Invoke).
# Split out of cua-server.ps1: if Defender AMSI blocks this file, the
# server and GUI still start (locked, guide/pairing work); only desktop
# input/window tools report unavailable. Long-term fix: Rust binary.
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public class PfWin {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint dx,uint dy,uint d,IntPtr e);
  [DllImport("user32.dll")] public static extern uint SendInput(uint n, INPUT[] i, int sz);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  public delegate bool EnumProc(IntPtr h,IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct POINT{public int X,Y;}
  [StructLayout(LayoutKind.Sequential)] public struct RECT{public int L,T,R,B;}
  [StructLayout(LayoutKind.Sequential)] public struct INPUT{public uint type;public KEYBDINPUT ki;}
  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT{public ushort wVk,wScan;public uint dwFlags,time;public IntPtr dwExtraInfo;}
  public static void TypeText(string s){
    foreach(char c in s){
      var inp=new INPUT[2];
      inp[0].type=1; inp[0].ki.wScan=(ushort)c; inp[0].ki.dwFlags=0x0004;
      inp[1].type=1; inp[1].ki.wScan=(ushort)c; inp[1].ki.dwFlags=0x0004|0x0002;
      SendInput(2,inp,Marshal.SizeOf(typeof(INPUT)));
    }
  }
  public static void Key(ushort vk,bool up){
    var inp=new INPUT[1]; inp[0].type=1; inp[0].ki.wVk=vk; inp[0].ki.dwFlags=up?2u:0u;
    SendInput(1,inp,Marshal.SizeOf(typeof(INPUT)));
  }
}
'@
