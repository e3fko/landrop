# Installs LanDrop silently, checks the result and removes it again.
$ErrorActionPreference = 'Stop'
function Assert($condition, $message) {
    if (-not $condition) { throw "FAILED: $message" }
    Write-Host "ok: $message"
}
function Wait-Until([scriptblock]$test, [int]$seconds = 40) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        if (& $test) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

# Unlike -Wait this ignores child processes and never hangs the build.
function Invoke-Setup([string]$path) {
    $p = Start-Process $path '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -PassThru
    $null = $p.Handle
    if (-not $p.WaitForExit(120000)) { throw "FAILED: $path did not finish" }
    $p.ExitCode
}

$setup = (Get-ChildItem dist\*-windows-setup.exe).FullName
$app = "$env:ProgramFiles\LanDrop\landrop.exe"
$sendTo = "$env:APPDATA\Microsoft\Windows\SendTo\LanDrop.lnk"
$data = "$env:APPDATA\LanDrop\LanDrop"

Assert ((Invoke-Setup $setup) -eq 0) 'installer succeeds'
Assert (Test-Path $app) 'program is installed'
$rule = Get-NetFirewallRule -DisplayName LanDrop
Assert (@($rule).Count -eq 1) 'one firewall rule exists'
Assert ("$($rule.Profile)" -eq 'Private') 'firewall rule covers private networks only'

$file = Join-Path $env:TEMP 'send me.txt'
'hello' | Set-Content $file
$first = Start-Process $app '--hidden' -PassThru
Assert (Wait-Until { Test-Path "$data\instance.json" }) 'app starts'
Assert (Wait-Until { Test-Path $sendTo }) 'Send to entry is created'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut($sendTo)
Assert ($link.TargetPath -eq $app) 'Send to entry points to the program'
Assert (Wait-Until { Get-NetTCPConnection -State Listen -OwningProcess $first.Id -ErrorAction SilentlyContinue | Where-Object LocalPort -eq 47820 }) 'app listens on port 47820'
Assert ($first.MainWindowHandle -eq 0) 'hidden start shows no window'

$second = Start-Process $app "`"$file`"" -PassThru
Assert ($second.WaitForExit(30000)) 'second instance hands over and exits'
Assert (-not $first.HasExited) 'first instance keeps running'
Assert (Wait-Until { $first.Refresh(); $first.MainWindowHandle -ne 0 }) 'first instance shows its window'
Start-Sleep 2

Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$image = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
$graphics = [System.Drawing.Graphics]::FromImage($image)
$graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
$image.Save("$PWD\build\window.png")

$null = $first.CloseMainWindow()
Start-Sleep 3
$first.Refresh()
Assert (-not $first.HasExited) 'closing the window keeps the app in the tray'

Assert ((Invoke-Setup "$env:ProgramFiles\LanDrop\unins000.exe") -eq 0) 'uninstaller succeeds'
Assert (Wait-Until { -not (Test-Path $app) }) 'program is removed'
Assert ($first.HasExited) 'running app is stopped'
Assert (-not (Test-Path $sendTo)) 'Send to entry is removed'
Assert (-not (Get-NetFirewallRule -DisplayName LanDrop -ErrorAction SilentlyContinue)) 'firewall rule is removed'
