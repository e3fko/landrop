param([string]$cmd,[int]$x,[int]$y,[string]$out)
Add-Type -AssemblyName System.Drawing
Add-Type 'using System;using System.Runtime.InteropServices;public class W{public struct R{public int l,t,r,b;}[DllImport("user32.dll")]public static extern bool PrintWindow(IntPtr h,IntPtr d,uint f);[DllImport("user32.dll")]public static extern bool SetProcessDPIAware();[DllImport("user32.dll")]public static extern IntPtr FindWindowEx(IntPtr a,IntPtr b,string c,string d);[DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);[DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out R r);}'
[void][W]::SetProcessDPIAware()
$h=(Get-Process landrop | ? MainWindowHandle -ne 0 | select -First 1).MainWindowHandle
$v=[W]::FindWindowEx($h,[IntPtr]::Zero,[NullString]::Value,[NullString]::Value)
$a=New-Object W+R;[void][W]::GetWindowRect($h,[ref]$a);$c=New-Object W+R;[void][W]::GetWindowRect($v,[ref]$c)
"h=$h v=$v rect $($a.l),$($a.t) view $($c.l),$($c.t),$($c.r),$($c.b)"
if($cmd -eq 'tap'){ $l=[IntPtr]((($y-($c.t-$a.t)) -shl 16) -bor ($x-($c.l-$a.l))); [void][W]::PostMessage($v,0x200,[IntPtr]0,$l);Start-Sleep -m 200;[void][W]::PostMessage($v,0x201,[IntPtr]1,$l);Start-Sleep -m 250;[void][W]::PostMessage($v,0x202,[IntPtr]0,$l);Start-Sleep -m 800 }
if($out){$b=New-Object Drawing.Bitmap ($a.r-$a.l),($a.b-$a.t);$g=[Drawing.Graphics]::FromImage($b);$d=$g.GetHdc();[void][W]::PrintWindow($h,$d,2);$g.ReleaseHdc($d);$b.Save($out)}
