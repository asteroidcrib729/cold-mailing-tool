$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$initialDirectory = Get-Location
$initialCache = $env:UV_CACHE_DIR
try {
    Set-Location -LiteralPath $workspace
    if (-not (Test-Path -LiteralPath (Join-Path $workspace '.venv/pyvenv.cfg'))) {
        & uv venv
        if ($LASTEXITCODE -ne 0) { throw 'Virtual environment creation failed.' }
    }
    $env:UV_CACHE_DIR = Join-Path $workspace '.venv/.uv-cache'
    & uv run --locked --group build pyinstaller --noconfirm --windowed --name ColdMailer --distpath .venv/dist/desktop --workpath .venv/build/desktop --specpath .venv/build --paths src --collect-data cold_mailer.ui --hidden-import keyring.backends.Windows --log-level WARN src/cold_mailer/ui/__main__.py
    if ($LASTEXITCODE -ne 0) { throw 'Desktop build failed.' }
    Copy-Item -LiteralPath LICENSE,NOTICE,THIRD_PARTY_NOTICES.md -Destination .venv/dist/desktop/ColdMailer/
    & uv run --locked python scripts/desktop_manifest.py
    if ($LASTEXITCODE -ne 0) { throw 'Desktop manifest generation failed.' }
} finally {
    $env:UV_CACHE_DIR = $initialCache
    Set-Location -LiteralPath $initialDirectory
}
