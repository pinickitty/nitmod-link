<#
.SYNOPSIS
  Lets an eGmod server find your N!tmod XP.

.DESCRIPTION
  Reads nkey.dat from your N!tmod folder(s), and writes one line to your
  ET:Legacy autoexec.cfg:   setu nm_link "<hash>"
  The hash is SHA-1 of your N!tmod GUID: the GUID itself never leaves your PC,
  so other servers cannot use it to pose as you on N!tmod servers.
  The eGmod server matches the hash, links your N!tmod account to your
  ET:Legacy GUID once, and copies your XP.

  Run:  powershell -ExecutionPolicy Bypass -File set_nmlink.ps1
  Then restart ET:Legacy (or paste the printed command into the console) and
  join the eGmod server. -Remove takes the line out again.
#>
param(
    [string]$HomePath = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ETLegacy'),
    [string[]]$NKey,
    [switch]$NoWrite,
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
$salt = 'eGmod-nitmod-link:'

function Get-NGuid([string]$path) {
    # older clients wrote base64, a NUL, then leftover bytes: N!tmod reads up to the NUL
    $file = [IO.File]::ReadAllBytes($path)
    $end = [Array]::IndexOf($file, [byte]0)
    if ($end -eq 0) { return $null }
    if ($end -gt 0) { $file = $file[0..($end - 1)] }
    $raw = ([Text.Encoding]::ASCII.GetString($file)).Trim()
    $raw += '=' * ((4 - $raw.Length % 4) % 4)
    try { $bytes = [Convert]::FromBase64String($raw) } catch { return $null }
    $end = [Array]::IndexOf($bytes, [byte]0)
    if ($end -eq 0) { return $null }
    if ($end -gt 0) { $bytes = $bytes[0..($end - 1)] }
    $guid = [Text.Encoding]::ASCII.GetString($bytes)
    $sum = 0; foreach ($b in $bytes) { $sum += $b }
    if ($guid -notmatch '^[0-9A-Za-z]{32}$' -or ($sum % 100) -ne 0) { return $null }
    return $guid
}

function Get-LinkHash([string]$guid) {
    $sha = [Security.Cryptography.SHA1]::Create()
    $h = $sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($salt + $guid))
    return (($h | ForEach-Object { $_.ToString('X2') }) -join '')
}

# the autoexec.cfg the client really runs: legacy\ shadows etmain\
$autoexec = Join-Path $HomePath 'legacy\autoexec.cfg'
if (-not (Test-Path $autoexec)) { $autoexec = Join-Path $HomePath 'etmain\autoexec.cfg' }

$lines = @()
if (Test-Path $autoexec) { $lines = @(Get-Content $autoexec | Where-Object { $_ -notmatch '^\s*setu\s+nm_link\b' }) }

if ($Remove) {
    Set-Content -Path $autoexec -Value $lines -Encoding ASCII
    Write-Host "Removed nm_link from $autoexec"
    exit 0
}

if (-not $NKey) {
    $roots = @($HomePath,
               (Join-Path ${env:ProgramFiles(x86)} 'Wolfenstein - Enemy Territory'),
               (Join-Path $env:LOCALAPPDATA 'VirtualStore\Program Files (x86)\Wolfenstein - Enemy Territory'))
    $NKey = @(foreach ($r in $roots) {
        if ($r -and (Test-Path $r)) { Get-ChildItem -Path $r -Directory | ForEach-Object {
            foreach ($n in 'nkey.dat', 'nckey.dat') {      # N!tmod 2.3.x / nitmod_custom
                $f = Join-Path $_.FullName $n; if (Test-Path $f) { $f } } } }
    })
}
if (-not $NKey) { Write-Host "No nkey.dat found. Use -NKey <path to nitmod\nkey.dat>."; exit 1 }

$hashes = @()
foreach ($f in $NKey) {
    $g = Get-NGuid $f
    if (-not $g) { Write-Host "skipped $f (not a valid N!tmod key)"; continue }
    $hashes += Get-LinkHash $g
    Write-Host ("found  {0}  (GUID ends in {1})" -f $f, $g.Substring(24))
}
$hashes = @($hashes | Select-Object -Unique | Select-Object -First 4)
if (-not $hashes) { exit 1 }

$cmd = 'setu nm_link "' + ($hashes -join ',') + '"'
Write-Host ""
Write-Host "Console command:  /$cmd"
if (-not $NoWrite) {
    New-Item -ItemType Directory -Force -Path (Split-Path $autoexec) | Out-Null
    Set-Content -Path $autoexec -Value ($lines + $cmd) -Encoding ASCII
    Write-Host "Written to $autoexec - restart ET:Legacy, then join the eGmod server."
}
