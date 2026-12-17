# Security Policy

## Supported Versions

Cold Mailer is currently pre-release (`0.1.x`). Security fixes and dependency updates are applied to the active `main` branch.

| Version / Branch | Supported | Notes |
| --- | --- | --- |
| `main` (`0.1.x`) | Yes | Active development branch and latest locked dependencies |
| Older commits / tags | No | Upgrade to the latest commit on `main` |

## Reporting a Vulnerability

Please **do not** report security vulnerabilities, leaked credentials, OAuth client secrets, or sensitive campaign data in public GitHub issues or pull requests.

To report a security issue privately:

1. Open a private report using GitHub's Security Advisories workflow:  
   `https://github.com/asteroidcrib729/cold-mailing-tool/security/advisories/new`
2. Include steps to reproduce, the affected component or dependency, and potential security impact.
3. Never attach `.env`, `secret.key`, OAuth token caches, or real `campaigns.sqlite3` / contact CSV files.

## Security Architecture & Boundaries

- **Offline by default:** Live AI generation and mail transmission are blocked unless explicitly enabled (**Live access** in the desktop app or `--live` in the CLI). Offline verification enforces `--disable-socket`.
- **Credential isolation:** Google and Microsoft OAuth PKCE tokens are stored in the OS credential vault via `keyring`, never in SQLite or `.cmbak` encrypted backups. Lookups in backups exclude all secrets.
- **Approval integrity:** Every draft revision requires explicit approval bound to a `SHA-256` content/sender fingerprint. Any edit invalidates prior approval, and `uncertain` delivery outcomes fail closed without automatic retry.
- **Template sandboxing & file bounds:** Contact imports validate headers, MIME/ZIP decompression bounds (`<= 50 MiB`), and formula-injection escaping on CSV exports. Jinja2 templates execute inside an AST-restricted `SandboxedEnvironment`.
- **Unsigned preview installers:** Windows `.exe` / `.msix` preview artifacts generated from source builds are unsigned development previews; see the Windows Preview Packaging section in [README.md](README.md) for signing and redistribution gates.

## Automated CI Security Monitoring

Every push and pull request (plus daily scheduled scans) is monitored through GitHub Actions:

- **Dependency vulnerability auditing & review:** Enforced in both [`ci.yml`](.github/workflows/ci.yml) and [`security.yml`](.github/workflows/security.yml) using hash-locked `pip-audit` exports (`--require-hashes --disable-pip`) across runtime and all dependency groups, plus PR dependency review (`dependency-review-action`) and GitHub Dependabot vulnerability alerts.
- **Static & secret scanning:** `CodeQL`, `Bandit`, pinned `gitleaks` (full Git history and staged snapshots), `actionlint`, and GitHub secret scanning / push protection run across CI and repository pushes.
- **Automated dependency updates:** Weekly Dependabot PRs and automated security updates track `uv` packages and pinned GitHub Actions in [`dependabot.yml`](.github/dependabot.yml).

For OAuth registration setup and prior security remediation history, see [Personal Account Setup](docs/personal-account-setup.md) and [Security Remediation 01](docs/security-remediation-01.md).
