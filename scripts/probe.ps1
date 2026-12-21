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



& curl.exe -L -s -o C:\lab\innoextract.zip https://github.com/dscharrer/innoextract/releases/download/1.9/innoextract-1.9-windows.zip
Expand-Archive C:\lab\innoextract.zip C:\lab\innoextract -Force
L "Extracting eNSP installer with innoextract"
& C:\lab\innoextract\innoextract.exe -d C:\lab\ensp-extracted C:\lab\eNSP-Setup.exe 2>&1 | Select-Object -Last 20 | Tee-Object -FilePath $log -Append
Get-ChildItem C:\lab\ensp-extracted -Recurse -Depth 3 | Select-Object -First 60 FullName | Format-Table | Out-String | Tee-Object -FilePath $log -Append
$client = Get-ChildItem C:\lab\ensp-extracted -Recurse -Filter *.exe | Where-Object { $_.Name -match 'eNSP' } | Select-Object -First 5

$client | ForEach-Object { L "exe: $($_.FullName)" }
L "registervm.bat:"; Get-Content C:\lab\ensp-extracted\app\registervm.bat | Tee-Object -FilePath $log -Append
Copy-Item C:\lab\ensp-extracted\app C:\eNSP -Recurse -Force
L "Running registervm.bat"
Push-Location C:\eNSP; & cmd /c registervm.bat 2>&1 | Tee-Object -FilePath $log -Append; Pop-Location
& $vbox list vms 2>&1 | Tee-Object -FilePath $log -Append
L "Launch eNSP_Client"
Start-Process C:\eNSP\eNSP_Client.exe
Start-Sleep 25; Shot "ensp-client-25s"
Get-Process | Where-Object { $_.ProcessName -match 'eNSP|VBox' } | ForEach-Object { L "proc $($_.ProcessName) '$($_.MainWindowTitle)'" }
Start-Sleep 20; Shot "ensp-client-45s"
Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -gt 1000 } | Select-Object LocalAddress,LocalPort,OwningProcess | Format-Table | Out-String | Tee-Object -FilePath $log -Append

foreach ($d in @("C:\Program Files\Huawei","C:\Program Files (x86)\Huawei","C:\eNSP")) {
  if (Test-Path $d) { Get-ChildItem $d -Recurse -Depth 2 | Select-Object -First 40 FullName | Format-Table | Out-String | Tee-Object -FilePath $log -Append }
}
Shot "desktop-end"
L "=== DONE ==="
