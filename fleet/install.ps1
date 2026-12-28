$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Version = '2026.12.28.3932'
$BundleUrl = 'https://bitcadia.github.io/fleet/nibiru-fleet-2026.12.28.3932.zip'
$ExpectedSha256 = '0a810b57e7b4e47d58068e9fdcba728d76681aa0f267742eb86d93ee05c89f4a'
$KeysUrl = 'https://bitcadia.github.io/fleet/authorized_keys.txt'
$SigningPubKey = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBG8cs6M/10z+Mg7uknIfvbUzb+WM8g0aX/MgCSM61Wk nibiru-fleet-signer'
$AccessPolicy = 'org:Bitcadia'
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
    if ($args -match '^--test-access(=|$)') { throw 'This installer only supports GitHub enrollment.' }
    Write-Host "Fleet uses GitHub for Dev Tunnels. If prompted, enter your private device code at https://github.com/login/device."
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

    if (Test-Path (Join-Path $InstallDir 'fleet\mise.toml')) {
        $env:MISE_CEILING_PATHS = $InstallDir
        & mise exec -C (Join-Path $InstallDir 'fleet') bun '--' bun (Join-Path $StageDir 'fleet\onboard.ts') --check-enrollment --default-access $AccessPolicy @args
        if ($LASTEXITCODE -ne 0) {
            Remove-Item -Path $StageDir -Recurse -Force
            throw 'Enrollment check failed. Existing installation unchanged.'
        }
    }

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
