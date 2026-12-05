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
  join the eGmod server. -Remove takes the line out again: do that once the
  server says your XP has been carried over, because every server you join
  sees the line.

  -Once writes the line to etmain\nmlink.cfg instead of autoexec.cfg. Run it in
  the game console with  /exec nmlink.cfg  just before you join the eGmod
  server; it is gone when you quit the game, so other servers never see it.
  -Server host:port adds the connect to that file.
#>
param(
    [string]$HomePath = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ETLegacy'),
    [string[]]$NKey,
    [switch]$NoWrite,
    [switch]$Remove,
    [switch]$Once,
    [string]$Server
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

# etmain is searched whatever mod the client runs
$onceCfg = Join-Path $HomePath 'etmain\nmlink.cfg'

$lines = @()
if (Test-Path $autoexec) { $lines = @(Get-Content $autoexec | Where-Object { $_ -notmatch '^\s*setu\s+nm_link\b' }) }

if ($Remove) {
    if (Test-Path $autoexec) { Set-Content -Path $autoexec -Value $lines -Encoding ASCII }
    if (Test-Path $onceCfg) { Remove-Item -Path $onceCfg -Force }
    Write-Host "Removed nm_link from $autoexec (and $onceCfg)"
    exit 0
}
if ($Server) {
    # only host:port characters: the address goes into a cfg file
    if (-not $Once) { Write-Host "-Server only goes with -Once"; exit 1 }
    if ($Server -cnotmatch '\A[][A-Za-z0-9.:-]{1,80}\z') { Write-Host "bad -Server address"; exit 1 }
}

# -File passes "a,b" as one string
if ($NKey) { $NKey = @($NKey | ForEach-Object { $_ -split ',' } | Where-Object { $_ }) }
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
    Write-Host ("found  {0}  (GUID ends in {1})" -f $f, $g.Substring(28))
}
$hashes = @($hashes | Select-Object -Unique | Select-Object -First 4)
if (-not $hashes) { exit 1 }

$cmd = 'setu nm_link "' + ($hashes -join ',') + '"'
Write-Host ""
Write-Host "Console command:  /$cmd"
if ($NoWrite) { exit 0 }
if ($Once) {
    $cfg = @('// set_nmlink: your N!tmod link hash, sent until you quit the game', $cmd)
    if ($Server) { $cfg += "connect $Server" }
    New-Item -ItemType Directory -Force -Path (Split-Path $onceCfg) | Out-Null
    Set-Content -Path $onceCfg -Value $cfg -Encoding ASCII
    if (Test-Path $autoexec) { Set-Content -Path $autoexec -Value $lines -Encoding ASCII }
    Write-Host "Written to $onceCfg (nothing in autoexec.cfg)."
    if ($Server) { Write-Host "In ET:Legacy, open the console and type:  /exec nmlink.cfg   (it joins $Server)" }
    else { Write-Host "In ET:Legacy, open the console, type  /exec nmlink.cfg  and then join the eGmod server." }
    Write-Host "Once the server says your XP has been carried over you don't need it again."
    exit 0
}
New-Item -ItemType Directory -Force -Path (Split-Path $autoexec) | Out-Null
Set-Content -Path $autoexec -Value ($lines + $cmd) -Encoding ASCII
Write-Host "Written to $autoexec - restart ET:Legacy, then join the eGmod server."
Write-Host "Once the server says your XP has been carried over, run this again with -Remove: every server you join sees the line."
