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
| `inboxRow(.emphasized)` | The accent as a [solid fill](#the-solid-fill). Text and dot are white, or black on a light accent. The outline is `.primary`. | A deeper fill, so text reaches 7:1. |
| `inboxRow(.unemphasized)` | System unemphasized selection background. Outline is `.primary` at 55%. Dot is mixed 40%. | Outline is `.primary`. Dot is mixed 60%. |
| `inboxRow(_:).text` | `.primary` for the sender and subject. White or black on the solid fill. | The same |
| `inboxRow(_:).detail` | `.primary` at 78% for the preview, timestamp and counts. The text color at 90% on the solid fill. | Full strength |
| `commandSelection` | Accent at 14% for the fill, and mixed 40% toward `.primary` for the outline. Detail is `.primary` at 78%. | Fill at 20%. Outline is mixed 60%. Detail is `.primary`. |
| `floating.backing` | `listBackground` at 70% between the material and its text, or 94% with a custom palette. | 85%, or 96% with a custom palette |
| `floating.detail` | `.primary` at 78% for command hints and quiet text in the palette and toasts. | Full strength |
| `floating.action` | Accent mixed 55% toward `.primary` for actions in a toast. | Mixed 75% |
| `floating.hover` and `floating.pressed` | `.primary` at 5% and 12%. | 8% and 20% |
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
[SelectionHighlight](../Sources/MailApp/SelectionHighlight.swift) draws the rounded fill.
The table resolves the system control background to sRGB for the current appearance. This keeps
the Mac’s wallpaper tint from changing the contrast between a solid selection and the surrounding list.
Each hosted row receives the list’s contrast setting, including when the table reuses a row.

[Drafts, Outbox and Reminders](../Sources/MailApp/Collections.swift) keep SwiftUI’s native list and
use the same fill, text colors, corner radius and insets as the inbox. The selected row reads
`backgroundProminence` to tell when the list has focus. Its background covers the system highlight
so only one selection is visible. The list passes the window’s contrast setting to the row’s text
and background separately.

- While the list has focus, the fill is the accent. After focus moves, it’s the gray macOS uses for an unfocused selection.
- Increase Contrast and Differentiate Without Color add an outline. Differentiate Without Color makes the
  focused row’s outline 2 points wide.
- The row above the selection hides its divider so the line doesn’t run beside the fill.
- A Delight suggestion’s symbol takes the detail color on the solid fill.

On other rows, sender and subject keep the default foreground.
[NetNewsWire’s timeline](https://github.com/Ranchero-Software/NetNewsWire/blob/68a1b42d24aec7af1e51564161727201598cb805/Mac/MainWindow/Timeline/TimelineTableRowView.swift#L30-L49)
handles the same distinction.

**Command palette.** The pending command uses `commandSelection` over the palette material.
Its title and any category name use the row foreground. Hover is a faint gray with no outline, so the pending
command and a press both stand out from it.

**Floating surfaces.** The palette and toasts share `FloatingSurface`, which puts `floating.backing` over
`.regularMaterial`. The blur still picks up the mail behind it, and the backing limits how light or dark it gets.
Drawing the material as a shape also turns off vibrancy for the text and fills above it. With vibrancy, a
`.quinary` hover became a bright slab in light mode and a black one in dark mode. Use `floating.detail` for quiet
text here. `.secondary` can fall below 4.5:1 over HTML mail.

The playground uses one action tint for links and notifications. Its custom palettes need
more backing over mail than the system accent does. With a `#686868` seed, a black message
showed through a light notification enough to push Undo below 4.5:1. The stronger backing
keeps the chosen tint. On press, the text moves halfway toward `.primary` to stay legible
against the pressed fill. In dark mode the fill uses 60% of its usual strength.

**Sidebar.** Mailboxes and categories share one `navigationSelection` background.

**Errors.** [ProblemLabel](../Sources/MailApp/ProblemLabel.swift) puts a red symbol beside
primary text, so an error is recognizable without its color.

### The solid fill

macOS puts white text on every accent. On its yellow selection that measures about 2.1:1.
[SolidSelection](../Sources/MailApp/SeedPalette/SolidSelection.swift) keeps the accent’s hue and changes only its luminance.

1. Text is white if white reaches 3:1 on the untouched accent. Otherwise it’s black. Darkening yellow far enough
   for white text would turn it brown. Yellow, orange and green get black text.
2. The fill moves to a luminance where the text passes and, at standard contrast, the fill stands out from the list by 3:1.
3. With increased contrast, the text gets 7:1 and the outline separates the row from the list.

The row reads AppKit’s control accent at standard contrast. This keeps Graphite neutral and prevents
Increase Contrast from changing the text color when macOS darkens an accent.

## How colors adapt

- The playground reads the SwiftUI environment from a hosted color swatch when it builds the system
  palette. A default environment can miss the Mac’s chosen accent and its increased-contrast tint.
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
  `Canvas` and `CanvasText` for unstyled mail. The reader pane uses `listBackground` from
  the toolbar through the reply editor to match the system canvas, including in a tinted
  window. Preserve sender colors and image pixels. Keep app colors out of message markup.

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
| Native | Links and tint, outlines, dots, the selected row and its text, command and sidebar fills, sidebar outline | Backgrounds, text, dividers, the unfocused row, materials |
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
- **Advisory** pairs are shown without counting as failures. The sidebar fill, the gray inbox row fill and row dividers are advisory because other cues carry their meaning.
- If no lightness satisfies a pair, the closest value stays and the page reports the failure.

### What it can’t promise

- System secondary text in light mode measures about 3.9:1. With native neutrals the page reports it. Tinted neutrals replace it.
- Without a seed, macOS supplies separate colors for links and tinted actions. The report measures each on its
  own background. A seed gives them a shared tint fitted to all three surfaces.
- Material pairs use the fixed estimates below. Real materials change with what’s behind
  them. The native sidebar fill and increased-contrast divider also use estimated values.
- Increased contrast is simulated. It changes these values and leaves AppKit’s colors and native controls alone.
- macOS draws its own fill and picks the label color for a prominent button. Checkboxes keep the system accent.
  Neither is in the registry.
- In a seeded pane, a link needs `theme.colors.action`. The pane’s text color otherwise overrides the link’s own.
- `InboxList` recolors its rows. The table behind them keeps the system background.

`MaterialEstimate` in [PaletteTable](../Sources/MailApp/SeedPalette/PaletteTable.swift) holds the gray that
`.regularMaterial` draws offscreen over the list. **Reduce Transparency** makes the material opaque and changes its
standard gray. The playground refits its palette when that setting changes.

| Reduce Transparency | Light | Dark | Light, increased | Dark, increased |
| --- | --- | --- | --- | --- |
| Off | `#F1F1F1` | `#242424` | `#E6E6E6` | `#141414` |
| On | `#EAEAEA` | `#2C2C2C` | `#E6E6E6` | `#141414` |

`SeedPaletteSystemTests` compares both rows, and the setting in use, with drawn pixels. It names both colors when they differ.

## What was measured

These measurements cover Delight’s system colors, without a seed.

The targets are [4.5:1 for regular text and 3:1 for meaningful non-text cues](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/sufficient-contrast-evaluation-criteria).
These are the lowest ratios across light and dark on macOS 15.7.9, for nine SwiftUI accents and the
eight system accents, including graphite.

| Pair | Standard | Increase Contrast, simulated |
| --- | --- | --- |
| Ordinary row: detail on the list | 7.23 | 16.29 |
| Ordinary row: dot on the list | 4.26 | 9.44 |
| Emphasized: fill against the list | 3.07 | 2.29, with an outline |
| Emphasized: sender and subject on the fill | 4.86 | 7.22 |
| Emphasized: detail on the fill | 4.58 | 7.22 |
| Unemphasized: outline against the list | 4.61 | 16.29 |
| Unemphasized: outline against the fill | 3.36 | 9.44 |
| Unemphasized: detail on the fill | 5.19 | 9.44 |
| Unemphasized: dot on the fill | 3.19 | 5.47 |
| Command: outline against the window background | 3.65 | 7.43 |
| Command: outline against the fill | 3.51 | 6.10 |
| Command: detail on the fill | 5.01 | 7.79 |
| Toast action over mail | 5.19 | 12 or higher |
| Command hint over mail, selected or not | 5.83 | 12 or higher |
| “Simulation” in a toast over mail | 6.08 | 12 or higher |
| Problem symbol on the window background | 3.31 | 4.80 |
| Problem symbol on the list | 3.91 | 6.01 |
| Problem symbol in a group box | 3.11 | 4.39 |

The three “over mail” rows come from `SurfaceColorTests` and `ToastTests`. They draw the real blur over white, gray,
black, blue, yellow and split backgrounds. The hint and “Simulation” rows measure the text as drawn. The toast action
row covers nine accents.

The emphasized rows were computed for the system accents, including graphite, over `#FFFFFF` and `#1E1E1E`.
The dot uses the same color as the sender.

Yellow in light mode sets the lowest standard value for every other dot and accent outline. At standard contrast,
the sender has at least 1.42 times the contrast of the detail on ordinary and unemphasized rows. On the solid
fill there’s less room, so the sender’s weight and the preview’s opacity set them apart. The preview
uses 96% opacity for white text in dark mode and 90% otherwise. With Increase Contrast they share a
color everywhere.

macOS darkens its accents for Increase Contrast in dark mode. Yellow outlines and dots lose some
contrast there and stay at 5.50:1 or higher. Every other pair in the table gains contrast.

Unmixed system red reaches 2.82:1 in a light group box. The 5% mix brings it past 3:1.

Category labels have these lowest ratios across all nine colors at standard contrast.

| Background | Light | Dark |
| --- | --- | --- |
| Reader | 7.23 | 6.66 |
| Palette material, offscreen | 6.19 | 6.43 |
| Group box | 5.91 | 4.79 |

### The unfocused exception

After focus moves, the gray fill measures about 1.4:1 against the list in light and 1.8:1 in dark. That’s below the
3:1 target, and it matches how macOS shows an unfocused selection. The reader still shows the open conversation.

People who need a stronger cue get an outline from Increase Contrast or Differentiate Without Color. The registry
requires 3:1 from that outline. Differentiate Without Color uses the standard column in the table above.

The conversation pane passes its contrast setting to the inbox and collection lists. SwiftUI can reset that
setting when it hosts a list or an individual row. `CollectionListTests` samples the edge, fill and background
of both lists in a full mail window, with and without keyboard focus, in light and dark appearances.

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
- The sender is never weaker than the detail, and is clearly stronger off the solid fill at standard contrast.
- The problem symbol reaches 3:1 on the window, list and group box backgrounds.
- Increased colors strengthen the sampled cues and detail text, unless a cue already passes 7:1.
- A known gray and a saturated blue read back unchanged.
- A mounted view changes color when its window switches appearance and back.
- `MailTheme` equality depends only on density.

[SurfaceColorTests](../Tests/MailAppTests/SurfaceColorTests.swift) renders the real palette, sidebar and
setup error offscreen. It checks the highlighted command, the shared sidebar selection, category labels, and
the red symbol beside primary text. It also draws the palette, its row states and toast action colors over seven
backgrounds. [ToastTests](../Tests/MailAppTests/ToastTests.swift) does the same for both undo actions, the menu for several
sends, “Simulation” and a fading toast. These tests use `CARenderer`, because `cacheDisplay` leaves out the mail
behind a material that has a shadow. They need a Metal device and don’t open a visible window.

The `SeedPalette` tests check conversion, hex input and every generated pair across a grid of seeds, including black,
white, gray and neon, with Reduce Transparency off and on. [PaletteRenderingTests](../Tests/MailAppTests/PaletteRenderingTests.swift) draws the real rows,
commands, sidebar, toasts and errors with five seeds and measures pixels without using the registry’s ratios.
Commands and toasts are drawn over both the translucent and the opaque material.
It requires 3:1 from the focused row’s edge and from every outline.
[SolidSelectionTests](../Tests/MailAppTests/SolidSelectionTests.swift) checks the fill and text for each system accent.
[InboxListTests](../Tests/MailAppTests/InboxListTests.swift) switches palettes and checks that rows, selection and scroll position stay put.

The increased colors come from `color(for:)`, so these tests need no system setting. They don’t check
that the real setting reaches the app, or how the window server draws a material on screen.

## Check by hand

Use sample mail, and try each check in light and dark.

- [ ] With the blue, yellow and graphite accents in System Settings, select a conversation, start a reply
      and return to the list. Selection, unread dot and detail text stay clear in both states.
      Change the accent while a conversation is selected and check that its fill and text follow.
- [ ] Turn on **Increase Contrast** while Delight is open. The selected row and the
      selected sidebar item each gain an outline. Turn it off and check that both return to normal.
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
