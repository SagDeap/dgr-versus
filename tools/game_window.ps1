# Finds a game copy's UnrealWindow by process id and asks it to close (WM_CLOSE), like the window's X button.
param([Parameter(Mandatory = $true)][int]$ProcessId, [int]$WaitSeconds = 30)

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class GameWindow {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public static IntPtr Find(uint pid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            var sb = new StringBuilder(256); GetClassName(h, sb, 256);
            // Sandboxie renames classes of sandboxed windows to "Sandbox:<box>:UnrealWindow".
            if (p == pid && sb.ToString().EndsWith("UnrealWindow")) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
"@

$hwnd = [GameWindow]::Find([uint32]$ProcessId)
if ($hwnd -eq [IntPtr]::Zero) { throw "no UnrealWindow for process $ProcessId" }
[void][GameWindow]::PostMessage($hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)  # WM_CLOSE
$deadline = (Get-Date).AddSeconds($WaitSeconds)
while ((Get-Date) -lt $deadline -and (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 500 }
if (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue) { "still running after $WaitSeconds s" } else { "closed" }
