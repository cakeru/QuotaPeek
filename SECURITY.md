# Security model

QuotaPeek is intentionally a local presentation layer, not an account aggregator.

## Trust boundary

The application:

- performs no direct network request while optional session access is disabled;
- never reads browser cookies, Keychain items, or OAuth credentials unless the user explicitly enables session access for that provider;
- never invokes a shell during refresh or data collection;
- launches only fixed, provider-owned CLI paths and macOS `/usr/bin/sqlite3`;
- gives child processes a small environment containing identity, locale, temporary-directory, and fixed system `PATH` values only;
- discards child-process stderr so credentials cannot accidentally enter the UI;
- reads every OpenCode database in SQLite read-only mode; and
- stores only display labels, managed-profile IDs, provider order, enabled-platform selection, and feature preferences in user defaults.

Claude is enabled on new installations; every other platform is opt-in. A disabled platform is excluded before adapters and local-stat scanners are started, so disabling it prevents both provider requests and reads of that provider's local history. Upgrades preserve the prior visible set once to avoid unexpectedly removing existing cards.

The Codex and Claude CLIs remain inside the trust boundary. They can read their own authentication state and may contact their own provider services. QuotaPeek receives only their structured status/usage output. Codex app-server is launched with `-s read-only -a untrusted` so its process cannot receive write-capable sandbox or approval behavior from user defaults.

The optional presentation of activity statistics is local-only. QuotaPeek scans only known usage/model records and retains aggregate token totals, estimated cost, day, and model name in memory. Codex uses `token_count` and `turn_context` records in `~/.codex/sessions` and `~/.codex/archived_sessions`. Claude uses assistant message ID, timestamp, model, and usage counters in `~/.claude/projects` and Claude Desktop's `local-agent-mode-sessions`; repeated message IDs are counted once. Neither scanner reads prompt or response content. OpenCode statistics query only model ID, token counters, recorded cost, role, and timestamp from each configured database. Grok reads only `contextTokensUsed`, `modelsUsed`, and timestamp/model metadata from `signals.json` and adjacent `summary.json` files. Cost figures are estimates rather than subscription charges; Claude and Codex use embedded public API prices, OpenCode uses its locally recorded cost, and Grok reports no cost because its local context snapshots are not billable token records.

## Notch presentation

Notch mode is a local presentation surface only. It uses AppKit screen safe-area and auxiliary-top geometry to center a borderless panel around the camera housing. The panel joins macOS Spaces and full-screen surfaces but performs no additional file, credential, process, or network access. The preference is a single boolean, and the standard menu-bar surface remains available when Notch mode is disabled.

## Managed OpenCode accounts

Adding another OpenCode account is an explicit user action. A standalone account window opens the official `https://opencode.ai/auth` page and accepts the resulting OpenCode Go API key in a secure field. Keeping this form in a normal window prevents menu-bar or notch dismissal from discarding the entered value. The app then:

- creates a random-ID profile below `~/Library/Application Support/AI Usage Menu/OpenCode Profiles`;
- writes the minimum OpenCode-compatible `auth.json` document directly with mode `0600`;
- makes profile directories and the generated launcher owner-only with mode `0700`;
- never stores the API key in user defaults, logs, card metadata, or the launcher;
- gives the account a separate OpenCode database so usage cannot be merged with another key; and
- reads that database through `/usr/bin/sqlite3 -readonly` exactly like the default profile.

**Launch this account** opens a generated `.command` file in Terminal only after a user click. Its contents contain fixed `XDG_DATA_HOME`, `XDG_CONFIG_HOME`, and `OPENCODE_CONFIG_DIR` paths plus the discovered OpenCode executable path; it contains no credential and accepts no user-supplied command. Removing a managed account requires confirmation and deletes that profile's credential, sessions, launcher, and database.

## Optional provider session access

Fallback access is disabled by default and requires separate confirmation for Claude, ChatGPT, and Grok. Installed CLIs and local services are always attempted before a fallback. All fallback readers:

- use an ephemeral URL session with cookie storage and caching disabled;
- allow only exact provider-owned HTTPS hosts and block redirects to any different host;
- keep provider tokens and cookies in memory only for the request lifetime;
- limit responses to 1 MiB and use short request/resource timeouts; and
- never log or persist tokens, cookies, responses, or Keychain data.

The Claude adapter first runs `claude auth status`. Since that command currently has no machine-readable quota windows, its optional quota fallback:

- first reads the `Claude Code-credentials` macOS Keychain item, then uses `~/.claude/.credentials.json` only as a compatibility fallback; both paths decode only `accessToken` and `expiresAt`, and the refresh token is never loaded;
- skips the Claude Code Keychain entirely when `claude auth status` reports signed out, and caches both successful and failed Keychain lookups in memory so a denied or unavailable item is not requested again on every refresh;
- rejects credential files that are symlinks, belong to another user, or are readable by group/others;
- uses the OAuth token only when it has not expired;
- sends OAuth tokens only to `https://api.anthropic.com`;
- if OAuth is unavailable, reads only `claude.ai` cookies from Chrome's Default profile; and
- sends those cookies only to `https://claude.ai/api/organizations`, the selected organization's usage endpoint, and `https://claude.ai/api/account`.

The ChatGPT fallback runs only if the official Codex app-server path fails. It:

- reads `~/.codex/auth.json` only after opt-in and decodes only `access_token` and `account_id`;
- never loads the ID token or refresh token;
- applies the same symlink, ownership, and file-permission checks as the Claude reader;
- rejects an access token whose embedded expiration has passed;
- sends that credential only to `https://chatgpt.com`; and
- never reads browser cookies or Chrome Safe Storage.

The Grok reader:

- reads cookies restricted to `grok.com` from Chrome's Default profile;
- decrypts them using `Chrome Safe Storage` only after opt-in; and
- sends them only to `https://grok.com` to retrieve the Grok Fast query allowance.

The Claude and Grok readers can request macOS Keychain approval for their provider credential or `Chrome Safe Storage` only after that provider's fallback is enabled. After a successful approval, the Chrome decryption value is cached only in process memory until QuotaPeek quits. This prevents repeated password prompts on every five-minute refresh; it is never written to disk, preferences, or logs.

The only persisted fallback values are three booleans indicating which providers are enabled. Disabling a provider stops access to its credential or browser session on subsequent refreshes.

## Local files and processes

| Adapter | Executable or file | Information consumed |
| --- | --- | --- |
| Codex | Official `codex` executable in ChatGPT.app or a standard package-manager path | Email, plan, rate-limit percentages and reset times |
| Codex local statistics | `~/.codex/sessions` and `~/.codex/archived_sessions` JSONL | Token-count/model events aggregated into Today/30-day activity estimates |
| Claude | Official `claude` executable in a standard local path | Signed-in state, email when supplied, plan |
| Claude local statistics | `~/.claude/projects` and Claude Desktop `local-agent-mode-sessions` JSONL | Message ID, timestamp, model, and usage counters only |
| Claude quota fallback (optional) | Claude Code OAuth Keychain/file, then Chrome Default-profile `claude.ai` cookies | Access token or web session; authoritative usage response |
| ChatGPT session reader (optional fallback) | Codex auth file | Current access token and account ID; usage response |
| OpenCode | `/usr/bin/sqlite3 -readonly` plus `~/.local/share/opencode/opencode.db` | Role, timestamp, model ID, token counters, and recorded message cost |
| Managed OpenCode account | Owner-only OpenCode auth/profile directory, fixed launcher, and `/usr/bin/sqlite3 -readonly` | User-pasted Go API key for profile creation; isolated local usage rows afterward |
| Grok local statistics | `~/.grok/sessions/**/signals.json` and adjacent `summary.json` | Context-token count, model, and session timestamp only; no conversation stream |
| Grok session reader (optional) | Chrome Default-profile cookies plus Chrome Safe Storage | Grok cookies; Fast model query allowance |

## Known limitations

- Claude live quota requires the optional session reader because its CLI status command does not expose quota windows.
- Grok browser session access currently supports Chrome's Default profile only.
- OpenCode values are local cost estimates, not provider-authoritative balances. Activity on other devices is invisible.
- A managed OpenCode card begins accumulating data only when OpenCode is launched through that card.
- Grok currently shows its first-party Fast model allowance, not the newer shared weekly pool shown in Grok Settings.
- The app bundle is ad-hoc signed for personal local installation. Distributing it to other Macs would require a Developer ID signature and notarization.

Missing data is shown plainly when it cannot be obtained through the bounded provider-owned interfaces documented above.
