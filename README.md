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
scripts/             # Verification, coverage gates, secret scans, UI previews, and packaging
docs/images/         # Synthetic desktop screenshots
development-plans/   # Architecture plans, live-test records, and maintenance logs
packaging/windows/   # Inno Setup and MSIX packaging metadata
examples/            # Synthetic sample CSV data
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
uv --cache-dir .uv-cache sync --locked --all-groups
uv --cache-dir .uv-cache run --locked cold-mailer-desktop
```

- **Isolated profile:** `uv --cache-dir .uv-cache run --locked cold-mailer-desktop --data-dir C:\Temp\ColdMailer-Profile`
- **Offline synthetic demo:** `uv --cache-dir .uv-cache run --locked cold-mailer-desktop --demo` (uses fake AI/mail adapters and deletes temporary data on exit)
- **Development `.env` loading:** Pass `--development` to load `GOOGLE_GENAI_API_KEY` / `GENAI_MODEL` / OAuth client IDs from a local `.env` (live provider calls still require enabling **Live access** in the UI).

**Typical workflow:**
1. Configure OAuth client IDs per the [account setup guide](development-plans/personal-account-setup.md), enable **Live access**, and sign in with Google or Microsoft under **Sender accounts**.
2. Create a campaign, import CSV/XLSX contacts (see [examples/contacts.example.csv](examples/contacts.example.csv)), review column mappings, and assign or rotate senders.
3. Author drafts manually or generate them with an explicitly configured Gemini model in **Settings**, inspect wrapping previews (`Ctrl+K` / `Commands`), save (`Ctrl+S`), and approve each revision.
4. Run **Dry run** to inspect local state counts, then **Send approved** to freeze the visible audience and transmit with cooperative cancellation (`Stop operation`). Reconcile any `uncertain` outcomes explicitly after checking provider evidence.

### Command Line (`cold-mailer`)

The CLI shares the same SQLite store, OS keyring, and `CampaignService` engine, and remains offline unless `--live` is passed before the subcommand:

```powershell
uv --cache-dir .uv-cache run --locked cold-mailer --help
uv --cache-dir .uv-cache run --locked cold-mailer doctor
uv --cache-dir .uv-cache run --locked cold-mailer --data-dir C:\Temp\ColdMailer-Profile create "Example campaign"
uv --cache-dir .uv-cache run --locked cold-mailer history --outcome accepted --export C:\Temp\mail-history.csv
uv --cache-dir .uv-cache run --locked cold-mailer backup C:\Temp\campaigns.cmbak --encrypted
uv --cache-dir .uv-cache run --locked cold-mailer restore C:\Temp\campaigns.cmbak C:\Temp\RestoredProfile\campaigns.sqlite3 --encrypted
```

Subcommands: `campaigns`, `senders`, `connect-account`, `disconnect-account`, `import`, `messages`, `edit`, `approve`, `dry-run`, `generate`, `run`, `reconcile`, `suppress`, `backup`, `restore`, `history`, `diagnostics`, and `doctor`.  
Exit codes: `0` success, `1` file/storage failure, `2` validation/configuration error, `3` send/generation failure, `5` uncertain outcome, `130` interrupted (`Ctrl+C`).

## Verification & Packaging

```powershell
.\scripts\verify.ps1 -Mode Fast
uv --cache-dir .uv-cache run --locked python scripts/install_tools.py
.\scripts\verify.ps1 -Mode Full
.\scripts\verify.ps1 -Mode Security
```

- **Fast:** Lockfile check, `ruff` lint/format, `pyrefly` type checks, repository/documentation boundary checks, `actionlint`, and `unit` tests.
- **Full:** Complete offline test suite (`--disable-socket` by default) enforcing `>= 90%` aggregate coverage and `>= 95%` coverage across critical domain/engine/storage/OAuth modules, plus snapshot secret scan.
- **Security:** Adds `bandit`, locked `pip-audit --require-hashes`, and full-history `gitleaks` scanning.
- **UI previews:** `uv --cache-dir .uv-cache run --locked python scripts/preview_ui.py --width 1320 --height 920`
- **Package & Windows desktop builds:**
  ```powershell
  uv --cache-dir .uv-cache build
  uv --cache-dir .uv-cache run --locked python scripts/check_artifacts.py
  .\scripts\build_desktop.ps1
  ```
  See the [Windows packaging guide](packaging/windows/README.md) for EXE/MSIX installer details and remaining release/signing gates.

## Development Plans & Records

- Architecture & scope plans: [Plan 01](development-plans/development-plan-01.md), [Plan 02](development-plans/development-plan-02.md), [Plan 03](development-plans/development-plan-03.md), [Additional Features](development-plans/features-and-improvements.md)
- Execution & verification logs: [Execution 01](development-plans/execution-01.md), [Execution 03](development-plans/execution-03.md), [Execution 04](development-plans/execution-04.md), [Maintenance Record 01](development-plans/maintenance-01.md)
- Provider & security records: [Personal Account Setup](development-plans/personal-account-setup.md), [Live Testing 01](development-plans/live-testing-01.md), [Live Testing 02](development-plans/live-testing-02.md), [Security Remediation 01](development-plans/security-remediation-01.md)

## License & Attribution

Copyright 2026 Faraz Hussain. Original source code and documentation are licensed under [Apache-2.0](LICENSE), with attribution in [NOTICE](NOTICE).  
Third-party components (including PySide6/Qt) retain their own terms; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
