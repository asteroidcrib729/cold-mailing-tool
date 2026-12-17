# Cold Mailer

[![Development checks](https://github.com/asteroidcrib729/cold-mailing-tool/actions/workflows/ci.yml/badge.svg)](https://github.com/asteroidcrib729/cold-mailing-tool/actions/workflows/ci.yml)
[![CodeQL](https://github.com/asteroidcrib729/cold-mailing-tool/actions/workflows/codeql.yml/badge.svg)](https://github.com/asteroidcrib729/cold-mailing-tool/actions/workflows/codeql.yml)
[![Security checks](https://github.com/asteroidcrib729/cold-mailing-tool/actions/workflows/security.yml/badge.svg)](https://github.com/asteroidcrib729/cold-mailing-tool/actions/workflows/security.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

A local-first, offline-by-default Windows desktop campaign workbench and CLI built with Python 3.14, PySide6, SQLite, OS credential storage, and `uv`—featuring explicit per-revision approval, personal Google/Microsoft OAuth sending, optional Gemini drafting, and durable attempt journaling.

| Light Theme (Synthetic Offline Preview) | Dark Theme (Synthetic Offline Preview) |
| :---: | :---: |
| ![Cold Mailer Light Theme](docs/images/desktop-light.png) | ![Cold Mailer Dark Theme](docs/images/desktop-dark.png) |

## Architecture

Cold Mailer separates pure domain rules from orchestration, adapters, and Qt widgets, with AST-enforced dependency boundaries (`scripts/check_repository.py`):

```mermaid
flowchart LR
    UI["UI (PySide6) / CLI"] --> App["Application (CampaignService & Review)"]
    App --> Domain["Domain (Models, Validation & Ports)"]
    Infra["Infrastructure (OAuth, Gemini, SQLite, OS Keyring)"] --> Domain
    App --> Infra
```

```text
src/cold_mailer/
    domain/          # Entities, validation, outcomes, SendWindow, and port interfaces
    application/     # Shared campaign orchestration and deterministic review hints
    infrastructure/  # SQLite v4, OAuth accounts/mail, OS keyring, Gemini, CSV/XLSX, Jinja2, backups
    ui/              # PySide6 workbench, table models, workers, autosave, history, tools
    cli.py           # Shared-service headless CLI
    bootstrap.py     # Profile lock ownership and dependency wiring
    settings.py      # Explicit configuration (offline by default)
tests/               # Offline unit, integration, TLS, and Qt UI tests
docs/                # Architecture plans, records, UI screenshots, and synthetic examples
packaging/windows/   # Inno Setup packaging configuration
scripts/             # Verification, coverage gates, secret scans, UI previews, and packaging
SECURITY.md          # Vulnerability disclosure policy and security boundaries
```

## Key Capabilities

- **Explicit review & immutable history:** Manual and AI-generated drafts require explicit saving and per-revision approval (`SHA-256` content/sender fingerprint). Any content or sender edit immediately invalidates pending approvals; accepted and uncertain messages remain immutable.
- **Background autosave & navigation safety:** Drafts, recipient instructions, and campaign briefs/templates autosave with debouncing (toggleable in Settings). Switching recipients or campaigns waits for save acknowledgment before navigating.
- **Personal OAuth sending (Gmail & Microsoft Outlook):** System-browser PKCE sign-in stores reusable tokens only in the OS credential vault (`keyring`). Sending requires explicit **Live access**, freezes the visible audience, and submits through Gmail API or Microsoft Graph `Mail.Send` with conservative outcome classification (`accepted`, `retryable`, `failed`, `uncertain`) and no automatic replay.
- **Bounded AI drafting:** Optional Gemini generation uses an explicitly configured model ID, transmits only allowlisted contact fields (`first_name`, `company_name`, `job_title`, `industry`), runs at most two concurrent requests inside persistent per-run/daily request budgets, and renders templates through an AST-restricted Jinja2 `SandboxedEnvironment`.
- **Pacing, windows & safeguards:** Enforces per-sender rolling 24-hour attempt caps, configurable inter-attempt intervals with optional `[0, 1)` jitter, `>= 5s` OAuth API pacing, IANA timezone/weekday sending windows, suppression lists, bounded SPF/DMARC presence checks, and local `.eml` feedback review.
- **Contact import, history & encrypted backups:** Previews CSV/XLSX headers and sample rows, stores reusable column mappings and source provenance (`SHA-256` verified), provides paged History search with local timezone display and formula-protected UTC CSV export, and supports AES-GCM encrypted profile backups (`.cmbak`, credentials excluded).

## Quickstart

### Desktop Workbench

Requires Python **3.14** and **uv** (`uv sync` installs the package and all locked dependencies):

```powershell
uv sync --locked --all-groups
uv run --locked cold-mailer-desktop
```

- **Isolated profile:** `uv run --locked cold-mailer-desktop --data-dir C:\Temp\ColdMailer-Profile`
- **Offline synthetic demo:** `uv run --locked cold-mailer-desktop --demo` (uses fake AI/mail adapters and deletes temporary data on exit)
- **Development `.env` loading:** Pass `--development` to load `GOOGLE_GENAI_API_KEY` / `GENAI_MODEL` / OAuth client IDs from a local `.env` (live provider calls still require enabling **Live access** in the UI).

**Typical workflow:**
1. Configure OAuth client IDs per the [account setup guide](docs/personal-account-setup.md), enable **Live access**, and sign in with Google or Microsoft under **Sender accounts**.
2. Create a campaign, import CSV/XLSX contacts (see [docs/examples/contacts.example.csv](docs/examples/contacts.example.csv)), review column mappings, and assign or rotate senders.
3. Author drafts manually or generate them with an explicitly configured Gemini model in **Settings**, inspect wrapping previews (`Ctrl+K` / `Commands`), save (`Ctrl+S`), and approve each revision.
4. Run **Dry run** to inspect local state counts, then **Send approved** to freeze the visible audience and transmit with cooperative cancellation (`Stop operation`). Reconcile any `uncertain` outcomes explicitly after checking provider evidence.

### Command Line (`cold-mailer`)

The CLI shares the same SQLite store, OS keyring, and `CampaignService` engine, and remains offline unless `--live` is passed before the subcommand:

```powershell
uv run --locked cold-mailer --help
uv run --locked cold-mailer doctor
uv run --locked cold-mailer --data-dir C:\Temp\ColdMailer-Profile create "Example campaign"
uv run --locked cold-mailer history --outcome accepted --export C:\Temp\mail-history.csv
uv run --locked cold-mailer backup C:\Temp\campaigns.cmbak --encrypted
uv run --locked cold-mailer restore C:\Temp\campaigns.cmbak C:\Temp\RestoredProfile\campaigns.sqlite3 --encrypted
```

Subcommands: `campaigns`, `senders`, `connect-account`, `disconnect-account`, `import`, `messages`, `edit`, `approve`, `dry-run`, `generate`, `run`, `reconcile`, `suppress`, `backup`, `restore`, `history`, `diagnostics`, and `doctor`.  
Exit codes: `0` success, `1` file/storage failure, `2` validation/configuration error, `3` send/generation failure, `5` uncertain outcome, `130` interrupted (`Ctrl+C`).

## Verification & Packaging

```powershell
.\scripts\verify.ps1 -Mode Fast
uv run --locked python scripts/install_tools.py
.\scripts\verify.ps1 -Mode Full
.\scripts\verify.ps1 -Mode Security
```

- **Fast:** Lockfile check, `ruff` lint/format, `pyrefly` type checks, repository/documentation boundary checks, `actionlint`, and `unit` tests.
- **Full:** Complete offline test suite (`--disable-socket` by default) enforcing `>= 90%` aggregate coverage and `>= 95%` coverage across critical domain/engine/storage/OAuth modules, plus snapshot secret scan.
- **Security:** Adds `bandit`, locked `pip-audit --require-hashes` (runtime and all dependency groups), and full-history `gitleaks` scanning.
- **UI previews:** `uv run --locked python scripts/preview_ui.py --width 1320 --height 920`
- **Package & Python wheel/sdist checks:**
  ```powershell
  uv build --out-dir .venv/dist
  uv run --locked python scripts/check_artifacts.py
  ```

### Windows Preview Packaging

The GitHub **Windows preview installers** workflow (`.github/workflows/windows-installers.yml`) builds a per-user Inno Setup EXE installer and a separately identified unsigned MSIX preview (`ColdMailer.Preview`, `CN=ColdMailerPreview`). Neither is a signed production release, and it never publishes releases or uses signing secrets. Dispatch it via **Run workflow** (leave `release_tag` blank for a branch preview, or specify an existing `vMAJOR.MINOR.PATCH` tag matching `pyproject.toml`).

Offline UI rehearsal (`--demo`) works without OAuth credentials, while real Google/Microsoft sign-in requires publisher client configuration (see [docs/personal-account-setup.md](docs/personal-account-setup.md)).

To build and verify installers locally on Windows PowerShell (MSIX packaging requires **Windows SDK 10.0.26100.0 x64** MakeAppx):

```powershell
.\scripts\build_desktop.ps1
.\scripts\install_inno.ps1
.\scripts\package_windows.ps1 -Format Both
.\scripts\smoke_installer.ps1
```

- **Tooling & smoke guarantees:** `install_inno.ps1` downloads pinned Inno Setup `6.7.3` (SHA-256 + Pyrsys B.V. Authenticode signature verified) into `.venv/reports/tools/`. `smoke_installer.ps1` installs, launches with `--smoke-test`, reinstalls, and uninstalls inside an isolated `.venv/reports/` directory while verifying SQLite profile preservation.
- **Checksums & licensing:** Both installers bundle `LICENSE`, `NOTICE`, and `THIRD_PARTY_NOTICES.md` beside `ColdMailer.exe`. Verify outputs using `.venv/dist/installers/SHA256SUMS.txt`. Full dependency/Qt LGPL inventories, signing custody, and clean-VM install/upgrade/rollback testing remain release gates before public redistribution; see [Maintenance Record 01](docs/maintenance-01.md) and upstream docs for [Inno Setup privileges](https://jrsoftware.org/ishelp/topic_setup_privilegesrequired.htm), [Inno verification](https://jrsoftware.org/isdl-verify.php), [MakeAppx](https://learn.microsoft.com/en-us/windows/msix/package/create-app-package-with-makeappx-tool), and [MSIX signing](https://learn.microsoft.com/en-us/windows/msix/package/signing-package-overview).

## Documentation, Plans & Security

- Architecture & scope plans: [Plan 01](docs/development-plan-01.md), [Plan 02](docs/development-plan-02.md), [Plan 03](docs/development-plan-03.md), [Plan 04](docs/development-plan-04.md), [Additional Features](docs/features-and-improvements.md)
- Execution & verification logs: [Execution 01](docs/execution-01.md), [Execution 03](docs/execution-03.md), [Execution 04](docs/execution-04.md), [Maintenance Record 01](docs/maintenance-01.md)
- Provider & security records: [Security Policy](SECURITY.md), [Personal Account Setup](docs/personal-account-setup.md), [Live Testing 01](docs/live-testing-01.md), [Live Testing 02](docs/live-testing-02.md), [Security Remediation 01](docs/security-remediation-01.md)

## License & Attribution

Copyright 2026 Faraz Hussain. Original source code and documentation are licensed under [Apache-2.0](LICENSE), with attribution in [NOTICE](NOTICE).  
Third-party components (including PySide6/Qt) retain their own terms; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
