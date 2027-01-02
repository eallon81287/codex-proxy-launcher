# Changelog

## Unreleased

### Added

- Node change detection before launch: the launcher now closes all old Codex processes as its very first action (before resolving the proxy or making any network request), so the old session cannot keep using a newly switched node; it then queries the current egress IP through the resolved proxy (`api.ipify.org`, fallback `ipinfo.io/ip`) and compares it with the last recorded node in `src\logs\last-node.json`.
- When the egress IP differs from the previous launch, a Yes/No confirmation dialog is shown (default: No). Only clicking Yes starts Codex with the new node and updates the saved state; otherwise the launch is cancelled with exit code 2.
- New parameters `-NodeStatePath`, `-NodeCheckTimeoutSeconds`, and `-SkipNodeCheck`; `-Diagnose` now also prints the last and current egress IP.

## 0.2.0 - 2026-12-29

### Added

- Proxy source fallback chain: `-ProxyUrl` → Windows system proxy (WinINET) → inherited `HTTP(S)_PROXY` / `ALL_PROXY` → direct (TUN / VPN / PAC-only).
- `-NoProxy` and `-RequireProxy` switches for TUN/VPN users and strict-proxy setups.
- Best-effort SOCKS support (`ALL_PROXY=socks5h://...`) with a warning.
- Proxy URL parsing now supports credentials (`http://user:pass@host:port`, masked in logs) and IPv6 literals (`http://[::1]:7897`).
- `NO_PROXY` merging: defaults + existing `NO_PROXY` + Windows proxy override list (`<local>` expanded).
- `-Diagnose` read-only diagnostics mode (Codex package/version, launcher path, proxy resolution, matched processes, latest log).
- Automatic Codex executable discovery via WindowsApps aliases and installed `OpenAI.Codex` package (`app\ChatGPT.exe` / `app\Codex.exe`).
- Process discovery hardening for Codex updates:
  - skip everything in Session 0 (system services such as `codex-windows-sandbox-service`);
  - include Codex child processes via process tree, restricted to Codex names/paths (never generic `conhost` / `node`);
  - log detected Codex package version.
- Post-launch check now recursively scans `%LOCALAPPDATA%\Codex\Logs` instead of assuming local/UTC date directory layout.
- Documentation: proxy compatibility notes and Codex-update resilience guide.

### Fixed

- Child-process expansion no longer adds generic `conhost.exe` / `node.exe`.
- Credentials in proxy URLs are masked in log output.
- Windows registry `socks=host:port` proxy format is now recognized.
- Replaced the OpenAI app icon with a user-provided black interlocking-knot logo (white background removed, transparent multi-size ICO; no OpenAI official asset included).
- Added `-NoCleanup` switch for users who do not want running processes closed.

## 0.1.0 - 2026-12-29

### Added

- Initial open-source release: PowerShell launcher + cmd wrapper, desktop shortcut installer with bundled stable icon, Clash Verge OpenAI domain rule example, MIT license.
- Pre-flight checks: Windows system proxy + TCP reachability, full cleanup of Codex desktop processes (skipping `codex-windows-sandbox-service`), proxy env injection, best-effort post-launch log verification.