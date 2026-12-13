# Delight Mail for macOS

Delight Mail aims to make writing, organizing, scheduling and following up on email feel natural and enjoyable.
The development build runs on macOS 15 or later. It starts with two sample accounts that simulate
delivery locally, without credentials. To try your own inbox, open **Delight → Accounts…** (⌘,)
and follow the [Gmail and iCloud setup guide](docs/accounts.md). Connected accounts can send real
mail once you enable sending for that account. For a custom iCloud domain, connect with the
primary address first, then use **Add alias…** to set the default From address. Live sign-in
and delivery still need a trial.

## Try the inbox

With Xcode 26.3 selected, run `scripts/run.sh`. It builds and opens an optimized, locally signed
`.local/Delight.app`. Use `scripts/run.sh --build-only` to update the app without opening a
window. Run `swift run Delight` for a debug build.

Quit an older build first and run one copy at a time. Check the running revision in the Delight
menu. For this walkthrough, choose **Use Sample Mail** in Accounts and use sample text and files
only. Local mail storage is unencrypted. The first successful save
converts older draft JSON into an index at `.local/sample-drafts.json` and separate draft and
attachment files under `.local/sample-drafts.json.files/`. Keep both together. Older builds
cannot read this format. Attachment imports and automatic saves run in the background.
Send and Send Later are unavailable until the selected file finishes loading.

Filing persists per Space. Selection and undo history last until you quit. Each draft keeps its own body text undo
history when you fold it or switch Spaces. Clicking the selected conversation folds a new message.

Choose Command guide at the bottom of the sidebar or press ⌘/ to see all shortcuts.
Ari’s Work thread has six earlier messages. Click their count to scan previews, click a
sender to read one message, or choose Expand All. The latest message stays open.

1. In Work, try ⌥⌘Z for Zen Mode on Ari’s thread. Press ⌘⇧R to reply to everyone. Type a line, move
   the caret into the middle and press Escape to fold the draft.
2. Press ⌘2 to switch to Personal, then E to settle the only thread. Check the inbox name and
   press ⌘Z to bring the conversation back.
3. Press ⌘1 and ⌘R. Check the From address and type another word at the restored caret.
4. Press ⌘⇧S and select “Simulate scheduling failure”. Check that you can keep typing. Retry
   and choose a time. Find the message in Outbox and try a different time or Undo Send.
5. Try ⌘N. Tab from To through Subject into the body. Fold the draft and reopen it from Drafts
   in the sidebar or by searching for “Draft” in ⌘K. Try this again after quitting and reopening.
6. In the Work inbox try V, then select Projects. Undo it. Press ⌘⇧L to try 10,000 threads,
   wait for the count to update, scroll down, switch Spaces and come back. Press ⌘⇧L again to restore the smaller sample.

| Key | Action |
| --- | --- |
| J / K | Next or previous thread, including while reading |
| ↓ / ↑ | Move through the list or palette, or scroll in Zen Mode |
| ⌥⌘Z | Toggle Zen Mode for reading or writing |
| ⌘J | Jump to a section by name |
| Control-Tab / Control-Shift-Tab | Cycle forward or backward through the current Space’s mailboxes |
| Escape | Go back a palette step, close the palette, fold a draft or leave Zen Mode |
| ⌘1 / ⌘2 | Switch to Work or Personal |
| ⌘, | Open Accounts |
| ⌥⌘R | Refresh the current connected inbox |
| ⌘N | Start a new message from this Space |
| ⌘R / ⌘⇧R | Reply or resume a reply / Reply All when there are other recipients |
| E / V | Settle / Move to Folder in the list or reader |
| ⌘Z | Undo text edits while writing or undo the last filing in this Space |
| ⌘Return | Queue Send in the composer. Sample accounts simulate delivery |
| ⌥⌘U | Undo Send during the countdown in the current Space |
| ⌘⇧S | Queue Send Later on this Mac. Sample accounts can simulate a failure |
| ⌘/ | Open the command guide from any section |
| ⌘K | Find a command, then run it with Return |
| ⌘⇧D | Switch between one and two preview lines |
| ⌘⌥S | Toggle the sidebar, or leave Zen Mode and show it |
| ⌘⇧L | Switch between the curated inbox and 10,000 generated threads |

Drafts, Outbox and Reminders are separate sections in each Space. Open one from the
sidebar or ⌘J, cycle with Control-Tab, and use J/K or the arrows to move through the list.
Press Return on a draft to resume writing. Outbox shows queued messages and delivery controls.
Reminders shows snoozes and follow-ups with actions to reschedule, dismiss or cancel.

Selection displays a thread immediately. Return confirms a palette choice or inserts a new line while
writing. Click the section name above the list to jump with the pointer.

V, E, J and K act immediately in the list or reader. In ⌘K, type a letter to put its command
first, then press Return to run it. For example, V followed by Return opens the folder picker.
E followed by Return settles the conversation. Searching for “archive” also finds Settle.
Keep typing for a longer search. In the composer these letters always enter text. ⌘V pastes
and ⌘Z undoes edits in a text field.

Send & Settle moves the replied-to inbox thread to Settled and selects its neighbor. Undo settle
restores the conversation and leaves the send alone. New messages, scheduled drafts and
replies in other folders leave the inbox unchanged. Settled is local to each Space.

Unread, Conversations and Newsletters filter the current inbox. Reading leaves the fixtures unchanged.
Closing the palette returns focus to the previous view when it’s still available.
The HTML sample runs with JavaScript disabled, remote content blocked and links inactive.

## Motion

The palette, replies and toasts move a few points as they appear. Expanding one earlier
message turns its disclosure arrow. Expand All stays immediate, as do arrow-key
navigation and dismissal. macOS Reduce Motion disables the custom transitions.

## In-app notifications

Toasts appear at the bottom center of the window, including while writing and in Zen Mode.
Switch threads by clicking a row or using J, K or the arrows. Undo settle stays available
for the rest of its original five seconds. For Send & Settle, the two undo actions stay
together through the countdown. Undo settle restores the conversation and leaves the
message queued. Undo Send restores the draft.

Errors stay until dismissed or replaced. After a filing toast closes, ⌘Z still undoes the
last filing when you’re browsing mail.

## Test delivery with sample mail

Choose **Use Sample Mail** in Accounts and check for **Simulation** in the composer.
Use synthetic files and text only. The paperclip adds up to 5 MB in total. Click a file to remove it.
The message body uses macOS spell checking. Drafts, attachments and local delivery records are
unencrypted in the ignored development directory. Use one running copy of Delight.

Press ⌘Return in the composer to queue a message. **Message → Undo Send Delay** offers 5, 10,
20 or 30 seconds. The default is 10 seconds. The countdown stays visible as you navigate
within the sending Space. Press ⌥⌘U or choose Undo Send in ⌘K or the Message menu.
If several countdowns are running, choose the message by recipient or subject and press
Return. Manage Send Later messages separately in Outbox. Undo Send restores the draft and its source
conversation unless you’ve moved the thread elsewhere. Undo settle only changes filing.
Outbox keeps pending messages across restarts. Keep the window open for the local simulation.
A failed send can return to drafts. Check delivery resolves a lost acknowledgment against the
isolated recipient’s receipt before any retry. Tests inject both failures.

Settle moves a thread out of Inbox into Settled in the sample mailbox. All messages stay
in the cache. Use the reader’s ellipsis menu to simulate blocking a sender or unsubscribing
from a newsletter. Both hide that sender in this Space’s inbox. Reverse the rule under Hidden senders in the sidebar.
These actions never contact a mailing list or a live account.

## Try timing

- In ⌘K or the reader’s ellipsis menu, choose Snooze or Remind me to follow up. Pick one
  hour or 9 AM tomorrow in the local time zone. Snooze hides a thread from the inbox until
  it’s due. A follow-up leaves it where it is, even if you move it to Settled.
- Use Reminders in the sidebar to change the time or cancel. When a reminder is due,
  the sidebar shows a count. Open the conversation from Reminders or dismiss it.
  A reminder won’t switch Spaces or interrupt a draft.
- In a draft, press ⇧⌘S and pick a time. The message stays queued on this Mac. Reschedule
  or cancel in Outbox. Undo Send puts the message back in the editor. Send Later leaves
  the original conversation in place.

Keep Delight’s window open and the Mac awake for on-time processing. After relaunch,
connected accounts wait for you to enable sending again. Check Outbox first, as overdue
messages can leave immediately. There’s no external scheduling service or system notification.
The tests advance a simulated clock without waiting.

## Offline mailbox

Press ⌘F to search the current section by sender, subject or message text. The filter menu
limits results to an address. Try `to:proofs@example.com daylight` in Work. Each Space keeps its
own filter. For a large sample, press ⇧⌘L, wait for the count to update and type `proof #42`, then try `Zoe` and
`to:proofs@example.com`. Search prepares aliases and searchable text once per dataset. See the [search audit](docs/search-performance.md).
The synthetic mailbox and sync cursors live in `.local/sample.sqlite`.

The headless CLI shares this cache. Run these commands from the repository root. They emit counts
and revisions only. Search and status read SQLite without contacting the source.

```sh
swift run delight-mail sync work
swift run delight-mail sync personal
swift run delight-mail status work
swift run delight-mail search work to:proofs@example.com daylight
```

Sync uses a bounded synthetic source with provider thread and message IDs. The MIME tests cover
UTF-8 text, HTML, quoted-printable, base64 and bounded multipart alternatives. The reader keeps the
bundled newsletter’s styles and reduces other HTML to simple formatting without form controls.
The CLI only accesses sample mail. [Connected mail](docs/accounts.md) uses separate storage in the Mac app.

## Product direction

Start with the [interaction and design brief](docs/product-direction.md) for UI decisions.
Use Linear as the starting point for layout and hierarchy. Keep the visual design native to macOS
while we test how the app feels to use.

The [delivery plan](docs/delivery-plan.md) defines what to build first, what to demonstrate
and where to pause for product decisions.

## Development checks

The [performance review](docs/performance-review.md) covers draft storage, delivery,
search, command filtering and window layout with synthetic mail.

Use Xcode 26.3 with its bundled swift-format and install SwiftLint with `brew install swiftlint`.
CI uses SwiftLint 0.65.1. Run these commands from the repository root.

| Command | What it does |
| --- | --- |
| `scripts/check.sh` | Check scripts, formatting and lint, then run SwiftPM tests or build if there are no tests yet. |
| `DELIGHT_BENCHMARK=1 swift test -c release --filter MailPerformanceTests` | Measure storage, search, command filtering and window updates in isolation. Read the timings in `.local/performance.json`. |
| `scripts/check.sh hotkeys` | Exercise app shortcuts in a hidden macOS window. |
| `swift test --filter MailCoreTests` | Run only the headless core tests. |
| `scripts/check.sh --no-build` | Run the fast checks. The Claude Code commit hook uses the equivalent `--lint-only` option. |
| `scripts/swift-style.sh format` | Format the package manifest and Swift files in Sources and Tests. |
| `scripts/check.sh analyze` | Build from scratch and check for unused declarations and imports. |
| `scripts/check.sh swift build analyze` | Run the full pull request workflow locally. |

The build treats compiler warnings as errors. Both the default check and CI include the shortcut suite.
It mounts the real SwiftUI window content without showing it, sends AppKit key events through
the app’s local monitor, and inserts sample text via the editor. The suite uses an in-memory draft
library. It requires macOS with a window server and needs no Accessibility or screen recording
permissions. System-wide shortcut conflicts and physical keyboard layouts need a separate check.
Build logs go under `.local/logs/`. No account or mail credentials are needed.

For a command-line executable, put top-level startup code in `main.swift`.
SwiftLint 0.65.1 can flag an explicit `@main` type’s `static func main()` as unused during analysis.
