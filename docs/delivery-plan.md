# Delight Mail delivery plan

Delivery sequence for the [product direction](product-direction.md). Phases 0 and 1 are approved.
The [walkthrough](../README.md#try-the-inbox) uses synthetic mail.

## How to run a phase

Work through the phases in sequence. Continue through Phase 5 without pausing for product
reviews. Keep account access and external delivery gated on explicit authorization.
Bring a runnable build, a short walkthrough, the checks that passed or failed, and a
recommendation on the decision below. Record the decision here, including any changes to
scope. If the interaction needs another pass, revise it with the same sample messages.

Keep implementation decisions within the phase. Raise a question early if it would change
the user experience, require live account access or move mail or credentials off the Mac.

## 0. Prepare the starting point

The baseline includes agent guidance, Swift checks, CI configuration and the product brief.
Local files, credentials, the research notebook and old experiments stay out of Git.

## 1. Find the right inbox

Build a Swift 6 package with a macOS app and a headless core. Use a small set of synthetic
threads and a larger generated inbox for scrolling. Start with a collapsible sidebar,
message list and reader. Use stock macOS controls and a shared theme value.

The starting layout is approved for prototyping, with light and dark appearances from the start.
Show the same inbox at two densities. Try a long sender name, a wrapped preview, a long
HTML newsletter and a short personal note. Move through the list, toggle Zen Mode,
click inside the reader, then use the keyboard and command palette again.
Keep the selection stable when the layout changes.

**Approved.** Keep the reader beside the list, with an explicit Zen Mode for focused reading. Start
with comfortable rows and a visible, collapsible sidebar. Keep compact rows available.

## 2. Work through a full conversation

Use the same sample inboxes. Add inline replies, a new-message editor, recoverable drafts,
Space switching, keyboard commands, settle, undo and move. Use simulated outcomes for
scheduling. Keep the sender identity visible and scope all actions to one account.

Start a Work reply, fold it away, switch to Personal and settle the last thread. Undo it.
Go back to Work and resume typing at the same caret. Repeat without the pointer.

**Revised after the first walkthrough.** Keep Return out of list navigation. Try Zen Mode,
full-width replies, quick section switching and automatic settling after a successful reply.
Verify keyboard behavior in the offscreen app tests. Review the shortcuts and Settle behavior
before connecting the composer to delivery.

## 3. Read real mail safely

Prove sync and rendering against fixtures and an isolated mailbox first. Add the headless
CLI, local SQLite storage, account and mailbox identity, threading, search, alias filters
and incremental sync. Test malformed MIME, duplicate Gmail labels, reconnects and restart.
Block remote content by default. Keep personal data out of diagnostics. Before enabling live
HTML mail, make form controls and editable regions inert and test that they cannot capture input
or turn typing into mail commands.

With explicit authorization for each live account, try a bounded read-only sync. Verify
that previewing unread mail leaves it unread on the provider. Reopen the app offline
and search cached mail. Test both accounts independently.

**Local validation.** Both sample accounts support incremental sync, offline reads and search.
The [connected account trial](accounts.md) adds bounded Gmail API and iCloud IMAP inbox reads
with separate local caches. Tests use synthetic messages and provider responses. Verify live
consent, threading, unread state and offline reopening on each account.

The [HTML reader brief](html-reader.md) covers multipart selection, image privacy, link handling
and how to verify the rendered conversation with synthetic mail. [Private reading](private-reading.md)
covers fetching images through a relay. The app side works in a development preview. It needs a
[relay and gateway](relay-infrastructure.md) with independent operators before anyone uses it on real mail.

**Review accuracy and trust.** Check thread grouping, search, HTML fidelity and speed.
Decide which account is ready for live changes. A blocked work account needn’t delay
the personal inbox.

## 4. Replace the daily mail client

Decide how Settle maps to the provider, then connect filing and undo. Add sending, reply all, attachments,
spell check, undo send and recovery after a failed or uncertain send. Verify with an
isolated recipient first. Add unsubscribe and block with clear consequences.

Use a test mailbox to interrupt a send, reconnect and verify that a draft survives
without a duplicate delivery. Check filed mail from a second client. Trial an approved
account in normal use and record what still makes you reach for Apple Mail.

**Local validation.** Settle removes Inbox membership and keeps the thread in Settled. A second
SQLite client observes the filing. An isolated recipient records one receipt per draft UUID.
Tests interrupt delivery both before acceptance and after acceptance. Block and unsubscribe
use reversible local rules. The Mac app can submit mail via the Gmail API or iCloud SMTP
when enabled per account for the session. Verify delivery to yourself first. Filing stays
local pending a decision about provider mapping.

**Review daily use.** Resolve blockers before expanding scope. Revisit visual identity
here if the stock interface is working well. Keep branding experiments independent of
the mail engine.

## 5. Make timing dependable

Before deploying anything, choose where the always-on service may run and which accounts
it may access. Validate snooze, send later, reschedule, cancellation and follow-up reminders
with a test mailbox and a controllable clock.

**Local validation.** The sample mailbox persists queued messages and reminders. Tests advance
time through postponement, cancellation and restart, including a snooze expiring while another
Space has an active draft. Delivery runs while the app window is open. Keep the label “Queued
on this Mac” until an authorized service passes the offline test.

**Review delivery confidence.** Schedule a message, turn the Mac off and verify delivery
from another device. Repeat with a snoozed message and a failed handoff. Only show
“Scheduled” once the Mac can safely go offline.

## Independent work and later decisions

- **Provider trial.** Confirm the Google Desktop client and consent for Gmail read and send,
  then test iCloud with its own app-specific password. The account owner will connect each
  provider. Use synthetic data for development and automated checks.
- **MCP can start once the local store and drafts work.** Review account access first.
  Start with search, reading and draft creation on sample mail. Keep sending unavailable.
  Decide on AI features from actual use.
- **Calendar and automation can follow daily use.** Prioritize Google Calendar and EventKit,
  contact context, event creation and rules using examples from the trial. Keep snippets
  and availability sharing optional.
