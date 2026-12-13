# Saves a screenshot of one game copy's window as PNG without bringing it to the front (PrintWindow, full content).
#   -WindowClass "UnrealWindow" | "Sandbox:DefaultBox:UnrealWindow"   -Out <path.png>   [-Scale 0.5]
param([Parameter(Mandatory = $true)][string]$WindowClass, [Parameter(Mandatory = $true)][string]$Out, [double]$Scale = 0.5)

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class GameShot {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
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

$hwnd = [GameShot]::Find($WindowClass)
if ($hwnd -eq [IntPtr]::Zero) { throw "no visible window of class '$WindowClass'" }
$rect = New-Object GameShot+RECT
[void][GameShot]::GetClientRect($hwnd, [ref]$rect)
$bitmap = New-Object System.Drawing.Bitmap ($rect.Right - $rect.Left), ($rect.Bottom - $rect.Top)
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
$hdc = $graphics.GetHdc()
# 1 = PW_CLIENTONLY, 2 = PW_RENDERFULLCONTENT (needed for DirectX content)
$ok = [GameShot]::PrintWindow($hwnd, $hdc, 3)
$graphics.ReleaseHdc($hdc)
$graphics.Dispose()
if (-not $ok) { throw "PrintWindow failed" }
$w = [int]($bitmap.Width * $Scale); $h = [int]($bitmap.Height * $Scale)
$small = New-Object System.Drawing.Bitmap $bitmap, $w, $h
$small.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$small.Dispose(); $bitmap.Dispose()
"saved $Out (${w}x$h)"
