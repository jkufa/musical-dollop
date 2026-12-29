# Agent instructions

## Before finishing

- While editing, run only the tests you need with `scripts/check.sh test <filter>`, and use
  `scripts/check.sh --no-build` for formatting and lint. Run the full `scripts/check.sh` once at the end and fix failures.
- Builds and tests share one queue across all worktrees. A “wait” line means another agent has the turn,
  so let the command wait. Prefix any other `swift build` or `swift test` with `scripts/queue.sh`.
- Open pull requests as drafts. Mark one ready for review once the full `scripts/check.sh` passes locally and
  you don’t expect more pushes, because every push to a ready pull request starts the costly macOS jobs.
- Use the worktree’s own `.build`. A new `--scratch-path` or different compiler flags rebuild everything.
- Leave `scripts/check.sh analyze` to CI, which runs it on every ready pull request. It takes several minutes and
  three cores. Run it locally only to reproduce a failure or when CI isn’t available.
- Run `scripts/swift-style.sh format` to apply formatting. Keep enforceable rules in `.swiftlint.yml` and `.swift-format`.
- Update the README alongside changes to user-visible behavior or developer commands.
- Write commit subjects as one imperative sentence without a prefix.

## Native macOS architecture

- Read [the product direction](docs/product-direction.md) before UI work. Start with stock macOS controls and
  styles. Keep shared presentation choices in `Sources/MailApp/Theme.swift` as the UI takes shape.
- Use SwiftPM and Swift 6 language mode with complete concurrency checking. Target macOS 15 or later.
- Keep SwiftUI, AppKit and the WKWebView message reader in `Sources/MailApp/`. Set default actor isolation to
  `MainActor` on the app target. Enable approachable concurrency there.
- Keep mail operations in `Sources/MailCore/` so tests and command-line tools can run without a window.
  Keep UI imports out of the core. Put platform services such as Keychain and EventKit behind interfaces.
- Keep tests in `Tests/`. Exercise mail operations against fixtures or an isolated test mailbox.
- For shortcut or focus changes, extend the offscreen Swift Testing suite and run `scripts/check.sh hotkeys`.
- Use typographic apostrophes in user-facing copy.

## Local data

- Keep generated files and logs in `.local/` or `.build/`. Keep OAuth downloads outside the repository.
- Never put credentials, tokens or personal mail in logs, commits or test fixtures.
- Use synthetic mail for routine checks. Use live accounts only for explicitly requested integration work.
