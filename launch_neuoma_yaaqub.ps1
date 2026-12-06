param(
    [switch]$VerifyOnly,
    [int]$Port = 8928
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$env:NEUOMA_YAAQUB_ROOT = $root

$env:NEUROTWIN_ROOT = $root
$py = Join-Path $root 'tools/python/python.exe'
$env:NEUROTWIN_PYTHON = $py
$godot = (Get-ChildItem "$root/tools/godot/Godot*.exe" | Where-Object Name -NotMatch 'console' | Select-Object -First 1).FullName
if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) { throw "Port $Port already occupied" }
Write-Host "Starting NEUOMA RC2 Local API (offline loopback) on http://127.0.0.1:$Port ..."
$apiScriptQuoted = "`"$root\Source Code\local_api.py`""
$api = Start-Process -FilePath $py -ArgumentList @($apiScriptQuoted, "--serve", "--port", "$Port") -WorkingDirectory $root -PassThru -WindowStyle Minimized
try {
    $healthy = $false
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 300
        try {
            $h = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 2
            if ($h.status -eq "ok") { $healthy = $true; break }
        } catch {}
    }
    if (-not $healthy) {
        throw "NEUOMA RC2 Local API failed to respond on http://127.0.0.1:$Port/health"
    }
    Write-Host "Local API healthy (clinical_use=$($h.clinical_use))."
    if ($VerifyOnly) {
        $c = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/cases" -TimeoutSec 5
        Write-Host "API cases available: $($c.cases.Count)"
        $gProc = Start-Process -FilePath $godot -ArgumentList @("--headless", "--quit", "--path", "`"$root\Godot Integration\app`"") -Wait -PassThru
        if ($gProc.ExitCode -ne 0) { throw "Godot launch check failed with exit code $($gProc.ExitCode)" }
        Write-Host "Official launcher verification PASSED."
    } else {
        $gProc = Start-Process -FilePath $godot -ArgumentList @("--path", "`"$root\Godot Integration\app`"") -Wait -PassThru
    }
} finally {
    if ($api -and -not $api.HasExited) { Stop-Process -Id $api.Id -Force }
}
