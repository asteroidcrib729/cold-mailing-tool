param([ValidateSet('Exe','Msix','Both')][string]$Format='Both')
$ErrorActionPreference='Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$initialDirectory = Get-Location
try {
    Set-Location -LiteralPath $workspace
    if (-not (Test-Path -LiteralPath (Join-Path $workspace '.venv/pyvenv.cfg'))) {
        & uv venv
        if ($LASTEXITCODE -ne 0) { throw 'Virtual environment creation failed.' }
    }
    New-Item -ItemType Directory -Force (Join-Path $workspace '.venv/reports') | Out-Null
    $version = (& uv --cache-dir .venv/.uv-cache run --locked python -c "import tomllib; print(tomllib.load(open('pyproject.toml','rb'))['project']['version'])").Trim()
    if ($LASTEXITCODE -ne 0 -or $version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid package version.' }
    $output = Join-Path $workspace '.venv/dist/installers'
    New-Item -ItemType Directory -Force $output | Out-Null
    if ($Format -in @('Exe','Both')) {
        $compiler = Join-Path $workspace '.venv/reports/tools/inno-6.7.3/ISCC.exe'
        if (-not (Test-Path -LiteralPath $compiler)) { throw 'Run scripts/install_inno.ps1 first.' }
        & $compiler "/DAppVersion=$version" "/DPayloadDir=$workspace/.venv/dist/desktop/ColdMailer" "/DOutputPath=$output" packaging/windows/installer.iss *> .venv/reports/exe-packaging.log
        if ($LASTEXITCODE -ne 0) { throw 'EXE installer compilation failed.' }
    }
    if ($Format -in @('Msix','Both')) {
        $sdkRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
        $makeappx = Join-Path $sdkRoot '10.0.26100.0/x64/makeappx.exe'
        if (-not (Test-Path -LiteralPath $makeappx)) { throw 'Windows SDK 10.0.26100.0 MakeAppx (x64) is required.' }
        $staging = Join-Path $workspace ('.venv/build/msix-' + [guid]::NewGuid().ToString('N'))
        & uv --cache-dir .venv/.uv-cache run --locked python -m scripts.prepare_msix --target $staging
        if ($LASTEXITCODE -ne 0) { throw 'MSIX payload preparation failed.' }
        & $makeappx pack /d $staging /p "$output/ColdMailer-$version-x64-unsigned.msix" /o *> .venv/reports/msix-packaging.log
        if ($LASTEXITCODE -ne 0) { throw 'MSIX schema/package validation failed.' }
    }
    $artifacts = Get-ChildItem -LiteralPath $output -File | Where-Object { $_.Extension -in @('.exe','.msix') }
    $artifacts | ForEach-Object { '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$_.Name } | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ascii
    Copy-Item -LiteralPath .venv/dist/desktop/development-manifest.json -Destination $output
    if (Test-Path .venv/reports/release-metadata.json) { Copy-Item -LiteralPath .venv/reports/release-metadata.json -Destination $output }
    Write-Output "Preview installers and checksums are in $output"
} finally { Set-Location -LiteralPath $initialDirectory }
