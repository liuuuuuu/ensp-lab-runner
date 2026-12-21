$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force results | Out-Null
$log = "results/probe-log.txt"
function L($m) { "$(Get-Date -Format HH:mm:ss) $m" | Tee-Object -FilePath $log -Append }
function Shot($name) {
  try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $bmp.Save("$PWD\results\$name.png"); $bmp.Dispose()
    L "Screenshot $name $($b.Width)x$($b.Height)"
  } catch { L "Screenshot $name failed: $_" }
}
function RunTimeout($exe, $argStr, $sec, $label) {
  L "Run $label : $exe $argStr (timeout ${sec}s)"
  $p = Start-Process $exe -ArgumentList $argStr -PassThru
  if (-not $p.WaitForExit($sec * 1000)) {
    L "$label TIMEOUT, killing"
    Shot "hang-$label"
    Get-Process | Where-Object { $_.MainWindowTitle } | ForEach-Object { L "window: $($_.ProcessName) '$($_.MainWindowTitle)'" }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    return -999
  }
  L "$label exit $($p.ExitCode)"
  return $p.ExitCode
}

L "=== OS / CPU ==="
(Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version | Format-List | Out-String) | Tee-Object -FilePath $log -Append
(Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, VirtualizationFirmwareEnabled, SecondLevelAddressTranslationExtensions, VMMonitorModeExtensions | Format-List | Out-String) | Tee-Object -FilePath $log -Append
L "HypervisorPresent: $((Get-CimInstance Win32_ComputerSystem).HypervisorPresent)"
L "RAM GB: $([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB,1))"
Shot "desktop-start"

$base = "https://github.com/yuchen-ya/eNSP-install-win/releases/download/v1.0.0"
New-Item -ItemType Directory -Force C:\lab | Out-Null
$urls = @{
  "VirtualBox-7.2.24-175303-Win.exe" = "https://download.virtualbox.org/virtualbox/7.2.24/VirtualBox-7.2.24-175303-Win.exe"
  "eNSP-Setup.exe" = "$base/eNSP-Setup.exe"
}
foreach ($f in $urls.Keys) {
  L "Downloading $f"
  & curl.exe -L -s -o "C:\lab\$f" $urls[$f]
  $sig = Get-AuthenticodeSignature "C:\lab\$f"
  L "$f size=$((Get-Item C:\lab\$f).Length) signature=$($sig.Status) signer=$($sig.SignerCertificate.Subject)"
}

RunTimeout "C:\lab\VirtualBox-7.2.24-175303-Win.exe" "--silent --ignore-reboot" 300 "vbox" | Out-Null

$vbox = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
L "VBoxManage exists: $(Test-Path $vbox)"
if (Test-Path $vbox) {
  & $vbox --version 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox list hostonlyifs 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox createvm --name probe-vm --ostype Linux_64 --register 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox modifyvm probe-vm --memory 512 --cpus 1 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox startvm probe-vm --type headless 2>&1 | Tee-Object -FilePath $log -Append
  Start-Sleep 15
  & $vbox list runningvms 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox showvminfo probe-vm --machinereadable 2>&1 | Select-String "VMState=" | Tee-Object -FilePath $log -Append
  & $vbox controlvm probe-vm poweroff 2>&1 | Tee-Object -FilePath $log -Append
}


Add-Type @"
using System; using System.Runtime.InteropServices;
public class Mouse { [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint f,uint x,uint y,uint d,IntPtr e); }
"@
function Click($x,$y) { [Mouse]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 300; [Mouse]::mouse_event(2,0,0,0,[IntPtr]::Zero); [Mouse]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Seconds 2 }
L "Launch eNSP GUI installer"
$p = Start-Process C:\lab\eNSP-Setup.exe -PassThru
for ($i=1; $i -le 14; $i++) {
  Start-Sleep -Seconds 4
  Shot "ensp-step$i"
  $w = Get-Process | Where-Object { $_.MainWindowTitle -match 'Setup|eNSP|WinPcap|VirtualBox|Wireshark' } | ForEach-Object { "$($_.ProcessName):$($_.MainWindowTitle)" }
  L "step$i windows: $($w -join ' | ')"
  if ($p.HasExited) { L "installer exited $($p.ExitCode)"; break }

  try {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    $root = [System.Windows.Automation.AutomationElement]::RootElement
    $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
    $btns = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
    foreach ($b in $btns) {
      if ($b.Current.Name -match 'Next|Install|Finish|Yes|OK|I Agree|Accept') {
        L "UIA invoke button '$($b.Current.Name)'"
        $b.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        break
      }
    }
  } catch { L "UIA failed: $_" }
  Start-Sleep -Seconds 2
}
if (-not $p.HasExited) { Shot "ensp-final"; L "installer still running" }
foreach ($d in @("C:\Program Files\Huawei","C:\Program Files (x86)\Huawei","C:\eNSP")) {
  if (Test-Path $d) { Get-ChildItem $d -Recurse -Depth 2 | Select-Object -First 40 FullName | Format-Table | Out-String | Tee-Object -FilePath $log -Append }
}
Shot "desktop-end"
L "=== DONE ==="
