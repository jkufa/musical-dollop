# Semantic colors in Delight

A view asks [MailTheme](../Sources/MailApp/Theme.swift) for a color by its purpose. The same
name works in light and dark, and with Increase Contrast. Delight starts with the system palette
and adds a role where a standard macOS control doesn’t cover the interaction.

[DuckDuckGo’s macOS palette](https://github.com/duckduckgo/apple-browsers/blob/21805d6ea250a8f452ae369616b46c28e6cd753a/SharedPackages/Infrastructure/DesignResourcesKit/Sources/DesignResourcesKit/Colors/SharedPalettes/SharedDesignSystemColor.swift#L21-L51)
separates the purpose of a color from its value in the same way.

## What a view asks for

An unread dot needs to stay visible on any row, including a selected one in the second before it clears. Its color
depends on the background under it, so a row requests those colors together.

```swift
let colors = theme.colors.inboxRow(selection)
Circle().fill(colors.unread)
```

| Role | Standard | Increased contrast |
| --- | --- | --- |
| `inboxRow(.ordinary)` | No fill or outline. Dot is the accent mixed 40% toward `.primary`. | Dot is mixed 60%. |
| `inboxRow(.emphasized)` | Accent at 14% for the fill. Outline and dot are the accent mixed 40%. | Fill at 20%. Outline and dot are mixed 60%. |
| `inboxRow(.unemphasized)` | System unemphasized selection background. Outline is `.primary` at 55%. Dot is mixed 40%. | Outline is `.primary`. Dot is mixed 60%. |
| `inboxRow(_:).detail` | `.primary` at 78% for the preview, timestamp and counts. | `.primary` |
| `commandSelection` | The emphasized row’s fill, outline and detail values. | The same increased values. |
| `navigationSelection` | `.quaternary` fill with no outline. | Adds a `.primary` outline. |
| `problemSymbol` | System red mixed 5% toward `.primary` | The same mix. macOS adjusts its system red. |
| `listBackground` | System control background | The same |
| `text`, `secondaryText` | `.primary` and `.secondary` | The same |
| `action` | The tint | The same |
| `separator` | The system separator | The same |

These names describe separate design decisions. Changing the inbox highlight leaves
the selected sidebar mailbox and the command under the Return key alone.

## Where the roles appear

**Inbox rows.** [InboxList](../Sources/MailApp/InboxList.swift) turns off native highlighting.
`NSTableRowView` selection and [emphasis](https://developer.apple.com/documentation/appkit/nstablerowview/isemphasized)
drive `RowSelection`. An unselected row is `.ordinary`. A selected row is `.emphasized` while
the list has focus and `.unemphasized` after focus moves, even if the window stays key.
The rounded tint is quiet, so [SelectionHighlight](../Sources/MailApp/SelectionHighlight.swift) adds an edge around it.

- By default the edge is a soft ring, about 1.5 points wide, in the row’s outline color at reduced strength. Fine grain
  breaks up its outer half on Retina displays. Other displays skip the grain, because each speck would be twice the size.
- With Increase Contrast or Differentiate Without Color, a solid outline replaces the ring. Differentiate Without
  Color also makes the focused row’s outline 2 points wide.
- **The ring is below 3:1 on purpose.** See [the selection exception](#the-selection-exception).
- The row above the selection hides its divider so the line doesn’t run beside the ring.

Sender and subject keep the default foreground.
[NetNewsWire’s timeline](https://github.com/Ranchero-Software/NetNewsWire/blob/68a1b42d24aec7af1e51564161727201598cb805/Mac/MainWindow/Timeline/TimelineTableRowView.swift#L30-L49)
handles the same distinction.

**Command palette.** The pending command uses `commandSelection` over the palette material.
Its title and any category name use the row foreground.

**Sidebar.** Mailboxes and categories share one `navigationSelection` background.

**Errors.** [ProblemLabel](../Sources/MailApp/ProblemLabel.swift) puts a red symbol beside
primary text, so an error is recognizable without its color.

## How colors adapt

- `ContrastStyle` holds a standard and an increased color. SwiftUI calls `resolve(in:)` while
  drawing, and it picks one from `colorSchemeContrast`. `color(for:)` picks one directly for tests.
- System colors, `Color(nsColor:)` and `mix(with: .primary)` resolve for the appearance they’re drawn in.
- `colors` is computed. `MailTheme` equality covers density and the playground’s optional palette. The inbox
  caches row heights and restores its scroll position by density alone, so a palette change only redraws rows.
  Keep appearance and contrast out of that comparison.
- Keep the default foreground hierarchy, native controls, focus rings, dividers, system
  backgrounds and materials. Globally replacing `.secondary` with an explicit color can
  lose [foreground vibrancy](https://developer.apple.com/documentation/swiftui/view/foregroundstyle(_:)).
- [Category identity](../Sources/MailApp/Focus/CategoryAppearance.swift) stays account-specific.
  `CategoryColor.label` mixes the category’s tint 50% toward `.primary`, or 75% with increased contrast.
  A highlighted palette row drops the tint and keeps the emoji and name.
- [Draft text](../Sources/MailApp/DraftText.swift) uses native text colors. The
  [HTML reader](../Sources/MailApp/Reader/ReaderInput.swift) is independent. It uses CSS
  `Canvas` and `CanvasText` for unstyled mail and a light color scheme when it detects
  author colors. Keep app colors out of message markup.

## A palette from one color

The [design playground](design-system.md#change-one-color) can replace these roles with a palette made from one seed.
`MailTheme.palette` is `nil` in Delight, so each role keeps the system style in the table above.

[SeedPalette](../Sources/MailApp/SeedPalette/SeedPalette.swift) makes four sets of values: light and dark, each with
standard and increased contrast. Each set is fitted on its own.

1. Convert the seed to OKLCH, which keeps hue steady while lightness changes. A gray seed stays gray.
2. Give each role a starting point. Links, outlines and dots start at the seed. Fills start near it with a limited lightness.
3. Look for the closest lightness that passes every pair the role appears in, over the real background and any
   translucent fill. Reduce chroma when a color falls outside sRGB. Round to 8 bits before checking.
4. With increased contrast, aim for 7:1 text and 4.5:1 cues first.

| Neutrals | Made from the seed | Kept from macOS |
| --- | --- | --- |
| Native | Links and tint, outlines, dots, selection fills, sidebar fill and outline | Backgrounds, text, dividers, the unfocused row, materials |
| Tinted | All of those, plus backgrounds, text, dividers and the unfocused row | Materials |

The problem symbol keeps its red hue and changes only in lightness. Category colors never change.

The inbox hosts each row in its own SwiftUI tree, so a row reads its text, divider and secondary colors from `theme`.
Other views get them from `paletteSurface()`. Inside a seeded pane, use `theme.colors.secondaryText`. A plain
`.secondary` there is the text color at half strength, which can fall below 4.5:1.

### The contrast registry

[ContrastPair](../Sources/MailApp/SeedPalette/ContrastPair.swift) is the only list of color pairs. The generator
fits against it, the Contrast page displays it and tests check it. Add a pair there once and all three pick it up.
Each arrow on the page opens `ContrastSpecimen`, which draws the pair’s own state and background.

- Text needs 4.5:1 for AA and 7:1 for AAA. Outlines, dots and symbols need 3:1 and read **Pass**, because the text levels don’t apply.
- Comparisons use the exact ratio. The displayed ratio rounds down, so 4.499 reads 4.49:1 and fails.
- **System color** means macOS supplies the whole pair and the seed can’t change it.
- **Advisory** pairs are shown without counting as failures. The sidebar fill, inbox row fills and row dividers are advisory because other cues carry their meaning.
- If no lightness satisfies a pair, the closest value stays and the page reports the failure.

### What it can’t promise

- System secondary text in light mode measures about 3.9:1. With native neutrals the page reports it. Tinted neutrals replace it.
- Without a seed, macOS supplies separate colors for links and tinted actions. The report measures each on its
  own background. A seed gives them a shared tint fitted to all three surfaces.
- Material pairs use fixed estimates measured offscreen over the list. Light and dark use `#F1F1F1` and `#242424`
  at standard contrast, then `#E6E6E6` and `#141414` at increased contrast. Real materials change with what’s behind
  them. The native sidebar fill and increased-contrast divider also use estimated values.
- Increased contrast is simulated. It changes these values and leaves AppKit’s colors and native controls alone.
- macOS draws its own fill and picks the label color for a prominent button. Checkboxes keep the system accent.
  Neither is in the registry.
- In a seeded pane, a link needs `theme.colors.action`. The pane’s text color otherwise overrides the link’s own.
- `InboxList` recolors its rows. The table behind them keeps the system background.

## What was measured

These measurements cover Delight’s system colors, without a seed.

The targets are [4.5:1 for regular text and 3:1 for meaningful non-text cues](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/sufficient-contrast-evaluation-criteria).
These are the lowest ratios across light and dark on macOS 15.7.9, for nine SwiftUI accents and the
eight system accents, including graphite.

| Pair | Standard | Increase Contrast, simulated |
| --- | --- | --- |
| Ordinary row: detail on the list | 7.23 | 16.29 |
| Ordinary row: dot on the list | 4.26 | 9.44 |
| Emphasized: outline against the list | 4.26 | 9.44 |
| Emphasized: outline against the fill | 3.99 | 7.54 |
| Emphasized: detail on the fill | 6.11 | 9.70 |
| Emphasized: dot on the fill | 3.99 | 7.54 |
| Unemphasized: outline against the list | 4.61 | 16.29 |
| Unemphasized: outline against the fill | 3.36 | 9.44 |
| Unemphasized: detail on the fill | 5.19 | 9.44 |
| Unemphasized: dot on the fill | 3.19 | 5.47 |
| Command: outline against the window background | 3.65 | 7.43 |
| Command: outline against the fill | 3.51 | 6.10 |
| Command: detail on the fill | 5.01 | 7.79 |
| Problem symbol on the window background | 3.31 | 4.80 |
| Problem symbol on the list | 3.91 | 6.01 |
| Problem symbol in a group box | 3.11 | 4.39 |

Yellow in light mode sets the lowest standard value for every dot and accent outline. The emphasized
fill alone measures 1.07:1 to 1.42:1 against the list, so selection needs an edge. At standard contrast,
the sender has at least 1.42 times the contrast of the detail in every inbox state. With Increase
Contrast they share a color, and the sender’s weight sets it apart.

macOS darkens its accents for Increase Contrast in dark mode. Yellow outlines and dots lose some
contrast there and stay at 5.50:1 or higher. Every other pair in the table gains contrast.

Unmixed system red reaches 2.82:1 in a light group box. The 5% mix brings it past 3:1.

Category labels have these lowest ratios across all nine colors at standard contrast.

| Background | Light | Dark |
| --- | --- | --- |
| Reader | 7.23 | 6.66 |
| Palette material, offscreen | 6.19 | 6.43 |
| Group box | 5.91 | 4.79 |

### The selection exception

Delight chose the soft ring for its look, knowing it misses the 3:1 target. At its strongest, against the list with
the default accent, it measures about 2.3:1 in light and 2.4:1 in dark. After focus moves it measures 1.7:1 and 2.1:1.
Yellow is lower. The outer half is fainter still.

People who need a stronger cue get one from Increase Contrast or Differentiate Without Color. The outline rows in the
table above describe that outline, and the registry still requires 3:1 from it. Differentiate Without Color
uses the standard column. Don’t strengthen the ring to pass 3:1. Change the outline colors only if the outline fails.

### How the probe works

The probe drew flat swatches in an offscreen `NSHostingView` over `controlBackgroundColor` for the list and
reader, `windowBackgroundColor` for commands, and a `GroupBox`. Offscreen materials only approximate the
real ones, which blend with whatever is behind them.

It set the window’s color space to sRGB, read raw bytes with `getPixel` and compared relative luminance.
Avoid `NSBitmapImageRep.colorAt` here. It labels these pixels Generic RGB, so converting to sRGB shifts them.
An sRGB gray of 45 reads back as 59.

The probe chose each system accent within its own process. For the simulated column, it also overrode the
`NSWorkspace` Increase Contrast value there. That changed `colorSchemeContrast`, and `resolve(in:)` picked
the increased colors. Setting a high-contrast `NSAppearance` on a window did neither.
No system setting was changed.

## What the tests cover

[ColorContrastTests](../Tests/MailAppTests/ColorContrastTests.swift) measures swatches offscreen
for nine SwiftUI accents.

- Inbox and command pairs meet the targets in light and dark, with standard and increased colors.
- The sender stays stronger than the detail at standard contrast.
- The problem symbol reaches 3:1 on the window, list and group box backgrounds.
- Increased colors strengthen the sampled cues and detail text, unless a cue already passes 7:1.
- A known gray and a saturated blue read back unchanged.
- A mounted view changes color when its window switches appearance and back.
- `MailTheme` equality depends only on density.

[SurfaceColorTests](../Tests/MailAppTests/SurfaceColorTests.swift) renders the real palette, sidebar and
setup error offscreen. It checks the highlighted command, the shared sidebar selection, category labels, and
the red symbol beside primary text.

The `SeedPalette` tests check conversion, hex input and every generated pair across a grid of seeds, including black,
white, gray and neon. [PaletteRenderingTests](../Tests/MailAppTests/PaletteRenderingTests.swift) draws the real rows,
commands, sidebar, toasts and errors with five seeds and measures pixels without using the registry’s ratios.
It requires 3:1 from the row’s solid outline and a lower floor from the default ring.
[InboxListTests](../Tests/MailAppTests/InboxListTests.swift) switches palettes and checks that rows, selection and scroll position stay put.

The increased colors come from `color(for:)`, so these tests need no system setting. They don’t check
that the real setting reaches the app or how colors look over real materials.

## Check by hand

Use sample mail, and try each check in light and dark.

- [ ] With the blue, yellow and graphite accents in System Settings, select a conversation, start a reply
      and return to the list. Selection, unread dot and detail text stay clear in both states.
- [ ] Turn on **Increase Contrast** while Delight is open. The selected row’s ring becomes a solid
      outline and the selected sidebar item gains one. Turn it off and check that both return to normal.
- [ ] Turn on **Reduce Transparency** alone, then with Increase Contrast. Check the palette,
      sidebar and toasts.
- [ ] Turn on **Differentiate Without Color**. The selected row gains a solid outline. Selection, unread mail and errors are recognizable
      from outlines, shapes and symbols.
- [ ] Open the palette over a light message, a dark message and a mid-gray image. Move through
      commands and categories with each accent. The highlight, its hint and its outline stay clear
      over the real material.
- [ ] Trigger an error in Accounts and in Rules. Check the red symbol in light mode.
- [ ] In the playground, drag through colors in the color picker. The examples follow without lag. Check the Send
      button, switch and focus rings while the window is active, since offscreen images draw controls as inactive.
- [ ] Switch appearance while a reply is open. The scroll position, draft, caret and undo history stay put.
