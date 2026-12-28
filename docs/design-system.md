# Delight’s SwiftUI design system

Set the theme once per window. Read it where a view makes a visual decision.
A screen can assemble an entire conversation without declaring `@Environment(\.mailTheme)`.

[Semantic colors](semantic-colors.md) lists the color roles, their measured contrast,
and the boundary between Delight’s interface and sender-styled mail.
Use the [interface review rubric](interface-review.md) to evaluate the controls together
in a running build.

## Where a change belongs

| Layer | Responsibility | Example |
| --- | --- | --- |
| Theme | Name shared values by their purpose. Start with macOS text styles, colors and motion settings. | `MailTheme.previewFont`, `previewLines` and `rowVerticalPadding` |
| Styles and components | Turn those values into reusable UI. Use a style or modifier for appearance, a view for structure and interaction. | `toastSurface()` styles a container. `InboxRow` arranges a sender, subject and preview. |
| Screens | Choose content, arrange components and connect actions to workspace state. | `MailWindow` places the list beside the reader and supplies the current density. |

Keep one-off details with their component. Move a value into [Theme.swift](../Sources/MailApp/Theme.swift)
when several views should change together. Two gaps that happen to measure 8 points can serve different purposes.

## Follow a density change

`Theme.swift` gives every SwiftUI view a default density. Comfortable rows reserve two preview
lines. Compact rows reserve one.

```swift
extension EnvironmentValues {
    @Entry var mailTheme = MailTheme(density: .comfortable)
}
```

[MailWindow](../Sources/MailApp/DelightApp.swift) applies the workspace’s density to its content.

```swift
.environment(\.mailTheme, MailTheme(density: workspace.density))
```

SwiftUI passes that value through intermediate views automatically. Only a view that uses the
value needs to read it. For example, if we extract preview text into a reusable SwiftUI component,
its caller supplies just the text.

```swift
struct MessagePreview: View {
    let text: String
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Text(text)
            .font(theme.previewFont)
            .foregroundStyle(.secondary)
            .lineLimit(theme.previewLines, reservesSpace: true)
    }
}
```

Try both densities in the same preview. The closer environment setting applies only to the second view.

```swift
#Preview {
    let sample = "We moved Friday’s design review to the library. Bring your sketches."
    VStack(alignment: .leading, spacing: 16) {
        MessagePreview(text: sample)
        MessagePreview(text: sample)
            .environment(\.mailTheme, MailTheme(density: .compact))
    }
    .environment(\.mailTheme, MailTheme(density: .comfortable))
    .frame(width: 260)
    .padding()
}
```

For standard controls, try applying `.font`, `.tint` or `.buttonStyle` to the nearest
common container first. A custom theme entry only affects views that use its values.

## Add a color role

Try a system color or the default foreground hierarchy first. Add a role to `MailColors` when a
custom surface needs its own colors, or when a color depends on the one under it.

1. Name the purpose, such as `commandSelection`. Group a fill with the outline and text drawn on it.
2. Give each color a standard and an increased value with `ContrastStyle`. Build them from system
   colors, the accent and `.primary` so they follow light and dark. Keep any literal color in `Theme.swift`.
3. Read it in the view with `theme.colors` and pass the style to `.fill`, `.strokeBorder` or `.foregroundStyle`.
4. Add the pair to [ColorContrastTests](../Tests/MailAppTests/ColorContrastTests.swift). Aim for 4.5:1 for text
   and 3:1 for outlines and dots, with yellow and gray among the accents. The gray row after focus moves is
   [a recorded exception](semantic-colors.md#the-unfocused-exception).
   Read pixels with its sRGB helper.
5. Record the value and the measurement in [Semantic colors](semantic-colors.md). Check materials by hand.

`MailTheme` compares density and the playground’s optional palette. The inbox caches row heights by density alone,
so a new palette recolors rows in place without measuring them again or moving the list. Leave appearance and
contrast out of the theme.

If the playground’s palette should generate the role, add it to `PaletteToken` and [the contrast registry](semantic-colors.md#the-contrast-registry).

## Crossing into AppKit

[InboxList](../Sources/MailApp/InboxList.swift) hosts each row in a separate SwiftUI tree.
Its coordinator passes the same theme to the row it measures and the rows it displays.
Keep those inputs in sync so compact rows fit their content. Each `NSTableRowView` passes its selection
and emphasis to the row as a `RowSelection`, which picks the row’s colors. [DraftText](../Sources/MailApp/DraftText.swift)
updates the existing editor’s font in place to preserve the draft, caret and undo history.

## Browse the design playground

Run `swift run SwiftUILab --playground`, or open **Design playground** from the sidebar of `scripts/run.sh --lab`.
Components and foundations each have a page. Most pages show the same state in light and dark, side by side.
Arrow keys move through the sidebar, ⌘[ returns to the lessons and the reset button restores every example and
the system colors.

| Shown | Source |
| --- | --- |
| Rows, labels, toasts, fonts, sizes and colors | The components and `MailTheme` values Delight uses |
| Mail, categories and commands | Samples held in memory. Commands don’t run. |
| Light and dark panes | A separate `NSAppearance` for each pane. The window and system appearance stay as they are. |
| **Increase contrast (simulated)** | The increased `ContrastStyle` values and SwiftUI’s own increased colors |

The simulation leaves AppKit colors alone, including the unemphasized row fill, pane backgrounds and native controls.
With the Mac’s setting off, asking AppKit for a high-contrast appearance returns the ordinary one. Check the
real setting and materials by hand with the [semantic color checklist](semantic-colors.md#check-by-hand).

[DesignCatalog.swift](../Sources/MailApp/DesignCatalog.swift) is the only way from the lab into Delight’s interface.
Its `package` access keeps it out of the public API, and Delight never shows it.

- **Add a token.** Add the value to `MailTheme` or `MailColors`, then list its name, purpose and value in the catalog.
  It appears on its page automatically. [DesignCatalogTests](../Tests/MailAppTests/DesignCatalogTests.swift)
  fails if a theme value is missing or differs.
- **Add a component.** Wrap the production view in a small `package` view in the catalog. Pass it sample data, then
  place it in a `Specimen` on a page under [Playground](../Sources/MailApp/SwiftUILab/Playground).
  Keep its look in the production view. Hold interactive state in `PlaygroundState` so both panes match.

### Change one color

The palette bar stays under the toolbar on every page. Pick a color, type a hex value or choose a preset.
The same rows, commands, sidebar, links and toasts redraw in both panes. The playground’s own controls keep their
native colors.

| Control | What it does |
| --- | --- |
| Color well and hex field | Set the seed. A six-digit value applies as you type. Return also accepts `#ABC` and `#808D76FF`. Transparent or incomplete values show a message and keep the last valid palette. |
| **Presets** | Sage `#808D76` and four other colors, then yellow, neon, white, black and gray as edge cases |
| **Tinted neutrals** | Off keeps macOS backgrounds, text and dividers. On gives them a trace of the seed. |
| **Required checks pass** or **3 below target** | Opens the Contrast page, which counts advisory checks separately |
| **Use system colors** | Clears the seed. The examples return to exactly what Delight draws. |

**Color** shows the seed beside the values made from it. Most seeds get lighter or darker so links and outlines stay
readable. **Contrast** lists every pair in light and dark with a sample, its ratio and the result. The arrow
opens a matching example at the top of its page, with that pair’s color, selection and background. Your selection,
density, category color and dismissed toasts stay as they were. Close the example or change pages to clear it.

Try sage with **Tinted neutrals** off and on, then yellow and black. Turn on simulated contrast to see the selected row gain an outline.

The seed lives in memory and disappears when the lab quits. Delight has no palette setting and never receives one.
[Semantic colors](semantic-colors.md#a-palette-from-one-color) explains how the values are made and what can’t be promised.

To write every page as a PNG at two window sizes, compact with simulated contrast, and with several seeds, run

```sh
PLAYGROUND_RENDERS="$PWD/.local/playground" scripts/check.sh test PlaygroundRenders
```

Offscreen images show only what fits in the window. Materials are approximate.

## Check a styling change

Use the same sample conversation in light and dark appearances. Switch density with ⇧⌘D
while editing a reply. Check that the selected row stays in view and the draft keeps its focus
and insertion point. With Reduce Motion enabled, the same actions should reach the same result.

For an interactive example, run `scripts/run.sh --lab` and open **Shared theme**.
Pick **Mono**, then turn on **Apply to first story only**. Switch to **Theme.swift**
to see how the button reads the theme.
