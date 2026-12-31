param([int]$ProcessId, [string]$VideoName, [string]$Output)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class OrientationWindow {
 public delegate bool Callback(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] public static extern bool EnumWindows(Callback c, IntPtr p);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
 [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
}
'@
$script:matching = [IntPtr]::Zero
[OrientationWindow]::EnumWindows({param($h,$p)
 [uint32]$owner=0
 [void][OrientationWindow]::GetWindowThreadProcessId($h,[ref]$owner)
 if ($owner -eq $ProcessId -and [OrientationWindow]::IsWindowVisible($h)) {
  $title = New-Object System.Text.StringBuilder 512
  [void][OrientationWindow]::GetWindowText($h,$title,512)
  if ($title.ToString().Contains($VideoName)) {$script:matching=$h}
 }
 return $true
},[IntPtr]::Zero) | Out-Null
if ($script:matching -eq [IntPtr]::Zero) {$script:matching=(Get-Process -Id $ProcessId).MainWindowHandle}
if ($script:matching -eq [IntPtr]::Zero) {throw 'No visible test window'}
$rect = New-Object OrientationWindow+Rect
[void][OrientationWindow]::GetWindowRect($script:matching,[ref]$rect)
# No alpha: in an ARGB bitmap GDI+ turns every #0D0B0C pixel transparent, which
# looks like white dots in dark pictures (OPENP-365).
$bitmap = New-Object Drawing.Bitmap ($rect.Right-$rect.Left),($rect.Bottom-$rect.Top),([Drawing.Imaging.PixelFormat]::Format24bppRgb)
$graphics = [Drawing.Graphics]::FromImage($bitmap)
try {
 $graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size)
 $bitmap.Save($Output,[Drawing.Imaging.ImageFormat]::Png)
} finally {$graphics.Dispose();$bitmap.Dispose()}
