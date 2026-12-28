# Delight Mail performance review

The original audit found the longest stalls in draft saves and simulated delivery
with large attachments. Filtering accented text in a large inbox and filtering
commands with many drafts also interrupted typing.

## Repeat the measurements

Run the optimized benchmark by itself on a Mac with a window server.

```sh
DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -c release --filter MailPerformanceTests
cat .local/performance.json
```

[MailPerformanceTests](../Tests/MailAppTests/MailPerformanceTests.swift) uses
synthetic mail in a hidden 1220 × 720 window and a temporary SQLite database.
It discards one warm-up for each case, then records the median, maximum and sample
count. Times are in milliseconds. Search timings include waiting for the result and laying out
the window. The palette timing includes layout. Storage measurements exclude UI,
the 250 ms debounce and the app’s final recovery acknowledgment. Time to first
visible frame, WebKit rendering, peak memory and energy use remain unmeasured.

## Results

Each column gives the median elapsed time in milliseconds for one Release run on
an M1 Pro with macOS 15.7.9 and Xcode 26.3. The baseline was `ac9b1ea` with the
same test harness, omitting the wait for the new asynchronous search task.
The comparison includes two runs per build to show how much the timings varied.

| Workload | Samples | Before 1 | Before 2 | After 1 | After 2 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Save after moving the caret with 5 MB attached | 7 | 174.98 | 204.51 | 0.55 | 0.72 |
| Enqueue and recall 5 MB, combined | 5 | 406.48 | 889.36 | 26.60 | 26.13 |
| Filter 10,000 threads with `café` / `zoë` | 11 | 73.18 | 86.28 | 12.75 | 20.77 |
| Filter commands with 100 drafts | 7 | 76.11 | 77.06 | 6.76 | 15.11 |
| Filter commands with 500 drafts | 7 | 1,441.21 | 2,571.86 | 10.58 | 29.94 |
| Filter commands with 20 drafts | 7 | 11.07 | 11.75 | 6.49 | 6.51 |
| Filter commands with no drafts | 7 | 4.45 | 4.75 | 2.68 | 5.01 |
| Filter 10,000 threads with `pro` / `proof` | 11 | 9.16 | 24.49 | 13.31 | 22.56 |
| Save one plain draft | 11 | 0.27 | 0.45 | 0.28 | 0.34 |

All four targeted workloads improved in both runs. Plain search and text-only
saves varied across runs. The results show no consistent speedup for those two
cases. A separate Release probe measured about 0.04 ms to submit a search on
the main actor. Results arrive later. For example, a query that needs localized
comparisons across the full dataset can still take over 100 ms on the worker.
Use these numbers to investigate regressions, without treating them as CI limits.

## Changes and remaining costs

1. **Draft storage and import.** [DraftFile](../Sources/MailCore/DraftFile.swift)
   writes changed drafts to new revisions and publishes their index atomically.
   Immutable attachment files survive caret changes and edits in other drafts.
   Older drafts migrate on the first successful save. File imports
   and [automatic saves](../Sources/MailApp/Drafts.swift) run off the main actor.
   Normal quit waits for active imports. Explicit saves for folding, recovery and
   quit serialize with autosave and can wait on disk I/O. Run one copy at a time.

2. **Delivery and Undo Send.** [Delivery](../Sources/MailCore/Delivery.swift)
   writes attachment bytes to SQLite once when queuing. During simulated delivery,
   each receipt refers to the same bytes. Recall restores the files and keeps a
   recovery copy until the draft save succeeds. Legacy inline payloads remain
   readable. A missing attachment fails that message and lets later deliveries
   proceed. Queue and recall transactions are still synchronous. Slow disks and
   lock contention can still delay the UI. Profile those cases before changing
   the ordering of filing, delivery and recovery.

3. **Search.** [MailQuery](../Sources/MailCore/MailQuery.swift) uses the index to
   rule out impossible matches for accented queries that fold to ASCII, then
   checks candidates with Foundation’s localized comparison. Above 256 threads,
   [Workspace](../Sources/MailApp/Workspace.swift) runs cancellable matching in
   the background and applies the latest query to current filing and selection.
   Opening a command palette cancels pending results to keep the action on the
   selected conversation. Complex Unicode terms can still require a full scan.
   Loading the 10,000-thread sample prepares the index on a worker too.

4. **Commands.** [Palette](../Sources/MailApp/Palette.swift) uses identified
   options, calculates labels once per list update and builds visible rows lazily.
   Keyboard navigation scrolls to a command ID. A repeated text field update
   leaves the highlighted row alone. `HotkeyTests` exercises navigation past the
   visible rows with duplicate titles.

## Original audit measurements

The original audit used two Release runs on an M1 Pro with macOS 15.7.9 and Xcode 26.3. Each column gives
the median in milliseconds after discarding one warm-up per operation. All mail
and attachments were synthetic. The timing probe used a hidden 1220 × 720
`NSWindow` hosting `MailWindow`. Each UI action included a forced layout pass
through `NSHostingView.layoutSubtreeIfNeeded()`. Storage and model timings omit layout.

| Workload | Samples per run | Run 1 (ms) | Run 2 (ms) |
| --- | ---: | ---: | ---: |
| Save one text draft | 11 | 0.27 | 0.33 |
| Save after a caret change with a 5 MB attachment | 7 | 164.84 | 166.91 |
| Enqueue and recall the attached draft in MailCore, combined | 5 | 366.00 | 366.30 |
| Filter 10,000 threads, alternating `pro` and `proof` | 11 | 11.18 | 9.77 |
| Filter 10,000 threads, alternating `café` and `zoë` | 11 | 74.91 | 77.34 |
| Palette query and layout, 0 drafts | 7 | 3.42 | 5.20 |
| Palette query and layout, 20 drafts | 7 | 10.90 | 13.76 |
| Palette query and layout, 100 drafts | 7 | 76.09 | 78.78 |
| Palette query and one results read, 100 drafts | 7 | 3.15 | 3.41 |
| Load 10,000 Work samples and restore the small inbox, combined | 5 | 69.69 | 56.23 |
| Select the next thread | 31 | 13.59 | 9.39 |
| Settle and undo, combined | 11 | 49.87 | 30.43 |
| Toggle Zen Mode | 11 | 51.06 | 28.27 |
| Toggle density | 11 | 32.67 | 16.87 |
| Switch Spaces | 11 | 32.28 | 18.70 |
| Process 1,000 idle ticks in a tight loop without layout | 11 | 0.28 | 0.27 |

To repeat, start with a fresh `Workspace()`, toggle the large sample on and off,
then leave it on and select thread 4455. Run navigation and layout cases before
search. Clear the filter, select 5432 and alternate `draft` and `sample` in the palette
with matching drafts in Work. For storage, use a temporary `DraftFile` and SQLite
database with one short draft. Attach 5,000,000 bytes of value 49, vary only the
caret during saves and queue with a future due date before each recall.

These are synchronous elapsed times from a local probe. The two runs used the same
code. Visible frames, animation, WebKit completion, CPU utilization, energy and peak
memory remain unmeasured. The earlier [search benchmark](search-performance.md)
isolates model work across ten different queries, so its total cannot be compared
directly with these per-change timings.


## Large mailboxes and window layout

Follow-up Release probes used synthetic mail and the same Mac. The timings here
isolate different kinds of work. A model lookup excludes view layout, and a
main-actor heartbeat measures responsiveness during startup.

- **Startup and sync.** With a freshly populated 10,000-thread SQLite cache, a
  two-millisecond heartbeat on the main actor saw a largest gap of 721 ms before
  and 8 ms after. First open after seeding took 719 ms and then 182 ms. Warm
  reopen medians across five trials went from 317 to 176 ms, with considerable
  variation. [Workspace preparation](../Sources/MailApp/PreparedWorkspace.swift)
  now handles sync, cache decoding, indexing, filing and draft recovery off the main
  actor. [Sample sync](../Sources/MailCore/Sync.swift) no longer rebuilds the
  revision list for every page. Once open, the UI connection limits SQLite lock
  waits to 8 ms. A busy writer can cause a retryable failure.
- **Collections and editors.** With 1,000 records, changing the filter and navigating
  took about 32 ms for drafts and 43 ms for reminders. The first optimized run took
  3.6 ms and 2.3 ms respectively. [Collection snapshots](../Sources/MailApp/Collections.swift)
  reuse rows and selection indices across navigation. Queued previews use their
  own actor and connection on disk. Draft lookup uses per-Space groups. In a
  separate probe, retaining 200 additional instantiated editor views added about
  3 MB of resident memory. Keeping them preserves text undo.
- **Window and inbox.** Across twelve settle and undo pairs, the number of new row
  sizing views and full table reloads each fell from 24 to zero. The median pair
  took about 20–23 ms, down from 29 ms. A density change took 13 ms, down from
  18 ms. [InboxList](../Sources/MailApp/InboxList.swift) caches row heights and
  updates visible rows for small changes. Larger replacements still reload the table.
  Preserving the sidebar view when hidden reduced the median Zen toggle from
  28 to 20 ms and the sidebar toggle from 16 to 8 ms in a hidden window.
- **Reader.** [HTMLMessage](../Sources/MailApp/Reader/HTMLMessage.swift) compares
  markup and presentation inputs before rebuilding a sanitized document. The
  existing content restrictions still apply.

## Motion audit

### Current behavior

Durations live in [Theme](../Sources/MailApp/Theme.swift). Under Reduce Motion they become
zero or no animation, and the Focus checkmark doesn’t bounce.

- **Rows.** A saved user action marks the one conversation that left or returned.
  [InboxList](../Sources/MailApp/InboxList.swift) animates the change for 0.18 seconds if the rest of the
  list is unchanged and the list doesn’t need to scroll. Sync, search, bulk changes, Zen Mode and
  section or Space switches skip the animation. Newly revealed rows follow the first moving row’s
  displacement during repeated filing. Moving the selection off a returning row finishes its Undo
  immediately. A second Undo opens the next gap from there. Scrolling a new row into the path of a
  moving row also ends the move. During a move, clicks and context menus use each live row’s
  position on screen. The space left by a departing row takes no action. Undoing the last settle
  is immediate because the list was empty.
- **Focus.** [FocusClear](../Sources/MailApp/FocusClear.swift) fades and rises six points over
  0.3 seconds when a user action empties unfiltered Focus. It appears at rest on launch and return visits.
- **Toasts.** [ToastStack](../Sources/MailApp/ToastStack.swift) keeps one background through the countdown,
  sending and result. The background shrinks over 0.13 seconds when the countdown ends.
  Status labels fade in. The countdown reserves two digits so both Undo controls stay still as the
  seconds tick. When the send starts, the remaining buttons move to their final positions immediately.
  Timed-out toasts fade and stop accepting clicks. Dismissal is immediate.
- **Commands and drafts.** The palette and its scrim arrive over 0.16 seconds and close immediately.
  [DraftSurface](../Sources/MailApp/DraftSurface.swift) animates the space an inline reply takes
  in the reader. The editor gets its final size and position immediately so you can start typing
  while the card opens. Folding detaches the editor immediately. When its layer is available,
  a temporary image of the reply keeps the text in place as the card closes. The image stays
  in memory for the transition and accepts no clicks.
- **Reader.** Expanding or collapsing one message animates its layout. A list of up to six collapsed
  earlier messages fades in its headers. Hiding that list and Expand All are immediate.
- **Keyboard.** Key repeats are ignored after ⌘K or Escape acts, so holding either
  can’t flicker the palette or dismiss several layers. The palette’s native search field
  takes focus as it enters the window, even if a key arrives before the first layout.
  [WindowKeys](../Sources/MailApp/WindowKeys.swift) gives an opening draft or search field a
  chance to take focus before interpreting a letter as a mail command. It checks the search field
  in the current section, so an open search in Focus can’t block navigation in Drafts.

To exercise the animation itself, run `scripts/check.sh test RowMoveTests` on a Mac with
a window server. The tests use a transparent window so AppKit draws the rows. They check
the row layers, pointer targets, selection and scroll position during filing, Undo and interruptions.
The 10,000-thread benchmark above measures the command and first layout. It doesn’t
measure the frame rate while the rows move.

### Historical audit

This audit and its measurements cover `0e6efa8` from December 12, 2026. They predate row
animation, the Focus message, steady send progress and the current draft card. Don’t use
the timings to describe the current build.

An independent review of that version found no blocking code or performance problems. The palette
and toasts animated opacity and a four-point offset on insertion. Draft motion was
scoped to the editor area. Only an individual message disclosure animated its
layout. Navigation, bulk expansion and dismissal stayed immediate. The offscreen
tests verified keyboard input immediately after a fold and the shared Reduce Motion
policy. A separate probe checked palette dismissal followed immediately by typing
or filing, and the toast dismiss target with Reduce Motion on and off.

A Release probe used a noninteractive offscreen window, one warm-up and five
samples per action. The measurements cover dispatch and the first forced layout
and display. They exclude work between calls, and cannot establish on-screen
frame rates. Instruments could not start its kernel tracing session on this Mac.

| Median milliseconds | Before | After |
| --- | ---: | ---: |
| Open commands | 20.02 | 19.19 |
| Close commands | 5.68 | 5.56 |
| Open reply | 17.90 | 17.98 |
| Fold reply | 9.83 | 9.59 |
| Settle | 24.43 | 28.24 |
| Undo | 20.49 | 20.45 |

Settle took about four milliseconds longer and measured 28.55 ms in a second
run that also exercised history disclosures. Other timings varied between runs.
The 95th percentile for repeated layout and display calls during the transitions
was 0.20 ms before and 0.16 ms after. Verify perceived smoothness on a visible
display when testing with real mail.
