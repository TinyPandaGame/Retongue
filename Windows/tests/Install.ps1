$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot\..\out"
$folder = "$env:ProgramFiles\RetongueW0"
$clsid = '{732AAE7A-D2F6-42A7-A2B5-363DDF2A0E58}'
$keys = @("HKLM:\SOFTWARE\Classes\CLSID\$clsid","HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID\$clsid",
          "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\RetongueW0")
$task = 'Retongue-W0-' + [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
function Invoke-Setup($exe, $arguments, $expected) {
    $status = (Start-Process $exe -ArgumentList $arguments -Wait -PassThru).ExitCode
    if ($status -ne $expected -and (Test-Path $folder)) {
        Get-ChildItem $folder -Name
        Get-Process Retongue -ErrorAction SilentlyContinue
    }
    if ($status -ne $expected) { throw "W0FAIL setup $arguments code $status" }
}
function Confirm-Clean {
    foreach ($path in $keys + @($folder,"HKLM:\SOFTWARE\Microsoft\CTF\TIP\$clsid","HKCU:\Software\Microsoft\CTF\TIP\$clsid")) {
        if (Test-Path $path) { throw "W0FAIL residual $path" }
    }
    if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) { throw 'W0FAIL residual task' }
}
Confirm-Clean
Invoke-Setup '.\x64\Retongue-0.0.4-win-test-x64.exe' '/silent' 1150
Confirm-Clean
# Never replace a folder without both registrations and a matching user installation.
New-Item -ItemType Directory $folder | Out-Null
Set-Content "$folder\keep" 'foreign'
Invoke-Setup '.\x64\TestSetup.exe' '/silent' 5
if ((Get-Content "$folder\keep") -ne 'foreign') { throw 'W0FAIL foreign folder' }
Remove-Item "$folder\keep"
Remove-Item $folder
Confirm-Clean
Invoke-Setup '.\x64\TestSetup.exe' '/silent' 0
Invoke-Setup '.\x64\TestSetup.exe' '/uninstall /silent' 0
Confirm-Clean
Write-Host 'W0PASS foreign folder protected and fresh install/uninstall'
Invoke-Setup '..\..\legacy\Windows\out\x64\TestSetup.exe' '/silent' 0
if (Test-Path "$folder\rime.dll") { throw 'W0FAIL expected W0' }
foreach ($step in 'upgrade','reinstall') {
    $marker = [guid]::NewGuid().ToString()
    Set-ItemProperty $keys[2] RetongueTest $marker
    Invoke-Setup '.\x64\TestSetup.exe' '/silent' 0
    if ((Get-ItemPropertyValue $keys[2] RetongueTest) -ne $marker) { throw 'W0FAIL lost user registration' }
    foreach ($file in 'rime.dll','RetongueTSF.dll','RetongueTSF32.dll','retongue_typing.dll','data','licenses') {
        if (!(Test-Path "$folder\$file")) { throw "W0FAIL missing $file" }
    }
    if ((Get-FileHash "$folder\Setup.exe").Hash -ne (Get-FileHash '.\x64\TestSetup.exe').Hash) { throw 'W0FAIL stale uninstaller' }
    if (Get-Item "$folder.swap-*" -ErrorAction SilentlyContinue) { throw 'W0FAIL leftover swap' }
    Write-Host "W0PASS $step"
}
try {
    foreach ($path in $keys) { if (!(Test-Path $path)) { throw "W0FAIL missing $path" } }
    Start-Sleep -Seconds 2
    if (!(Get-Process Retongue -ErrorAction SilentlyContinue)) { throw 'W0FAIL startup' }
    Write-Host 'W0PASS install x64 + x86 and launch'
    $failed = @()
    foreach ($arch in 'x64','x86') {
        foreach ($mode in 'native','reject','missing','mixed-ci') {
            Write-Host "W0 test $arch $mode"
            & ".\$arch\Host.exe" $mode
            if ($LASTEXITCODE) { $failed += "$arch-$mode" }
        }
    }
    if ($failed) { throw "W0FAIL input $failed" }
    foreach ($arch in 'x64','x86') {
        & ".\$arch\Host.exe"
        if ($LASTEXITCODE) { $failed += $arch; continue }
        try { & "$PSScriptRoot\Restart.ps1" $arch } catch { Write-Host "W0FAIL restart $_"; $failed += $arch }
    }
    if ($failed) { throw "W0FAIL host $failed" }
} finally {
    tasklist /m RetongueTSF.dll
    Invoke-Setup '.\x64\TestSetup.exe' '/uninstall /silent' 0
    Confirm-Clean
    Write-Host 'W0PASS uninstall'
}
