param([Parameter(Mandatory)][string]$Arch)
$ErrorActionPreference = 'Stop'
$hostProcess = [Diagnostics.Process]::new()
$hostProcess.StartInfo.FileName = (Resolve-Path ".\$Arch\Host.exe").Path
$hostProcess.StartInfo.Arguments = 'restart'
$hostProcess.StartInfo.UseShellExecute = $false
$hostProcess.StartInfo.RedirectStandardInput = $true
$hostProcess.StartInfo.RedirectStandardOutput = $true
function Wait-Result($wanted) {
    do {
        $read = $hostProcess.StandardOutput.ReadLineAsync()
        if (!$read.Wait(10000) -or $null -eq $read.Result) { throw "W0FAIL host did not reach $wanted" }
        Write-Host $read.Result
    } until ($read.Result -eq $wanted)
}
try {
    [void]$hostProcess.Start()
    Wait-Result 'W0READY'
    $old = @(Get-Process Retongue)
    if ($old.Count -ne 1 -or $old[0].Path -ne "$env:ProgramFiles\RetongueW0\Retongue.exe") { throw 'W0FAIL unexpected server' }
    $old[0].Kill()
    $old[0].WaitForExit()
    $hostProcess.StandardInput.Write('a')
    $hostProcess.StandardInput.Flush()
    Wait-Result 'W0FALLBACK'
    $limit = [datetime]::UtcNow.AddSeconds(80)
    do {
        Start-Sleep -Milliseconds 500
        if ([datetime]::UtcNow -gt $limit) { throw 'W0FAIL no automatic restart' }
    } until (Get-Process Retongue -ErrorAction SilentlyContinue)
    Start-Sleep -Seconds 1
    $hostProcess.StandardInput.Write('b')
    $hostProcess.StandardInput.Flush()
    Wait-Result 'W0PASS restart and passthrough'
    if (!$hostProcess.WaitForExit(5000) -or $hostProcess.ExitCode) { throw 'W0FAIL restart' }
} finally {
    if (!$hostProcess.HasExited) { $hostProcess.Kill() }
    $hostProcess.Dispose()
}
