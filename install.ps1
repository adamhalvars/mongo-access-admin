<#
Quick install of MongoDB Access Admin on Windows 10/11.

  irm https://raw.githubusercontent.com/adamhalvars/mongo-access-admin/main/install.ps1 | iex

With options:

  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/adamhalvars/mongo-access-admin/main/install.ps1))) -Network

From a clone or download:

  powershell -ExecutionPolicy Bypass -File .\install.ps1 [-Dir C:\apps\mongo-admin] [-NoStart] [-Network] [-Version v1.1.0]

Options:
  -Dir DIR       Where to put the app (default %USERPROFILE%\mongo-access-admin)
  -NoStart       Install only, do not start the app
  -Network       Make it reachable from other computers: HTTPS on port 8443 with sign-in.
                 Saved in .env next to the program.
  -Version TAG   A specific release, e.g. v1.1.0 (default: the latest)

Downloads one program file, mongo-access-admin.exe, from the GitHub release and checks
its SHA-256 checksum. To download from an internal mirror instead, set MAA_DOWNLOAD_URL
to a folder that holds the release files (the .exe and SHA256SUMS.txt). It needs no Node.js, npm or Git and no administrator rights.
Run it again to update. connections.json, audit-log.jsonl and .env are kept.
Works in Windows PowerShell 5.1 and PowerShell 7.
#>
param(
  [string]$Dir = $(if ($env:INSTALL_DIR) { $env:INSTALL_DIR } else { Join-Path $HOME 'mongo-access-admin' }),
  [switch]$NoStart,
  [switch]$Network,
  [string]$Version = $(if ($env:MAA_VERSION) { $env:MAA_VERSION } else { 'latest' })
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # the progress bar makes downloads very slow in PowerShell 5.1
$Repo = 'adamhalvars/mongo-access-admin'
$Asset = 'mongo-access-admin-win-x64.exe'
$ExeName = 'mongo-access-admin.exe'

function Log([string]$msg) { Write-Host '==> ' -ForegroundColor Green -NoNewline; Write-Host $msg }
function Warn([string]$msg) { Write-Host 'Note: ' -ForegroundColor Yellow -NoNewline; Write-Host $msg }
function Die([string]$msg) { Write-Host 'Error: ' -ForegroundColor Red -NoNewline; Write-Host $msg; throw $msg }

function Test-Cmd([string]$name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
  Die 'There is only a build for 64-bit Windows on Intel/AMD (x64).'
}
# Windows PowerShell 5.1 does not always offer TLS 1.2, which GitHub requires.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$base = if ($env:MAA_DOWNLOAD_URL) { $env:MAA_DOWNLOAD_URL.TrimEnd("/") } elseif ($Version -eq 'latest') { "https://github.com/$Repo/releases/latest/download" } else { "https://github.com/$Repo/releases/download/$Version" }

# ---------- 1. Download and check ----------
New-Item -ItemType Directory -Force $Dir | Out-Null
$Exe = Join-Path $Dir $ExeName
$tmp = Join-Path $Dir "$ExeName.download"
Log "Downloading $Asset ($Version)"
try {
  Invoke-WebRequest -UseBasicParsing -Uri "$base/$Asset" -OutFile $tmp
  $sums = (Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt").Content
} catch {
  Remove-Item -Force $tmp -ErrorAction SilentlyContinue
  Die "The download failed: $($_.Exception.Message)"
}
if ($sums -is [byte[]]) { $sums = [Text.Encoding]::UTF8.GetString($sums) }
$line = ($sums -split "`n") | Where-Object { $_ -match "^([0-9a-f]{64})\s+\*?$([regex]::Escape($Asset))\s*$" } | Select-Object -First 1
if (-not $line) { Remove-Item -Force $tmp; Die "SHA256SUMS.txt has no checksum for $Asset." }
$expected = $Matches[1]
$actual = (Get-FileHash -Algorithm SHA256 $tmp).Hash.ToLower()
if ($actual -ne $expected) {
  Remove-Item -Force $tmp
  Die "Checksum mismatch for $Asset (expected $expected, got $actual). Nothing was installed."
}
Log "Checksum OK (SHA-256 $actual)"

# ---------- 2. Put it in place ----------
try {
  Move-Item -Force $tmp $Exe
} catch {
  Remove-Item -Force $tmp -ErrorAction SilentlyContinue
  Die "Could not replace $Exe. Stop MongoDB Access Admin if it is running (Ctrl+C in its window) and run this again."
}
Unblock-File $Exe -ErrorAction SilentlyContinue

# Earlier versions were a git clone run with Node.js. The data files stay where they are and
# the new program uses them; the old source files are no longer used.
if (Test-Path (Join-Path $Dir 'server.js')) {
  Warn "$Dir still has files from the earlier Node.js version (server.js, node_modules and so on)."
  Write-Host '      They are no longer used and can be deleted. Keep connections.json, audit-log.jsonl,'
  Write-Host '      app-users.json, .env and the tls folder: those are your data and settings.'
}

# ---------- 3. Network access ----------
$EnvFile = Join-Path $Dir '.env'
$hasHost = (Test-Path $EnvFile) -and (Select-String -Path $EnvFile -Pattern '^HOST=' -Quiet)
if ($Network) {
  if ($hasHost) {
    Log "Keeping the existing HOST setting in $EnvFile"
  } else {
    # The app puts this computer's own IP addresses in the certificate by itself.
    Log "Turning on network access (saved in $EnvFile)"
    $lines = @(
      '# Network access: HTTPS on port 8443 with sign-in. Remove this line to go back to 127.0.0.1:3000.',
      'HOST=0.0.0.0'
    )
    $prefix = ''
    if ((Test-Path $EnvFile) -and (Get-Item $EnvFile).Length -gt 0) {
      $last = [IO.File]::ReadAllText($EnvFile)
      if (-not $last.EndsWith("`n")) { $prefix = "`n" }
    }
    [IO.File]::AppendAllText($EnvFile, $prefix + ($lines -join "`n") + "`n")
  }
}
$networkOn = (Test-Path $EnvFile) -and (Select-String -Path $EnvFile -Pattern '^HOST=0\.0\.0\.0' -Quiet)

# The self-signed HTTPS certificate is made with openssl, which comes with Git for Windows.
if ($networkOn -and -not (Test-Cmd 'openssl') -and -not (Test-Path (Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe'))) {
  Warn 'openssl was not found. It is needed once, to create the self-signed HTTPS certificate.'
  Write-Host '      Install Git for Windows (it includes openssl):  winget install --id Git.Git --exact'
  Write-Host '      or use your own certificate: TLS=files with TLS_CERT_FILE and TLS_KEY_FILE in .env.'
}

# ---------- 4. Done ----------
Write-Host ''
Log "Done. MongoDB Access Admin is $Exe"
Write-Host "    Start it later with:  & `"$Exe`""
if ($networkOn) {
  $ips = @()
  try {
    $ips = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
      Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and $_.InterfaceAlias -notmatch 'vEthernet|WSL|Loopback' } |
      Select-Object -ExpandProperty IPAddress
  } catch { }
  foreach ($ip in $ips) { Write-Host "    Then open:            https://${ip}:8443" }
  Write-Host '    The certificate is self-signed, so the browser warns the first time.'
  Write-Host '    First time: create the admin account with the setup code printed when the app starts.'
  Write-Host '    If it cannot be reached, open the port in Windows Firewall (PowerShell as administrator):'
  Write-Host "      New-NetFirewallRule -DisplayName `"MongoDB Access Admin`" -Direction Inbound -Program `"$Exe`" -Protocol TCP -LocalPort 8443 -Action Allow"
} else {
  Write-Host '    Then open:            http://127.0.0.1:3000'
}
Write-Host "    Accounts:             & `"$Exe`" help"
Write-Host '    Update:               run this installer again'

if (-not $NoStart) {
  Write-Host ''
  Log 'Starting (press Ctrl+C to stop)'
  Push-Location $Dir
  try { & $Exe } finally { Pop-Location }
}
