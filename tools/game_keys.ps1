# Presses a key chord in one game copy: brings its window to the front, taps the chord through keybd_event (UE4SS
# reads hotkeys with GetAsyncKeyState, only while the game window is in front), then gives focus back.
#   -WindowClass "UnrealWindow"                    the normal copy
#   -WindowClass "Sandbox:DefaultBox:UnrealWindow" the Sandboxie copy (Sandboxie renames classes of sandboxed windows)
#   -Keys "ctrl+R"                                 modifiers ctrl/shift/alt, then one key (letter, digit or F1..F12)
param([Parameter(Mandatory = $true)][string]$WindowClass, [Parameter(Mandatory = $true)][string]$Keys)

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class GameKeys {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint type);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint from, uint to, bool attach);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    // Windows only lets the foreground thread hand the foreground on; sharing its input state makes this call count as its.
    public static void Front(IntPtr h) {
        uint me = GetCurrentThreadId(), owner = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero);
        bool attached = owner != me && AttachThreadInput(me, owner, true);
        BringWindowToTop(h); SetForegroundWindow(h);
        if (attached) AttachThreadInput(me, owner, false);
    }
    public static IntPtr Find(string cls) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            var sb = new StringBuilder(256); GetClassName(h, sb, 256);
            if (IsWindowVisible(h) && sb.ToString() == cls) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static void Down(byte vk) { keybd_event(vk, (byte)MapVirtualKey(vk, 0), 0, UIntPtr.Zero); }
    public static void Up(byte vk) { keybd_event(vk, (byte)MapVirtualKey(vk, 0), 2, UIntPtr.Zero); }
}
"@

$modifiers = @{ ctrl = 0x11; shift = 0x10; alt = 0x12 }
$parts = $Keys.Split('+')
$held = @($parts | Select-Object -SkipLast 1 | ForEach-Object {
    if (-not $modifiers.ContainsKey($_.ToLower())) { throw "unknown modifier '$_'" }
    [byte]$modifiers[$_.ToLower()]
})
$key = $parts[-1].ToUpper()
$vk = if ($key -match '^F(\d{1,2})$') { [byte](0x6F + [int]$Matches[1]) } elseif ($key.Length -eq 1) { [byte][char]$key } else { throw "unknown key '$key'" }

$hwnd = [GameKeys]::Find($WindowClass)
if ($hwnd -eq [IntPtr]::Zero) { throw "no visible window of class '$WindowClass'" }
$previous = [GameKeys]::GetForegroundWindow()
[GameKeys]::Front($hwnd)
Start-Sleep -Milliseconds 300
if ([GameKeys]::GetForegroundWindow() -ne $hwnd) { throw "could not bring '$WindowClass' to the front" }
foreach ($m in $held) { [GameKeys]::Down($m) }
[GameKeys]::Down($vk); Start-Sleep -Milliseconds 80; [GameKeys]::Up($vk)
foreach ($m in $held) { [GameKeys]::Up($m) }
Start-Sleep -Milliseconds 300
[GameKeys]::Front($previous)
"pressed $Keys in $WindowClass"
