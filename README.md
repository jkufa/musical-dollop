# Delight Mail for macOS

Delight Mail aims to make writing, organizing, scheduling and following up on email feel natural and enjoyable.
Phase 2 runs on macOS 15 or later with two synthetic accounts. Send and Send Later simulate the
result locally. No messages leave your Mac and no credentials are required.

## Try the inbox

With Xcode 26.3 selected, run `scripts/run.sh`. It builds and opens a locally signed
`.local/Delight.app`. You can also run `swift run Delight` from the terminal.

Quit an older build first. Use sample text only. Drafts, including recipients and the body caret,
are stored as plain JSON in the ignored `.local/sample-drafts.json`. Run one copy at a time.
Filing, selection and undo history last until you quit. Each draft keeps its own body text undo
history when you fold it or switch Spaces. Clicking the selected conversation folds a new message.

1. In Work, open Ari’s thread with Return. Press ⌘⇧R to reply to everyone. Type a line, move
   the caret into the middle and press Escape to fold the draft.
2. Press ⌘2 to switch to Personal, then E to archive the only thread. Check the inbox name and
   press ⌘Z to bring the conversation back.
3. Press ⌘1 and ⌘R. Check the From address and type another word at the restored caret.
4. Press ⌘⇧S and select “Simulate scheduling failure”. Check that you can keep typing. Retry
   and choose a time. A simulated success removes the local draft and shows the time and zone.
5. Try ⌘N. Tab from To through Subject into the body. Fold the draft and reopen it from Drafts
   in the sidebar or by searching for “Draft” in ⌘K. Try this again after quitting and reopening.
6. In the Work inbox try V, then select Projects. Undo it. Press ⌘⇧L to try 10,000 threads,
   scroll down, switch Spaces and come back. Press ⌘⇧L again to restore the smaller sample.

| Key | Action |
| --- | --- |
| J / K | Next or previous thread, including while reading |
| ↓ / ↑ | Move through the list or palette, or scroll while reading full-width |
| Return / double-click | Open a thread across the window |
| Escape | Go back a palette step, close the palette, fold a draft or leave full-width reading |
| ⌘1 / ⌘2 | Switch to Work or Personal |
| ⌘N | Start a new message from this Space |
| ⌘R / ⌘⇧R | Reply or resume a reply / Reply All when there are other recipients |
| E / V | Archive / Move to Folder when outside an editor |
| ⌘Z | Undo text edits while writing or undo the last filing in this Space |
| ⌘Return | Simulate Send while editing a draft with a recipient and body |
| ⌘⇧S | Choose a simulated Send Later outcome |
| ⌘K | Find a command, then run it with Return |
| ⌘⇧D | Switch between one and two preview lines |
| ⌘⌥S | Hide or show the sidebar |
| ⌘⇧L | Switch between the curated inbox and 10,000 generated threads |

Unread, Conversations and Newsletters filter the current inbox. Reading leaves the fixtures unchanged.
Closing the palette returns focus to the previous view when it’s still available.
The HTML sample runs with JavaScript disabled, remote content blocked and links inactive.

## Product direction

Start with the [interaction and design brief](docs/product-direction.md) for UI decisions.
Use Linear as the starting point for layout and hierarchy. Keep the visual design native to macOS
while we test how the app feels to use.

The [delivery plan](docs/delivery-plan.md) defines what to build first, what to demonstrate
and where to pause for product decisions.

## Development checks

Use Xcode 26.3 with its bundled swift-format and install SwiftLint with `brew install swiftlint`.
CI uses SwiftLint 0.65.1. Run these commands from the repository root.

| Command | What it does |
| --- | --- |
| `scripts/check.sh` | Check scripts, formatting and lint, then run SwiftPM tests or build if there are no tests yet. |
| `scripts/check.sh --no-build` | Run the fast checks. The Claude Code commit hook uses the equivalent `--lint-only` option. |
| `scripts/swift-style.sh format` | Format the package manifest and Swift files in Sources and Tests. |
| `scripts/check.sh analyze` | Build from scratch and check for unused declarations and imports. |
| `scripts/check.sh swift build analyze` | Run the full pull request workflow locally. |

The build treats compiler warnings as errors. Swift Testing covers the headless inbox and window commands.
Build logs go under `.local/logs/`. No account or mail credentials are needed.

For a command-line executable, put top-level startup code in `main.swift`.
SwiftLint 0.65.1 can flag an explicit `@main` type’s `static func main()` as unused during analysis.
