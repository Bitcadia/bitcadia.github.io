$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Version = '2026.12.28.3930'
$BundleUrl = 'https://bitcadia.github.io/fleet/nibiru-fleet-2026.12.28.3930.zip'
$ExpectedSha256 = '9f0de2738898573c4c0076a59d62e818848e7e7a1464ebf685030d58ed14326c'
$KeysUrl = 'https://bitcadia.github.io/fleet/authorized_keys.txt'
$SigningPubKey = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBG8cs6M/10z+Mg7uknIfvbUzb+WM8g0aX/MgCSM61Wk nibiru-fleet-signer'
$AccessPolicy = 'repo:bitcadia/Nibiru-Tools/Nibiru-Tools'
$SyncIntervalHours = '24'
$InstallDir = if ($env:NIBIRU_FLEET_HOME) { $env:NIBIRU_FLEET_HOME } else { Join-Path $env:LOCALAPPDATA 'nibiru-fleet' }
$InstallDir = $InstallDir.TrimEnd('\', '/')
if (-not $InstallDir) {
    throw 'NIBIRU_FLEET_HOME cannot be empty.'
}

$env:Path = "$HOME\.local\bin;$env:LOCALAPPDATA\mise\shims;$env:Path"

$TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("nibiru-fleet-" + [System.Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $TempDir -Force | Out-Null

try {
    $Archive = Join-Path $TempDir 'nibiru-fleet.zip'
    Write-Host "Downloading Nibiru Fleet $Version..."
    Invoke-WebRequest -UseBasicParsing -Uri $BundleUrl -OutFile $Archive

    $ActualSha256 = (Get-FileHash -Path $Archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($ActualSha256 -ne $ExpectedSha256.ToLowerInvariant()) {
        throw "SHA-256 mismatch for $BundleUrl. Expected: $ExpectedSha256 Actual: $ActualSha256"
    }

    $ParentDir = Split-Path -Parent $InstallDir
    New-Item -ItemType Directory -Path $ParentDir -Force | Out-Null
    $StageDir = "$InstallDir.next.$PID"
    if (Test-Path $StageDir) {
        Remove-Item -Path $StageDir -Recurse -Force
    }
    Expand-Archive -Path $Archive -DestinationPath $StageDir -Force

    # Stop any existing service so open handles in $InstallDir do not block replacement
    Stop-ScheduledTask -TaskName 'NibiruFleetHost' -ErrorAction SilentlyContinue

    if (Test-Path $InstallDir) {
        Remove-Item -Path $InstallDir -Recurse -Force
    }
    Move-Item -Path $StageDir -Destination $InstallDir

    if (-not (Get-Command mise -ErrorAction SilentlyContinue)) {
        Write-Host 'mise not found; installing mise...'
        irm https://mise.run/powershell | iex
        $env:Path = "$HOME\.local\bin;$env:LOCALAPPDATA\mise\shims;$env:Path"
    }

    $env:MISE_CEILING_PATHS = $InstallDir
    & mise trust (Join-Path $InstallDir 'fleet\mise.toml') | Out-Null
    & mise install -C (Join-Path $InstallDir 'fleet') bun http:devtunnel github:pingdotgg/t3code
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $OnboardScript = Join-Path $InstallDir 'fleet\onboard.ts'
    & mise exec -C (Join-Path $InstallDir 'fleet') '--' bun $OnboardScript `
        --mode ssh `
        --default-access $AccessPolicy `
        --keys-url $KeysUrl `
        --keys-signing-key $SigningPubKey `
        --keys-interval-hours $SyncIntervalHours `
        @args
    exit $LASTEXITCODE
} finally {
    if (Test-Path $TempDir) {
        Remove-Item -Path $TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
