# Delight Mail

Make email enjoyable from the first scan through the last follow-up. Someone working quickly
should always know where they are, what the next action will do and whether anything still needs
their attention.

Start with Linear’s alignment, density and visual hierarchy. Use stock macOS appearance while
we work out the interactions.

## The inbox

Keep each account in its own Space. Switching between work and personal mail should feel like
walking into a different room and finding everything where you left it.

- Give each Space a name and a system symbol. A subtle system tint at the edge can reinforce
  the distinction. Leave message colors alone.
- Switch directly by keyboard or pointer. Restore the selected thread, scroll position, filters
  and any open draft independently for each Space. Keep the From address visible in every composer.
- Keep alias categories and saved filters within one account for now. Leave a unified inbox out.
- Align the list, reader and toolbar. Let the sidebar recede. Keep the selected conversation in
  place when the user changes density.

| Row | Content | Emphasis |
| --- | --- | --- |
| First | Sender, with time aligned to the trailing edge | Sender has the strongest contrast. Time is secondary. |
| Second | Subject | Give it a line of its own. |
| Third | Body preview | Use up to two lines. Keep the preview quieter than the subject. |

## Reading and acting

Group conversation controls together, leave a gap, then group filing controls. Keep controls
in stable positions as selection changes. Zen Mode hides the sidebar, list and secondary actions. Use solid
reading surfaces and reserve system materials for floating controls. Check contrast over
mid-gray content when testing glass. Defer custom contrast handling.

Selecting a thread displays it immediately. Return confirms a palette choice or adds a line in
the editor. Use ⌥⌘Z to enter or leave Zen Mode without changing the draft. Jump between sections
with ⌘J or cycle through mailboxes with Control-Tab. The command palette shows applicable actions
with their shortcuts alongside them. Inside the palette, a single-letter shortcut acts as a
search alias. Rank its command first and wait for Return. Always let people continue typing.
Show the full shortcut guide with ⌘/. Drafts, Outbox and Reminders use the same section
navigation as mail folders. Keep them out of the Move menu.

In longer conversations, show the count of earlier messages near the subject. Offer a
choice between scanning previews and expanding every reply. Keep the latest message open.

| Action | Behavior |
| --- | --- |
| New Message | Start a draft from the active account. |
| Reply or Reply All | Open the draft under the relevant message and show who will receive it. |
| Settle | Clear the thread from the inbox and advance. Undo restores the thread and selection. |
| Move to Folder | Choose the destination inside the palette, scoped to the current account. |
| Remind Me | Pick a time inside the palette. Escape returns to the preceding step. |

Try “Settle” for finishing an inbox conversation. An immediate reply settles its
source thread while the undo countdown runs. Undo Send restores its draft and filing unless
the thread has since moved. Keep scheduled replies in the inbox until sent. Undo restores the inbox position
and leaves delivery alone. The mapping from Settled to provider folders is still open.

Keep every toast in the same place at the bottom center of the window, clear of the
composer actions. Moving to another thread preserves the Undo settle action without
restarting its timer. Filing undo and Undo Send remain independent.

When the last thread leaves a Space’s inbox, let the list give way to a small illustration and
a scoped message such as “Work inbox is clear.” Keep Undo available. Use a system symbol
as the placeholder while the illustration style is undecided.

## Writing

Let the inline reply fill the reader pane in both layouts. Use one continuous editor with
natural wrapping. Keep Cc and Bcc available on demand.

Borrow one interaction from Things. Just as a task expands into its details, a reply opens
under the message it belongs to. Keep surrounding messages in view. When the draft folds
away, show the first few words so it’s recognizable. Reopening it should restore the insertion
point. Motion should help the eye track the draft, with the same result under Reduce Motion.

Leave sentence dimming, question-by-question editing and automatic answer assembly out of the composer.

## Scheduling and follow-up

Tell the person whether they can move on. Reserve “Scheduled” for a send that can proceed
with the Mac off. If that isn’t confirmed, keep the draft and give the person a useful next action.

| Situation | Example text |
| --- | --- |
| Draft stored | Draft saved |
| Waiting for confirmation | Scheduling… |
| Safe to close the Mac | Scheduled for May 8 at 9 AM EDT |
| Scheduling failed | Couldn’t schedule. Draft saved. Try again. |
| Sending in progress | Sending… |
| Send succeeded | Sent |
| Follow-up set | Reminder set for May 9 at 10 AM EDT |

Use the person’s date and time conventions. Include the time zone when timing matters.
Keep service names, handoff steps and diagnostic details out of routine confirmations.

## Keeping the visual design easy to change

The initial palette, typography, icons and controls come from macOS. Leave the stationery, stamps and illustrated scenery out of the interface. Newsreader remains a possible wordmark experiment only. No logo is settled.

As the first screens take shape, put shared choices in `Sources/MailApp/Theme.swift`.
Use a single theme value supplied through the SwiftUI environment. Give the same value to
AppKit views when they update. Keep it out of mail storage and synchronization.

| Shared choice | Starting point |
| --- | --- |
| Sender, subject, preview and timestamps | System text styles and semantic foreground colors |
| Selection, focus and Space accents | Native selection and system accent colors |
| Row spacing and toolbar alignment | Shared layout values for each density |
| Reader and floating controls | System backgrounds and materials |
| Draft expansion and list transitions | Native motion respecting accessibility settings |

Introduce a shared value when a screen needs it. Keep standard controls on their native defaults.
Changing the preview text style or row spacing in one place should update every inbox, search result
and preview. A styling experiment should leave selection, scroll position, draft content and shortcuts
untouched. Use the same sample mail for side-by-side previews in light and dark appearances.

## First walkthrough

1. Select a work thread and try Zen Mode, begin a reply, and collapse the draft.
2. Switch to Personal, settle its final message, and verify that only Personal is marked clear.
3. Return to Work. Check the selected row, scroll position, draft, caret and From address.
4. Schedule the reply. Verify that success and failure each make the next step clear in a glance.
5. Repeat with the keyboard, a different list density and Reduce Motion enabled.
