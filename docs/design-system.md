# Delight’s SwiftUI design system

Set the theme once per window. Read it where a view makes a visual decision.
A screen can assemble an entire conversation without declaring `@Environment(\.mailTheme)`.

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

## Crossing into AppKit

[InboxList](../Sources/MailApp/InboxList.swift) hosts each row in a separate SwiftUI tree.
Its coordinator passes the same theme to the row it measures and the rows it displays.
Keep those inputs in sync so compact rows fit their content. [DraftText](../Sources/MailApp/DraftText.swift)
updates the existing editor’s font in place to preserve the draft, caret and undo history.

## Check a styling change

Use the same sample conversation in light and dark appearances. Switch density with ⌘⇧D
while editing a reply. Check that the selected row stays in view and the draft keeps its focus
and insertion point. With Reduce Motion enabled, the same actions should reach the same result.

For an interactive example, run `scripts/run.sh --lab` and open **Shared theme**.
Pick **Mono**, then turn on **Apply to first story only**. Switch to **Theme.swift**
to see how the button reads the theme.
