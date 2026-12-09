# Working on TradeEngage Graft

macOS only. Swift, built with `swiftc` from shell scripts; no Xcode project.

- `./build.sh`, `./test.sh`, `./test-relay.sh` before every push.
- A test needs an independent expected value and must guard something whose
  failure is critical (data loss, a token going astray, a broken relay). No
  tests that read source files back.
- Never run a development build against a real `~/Library/Application Support/ClaudeGraft`
  while another Graft is running: both drive the same relay and Claude profiles.
- Releases: bump `VERSION`, push a `v<version>` tag. See README.
- `notes/` holds the upstream reasoning per area; read the note before changing
  code in its area.
