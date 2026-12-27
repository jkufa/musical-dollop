# Delight Mail

Make email enjoyable from the first scan through the last follow-up. Someone working quickly
should always know where they are, what the next action will do and whether anything still needs
their attention.

Start with Linear’s alignment, density and visual hierarchy. Use stock macOS appearance while
we work out the interactions.

## Focus and All Mail

Keep each account in its own Space. Switching between work and personal mail should feel like
walking into a different room and finding everything where you left it.

- Give each Space a name and a system symbol. A subtle system tint at the edge can reinforce
  the distinction. Leave message colors alone.
- Switch directly by keyboard or pointer. Restore the selected thread, scroll position, filters
  and any open draft independently for each Space. Keep the From address visible in every composer.
- Focus is the only queue to clear. Start inclusively. When filtering is uncertain, keep mail visible.
- All Mail includes every cached conversation. Categories help people browse by theme and carry no
  unread counts or expectation to clear them. A conversation has at most one category across its replies.
- Decide Focus separately for each incoming email. Preview the latest qualifying message, order by
  that message, and show how many replies came after it. Open the match in the full conversation.
- Offer Jev separately for each connected account. Explain what leaves the Mac before enabling it.
  Show suggestions beside the relevant email. Let the reader approve the conversation’s category
  and the email’s removal from Focus independently. Ignoring a suggestion keeps mail in place.
- Keep categories, sender rules and corrections within one account. Leave a unified inbox out.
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
mid-gray content when testing glass. Give custom [color roles](semantic-colors.md) an
increased-contrast value and leave standard controls to macOS.

Selecting a thread displays it immediately. Return confirms a palette choice or adds a line in
the editor. Use ⌥⌘Z to enter or leave Zen Mode without changing the draft. Jump between sections
with ⌘J or cycle through mailboxes with Control-Tab. The command palette shows applicable actions
with their shortcuts alongside them. Inside the palette, a single-letter shortcut acts as a
search alias. Rank its command first and wait for Return. Always let people continue typing.
Show the full shortcut guide with ⌘/. Drafts, Outbox and Reminders use the same section
navigation as Focus, All Mail and categories.

In longer conversations, show the count of earlier messages near the subject. Offer a
choice between scanning previews and expanding every reply. Keep the latest message open.

| Action | Behavior |
| --- | --- |
| New Message | Start a draft from the active account. |
| Reply or Reply All | Default to the latest message. Let people reply to an earlier email from its header. |
| Settle | Clear the current messages from Focus and advance. Undo restores the thread and selection. |
| Change category | V opens the category picker. Update the entire conversation without changing Focus. |
| Add to Focus or Remove from Focus | ⌘⇧F acts on the previewed email. Other emails in the conversation keep their own status. |
| Delight suggestions | ⌘⇧A opens one menu to ask, wait and review. Results start unselected. Review category and Focus in either order. Esc closes the menu and lets any request finish in the background. |
| Remind Me | Pick a time inside the palette. Escape returns to the preceding step. |

Use Settle to finish a conversation in Focus. An immediate reply settles its
source thread while the undo countdown runs. Undo Send restores its draft and filing unless
the thread has since moved. Keep scheduled replies in Focus until sent. Undo restores the list position
and leaves delivery alone. The mapping from Settled to provider folders is still open.

Keep every toast in the same place at the bottom center of the window, clear of the
composer actions. Moving to another thread preserves the Undo settle action without
restarting its timer. Filing undo and Undo Send remain independent.

When the last thread leaves Focus, let the list give way to a small illustration and
a scoped message such as “Focus is clear in Work.” Keep Undo available. Use a system symbol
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

The initial palette, typography, interface icons and controls come from macOS. Delight’s app icon uses the handwritten D in Light and Ink. Leave the stationery, stamps and illustrated scenery out of the interface. Newsreader remains a possible wordmark experiment only.

As the first screens take shape, put shared choices in `Sources/MailApp/Theme.swift`.
Use a single theme value supplied through the SwiftUI environment. Give the same value to
AppKit views when they update. Keep it out of mail storage and synchronization.

| Shared choice | Starting point |
| --- | --- |
| Sender, subject, preview and timestamps | System text styles and semantic foreground colors, with a shared detail role in inbox rows |
| Inbox, palette and sidebar selection | [Color roles](semantic-colors.md) built from the system accent and semantic colors |
| Focus rings and Space accents | Native focus rings and system accent colors |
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
