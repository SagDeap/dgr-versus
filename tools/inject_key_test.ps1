# Focuses the game's UnrealWindow and injects one key press through SendInput (the same path Parsec
# uses for a guest's keyboard), then gives focus back. Used to check that UE4SS keybinds see injected input.
param([string]$Key = "J")

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class KeyInject {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint type);

    public static IntPtr FindUnrealWindow(uint pid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            var sb = new StringBuilder(256); GetClassName(h, sb, 256);
            if (p == pid && IsWindowVisible(h) && sb.ToString() == "UnrealWindow") { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static void Tap(byte vk) {
        byte scan = (byte)MapVirtualKey(vk, 0);
        keybd_event(vk, scan, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(60);
        keybd_event(vk, scan, 2, UIntPtr.Zero);
    }
}
"@

$proc = Get-Process "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping" -ErrorAction Stop
$hwnd = [KeyInject]::FindUnrealWindow([uint32]$proc.Id)
if ($hwnd -eq [IntPtr]::Zero) { throw "UnrealWindow not found" }
$previous = [KeyInject]::GetForegroundWindow()
[KeyInject]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [KeyInject]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)  # Alt tap lets SetForegroundWindow succeed
[void][KeyInject]::SetForegroundWindow($hwnd)
Start-Sleep -Milliseconds 300
$focused = ([KeyInject]::GetForegroundWindow() -eq $hwnd)
[KeyInject]::Tap([byte][char]$Key.ToUpper())
Start-Sleep -Milliseconds 300
[void][KeyInject]::SetForegroundWindow($previous)
"game window focused: $focused; injected '$Key'"
