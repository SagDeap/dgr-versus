# Clicks the left mouse button at a point of one game copy's window, as a player would: brings the window to the
# front, puts the cursor there, clicks through mouse_event, then puts the cursor and the focus back.
#   -WindowClass "UnrealWindow" | "Sandbox:DefaultBox:UnrealWindow"
#   -X 0.5 -Y 0.54   the point as fractions of the window's client area (the game's viewport)
param([Parameter(Mandatory = $true)][string]$WindowClass, [Parameter(Mandatory = $true)][double]$X,
      [Parameter(Mandatory = $true)][double]$Y)

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class GameClick {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint from, uint to, bool attach);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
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
}
"@

$hwnd = [GameClick]::Find($WindowClass)
if ($hwnd -eq [IntPtr]::Zero) { throw "no visible window of class '$WindowClass'" }
$rect = New-Object GameClick+RECT
[void][GameClick]::GetClientRect($hwnd, [ref]$rect)
$point = New-Object GameClick+POINT
$point.X = [int]($rect.Right * $X); $point.Y = [int]($rect.Bottom * $Y)
[void][GameClick]::ClientToScreen($hwnd, [ref]$point)
$cursor = New-Object GameClick+POINT
[void][GameClick]::GetCursorPos([ref]$cursor)
$previous = [GameClick]::GetForegroundWindow()
[GameClick]::Front($hwnd)
Start-Sleep -Milliseconds 300
if ([GameClick]::GetForegroundWindow() -ne $hwnd) { throw "could not bring '$WindowClass' to the front" }
[void][GameClick]::SetCursorPos($point.X, $point.Y)
# a few frames for the game to see the cursor over the spot before the button goes down
Start-Sleep -Milliseconds 300
[GameClick]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)  # MOUSEEVENTF_LEFTDOWN
Start-Sleep -Milliseconds 80
[GameClick]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)  # MOUSEEVENTF_LEFTUP
Start-Sleep -Milliseconds 300
[void][GameClick]::SetCursorPos($cursor.X, $cursor.Y)
[GameClick]::Front($previous)
"clicked $X,$Y in $WindowClass"
