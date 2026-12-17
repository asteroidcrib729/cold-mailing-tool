# Development Plan 04: Reliability Hardening, Contract Unification, and Release Readiness

Date: 2026-11-28 (Asia/Karachi).

Status: proposed iterative backlog derived from the repository architecture audit on
`main` (`6dc3693`), following stabilization of CI, Security checks (`pip-audit`),
grouped CodeQL updates, and the `google-genai` `3.6.1` upgrade.

This plan complements [Plan 02](development-plan-02.md) and [Plan 03](development-plan-03.md).
It preserves all existing safety invariants: offline-by-default execution, explicit
per-revision approval, personal Google/Microsoft OAuth sending only, immutable
attempt/revision history, and fail-closed uncertain-outcome holds. Release-level
signing, clean-machine installation, and live-provider acceptance gates remain governed
by [Plan 02](development-plan-02.md), [Plan 03](development-plan-03.md), and
[Maintenance Record 01](maintenance-01.md).

## Navigation

- [Baseline and scope](#baseline-and-scope)
- [Iteration 1 — Send-run integrity and UI synchronization](#iteration-1--send-run-integrity-and-ui-synchronization)
- [Iteration 2 — CLI/GUI contract parity and persistence safety](#iteration-2--cligui-contract-parity-and-persistence-safety)
- [Iteration 3 — Architecture cleanup, test topology, and packaging readiness](#iteration-3--architecture-cleanup-test-topology-and-packaging-readiness)
- [Verification and execution order](#verification-and-execution-order)

## Baseline and scope

| Area | Current baseline | Plan 04 objective |
| --- | --- | --- |
| Run lifecycle | `Window.send` calls `Organization.freeze()` before `Window.start()`, and `CampaignService.run` validates `preflight()`, `.send.lock`, and `run_messages()` outside its `finish_run(..., "failed")` handler. | Guarantee zero orphaned `prepared` rows in `frozen_runs` across preflight, lock, and UI-busy failures. |
| Admission & pacing | `CampaignService._run` sleeps via `stop.wait(delay)` before checking `SendWindow`, suppression, attempt cap, or `daily_limit`; `retry_delay()` has no upper cap. | Evaluate non-pacing eligibility before sleeping and bound `Retry-After` delays to a finite maximum. |
| UI modal sync | `Window.result` opens modal `dialog.exec()` for `GenerationCandidate` while `Window.finished` resets the table underneath, leaving accepted drafts unrefreshed. | Re-sync table/editor state after accepting a regenerated candidate and clean up dialog lifetimes. |
| Import parity | GUI uses `read_document()` + `mapped_columns()` (`50 MiB` XLSX cap, SHA-256 check, provenance); CLI uses `load_contacts()` + `parse_rows()` (`50 * MAX_BYTES` = `500 MiB` cap, no provenance). | Unify CLI and GUI contact ingestion, field-name rules, decompression limits, and source provenance. |
| Storage & backups | `Store.finish` opens a second SQLite connection via `self.preference()` inside an active write transaction; `Store.restore` writes directly to `destination` before post-restore `UPDATE`s; `restore_encrypted` calls `stat()` before `is_file()`; CLI `edit` reads `--body-file` unbounded. | Keep transactions single-connection, stage restores atomically, validate inputs fail-closed, and bound CLI file reads. |
| Locking & config | `CampaignService.candidate` and `OAuthAccounts.connect` do not handle `filelock.Timeout` explicitly; CLI and GUI disagree on `GENAI_MODEL` vs. DB preference precedence. | Surface actionable lock-contention errors and unify model configuration precedence. |
| Transport & tests | `SMTPTransport` is unused in production while remaining in `scripts/check_coverage.py::CRITICAL`; `e2e`/`live`/`packaged` pytest markers are unpopulated; `google-genai 3.6.1` adds `httpx2`/`truststore` dependencies requiring frozen-app and notice review. | Retire or decouple unused `SMTPTransport`, add unmocked `e2e` and manual `live` test coverage, and update frozen-build/notice verification. |

## Iteration 1 — Send-run integrity and UI synchronization

Focus: eliminate high-severity state drift and blocking behavior on the primary send and
regeneration paths.

### 1.1 Atomic `frozen_runs` lifecycle (`P4-01`)

- **Targets:** `src/cold_mailer/ui/window.py::Window.send`, `src/cold_mailer/application/campaigns.py::CampaignService.run`, `src/cold_mailer/infrastructure/organization.py::Organization.freeze`
- **Problem:** `Window.send` inserts a `frozen_runs` row (`state='prepared'`) on the GUI thread before `Window.start()` checks `operation_thread`. Inside `CampaignService.run`, `preflight()`, `.send.lock`, and `run_messages()` execute outside the `try ... except Exception: finish_run(..., "failed")` guard.
- **Fix:**
  1. Pass `message_ids=selected_ids` into `service.run(...)` from `Window.send` rather than pre-creating `run_id` before `Window.start()`.
  2. Acquire `.send.lock` and run `transport.preflight()` before creating a `frozen_runs` row, and place `Organization.run_messages()` inside the `try/except` block that records `finish_run(..., "failed")`.
- **Acceptance:**
  - [ ] Failed `preflight()`, `.send.lock` timeout, and busy-UI `Send approved` invocations leave zero `state='prepared'` rows in `frozen_runs`.
  - [ ] Existing frozen-audience immutability tests continue passing alongside new failure-cleanup tests.

### 1.2 Eligibility pre-check before pacing wait and bounded `Retry-After` (`P4-02`)

- **Targets:** `src/cold_mailer/application/campaigns.py::CampaignService._run`, `src/cold_mailer/infrastructure/storage.py::Store.claim`, `src/cold_mailer/infrastructure/oauth_mail.py::retry_delay`
- **Problem:** `_run` sleeps for `wait_seconds()` via `stop.wait(delay)` before checking whether the candidate message passes `SendWindow`, suppression, attempt cap (`< 3`), `daily_limit`, or approval integrity. Separately, `retry_delay()` enforces a 60-second floor without an upper ceiling, allowing extreme `Retry-After` headers on HTTP 429 to persist arbitrarily distant `schedule_state.due` timestamps.
- **Fix:**
  1. Split or pre-check non-pacing admission eligibility before calling `stop.wait(delay)` so ineligible messages are skipped immediately without blocking the worker (or disabling GUI tabs for a full sender interval).
  2. Cap `retry_delay()` to a bounded maximum (for example, `86_400.0` seconds) while preserving the conservative 60-second minimum.
- **Acceptance:**
  - [ ] Tests prove suppressed, out-of-window, or over-limit messages skip without sleeping `sender.interval`.
  - [ ] Tests verify extreme numeric and HTTP-date `Retry-After` values clamp cleanly to the configured ceiling.

### 1.3 Refresh workbench state after accepting `GenerationCandidate` (`P4-03`)

- **Targets:** `src/cold_mailer/ui/window.py::Window.result`, `src/cold_mailer/ui/window.py::Window.finished`
- **Problem:** When `Window.regenerate` finishes, `Worker` emits `result(candidate)` and `finished()`. While `Window.result` blocks in `dialog.exec()`, `Window.finished` runs on the nested event loop and calls `reload_messages()`, clearing `current_message`. Accepting the candidate writes to SQLite via `store.edit(...)` without refreshing the table/editor afterward; `dialog.deleteLater()` is also omitted.
- **Fix:**
  1. After `self.store.edit(...)` succeeds in the `GenerationCandidate` branch of `Window.result`, call `self.reload_messages()` and re-select `value.message_id` in the message table if still present.
  2. Call `dialog.deleteLater()` on the candidate dialog (and audit modal dialogs in `Window` for consistent cleanup).
- **Acceptance:**
  - [ ] Qt UI test verifies that accepting a regenerated candidate updates the table subject/revision and editor immediately even when `Worker.finished` completes while the dialog is open.

## Iteration 2 — CLI/GUI contract parity and persistence safety

Focus: unify ingestion and configuration contracts between CLI and GUI, and harden
SQLite transaction and file-I/O boundaries.

### 2.1 Unify CLI and GUI contact ingestion and provenance (`P4-04`)

- **Targets:** `src/cold_mailer/infrastructure/contacts.py` (`read_document`, `load_contacts`, `parse_rows`, `mapped_columns`), `src/cold_mailer/cli.py::execute` (`import`)
- **Problem:** `load_contacts()` (CLI) permits expanded XLSX archives up to `50 * MAX_BYTES` (500 MiB) instead of `50 * 1024 * 1024` (50 MiB) in `read_document()` (GUI), streams CSV without SHA-256 verification, omits `[a-z][a-z0-9_]{0,63}` header validation required by Jinja2 templates, and passes `source=None` to `Store.add_contacts()`.
- **Fix:**
  1. Extract a single `MAX_EXPANDED_XLSX_BYTES = 50 * 1024 * 1024` constant and route CLI `import` through `read_document()` + `mapped_columns()` (with an explicit identity/normalized header mapping).
  2. Add optional CLI provenance flags (such as `--source-label` and `--permission-note`) so CLI imports record `import_batches` and `contact_sources` consistently with GUI imports.
- **Acceptance:**
  - [ ] CLI and GUI reject identical oversized XLSX archives (`> 50 MiB` expanded) and invalid template variable headers.
  - [ ] CLI `import` records `ImportSource` metadata in `import_batches` and `contact_sources`.

### 2.2 Single-connection `Store.finish`, staged `Store.restore`, and bounded I/O (`P4-05`)

- **Targets:** `src/cold_mailer/infrastructure/storage.py` (`Store.finish`, `Store.restore`), `src/cold_mailer/infrastructure/backup.py::restore_encrypted`, `src/cold_mailer/cli.py::execute` (`edit`)
- **Problem:** `Store.finish` calls `self.preference("pacing.jitter", "true")` inside an open write transaction, opening a second SQLite connection while holding a write lock. `Store.restore` copies directly to `destination` before running post-restore `UPDATE` statements, leaving a partial file on schema errors. `restore_encrypted` calls `source.stat()` before `source.is_file()`, and CLI `edit` calls `read_text()` unbounded on `--body-file`.
- **Fix:**
  1. Query `SELECT value FROM preferences WHERE key='pacing.jitter'` directly on `conn` inside `Store.finish`.
  2. Stage `Store.restore` into a temporary file in `destination.parent` and atomically publish only after post-restore updates and `PRAGMA integrity_check` succeed.
  3. Validate `source.is_file()` in `restore_encrypted` and bound `--body-file` reads in `cli.py` (for example, to `<= 1 MiB`) before `validate_content()`.
- **Acceptance:**
  - [ ] Unit/integration tests cover missing `.cmbak` files (`ValidationError`, exit code `2`), failed/corrupt `Store.restore` leaving zero partial destination files, oversized `--body-file` rejection, and `Store.finish` single-connection pacing persistence.

### 2.3 Explicit `filelock.Timeout` handling and config precedence parity (`P4-06`)

- **Targets:** `src/cold_mailer/application/campaigns.py::CampaignService.candidate`, `src/cold_mailer/infrastructure/oauth_accounts.py::OAuthAccounts.connect`, `src/cold_mailer/bootstrap.py::Application.__enter__`, `src/cold_mailer/ui/window.py`
- **Problem:** `CampaignService.candidate` does not catch `filelock.Timeout`, surfacing a generic worker failure. `OAuthAccounts.connect` acquires `.send.lock` only after browser consent finishes and collapses `Timeout` into `"Account sign-in failed..."`. When `--development` supplies `GENAI_MODEL`, CLI lets env override the saved DB preference while GUI initializes from the saved DB preference over env.
- **Fix:**
  1. Catch `Timeout` in `candidate()` and raise an actionable `ValidationError`; check or pre-acquire lock availability in `OAuthAccounts.connect()` before opening the browser (or distinguish lock contention from provider failure).
  2. Define and apply one consistent precedence rule between `GENAI_MODEL` (`--development`) and the persisted `model` preference across CLI and GUI.
- **Acceptance:**
  - [ ] Lock-contention tests on `candidate()` and `connect()` return explicit `ValidationError` messages.
  - [ ] CLI and GUI resolve the exact same effective model under `--development`.

## Iteration 3 — Architecture cleanup, test topology, and packaging readiness

Focus: remove dead transport code, close offline E2E and live-provider test gaps, and
complete `google-genai 3.6.1` frozen-distribution verification.

### 3.1 Decouple MIME composition and retire unused `SMTPTransport` (`P4-07`)

- **Targets:** `src/cold_mailer/infrastructure/smtp.py`, `src/cold_mailer/infrastructure/oauth_mail.py`, `src/cold_mailer/infrastructure/legacy.py`, `scripts/check_coverage.py`, `tests/test_adapters.py`, `tests/test_smtp_tls.py`
- **Problem:** Production code wires only `OAuthMailTransport`; `SMTPTransport` has no callers in `src/cold_mailer/` yet remains in `scripts/check_coverage.py::CRITICAL`, while `oauth_mail.py` and `legacy.py` import `compose()` and `SenderAccount` from `smtp.py`.
- **Fix:**
  1. Move `compose()` into a dedicated MIME module (or `oauth_mail.py`) and `SenderAccount` into `legacy.py`.
  2. Retire `SMTPTransport` (and `test_smtp_tls.py` if SMTP transport is permanently out of scope under [Plan 03](development-plan-03.md)) and update `scripts/check_coverage.py::CRITICAL` to reflect active production modules.
- **Acceptance:**
  - [ ] `scripts/check_coverage.py::CRITICAL` covers only active critical production modules at `>= 95%`.
  - [ ] MIME composition (`compose()`) retains full unit/integration test coverage.

### 3.2 Populate E2E/live test coverage and update `google-genai 3.6.1` release inventory (`P4-08`)

- **Targets:** `tests/`, `THIRD_PARTY_NOTICES.md`, `scripts/build_desktop.ps1`, `scripts/smoke_installer.ps1`, `packaging/windows/README.md`
- **Problem:** `pyproject.toml` declares `e2e`, `live`, and `packaged` pytest markers with zero tagged tests in `tests/`. `google-genai 3.6.1` introduces `httpx2`, `httpcore2`, `httpx2-jsfetch`, and `truststore` (OS certificate store), which pass offline mocked tests and `--smoke-test` startup, but have not yet been exercised in a frozen-app live Gemini request or inventoried in release notices.
- **Fix:**
  1. Add `@pytest.mark.e2e` offline tests exercising end-to-end CLI/GUI/SQLite/loopback flows with minimal mocking of internal boundaries.
  2. Add opt-in `@pytest.mark.live` checks covering `google-genai 3.6.1` GA (`v1`), `-latest`/`-preview` (`v1beta`), and frozen-app `httpx2`/`truststore` TLS behavior.
  3. Include `httpx2`, `httpcore2`, `httpx2-jsfetch`, and `truststore` in the release bundled-component license inventory referenced by [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
- **Acceptance:**
  - [ ] `./scripts/verify.ps1 -Mode Security` passes with populated `e2e` tests and maintains `>= 90%` overall / `>= 95%` critical coverage.
  - [ ] Frozen-app live Gemini test and updated third-party dependency inventory are recorded in a new execution/maintenance record before release.

## Verification and execution order

Execute iterations sequentially (`Iteration 1 -> Iteration 2 -> Iteration 3`), keeping
each iteration in small, independently reviewable PRs:

1. Run `./scripts/verify.ps1 -Mode Fast` during rapid iteration and `./scripts/verify.ps1 -Mode Security` before merging each iteration PR.
2. Run `uv build`, `python scripts/check_artifacts.py`, `./scripts/build_desktop.ps1`, and `--smoke-test` whenever packaging, dependencies, or frozen-bundle imports change.
3. Keep `Development checks`, `Security checks`, and `CodeQL` green on `main` at every checkpoint.
