# e7 Windows guest bootstrap (run inside the test VM, see docs/windows-test-env.md).
# Typed once via Win+R:  powershell -NoProfile -c "irm http://10.0.2.2:8090/e7-guest-setup.ps1|iex"
# Pulls the portable build served by vm/serve-dist.sh, installs it to C:\e7, points it at the host
# instance (E7_WEB_URL) and launches it. Pure ASCII on purpose (irm decodes as ANSI when the server
# sends no charset). Progress is reported back through the dist server log (GET /__status?...).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$base = 'http://10.0.2.2:8090'
$zipName = 'e7-win32-x64-1.7.0-portable.zip'
$webUrl = 'http://10.0.2.2:18080'
$dest = 'C:\e7'
$zip = "$env:TEMP\e7-win32.zip"
$tmp = "$env:TEMP\e7-extract"

function Report([string]$step) {
    "[$(Get-Date -Format s)] $step" | Out-File "$dest\setup.log" -Append -Encoding ascii
    try { Invoke-WebRequest "$base/__status?step=$([uri]::EscapeDataString($step))&host=$env:COMPUTERNAME" -UseBasicParsing | Out-Null } catch {}
}

New-Item -ItemType Directory -Force -Path $dest | Out-Null
try {
    Report 'start'
    Get-Process e7 -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
    Report "download $base/$zipName"
    Invoke-WebRequest "$base/$zipName" -OutFile $zip -UseBasicParsing
    Report ("downloaded {0} bytes" -f (Get-Item $zip).Length)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    Report 'extracted'
    robocopy "$tmp\e7-win32-x64" $dest /MIR /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy exit $LASTEXITCODE" }
    # persistent user environment variable (same as: setx E7_WEB_URL http://10.0.2.2:18080)
    [Environment]::SetEnvironmentVariable('E7_WEB_URL', $webUrl, 'User')
    # launcher that sets the variable for the child only (works even before Explorer re-reads the environment)
    "@echo off", "set E7_WEB_URL=$webUrl", 'start "" "%~dp0e7.exe" %*' | Set-Content -Path "$dest\run-e7.cmd" -Encoding ascii
    # copy the version file next to the log so "which build is installed" is answerable from the host
    $sha = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    "zip=$zipName", "sha256=$sha", "E7_WEB_URL=$webUrl", "installed=$(Get-Date -Format s)" | Set-Content -Path "$dest\installed.txt" -Encoding ascii
    Report "installed $sha"
    $env:E7_WEB_URL = $webUrl
    # main-process output goes to files (C:\e7\e7.err.txt / e7.out.txt) instead of a console, and is echoed back
    # through the dist server log as step=console:... so the host can check it without reading the screen
    Remove-Item "$dest\e7.err.txt", "$dest\e7.out.txt", "$dest\chromium.log" -ErrorAction SilentlyContinue
    # --enable-logging=file also captures Chromium's own [pid:tid:date:LEVEL:file(line)] messages (GPU, network, ...)
    Start-Process -FilePath "$dest\e7.exe" -ArgumentList '--enable-logging=file', "--log-file=$dest\chromium.log" -WorkingDirectory $dest -RedirectStandardError "$dest\e7.err.txt" -RedirectStandardOutput "$dest\e7.out.txt"
    Start-Sleep -Seconds 10
    $p = Get-Process e7 -ErrorAction SilentlyContinue
    if ($p) { Report ("running pid=" + ($p.Id -join ',')) } else { Report 'NOT running after launch' }
    $log = ''
    foreach ($f in "$dest\e7.err.txt", "$dest\e7.out.txt", "$dest\chromium.log") { if (Test-Path $f) { $log += (Get-Content $f -Raw) } }
    $log = $log.Trim()
    Report ("console-length: " + $log.Length)
    for ($i = 0; $i -lt $log.Length; $i += 600) {   # short chunks: keeps the status URL small
        Report ("console[$i]: " + $log.Substring($i, [Math]::Min(600, $log.Length - $i)))
    }
} catch {
    Report ("ERROR " + $_.Exception.Message)
    exit 1
}
