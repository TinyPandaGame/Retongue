$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot\..\out"
$folder = "$env:ProgramFiles\RetongueW0"
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'Retongue 设置.lnk'
function Confirm-Link {
    if (!(Test-Path -LiteralPath $link)) { throw 'W0FAIL missing Start menu settings' }
    # Load the actual Unicode link with IShellLinkW, including target and arguments.
    Invoke-Setup '.\x64\TestSetup.exe' '/verify-link' 0
    Write-Host 'W0PASS Start link target and arguments'
}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SettingsTest {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr w, uint m, IntPtr a, IntPtr b);
}
'@
function Invoke-SetupButton($setup, $caption) {
    for ($i=0; $i -lt 1200 -and !$setup.HasExited; ++$i) {
        Start-Sleep -Milliseconds 100
        $dialog = [SettingsTest]::FindWindow('#32770',$caption)
        [uint32]$ownerId = 0
        [void][SettingsTest]::GetWindowThreadProcessId($dialog,[ref]$ownerId)
        if ($ownerId -ne $setup.Id -or ![SettingsTest]::IsWindowVisible($dialog)) { continue }
        $button = [SettingsTest]::GetDlgItem($dialog,1)
        if ([SettingsTest]::IsWindowVisible($button) -and [SettingsTest]::PostMessageW($button,0xF5,0,0)) { return }
    }
    throw "W0FAIL setup button $caption"
}
function Confirm-Settings {
    foreach ($state in 'setup','running','stopped') {
        if ($state -eq 'stopped') {
            Stop-ScheduledTask -TaskName $task
            for ($i=0; $i -lt 100 -and (Get-Process Retongue -ErrorAction SilentlyContinue); ++$i) { Start-Sleep -Milliseconds 100 }
            if (Get-Process Retongue -ErrorAction SilentlyContinue) { throw 'W0FAIL task did not stop' }
        }
        if ($state -ne 'setup') {
            $start = [Diagnostics.ProcessStartInfo]::new($link)
            $start.UseShellExecute = $true
            [void][Diagnostics.Process]::Start($start)
        }
        for ($i=0; $i -lt 100; ++$i) {
            Start-Sleep -Milliseconds 100
            $w = [SettingsTest]::FindWindow('#32770','Retongue 设置')
            if ([SettingsTest]::IsWindowVisible($w)) { break }
        }
        if (![SettingsTest]::IsWindowVisible($w) -or ![SettingsTest]::GetDlgItem($w,204).ToInt64() -or
            ![SettingsTest]::GetDlgItem($w,212).ToInt64()) { throw "W0FAIL settings dialog $state" }
        [uint32]$ownerId = 0
        [void][SettingsTest]::GetWindowThreadProcessId($w,[ref]$ownerId)
        if ((Get-Process -Id $ownerId).Path -ne "$folder\Retongue.exe") { throw 'W0FAIL unexpected settings process' }
        [void][SettingsTest]::PostMessageW($w,0x10,0,0)
        for ($i=0; $i -lt 50 -and [SettingsTest]::IsWindowVisible($w); ++$i) { Start-Sleep -Milliseconds 100 }
        if ([SettingsTest]::IsWindowVisible($w)) { throw 'W0FAIL settings close' }
        Write-Host "W0PASS settings dialog $state"
    }
}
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
    if (Test-Path -LiteralPath $link) { throw 'W0FAIL residual Start menu link' }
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
Confirm-Link
Invoke-Setup '.\x64\TestSetup.exe' '/uninstall /silent' 0
Confirm-Clean
Write-Host 'W0PASS foreign folder protected and fresh install/uninstall'
Invoke-Setup '..\..\legacy\Windows\out\x64\TestSetup.exe' '/silent' 0
if (Test-Path "$folder\rime.dll") { throw 'W0FAIL expected W0' }
foreach ($step in 'upgrade','reinstall') {
    $marker = [guid]::NewGuid().ToString()
    Set-ItemProperty $keys[2] RetongueTest $marker
    if ($step -eq 'reinstall') {
        $setup = Start-Process '.\x64\TestSetup.exe' -PassThru
        try {
            Invoke-SetupButton $setup 'Retongue 0.0.4 · Windows 测试版'
            Invoke-SetupButton $setup 'Retongue 0.0.4'
            if (!$setup.WaitForExit(15000) -or $setup.ExitCode) { throw 'W0FAIL interactive setup' }
        } finally { if (!$setup.HasExited) { $setup.Kill() } }
    } else { Invoke-Setup '.\x64\TestSetup.exe' '/silent' 0 }
    Confirm-Link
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
    Confirm-Settings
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
