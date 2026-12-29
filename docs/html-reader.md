# Reading HTML mail in Delight

**The first fix belongs in the mail decoder.** By the time WebKit gets a message, a decoder may already have discarded the sender’s layout, links and logo. Delight now chooses the intended MIME body, preserves the parts of its design that work offline and gives each expanded message room to fit its contents. The conversation, sender identity and privacy controls stay native. Embedded images appear automatically. **Load Remote Images** gives permission for one message. Activating a web or email link hands it to the user’s chosen app. The reader itself never browses the web.

## Follow the message from the wire to the screen

At commit `ba2a1fd`, [the decoder](../Sources/MailCore/MIME.swift) took the first plain part of any alternative. When it did choose HTML, it removed styles, attributes, anchors and images. [The reader](../Sources/MailApp/Reader/HTMLMessage.swift) filtered the result again, exempted the bundled newsletter and cancelled every external navigation. [Conversation replies](../Sources/MailApp/Reader/ThreadReader.swift) got a 360-point frame and a second set of insets.

I reproduced both losses with a synthetic RSVP. I passed the same three lines of copy through `WireMail.threads` with a plain alternative containing seven newlines between lines and an HTML version containing a logo, a padded table and a link. The old decoder picked 15 lines of plain text. With the plain alternative removed, the table survived but the stylesheet, padding, link and image disappeared. A JSON cache round trip preserved both results. The screenshots alone cannot tell us which path the original message took. Globally collapsing whitespace would damage genuine plain text.

Keep message interpretation in MailCore. In `multipart/alternative`, choose the **last usable representation**. The common plain-then-HTML sequence should show HTML. The reverse order in [SyncTests](../Tests/MailCoreTests/SyncTests.swift) should still show plain text. Skip a candidate that fails decoding, exceeds limits or has no meaningful content after filtering. A picture with useful alternative text or a valid image source can be the entire message. Retain a readable text alternative for rendering failures ([RFC 2046 §5.1.4](https://www.rfc-editor.org/rfc/rfc2046#section-5.1.4)).

In mixed mail, use the first usable body and skip whole attached subtrees. In signed mail, read the first part without implying signature verification ([RFC 2183](https://www.rfc-editor.org/rfc/rfc2183#section-2.8), [RFC 1847](https://datatracker.ietf.org/doc/html/rfc1847#section-2.1)). In a related group, the `start` parameter names the root by Content-ID. Otherwise the first part is the root. Resolve a referenced image within that group or an enclosing related group, even if the image itself carries an attachment disposition. Decode a `cid:` identifier once, compare it with the unbracketed Content-ID and leave missing or ambiguous references unresolved. Never borrow resources from another alternative, message or account ([RFC 2387](https://www.rfc-editor.org/rfc/rfc2387#section-3), [RFC 2392](https://www.rfc-editor.org/rfc/rfc2392#section-2), [RFC 2557](https://www.rfc-editor.org/rfc/rfc2557#section-8.2)).

Preserve bytes while splitting MIME parts. Decode base64 or quoted-printable before applying each text part’s charset, including for legacy mail. Only normalize line endings in decoded text ([RFC 2045 §6](https://www.rfc-editor.org/rfc/rfc2045#section-6)). Keep the existing bounds on message size, nesting, headers and decoded text. Add aggregate limits on parts, markup complexity and images. The rest of a receipt should stay readable when its logo fails.

## Preserve the design inside a local document

Use a non-networking parser to build a tree, then serialize approved elements and attributes with correct escaping. A maintained Swift parser such as [SwiftSoup](https://github.com/scinfu/SwiftSoup#clean-html-for-security-whitelist) provides traversal and text extraction. A system parser saves a package dependency, but [libxml2 documents differences from HTML5](https://gnome.pages.gitlab.gnome.org/libxml2/html/HTMLparser_8h.html). Disable external resource loading and diagnostics that expose mail. In either case, test the resulting WebKit DOM. A parser can repair malformed tables differently from WebKit. Apply one trust policy to samples, cached content and new mail ([OWASP HTML sanitization guidance](https://cheatsheetseries.owasp.org/cheatsheets/Cross_Site_Scripting_Prevention_Cheat_Sheet.html#html-sanitization)).

Preserve table structure, cell padding and alignment, widths, headings, lists, quotes, language, direction, meaningful alt text and approved anchors. Retain safe inline formatting and embedded style rules, especially responsive rules that stack columns. Filter CSS values as well as property names. Reject external imports, unhandled resource URLs, fixed overlays, extreme dimensions and animations that destabilize sizing. Remove scripts, frames, objects, SVG, forms and editable controls. Keep useful text from inert wrappers. Strip event handlers, focus overrides, metadata, base URLs, resource hints and unprocessed sources such as `srcset`. Never insert raw mail in a live document and then clean it up. Even a [detached parser can request resources](https://developer.mozilla.org/en-US/docs/Web/API/DOMParser/parseFromString#description).

Let MailApp own the document’s head and apply a [Content Security Policy](https://www.w3.org/TR/CSP3/#meta-element) before any sender content. Deny all resources by default, allow only filtered inline styling and app-supplied images, forbid base changes and form submission, and suppress referrers. Keep the policy unchanged after consent. Use a [nonpersistent website data store](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent%28%29) and [disable content JavaScript](https://developer.apple.com/documentation/webkit/wkwebpagepreferences/allowscontentjavascript). Temporary storage alone still permits requests.

Prepare searchable body text during import, decoding entities and preserving spaces between blocks. [Previews](../Sources/MailCore/WireMail.swift) and [search](../Sources/MailCore/MailQuery.swift) omit styles, markup, tracking URLs and image bytes. Inline hidden text is excluded where the filter can recognize it. Import does not run a browser layout pass to resolve every stylesheet. [MailThread](../Sources/MailCore/Inbox.swift) derives the latest message from the final array entry when decoding. This removes a second copy of its HTML and images from new [account snapshots](../Sources/MailCore/ConnectedStore.swift). Older snapshots still open. Earlier builds can’t read the new snapshot format.

On the first refresh after an upgrade, the account store rebuilds the current inbox page from provider data. It retains some older threads for filing, reminders and drafts. Those copies can remain simplified until fetched again. [Gmail](../Sources/MailCore/GmailClient.swift) budgets up to 32 MB per page and 8 MB per conversation. [iCloud](../Sources/MailCore/ICloudSession.swift) budgets 12 MB per page and 2 MB per message. The viewer cannot recover an image from a headers-only response.

## Give readers control over every external request

**Render bundled images offline.** For CID and data images, inspect the bytes, supported raster type, dimensions, pixel count and frame count before full decoding. Bound both individual and total costs. Decode off the main actor and use [Image I/O](https://developer.apple.com/documentation/imageio/cgimagesource) to downsample oversized images when practical. Keep alt text on failure. Bind opaque resource identifiers to the current document. A [private WebKit scheme handler](https://developer.apple.com/documentation/webkit/wkurlschemehandler) can serve validated bytes from that map. Never interpret a resource identifier as a URL to fetch. Stop responding immediately when [WebKit cancels the task](https://developer.apple.com/documentation/webkit/wkurlschemehandler/webview%28_%3Astop%3A%29).

Show a native **Load Remote Images** button only when the message has eligible remote images. Explain that loading them can reveal the reader’s IP address and when they opened the message. [Apple Mail Privacy Protection](https://www.apple.com/legal/privacy/data/en/mail-privacy-protection/) relies on two relays. Delight has no such service. [Thunderbird’s per-message exception](https://support.mozilla.org/en-US/kb/remote-content-in-messages) is a useful precedent. Never infer consent from a sender address or apply it to the rest of the thread.

Before activation, perform **zero remote lookups**, including DNS preflights. Afterward, let a separate native loader fetch only the approved HTTPS images. Require normal TLS verification, reject redirects and non-success responses, and omit cookies, account credentials, referrers and persistent caching. Bound connections, elapsed time and streamed bytes. The existing MailCurl target can use a fresh direct request with [peer validation before connection](https://curl.se/libcurl/c/CURLOPT_OPENSOCKETFUNCTION.html) and a [bounded write callback](https://curl.se/libcurl/c/CURLOPT_WRITEFUNCTION.html). Reject local and nonpublic IPv4 and IPv6 destinations at connection time. A preliminary hostname check alone leaves a gap between resolution and connection ([OWASP destination guidance](https://cheatsheetseries.owasp.org/cheatsheets/Server_Side_Request_Forgery_Prevention_Cheat_Sheet.html)). Cancel superseded work and ignore late completions.

**Open each deliberate link once.** Disable [Force Touch previews](https://developer.apple.com/documentation/webkit/wkwebview/allowslinkpreview), preserve selection and copying, and expose the true destination without fetching it. Allow only the expected local document load in WebKit. Cancel outbound navigation and pass a [user-activated link](https://developer.apple.com/documentation/webkit/wknavigationtype/linkactivated) from the main frame to an injectable [system opener](https://developer.apple.com/documentation/appkit/nsworkspace/open%28_%3A%29). Account for [new-window links](https://developer.apple.com/documentation/webkit/wknavigationaction/targetframe). Accept absolute HTTP or HTTPS URLs with a host and no credentials or controls. Limit [mailto links](https://www.rfc-editor.org/rfc/rfc6068.html#section-7) to validated recipients and safe fields, always leaving sending to the user. Keep fragment jumps local. Apply the same policy to [detected plain-text links](https://developer.apple.com/documentation/foundation/nsdatadetector). Decline downloads, popups, file paths and arbitrary app schemes.

## Let each body fit one conversation scroller

Use [the native theme](../Sources/MailApp/Theme.swift) once for the 680-point column and 28-point insets. Keep the header, history disclosures and reply outside WebKit. Give the document zero outer padding and use system typography as an inherited default. Constrain images without enlarging logos, wrap long strings and let genuinely wide data tables scroll horizontally within their own region ([W3C reflow](https://www.w3.org/WAI/WCAG22/Understanding/reflow.html)). Respect the sender’s foreground and background as a pair. A light canvas is a safer default for fixed-color templates unless they [bring their own dark design](#use-the-sender’s-dark-design-or-none). Native plain text should follow the system.

Give each expanded HTML message a focusable view immediately. A constant app-owned main-frame script can run while sender scripts remain disabled ([WebKit’s public header](https://raw.githubusercontent.com/WebKit/WebKit/main/Source/WebKit/UIProcess/API/Cocoa/WKWebpagePreferences.h)). Use an isolated [content world](https://developer.apple.com/documentation/webkit/wkcontentworld) and a [ResizeObserver](https://webkit.org/blog/9997/resizeobserver-in-webkit/) on an app-controlled, naturally sized inner wrapper. Measuring [the root scroll height](https://www.w3.org/TR/cssom-view/#dom-element-scrollheight) can prevent shrinking because the current viewport sets a minimum. Validate the sending frame, view, document generation and finite height. Round up, coalesce changes and let SwiftUI set the frame. Provide a readable fallback for pathological heights or a [terminated renderer](https://developer.apple.com/documentation/webkit/wknavigationdelegate/webviewwebcontentprocessdidterminate(_:)).

Vertical scrolling over a body should move the conversation. Preserve horizontal movement where needed, keyboard activation, copy, reply anchoring and the user’s position as images arrive. Instantiate WebKit only for displayed HTML. Reuse unchanged documents, invalidate old content on selection changes and release handlers, observers and loads on teardown. A toast or draft edit should cause **zero document reloads**.

### Leave room at the edges of a light page

In a dark window, a light newsletter can have a visible edge right against its first letter.
WebKit reports which edges need space along with the document height and reading landmarks.
The native reader can extend a solid light background into the existing side insets, up to
12 points on each side. Space above and below the page participates in layout so it stays
clear of the header and image controls. The web view keeps its width and the background
accepts no clicks. Leave the sender’s own margins, full-width backgrounds and dark designs
intact. Hold the visible paragraph or the end of the message when the appearance changes.
Keep expanded web views in the same stack during a Zen Mode transition. Moving a page to
another stack recreates its document and loses images the reader already chose to load.

### Check the text around links

Try a dark newsletter with an ordinary underlined link, a link with its own text color
and a light inset containing a third link. Check each link against its immediate background
in both appearances. The default blue can be readable in the inset and nearly invisible
on the rest of the page. Preserve the sender’s text colors and verify that changing
appearance keeps the same line breaks and keyboard focus.

For older mail, try a navy `bgcolor` and white `text` on the body. Verify that both a
paragraph with its own white text and a paragraph inheriting the body color are visible.
The sender’s CSS takes precedence over these attributes.

Tab to a padded button directly below a line ending in a letter such as “g”. Then move
past it and return with Shift-Tab. Check the actual outline at 1× and 2× for a clear gap
between the stroke and the tail of the letter. A check for overwritten pixels alone
can miss two edges that touch.

Focus a link that disappears in a narrow window. Select a few words in the link, narrow
the window and widen it again. Check that the selection survives. While the link is
invisible, check that clicking its old position or pressing Return opens nothing and
that Tab continues to the next visible link. Repeat with a link that leaves only a
space with a transparent underline. Verify the list of links in the accessibility tree,
including a labeled image that hasn’t loaded and an ordinary link below the fold.

## Use the sender’s dark design or none

Many senders ship dark colors in a `prefers-color-scheme` media query. Delight applies them and never invents its own. Recoloring helps with mail that has no dark design, but clients that do it get reports of [lost button backgrounds](https://bugzilla.mozilla.org/show_bug.cgi?id=2092929) and [white text on white](https://bugzilla.mozilla.org/show_bug.cgi?id=1992554).

**Look for a dark background.** Ignore the `color-scheme` meta tag. Many templates declare dark support without any dark rules, and [Gmail’s opt-out](https://developers.google.com/workspace/gmail/design/css) leads other senders to declare `light only` beside real ones. A query that only swaps a logo, or only applies to narrow windows, doesn’t count. Neither does dark text alone when the message has light colors of its own.

**Take the whole design or leave it.** If the filter can’t reproduce a dark color or the selector it belongs to, drop every dark rule in the message. Applying half could put white text on a white background. Rules for hover states and for other mail apps don’t count against a design.

**Let the web view’s appearance decide.** Sender queries follow the view, even in a document marked `color-scheme: light`. A message that stays light gets a light view, so its dark rules can’t match. Changing the system appearance never reloads the message.

Import keeps the sender’s `<html>` and `<body>` tags so their dark backgrounds can replace inline white ones. A hidden image that the dark design reveals isn’t treated as a tracker. The check follows rules for a tag and its classes only, and gives up when another rule forces the image to stay hidden. Those logos show their alternative text. `<picture>` sources, custom properties and `@supports` remain unsupported. Mail saved by an earlier build gains its dark design the next time a refresh fetches it.

## What the build supports

The [HTML filter](../Sources/MailCore/ReaderHTML.swift) uses the macOS SDK’s libxml2 HTML parser with network access disabled. The serializer produces an inert fragment for display. Each approved image gets a numeric slot without a source URL. Only after validation does [the reader](../Sources/MailApp/Reader/ReaderDocument.swift) bind the slot to a document-specific resource. Switching messages invalidates the old identifier, request and consent. Reopening a message can ask again.

| Area | Decision and limits |
| --- | --- |
| Import | Up to 12 MB of raw mail, eight levels, 256 multipart sections in total and 2 MB of decoded text per candidate. Prefer a clean alternative over repaired text. Try UTF-8 and Windows-1252 for mislabelled bodies. Display the human-readable part of delivery reports. |
| Layout | Up to 24,000 nodes and 80 levels in the HTML traversal. [CSS filtering](../Sources/MailCore/ReaderHTMLStyles.swift) budgets 256 KB, 512 rules and 2,048 selectors. Identical inline styles share work within a document. If the CSS budget runs out, keep the content. Uncolored messages and complete dark designs follow system appearance. Other templates with their own colors keep a light canvas. |
| Embedded images | Resolve related images and uniquely identified inline raster siblings in mixed mail. Keep up to 3 MB per CID image and 6 MB per message. Missing images keep their alternative text when provided. |
| Display | [Image validation](../Sources/MailCore/ReaderImagesRaster.swift) supports PNG, JPEG, GIF and WebP, with a still first frame for animations of up to 128 frames. Limit each source to 4 MB and 16 megapixels, then downsample to a maximum 2,048-pixel edge. Across 64 unique sources, budget 16 MB and 32 megapixels of input per pass. |
| External requests | The [image loader](../Sources/MailCore/ReaderImages.swift) uses up to three parallel requests, a 15-second overall deadline and direct HTTPS on port 443. Redirects, private destinations, active formats and remote CSS remain disabled. A failed remote batch offers a retry. Recognized trackers are never requested. **Never Load** turns the loader off for an account. Direct loads show the reader’s IP. [Private reading](private-reading.md) covers the relay design, which normal builds don’t include. |
| Links | [Link validation](../Sources/MailCore/ReaderHTMLLinks.swift) accepts web addresses and simple email links with optional subject and body. The default apps handle opening and composing. Hovering shows the destination. A fragment can reveal a target inside the current message. |

The HTML subset leaves out web fonts, CSS background URLs, advanced selectors, embedded video and forms. Damaged or exceptionally large templates can render more simply. The native text fallback uses extracted message text, which can lose headings and paragraph spacing.

## Prove fidelity and responsiveness separately

Start with synthetic raw mail that combines a generously spaced plain part, an HTML notification with a small embedded logo, a padded table, a blocked remote image and footer links. Pass it through import, cache reopen and the actual hidden-window reader. This catches failures the bundled newsletter cannot expose. The following are acceptance criteria for the build.

| Exercise | Evidence to collect |
| --- | --- |
| Reverse alternative order, corrupt HTML, move the related root, repeat IDs across messages, add attached text and vary charsets | Correct selected body and fallback, isolated images, searchable visible text and no asset bytes in results |
| Resize between 320, 480 and 680 CSS pixels in both appearances, including RTL, a tall newsletter and delayed images | Computed dimensions grow and shrink, the footer remains reachable, images have intrinsic sizes and adjacent headers never overlap |
| Inject recording openers and image loaders, test keyboard and pointer activation, cancel loads and switch Spaces | No automatic contact, one approved open per activation, no focus theft or stale content, and no transfer of consent |
| Expand history, select rapidly with J/K, enter Zen Mode and open a draft or palette | One vertical scroll path, stable focus and draft state, unchanged load counts on unrelated updates |

Wait for measured state with a deadline in [offscreen tests](../Tests/MailAppTests/HotkeyTests.swift). Check real DOM geometry and image completion alongside unit tests. Manually verify trackpad momentum, contrast and VoiceOver order. Hidden windows cannot establish those results.

In Release, separate synchronous view updates from asynchronous WebKit layout. [Apple’s responsiveness guidance](https://developer.apple.com/documentation/xcode/improving-app-responsiveness) suggests budgeting under 50 ms of app main-thread work per discrete interaction and aiming below 5 ms during continuous updates. These are targets. [Delight’s earlier measurements](performance-review.md) exclude asynchronous WebKit completion.

## Verification on macOS 15

The synthetic RSVP now keeps its stylesheet, padding, link and CID reference through both import paths and a cache round trip. [Cache tests](../Tests/MailCoreTests/ReaderCacheTests.swift) exercise the first refresh of an old snapshot. [Reader tests](../Tests/MailAppTests/ReaderTests.swift) check real WebKit layout, pointer and keyboard link activation, image-only bodies, delayed image growth, cancellation and separate consent in expanded replies. The external opener and image responses are injected. In a separate transport check with a [public W3C logo](https://www.w3.org/assets/logos/w3c-2025-transitional/w3c-72x48.png), the loader returned no automatic image, rejected a redirect and accepted the direct 1,848-byte PNG with permission. No live mailbox was used.

Run the [Release benchmark](../Tests/MailAppTests/HTMLPerformanceTests.swift) from the repository root with a window server available.

```sh
DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -c release --filter HTMLPerformanceTests
```

The benchmark writes `.local/html-performance.json` and a WebKit snapshot at `.local/reader-notification.png`. It waits for the correct link, cell padding, paragraph margins, decoded logo, body height and footer position. The synthetic notice grew from 159 to 182 points when narrowed from 680 to 320 points and returned to 159 when widened.

One run on an M1 Pro with macOS 15.7.9 and Xcode 26.3 gave the following results. Static analysis was running concurrently. Use the numbers to investigate slow paths, with no fixed timing gate in CI.

| Workload | Elapsed time |
| --- | ---: |
| Import and cache 11 synthetic notices, 13,900 bytes of raw mail | 27.7 ms |
| Reopen the cache | 0.54 ms |
| First selection through verified image layout | 280 ms |
| Native host update, median of 10 subsequent selections | 5.3 ms |
| Selection through verified image layout, median of those 10 | 159 ms |
| Slowest of those 10 selections | 169 ms |

The first native update took 57.6 ms, above the target for app work. Subsequent selections spent most of their time waiting for WebKit. The measurements include the hidden window’s readiness checks. They do not establish time to first visible paint, peak memory or trackpad performance.

A second fixture stresses repeated inline styles, table cells, links and image references. An early implementation took about 570 ms to filter 103 KB and 2.28 seconds for 395 KB. Reusing compiled patterns and identical filtered declarations within each message brought those medians to 41 ms and 151 ms over five measured passes after warm-up. This measures only HTML preparation. Profile unfamiliar templates separately, particularly ones with many unique styles.
