$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force results | Out-Null
$log = "results/probe-log.txt"
function L($m) { $m | Tee-Object -FilePath $log -Append }

L "=== OS / CPU ==="
(Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, OSArchitecture | Format-List | Out-String) | Tee-Object -FilePath $log -Append
(Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, VirtualizationFirmwareEnabled, SecondLevelAddressTranslationExtensions, VMMonitorModeExtensions | Format-List | Out-String) | Tee-Object -FilePath $log -Append
L "HypervisorPresent: $((Get-CimInstance Win32_ComputerSystem).HypervisorPresent)"
L "RAM GB: $([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB,1))"
try { L "Hyper-V feature: $((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All).State)" } catch { L "Hyper-V feature check failed: $_" }
try { L "HypervisorPlatform: $((Get-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform).State)" } catch { L "WHP check failed: $_" }

$base = "https://github.com/yuchen-ya/eNSP-install-win/releases/download/v1.0.0"
New-Item -ItemType Directory -Force C:\lab | Out-Null
foreach ($f in @("VirtualBox-5.2.44-139111-Win.exe","WinPcap_4_1_3.exe","eNSP-Setup.exe")) {
  L "Downloading $f ..."
  Invoke-WebRequest "$base/$f" -OutFile "C:\lab\$f"
  $sig = Get-AuthenticodeSignature "C:\lab\$f"
  L "$f size=$((Get-Item C:\lab\$f).Length) signature=$($sig.Status) signer=$($sig.SignerCertificate.Subject)"
}

L "=== Install WinPcap silent ==="
Start-Process C:\lab\WinPcap_4_1_3.exe -ArgumentList "/S" -Wait
L "WinPcap done"

L "=== Install VirtualBox silent ==="
$p = Start-Process C:\lab\VirtualBox-5.2.44-139111-Win.exe -ArgumentList "--silent","--ignore-reboot" -Wait -PassThru
L "VirtualBox installer exit: $($p.ExitCode)"
$vbox = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
L "VBoxManage exists: $(Test-Path $vbox)"
if (Test-Path $vbox) {
  & $vbox --version 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox list hostonlyifs 2>&1 | Tee-Object -FilePath $log -Append
  L "=== Create + start tiny test VM (nested virt check) ==="
  & $vbox createvm --name probe-vm --ostype Linux_64 --register 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox modifyvm probe-vm --memory 512 --cpus 1 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox startvm probe-vm --type headless 2>&1 | Tee-Object -FilePath $log -Append
  Start-Sleep 10
  & $vbox list runningvms 2>&1 | Tee-Object -FilePath $log -Append
  & $vbox showvminfo probe-vm --machinereadable 2>&1 | Select-String "VMState=|hardwarevirtualization|nestedpaging" | Tee-Object -FilePath $log -Append
  & $vbox controlvm probe-vm poweroff 2>&1 | Tee-Object -FilePath $log -Append
}

L "=== Install eNSP silent ==="
$p = Start-Process C:\lab\eNSP-Setup.exe -ArgumentList "/S" -Wait -PassThru
L "eNSP installer exit: $($p.ExitCode)"
Get-ChildItem "C:\Program Files\Huawei" -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 40 FullName | Format-Table | Out-String | Tee-Object -FilePath $log -Append
Get-ChildItem "C:\Program Files (x86)\Huawei" -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 40 FullName | Format-Table | Out-String | Tee-Object -FilePath $log -Append

L "=== Screenshot test ==="
try {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  L "Screen bounds: $($b.Width)x$($b.Height)"
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $bmp.Save("$PWD\results\desktop.png")
  L "Screenshot saved"
} catch { L "Screenshot failed: $_" }

L "=== DONE ==="
