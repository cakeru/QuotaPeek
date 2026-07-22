<p align="center">
  <img src="Resources/Brand/QuotaPeekLogo.png" width="180" alt="QuotaPeek logo">
</p>

# QuotaPeek

A compact, security-first macOS quota monitor for Claude, ChatGPT/Codex, Grok, and OpenCode.

On MacBooks with a camera housing, Notch mode adds a compact top-provider meter directly below the notch. Clicking it expands the same account panel. The regular menu-bar item remains available as a fallback, and Notch mode can be toggled in Settings.

New installations begin with Claude enabled. Open **Settings** from the bottom-left of the panel to enable ChatGPT, Grok, or OpenCode, or to disable Claude. A disabled platform is not displayed, queried, or scanned locally. Upgrades from an earlier QuotaPeek release preserve the existing four-card view until the user changes this selection.

## Data sources

- **ChatGPT/Codex:** the official local `codex app-server` bundled with ChatGPT is always attempted first in read-only/untrusted mode and supplies account identity and rate-limit windows. If that fails, an optional fallback can use only the current access token in `~/.codex/auth.json`; it never falls back to browser cookies. The stats face scans local Codex token-count/model events for Today/30-day totals, daily columns, top model, and an API-price estimate; it is explicitly not a subscription bill.
- **Claude:** `claude auth status` is always attempted first for sign-in and plan information. The optional fallback then tries Claude Code OAuth from macOS Keychain (with the legacy credential file as a compatibility fallback), followed by the active `claude.ai` session in Chrome's Default profile. Both paths call only Anthropic-owned usage endpoints. The stats face locally aggregates Claude Code and Claude Desktop agent token records, deduplicates repeated message IDs, and estimates cost from Anthropic's published API prices.
- **OpenCode:** `/usr/bin/sqlite3 -readonly` totals OpenCode Go costs in OpenCode's own local database. Its stats face uses the token totals and message costs already recorded by OpenCode. Additional accounts can be added through the menu; each receives an isolated credential, database, card, stats history, and one-click launcher. The displayed percentages are explicitly labeled local estimates and exclude activity from other devices.
- **Grok:** an optional Chrome session reader obtains the first-party Grok Fast model query allowance from `grok.com`. When Grok Build has created `~/.grok/sessions/**/signals.json`, the stats face shows local context-token activity and model. Those files do not expose billable input/output, so cost is shown as unavailable.

With fallback access disabled, the app has no networking implementation of its own. Claude, ChatGPT, and Grok fallbacks have separate disabled-by-default switches, and requests are restricted to fixed provider-owned HTTPS hosts. Chrome cookies and Chrome Safe Storage are used only for an explicitly enabled Claude or Grok fallback. See [SECURITY.md](SECURITY.md) for the complete trust boundary.

## Requirements

- macOS 14 or newer
- Provider CLIs already installed and signed in where applicable
- OpenCode local data at `~/.local/share/opencode/opencode.db`

## Install from source

QuotaPeek does not currently publish a signed binary. The free installation path is to build it locally from this public source code. You do not need an Apple Developer membership.

First install Apple's Command Line Tools if they are not already available:

```bash
xcode-select --install
```

Then clone, test, package, and install QuotaPeek:

```bash
git clone https://github.com/cakeru/QuotaPeek.git
cd QuotaPeek
swift test
./Scripts/package_app.sh
/usr/bin/ditto "dist/QuotaPeek.app" "/Applications/QuotaPeek.app"
open "/Applications/QuotaPeek.app"
```

The packaging script applies a local ad-hoc signature. Because the app is compiled on your Mac instead of downloaded as a prebuilt unsigned binary, this path does not require users to disable Gatekeeper or remove quarantine attributes.

To update later:

```bash
cd QuotaPeek
git pull --ff-only
swift test
./Scripts/package_app.sh
pkill -x AIUsageMenu 2>/dev/null || true
/usr/bin/ditto "dist/QuotaPeek.app" "/Applications/QuotaPeek.app"
open "/Applications/QuotaPeek.app"
```

## Development build

```bash
swift test
./Scripts/package_app.sh
open "dist/QuotaPeek.app"
```

Signed releases and Homebrew distribution remain documented in [HOMEBREW.md](HOMEBREW.md) for a future Developer ID setup.

The app refreshes every five minutes. OpenCode does not store a reliable email in its usage rows, so the default card includes an optional account-label field stored only in macOS user defaults.

Open **Settings → OpenCode accounts → Add Account** to open a standalone account window for another OpenCode Go account. The normal window remains editable after the menu-bar dropdown closes. It opens the official login page, accepts the generated API key in a secure field, and creates a private managed profile. Use **Launch this account** on its card whenever you want OpenCode usage attributed to that profile. Removing the card deletes that managed credential, its local sessions, and its usage database after confirmation.

Open **Settings → Fallback access** to enable or disable Claude, ChatGPT, and Grok independently. CLI and installed-app sources are always tried first. Each fallback requires its own confirmation, and the preferences store only the on/off choices, never credentials or cookies.

Provider icons are loaded at runtime from the corresponding official applications installed in `/Applications`; no third-party logo bundle is included.
