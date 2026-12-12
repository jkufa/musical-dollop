# Delight Mail for macOS

Delight Mail aims to make writing, organizing, scheduling and following up on email feel natural and enjoyable.
Phase 1 is a read-only inbox for macOS 15 or later. It uses synthetic conversations and follows
the system appearance. No credentials are required and the app doesn’t connect to a mail provider.

## Try the inbox

With Xcode 26.3 selected, run `scripts/run.sh`. It builds and opens a locally signed
`.local/Delight.app`. You can also run `swift run Delight` from the terminal.

1. Expand an earlier message in the first conversation. Press J to reach the Field Notes newsletter.
2. Click inside the newsletter. Press ⌘K, type “compact” and press Return. Check the selected row.
3. Press J to see a long sender and subject. Press Return for the full-width reader and Escape to return.
4. Try ⌘⇧L in Inbox, scroll well down the list and switch density. Press ⌘⇧L again to restore 12 samples.

| Key | Action |
| --- | --- |
| J / K | Next or previous thread, including while reading |
| ↓ / ↑ | Move through the list or palette, or scroll while reading full-width |
| Return / double-click | Open a thread across the window |
| Escape | Close the palette or return to the list |
| ⌘K | Find a command, then run it with Return |
| ⌘⇧D | Switch between one and two preview lines |
| ⌘⌥S | Hide or show the sidebar |
| ⌘⇧L | Switch between the curated inbox and 10,000 generated threads |

Unread, Conversations and Newsletters are fixed sample views. Reading leaves the fixtures unchanged.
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
