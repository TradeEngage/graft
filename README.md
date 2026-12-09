# TradeEngage Graft

A macOS menu bar app for running several Claude accounts on one Mac:

- **Main account.** The account Claude Desktop is signed in to.
- **Connected accounts.** Accounts you sign in to once, in the browser. When the
  main account runs out of room, Claude Code in Claude Desktop's Code tab
  carries on with the next connected account that has room (the Chat tab is
  not shared), in the order you set. One switch lets
  Claude Code in a terminal do the same.
- **Separate Claudes.** Another account in its own Claude Desktop window, with
  its own chats. It never lends or borrows usage.
- **Menu bar.** The combined 5-hour usage of the main and connected accounts;
  click for each account's 5-hour and weekly figures.
- **Analytics.** Claude Code's tokens on this Mac and what they would cost at API
  prices, by day, account and model.
- **Lid Awake.** Keeps the Mac running with the lid closed (`pmset -a disablesleep`).

Download: https://tradeengage-graft.vercel.app

Based on [Claude Graft](https://github.com/aaditya-v-more/claude-graft) by
Aaditya More (MIT). This fork removed dictation, donations, the Windows build,
Pi support, the Artifacts, Projects and Search panes, chat sharing between
Claudes, and Claude Desktop update management, and hardened what remains. See
SECURITY.md.

## How sharing works

Graft runs a small relay on `127.0.0.1:47823`. Claude Code, in Claude Desktop
and optionally in a terminal, is pointed at it with `HTTPS_PROXY` and trusts a
local certificate authority that can only sign `api.anthropic.com`. The relay
opens only Claude Code's own connections to `api.anthropic.com`, and when the
sender's account is out of room it sends the request again with a connected
account's token. Everything else passes through untouched.

## Building

    ./build.sh                     app, launcher and relay into build.noindex/
    ./test.sh                      the unit suite
    ./test-relay.sh                the relay against a stand-in service on loopback

## Releasing

Bump `VERSION`, commit, then push a tag:

    git tag v$(cat VERSION) && git push origin v$(cat VERSION)

The Release workflow tests, builds a universal app, packages the zip Sparkle
installs and the DMG people download, signs the update feed with the
`SPARKLE_PRIVATE_KEY` secret, publishes the GitHub release, and commits the new
`site/public/appcast.xml` to `main`, which Vercel serves. Installed copies
pick the update up within the hour.

The app is ad-hoc signed, not notarized, so the first launch needs
System Settings > Privacy & Security > Open Anyway. A Developer ID would
remove that step.
