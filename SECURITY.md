# Security

Report a vulnerability privately to the TradeEngage engineering team, or through
the repository's Security tab. Do not post a working exploit in a public issue.

## What Graft touches

**Claude's logins.** Graft reads the access token Claude Desktop holds for each
profile, decrypting it out of `config.json` with Claude's "Claude Safe Storage"
key from the login keychain, and reads Claude Code's own keychain item through
`/usr/bin/security`. It uses these to ask `api.anthropic.com` for usage and to
let the relay lend them. The decrypted blobs also contain refresh tokens; Graft
parses them in memory, keeps only the access token or its digest, and never
uses, stores or sends a refresh token.

**What it writes.** Graft writes the theme and language keys into a separate
Claude's `config.json` when they differ from the main Claude's, only if the file
has not changed since it was read, and keeping the file's permissions. It adds
two lines (`HTTPS_PROXY`, `NODE_EXTRA_CA_CERTS`) to Claude Code's settings when
sharing is on, and takes them out when sharing stops or Graft quits. It seals
the user's own Claude Code environment (`scopedEnvVars`) and the logins of
connected accounts with Claude's safe-storage key, in its own folder
`~/Library/Application Support/ClaudeGraft`, which it keeps owner-only (0700).
Nothing is written to the keychain except what the user approves.

**Connected accounts.** Signing one in opens claude.com in the browser (OAuth
with PKCE) and listens on loopback for the code, on both 127.0.0.1 and ::1 or
not at all. The login asks for inference and profile scopes for a year.
Disconnecting forgets it here; it is not revoked at Anthropic.

**Network.** Tokens go only to `api.anthropic.com` and the sign-in code only to
`platform.claude.com`, over HTTPS, and requests carrying a token never follow a
redirect. Graft has no server and no telemetry. Updates come from
`tradeengage-graft.vercel.app/appcast.xml`; both the feed and each update are
verified against the EdDSA key built into the app before anything is extracted.

**The relay.** It listens on `127.0.0.1:47823` only, takes instructions over a
Unix socket only this user can open, and holds lent logins in memory only. It
opens only Claude Code's own TLS connections to `api.anthropic.com`, using a
certificate authority made on this Mac whose name constraint permits that one
DNS name and no IP address; the authority's private key is deleted as soon as
the server certificate is signed. Every other connection passes through as
bytes. Requests with control characters, malformed header names, folded header
lines or a malformed request line are refused, so no second request can be
smuggled behind a lent token, and a connection that sends no request within 15
seconds is closed.

**Lid Awake** runs exactly `/usr/bin/pmset -a disablesleep 0|1` through the
macOS administrator prompt; nothing else is interpolated into it.

## Known and accepted

- The app is ad-hoc signed and not notarized; the first launch needs Open
  Anyway. A Developer ID would remove this.
- The relay's forward proxy is open to any local process, as any HTTP proxy is;
  another macOS user on the same Mac could route traffic through it.
- Logins of connected accounts last a year and are not revoked on disconnect.

## Audit, December 2026

A four-part review (relay, credentials, web views, files and updaters) found no
critical or high issues. Fixed in 3.0.0: header injection in the relay,
unbounded wait for a request line, CA key left on disk until the end of
creation and stale work folders, CA without an IP exclusion, sign-in listener
that could hold only one loopback family, redirects followed with a bearer
token, `config.json` rewritten without a change check or its permissions,
`pgrep`/`ps` matching other users' processes, the launcher starting any relay
path or profile path from its config files, ids from transcripts used as path
components, lock files following symlinks, a world-readable log, and an
unsigned update feed. Removed with their features: the claude.ai sign-in
windows (which could navigate off claude.ai), the Word export of artifacts,
Pi's plain-HTTP door into the relay, and the dictation microphone and
Accessibility use.
