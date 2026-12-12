# Delight Mail performance review

**Start with attachment storage.** A single 5 MB attachment brought a draft save from
about 0.3 ms to 165–167 ms on the main actor. Even moving the insertion point can
schedule that work. Two other repeatable delays affect typing. Searching 10,000
threads with accented text took 75–77 ms per change, and filtering commands with 100
drafts took 76–79 ms including layout.

## Measurements

Two Release runs on an M1 Pro with macOS 15.7.9 and Xcode 26.3. Each column gives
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

## Priority findings

1. **Draft autosave and import · High impact, large change.**
   [Text selection](../Sources/MailApp/DraftText.swift#L95) mutates the draft.
   [DraftLibrary](../Sources/MailApp/Drafts.swift#L57) waits 250 ms, then
   [DraftFile](../Sources/MailCore/Draft.swift#L75) encodes the whole library and
   atomically replaces the file. An attachment in a folded draft can therefore
   slow down edits in another draft. [Import](../Sources/MailApp/MailActions.swift#L14)
   also reads the file synchronously. Store immutable attachments once by ID,
   save only dirty records through a serial background writer and flush the newest
   revision on quit. Measure bytes written and keystroke latency with several
   folded drafts. Verify caret, attachment and text recovery across restart.

2. **Delivery and Undo Send · High impact, large change.**
   [Queue and recall](../Sources/MailCore/Delivery.swift#L34) repeatedly encode or
   decode payloads. The 366 ms measurement covers both operations together and
   excludes the app’s [restored draft save and acknowledgment](../Sources/MailApp/Outbox.swift#L109).
   [Due sends](../Sources/MailCore/Delivery.swift#L91) also process payloads on the
   app’s main actor. Move SQLite ownership to a serial service and reference the
   same immutable attachment data from draft, queue and recovery records. Retain
   transactional checks for races. Measure each operation separately, including
   lock contention, due batches, recall at expiry and restart after interrupted writes.

3. **Localized search · High impact, medium change.**
   The [search field](../Sources/MailApp/MailSearch.swift#L8) filters synchronously
   on each edit. [MailQuery](../Sources/MailCore/MailQuery.swift#L18) falls back to
   localized comparisons for non-ASCII queries. Keep those semantics. Prepare the
   index and run cancellable matching away from the main actor. Apply a result only
   if the query, Space, folder and dataset revision still match. Repeat with rapid
   typing and filing while a query runs. Check selection and accent handling with
   `MailSearchTests`.

4. **Command palette · High impact with many drafts, medium change.**
   [Command generation](../Sources/MailApp/Workspace.swift#L329) repeatedly filters
   editors and looks up each draft by scanning the list. [Palette](../Sources/MailApp/Palette.swift#L35)
   reads results multiple times and builds all rows eagerly. The gap between one
   results read and a full update warrants profiling row creation as well as lookups.
   Prepare one identified result list with titles, bound preview extraction to ten
   words and render rows lazily. Retest at 0, 20, 100 and 500 drafts, including
   keyboard highlighting and expiry of a highlighted Undo Send choice.

## Areas to profile before changing them

- **Window and inbox · Medium priority.** Zen and density timings varied between
  runs. [InboxList](../Sources/MailApp/InboxList.swift#L52) updates at most two
  rows for ordinary selection, but changes to data or style can remeasure and
  reload the table. The [window](../Sources/MailApp/DelightApp.swift#L93) retains
  the table at zero width in Zen Mode. Use SwiftUI and Time Profiler to separate
  row sizing, reloads, split-view layout and reader creation before caching sizes
  or changing identity. Check focus, viewport and selection after each transition.
- **Startup and sync · Medium priority.** [Initialization](../Sources/MailApp/Workspace.swift#L62)
  restores both Spaces, including [cached messages](../Sources/MailCore/Sync.swift#L48)
  and [delivery recovery](../Sources/MailApp/Outbox.swift#L5). Time cold and warm
  launches with a populated SQLite cache. The sample toggle only exercises an
  in-memory replacement. If startup stalls, load active summaries first and defer
  inactive data and body indexing.
- **Collections and editors · Medium priority.** [Collection views](../Sources/MailApp/Collections.swift#L62)
  repeatedly derive rows and selection. Queued previews read SQLite synchronously.
  [Editors](../Sources/MailApp/Drafts.swift#L5) retain their text views for undo.
  Measure large collections and memory after opening and folding many drafts.
  Consider sharing a filtered snapshot and ID index while preserving undo history.
- **HTML reading · Lower priority.** [HTMLMessage](../Sources/MailApp/Reader/HTMLMessage.swift#L14)
  prepares the document before checking for a change. Profile repeated navigation
  and expanded histories with large synthetic HTML. Check input and style identity
  before sanitizing again, preserving all content restrictions.
- **Toasts and idle processing · Lower priority.** The [single overlay](../Sources/MailApp/DelightApp.swift#L116)
  keeps countdown updates in [SendCountdown](../Sources/MailApp/SendCountdown.swift#L12).
  Idle processing was cheap in isolation. Measure actual timer wakeups and
  visible redraws before replacing the one-second timer. Test wake from sleep,
  inactive Spaces, missing storage and simultaneous deadlines if scheduling changes.
