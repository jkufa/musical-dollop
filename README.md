# Delight Mail for macOS

Delight Mail aims to make writing, organizing, scheduling and following up on email feel natural and enjoyable.
This repository currently holds the development tools and product direction for a native Swift mail client.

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

Until the package exists, the checks validate the tooling and report that the build, tests and analysis are skipped.
Adding a root package manifest enables the SwiftPM steps. The build treats compiler warnings as errors.
Build logs go under `.local/logs/`. No account or mail credentials are needed.

For a command-line executable, put top-level startup code in `main.swift`.
SwiftLint 0.65.1 can flag an explicit `@main` type’s `static func main()` as unused during analysis.
