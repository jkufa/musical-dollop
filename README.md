# Delight Mail for macOS

Delight Mail aims to make writing, organizing, scheduling and following up on email feel natural and enjoyable.
The development build runs on macOS 15 or later. It starts with two sample accounts that simulate
delivery locally, without credentials. To try your own inbox, open **Delight → Accounts…** (⌘,)
and follow the [Gmail and iCloud setup guide](docs/accounts.md). Connected accounts can send real
mail once you enable sending for that account. For a custom iCloud domain, connect with the
primary address first, then use **Add alias…** to set the default From address. Live sign-in
and delivery still need a trial.

## Play with SwiftUI

Run `scripts/run.sh --lab` to build and open `.local/SwiftUI Lab.app` on macOS 15 or later.
Use `scripts/run.sh --lab --build-only` to build it without opening a window, or `swift run SwiftUILab`
for a debug build. The lab runs independently of Delight. It uses illustrated sample stories,
opens no mail accounts and keeps changes in memory until you quit.

Choose **Inbox gallery** in the sidebar or run `swift run SwiftUILab --gallery`.
Open a message, star it and start a reply. Switch between **Quiet**, **Folio**, **Press**
and **Prism** to compare the same inbox in four designs. Each message keeps its own
draft across designs. **Done** folds the draft. Nothing gets sent.

Choose **Design playground** or run `swift run SwiftUILab --playground` to see Delight’s own inbox rows,
commands, sidebar, categories and toasts beside its colors, type and spacing. Light and dark stay side by side.
Move through pages with the arrow keys and go back with ⌘[. Switch density or simulate increased contrast
from the toolbar. Everything uses sample mail.

Pick one seed color, type a hex value or choose a preset to recolor every example. **Tinted neutrals** also carries
the seed into backgrounds, text and dividers. The **Contrast** page shows each color pair with its ratio and opens a
matching example. Changing **Reduce Transparency** in macOS updates the playground’s palette and contrast
ratios. **Use system colors** goes back to Delight’s own look, which never changes.
[Delight’s SwiftUI design system](docs/design-system.md#browse-the-design-playground)
explains what is simulated and how to add to it.

1. Turn on **Show view bounds** and switch between VStack, HStack and ZStack.
2. In **Modifiers**, move background above padding. Follow the Swift excerpt as you change the order.
3. In **State & motion**, click Read, then flip Expanded. Try the same action with a slower spring.
4. In **Drawing**, drag the sun behind a peak. Remove the mountain layers one at a time.
5. In **Button styles**, compare Automatic and Outline. Hold Save to see the pressed state.
6. In **Shared theme**, pick Mono, change the accent, then apply it to the first story only.
   Choose **Theme.swift** to see the complete file. **Copy theme** gives you a reusable SwiftUI
   theme, button style and working example view.

## Focus and All Mail in Delight

**Focus** is the only list to clear. **All Mail** shows everything cached in this Space, including
settled, snoozed and uncategorized conversations. For connected accounts, [sync limits](docs/accounts.md)
still apply. Delight keeps your choices on this Mac. Incoming mail starts in Focus unless
you’ve chosen a rule that says otherwise. Delight suggestions are off by default.
Existing Projects and Receipts conversations appear under Projects and Shopping respectively.
A new incoming reply can bring a conversation back to Focus without changing its category.

Try this in the main window with **Use Sample Mail** in Accounts.

1. Select Ari’s conversation in Work. Press **V**, type “Projects” and press Return. The whole
   conversation gets one category and stays in Focus. Go to All Mail to see the category beside the time.
2. Return to Focus and press **⇧⌘F** to remove the email in the preview. An earlier message can
   keep the conversation in Focus. Look for the newer reply count. The reader shows the earlier match
   and the latest email. **⌘R** and **⇧⌘R** target the latest email. To reply to a specific message
   or change its Focus status, right-click its header.
3. Press **E** in Focus to settle the conversation. Find it in Projects or All Mail and press **⌘Z**
   to undo. Settle never teaches a preference. Focus and category corrections share one undo step.
4. Click **+** beside Categories to create one. Right-click a category to edit its emoji and color.
   Creating one from the reader’s category menu also assigns the current conversation.
   Work starts with Projects and Personal with Family. Both include Jobs, Travel, Shopping and Reading.

Click the category beside the subject to see the current assignment, or press **V** to filter
the choices. The checkmark shows where the conversation is filed, including **Uncategorized**.
The highlight shows what Return will choose. While you’re writing, fold the draft with Escape
before changing the category.

The [Focus Lab](#try-focus-with-sample-mail) is a separate experiment with scripted sorting,
learning, rules and outage recovery. Its sample decisions do not transfer to Delight.

### Choose what matters to you

1. In Focus, click **Choose…** under **What matters to you?** You can return any time with
   **⌘, → Accounts → Choose…**. Delight uses recent incoming mail already on this Mac.
   **Not Now** leaves your mail and preferences alone.
2. All accounts start selected, with the current account first. Turn one off to leave its
   settings alone. Delight remembers that switch when you save. New examples start checked.
   To skip future LinkedIn job digests, uncheck the digest and leave direct messages and
   application updates checked. The line under each example tells you what will match.
3. Click **Save** to set Focus preferences for new mail. If earlier matches are available,
   expand a row to see a preview. On this second screen, checked messages will leave Focus.
   Uncheck any you want to keep, then click **Remove … from Focus** or press **⌘Return**.
   **Keep All** or Escape leaves earlier mail alone. Your preferences are already saved.
4. Press **⌘Z** in the affected account to undo the cleanup. If you cleaned up both accounts,
   undo each separately. You can also choose **Undo Removal** for that account in **Rules**.
   Your preferences still apply to new mail.

Setup changes Focus only. To also file a conversation under Jobs, use a rule. Neither
step requires a Jev key or changes your settings for Delight suggestions.

### Sort recurring mail

1. Press **⌘,** and open **Rules**. Choose the account that gets the alerts.
2. Click **Turn On** next to **LinkedIn job digests**. Future matches go to Jobs and skip Focus.
   **LinkedIn application updates** and **LinkedIn direct messages** have separate controls.
   Blocking the sender would also hide messages from that address that you might want to see.
3. To clean up earlier digests, click **Edit…**. **Mail already here** previews up to five emails
   at first. Select **Show all** to review the rest without changing any mail. Use Page Down and
   Page Up to move through the preview while the checkbox has focus.
4. Turn on **Also apply to this mail** before saving to include earlier digests. To undo that save,
   choose **Undo Rule Change** in Rules or press **⌘Z** while viewing the same account.

You can also start from an email’s **••• → Create Rule…** menu, search for “rule” in **⌘K**,
or use the notice after **⇧⌘F**. If a rule already matches, choose **Edit Rule…**.
Choose a sender and subject for a recurring notification. Leave either the category or Focus
at **No change** to decide just one. A correction on its own changes only the selected email.

Rules run on this Mac for the account you chose. They work with suggestions turned off.
See [how local rules work](docs/focus.md#local-rules) for matching and precedence.

### Review Delight suggestions

1. Open **Accounts** with **⌘,**. Under a connected account, choose **Delight suggestions → Set Up…**.
   Read [what gets shared](docs/accounts.md#what-stays-on-this-mac), enter your Jev API key and choose
   **Turn On**. This account will send eligible new mail to TypeSafe for suggestions, including
   after a restart. Jev doesn’t scan your existing inbox in bulk.
2. To try one eligible cached message, open it and click the sparkles button in the toolbar. The reader
   scrolls to the email Delight is reviewing. The button dims when there’s nothing to ask. Older caches
   may need a refresh with **⌥⌘R** first. Look for the sparkles symbol on conversations with suggestions.
   If it appears beside the earlier message count, expand the previews to find the message.
3. Under **Delight suggests**, the category uses this account’s emoji and color.
   Choose **Approve** or **Dismiss** for each suggestion. For a shipping update,
   you might approve 🛍️ Shopping for the conversation and dismiss the suggestion to remove this email
   from Focus. Nothing moves while you decide. **⌘Z** undoes the last approved filing change.
4. **Turn Off** in Accounts stops requests, clears pending suggestions and removes the saved key.
   Approved choices stay on this Mac. Unreviewed suggestions last for the current session.

Press **⇧⌘A** to open suggestions for the email in the row preview. If **Ask Delight** is highlighted,
press **Return** to send the request. The menu stays open while Delight checks and shows the result
as soon as it’s ready. Opening the menu during a request shows its progress without sending another.

Suggestions start with nothing selected. Use **↑** or **↓** to choose an action and **Return** to
apply it. You can review both suggestions in either order, even if the list moves. For example,
press **↓ Return** to approve Shopping, then **↑ Return** to dismiss the suggestion to remove the
email from Focus.

**Esc** closes the menu and keeps any choice you’ve made. If you’re still waiting, the request
continues in the background. Look for the result on the email or press **⇧⌘A** to return to it.
For a different email in the conversation, right-click its header and choose **Ask Delight**. Review its
suggestions under that header. In narrow readers, **Approve** and **Dismiss** move below each
suggestion. Both buttons highlight when pressed. To cancel a click, drag off the button before
you release it. If you resize while using Tab, focus stays on the same action.

See [how Delight suggests changes](docs/focus.md#how-delight-suggests-changes) for eligibility, failures
and the limits of this trial.

## Try Focus with sample mail

Run `scripts/run.sh --focus-lab` to build and open `.local/Focus Lab.app`. Add `--build-only`
to build it for later, then double-click the app to open it. For a debug build, run
`swift run Delight --focus-lab` from the repository root. Both builds use `.local/focus-lab.sqlite`
for sample mail and leave your accounts and drafts alone. Run one copy of Focus Lab at a time.

Focus Lab uses a local sample sorter with scripted messages. It never calls Jev. Each Space
remembers its corrections, categories and rules independently. **Reset…** restores the selected
Space’s original samples. **Undo** (⌘Z) reverses one edit. Focus is the only list to clear.
All Mail includes settled conversations and messages without a category.

1. Open **Jobs** in Work. The interview and weekly digest come from the same address. Only the
   interview starts in Focus. Add the digest to Focus, then choose **Add Mail → Job digest** to
   see the correction affect the next example. **Settle** finishes a conversation without teaching
   the sorter. The conversation stays in All Mail.
2. Compare **Receipts** and **Travel**. Each opens a different message in the same flight
   conversation. Change a category in the reader or choose **Always…** to make a rule for future
   mail. **Decision details** shows how the selected message reached its current state.
3. Choose **Simulate Outage**, then **Resume Sorting**. The affected mail stays in Focus. Choose
   **Review**, then **Add Mail → Urgent Reply to This Conversation**. That conversation drops out
   of the cleanup list and stays in Focus. Remove the remaining suggestions, then try Undo.

Run `DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -c release --filter FocusPerformanceTests` to exercise
individual arrivals, a burst, an outage, recovery and a timeout. The report in
`.local/focus-performance.json` measures the local queue and database with synthetic responses.
See [Focus decisions and testing](docs/focus.md) for the timing targets and limits of this trial.

## Try the inbox

With Xcode 26.3 selected, run `scripts/run.sh`. It builds an optimized, locally signed app, installs it
as `/Applications/Delight.app` and opens it. Each later run replaces that copy. Use
`scripts/run.sh --build-only` to update the app without opening a window. If Delight is running, quit
and reopen it to use the new build. Run `swift run Delight` for a debug build, which leaves the
installed app alone.

Delight’s handwritten D uses Light in light mode and Ink in dark mode. The running Dock icon
updates when you change appearance. On macOS 15, Finder always shows Light, as does the Dock when Delight is closed.

Only the main checkout installs to Applications. Git worktrees build `.local/Delight.app` instead.
The installed app still keeps its sample mail files in this checkout’s `.local/`.

The script signs with your Apple Development certificate, so choosing **Always Allow** in a Keychain
prompt lasts across rebuilds. Without a certificate, or with `swift run`, Keychain can ask again after
each build. To create one, open Xcode Settings, then Accounts, then Manage Certificates.

Quit an older build first and run one copy at a time. Check the running revision in the Delight
menu. For this walkthrough, choose **Use Sample Mail** in Accounts and use sample text and files
only. Local mail storage is unencrypted. The first successful save
converts older draft JSON into an index at `.local/sample-drafts.json` and separate draft and
attachment files under `.local/sample-drafts.json.files/`. Keep both together. Older builds
cannot read this format. Attachment imports and automatic saves run in the background.
Send and Send Later require a recipient in To and some message text, even with an attachment.
Hover over either disabled action to see what’s missing or whether a file is still loading.

Filing persists per Space. Selection and undo history last until you quit. Each draft keeps its own body text undo
history when you fold it or switch Spaces. Clicking the selected conversation folds a new message.
Switch Spaces while you’re writing and each draft comes back with the same field and selection. You can
type as soon as you press ⌘1 or ⌘2. If you switch with Search active, typing goes to Search. Press Escape to
continue editing your draft. Clicking a different field as you return puts the next letter there.

Hover over a shortened From address to see the full sender. Sample drafts say **Simulation**.
Connected preview accounts can’t send mail. On a real account with delivery paused,
**Enable Sending…** opens Accounts at that address’s sending checkbox. You choose whether to turn it
on. You can keep writing while delivery is paused. To review account settings at any time, click
**Gmail** or **iCloud** beside the draft’s discard button.

Choose Command guide at the bottom of the sidebar or press ⌘/ to see all shortcuts.
Ari’s Work thread has six earlier messages. Click their count to scan previews, click a
sender to read one message, or choose **Expand All**. With Keyboard navigation on, use Tab to
move the focus ring between the count and **Expand All**, then press Space to use the focused
button. After you expand the conversation, the same button reads **Collapse All**. Press Space
again to return to previews. Click the count to hide them. The latest message stays open.

1. In Work, try ⌥⌘Z for Zen Mode on Ari’s thread. Press ⇧⌘R to reply to everyone. Type a line, move
   the caret into the middle and press Escape to fold the draft.
2. Press ⌘2 to switch to Personal, then E to settle the only thread. Check the Focus heading and
   press ⌘Z to bring the conversation back.
3. Press ⌘1 and ⌘R. Check the From address and type another word at the restored caret.
4. Press ⇧⌘S and select “Simulate scheduling failure”. Check that you can keep typing. Retry
   and choose a time. Find the message in Outbox and try a different time or **Undo send**.
5. Try ⌘N. Tab from To through Subject into the body. Fold the draft and reopen it from Drafts
   in the sidebar or by searching for “Draft” in ⌘K. Try this again after quitting and reopening.
6. In Work’s Focus list try V, then select Projects. Undo it. Press ⇧⌘L to try 10,000 threads,
   wait for the count to update, scroll down, switch Spaces and come back. Press ⇧⌘L again to restore the smaller sample.

| Key | Action |
| --- | --- |
| J / K | Next or previous thread, including while reading |
| ↓ / ↑ | Move through the list or palette, or scroll in Zen Mode |
| ⌥⌘Z | Toggle Zen Mode for reading or writing |
| ⌘J | Jump to a section by name |
| Control-Tab / Control-Shift-Tab | Cycle forward or backward through the current Space’s mailboxes |
| Escape | Go back a palette step, close the palette or a focused search, fold a draft or leave Zen Mode |
| ⌘1 / ⌘2 | Switch to Work or Personal |
| ⌘, | Open Accounts |
| ⌥⌘R | Refresh the current connected inbox |
| ⌘N | Start a new message from this Space |
| ⌘R / ⇧⌘R | Reply or resume a reply / Reply All when there are other recipients |
| E / V | Settle in Focus / Change the conversation’s category |
| ⇧⌘F | Add or remove the email shown in the row preview from Focus |
| ⇧⌘A | Ask Delight or review suggestions for the email in the row preview |
| ⌘Z | Undo text edits while writing or undo a Focus, category, rule or filing change in this Space |
| ⌘Return | Confirm the checked removals in Focus setup. In the composer, queue Send |
| ⌥⌘U | Undo send during the countdown in the current Space |
| ⇧⌘S | Queue Send Later on this Mac. Sample accounts can simulate a failure |
| ⌘/ | Open the command guide from any section |
| ⌘K | Find a command, then run it with Return |
| ⇧⌘D | Switch between one and two preview lines |
| ⌥⌘S | Toggle the sidebar, or leave Zen Mode and show it |
| ⇧⌘L | Switch between the curated inbox and 10,000 generated threads |

Drafts, Outbox and Reminders are separate sections in each Space. Open one from the
sidebar or ⌘J, cycle with Control-Tab, and use J/K or the arrows to move through the list.
Press Return on a draft to resume writing. Outbox shows queued messages and delivery controls.
Reminders shows snoozes and follow-ups with actions to reschedule, dismiss or cancel.

The selected row in the inbox, Drafts, Outbox and Reminders uses your Mac’s accent color,
including Graphite, while the list has focus. The list stays the same shade as you move the
window across different desktop backgrounds.
Text is white, or black on a light accent such as yellow. The fill changes to the inactive gray when
you move to a reply or another window. Turn on **Increase Contrast** or **Differentiate Without
Color** in System Settings to outline the selected row. The outline stays visible while you write.

Selection displays a thread immediately. Return confirms a palette choice or inserts a new line while
writing. Click the section name above the list to jump with the pointer. Its chevron and the row
spacing control stay visible even when you hide the sidebar or narrow the list. Hover over a
shortened section or category name to read it in full.

When you open New Message, you can type in To right away or press Tab to start the subject.
The toolbar button, File menu and ⌘N all follow the same keyboard order.

Press **⌘F** or click Search and start typing or paste with ⌘V to search the current section.
While Search has focus, ⌘Return leaves any open draft unsent. A spinner replaces the magnifying glass if the
search takes a moment. Press Return to leave the field and keep the results. A reply stays
open while its conversation stays selected. Press Escape in the search field to clear the
query and close search. If you were writing, you can continue in the same field with the
same selection, even if the search found no messages.
Press Escape again to fold the reply.

When a search finds nothing, the reader says “No matches”. A new message takes the reader’s place,
so the list shows that text while you write. It does the same when Focus is clear or a section is empty.

V, E, J and K act immediately in the list or reader. In ⌘K, type a letter to put its command
first, then press Return to run it. For example, V followed by Return opens the category picker.
E followed by Return settles the conversation. Searching for “archive” also finds Settle.
Keep typing for a longer search. In the composer these letters always enter text. ⌘V pastes
and ⌘Z undoes edits in a text field.

Send & Settle moves the replied-to Focus thread to Settled and selects its neighbor. Undo settle
restores the conversation and leaves the send alone. New messages, scheduled drafts and
replies outside Focus leave the list unchanged. Settled is local to each Space.

Unread, Conversations and Newsletters filter Focus. Find them and Settled under Filters or ⌘J.
Opening a conversation clears its unread dot. A new unread reply from someone else brings it back.
The conversation in the reader when you launch or settle clears after a second. Conversations you open under Unread stay
listed until you leave that filter. Delight remembers what you’ve opened on this Mac only.
It never marks mail as read at Gmail or iCloud, so other mail apps still show it as unread.
The reader keeps your place when you open or fold a reply, switch Spaces, enter or leave Zen Mode,
or undo a send. Earlier messages stay expanded, even when Undo Send takes you from All Mail to Focus.
Images you’ve loaded in earlier messages stay loaded when you enter or leave Zen Mode, even if you’ve scrolled past them.
When you return to a Space, the reply stays at the same height even if the subject wraps.
When text wraps at a different width, Delight keeps a nearby paragraph in place where it fits.
In Zen Mode, scroll with the arrow keys, Space or Page Down. Home returns to the subject.
Drag the divider to set the list’s width. The list keeps that width when you leave Zen Mode, however long you
stay, and when you hide the sidebar, switch accounts or resize the window. If a narrow window squeezes the list,
it returns to your width when there’s room again.
Press ⌘K and start typing immediately. If no commands match, the palette shows one centered
message. Clear the filter to return to the top of the list. Closing the palette returns focus
to the previous view when it’s still available.

With Keyboard navigation enabled in macOS, use Tab and Shift-Tab to move between the sidebar,
the list toolbar and the reader. The sidebar scrolls the focused category into view. When
you edit a category, the emoji picker starts at its current symbol. At the top of the list,
the focus ring surrounds the section title and leaves the count clear.

In HTML mail, Tab skips hidden previews and empty links. It brings each visible link into view,
even inside a scrolling table or below the last line of text. The outline follows the link
as you resize the window or switch appearances. Its contrasting edges help it stand out
against the sender’s colors. A long link gets one outline. In Zen Mode, the reader’s own
focus ring sits outside the scrolling text.

## Reading HTML mail

Open **Field Notes** in Work to try a newsletter. Resize the reader or enter Zen Mode.
The body fits the reading column and scrolls with the rest of the conversation. In connected
mail, Delight keeps supported formatting, tables, links and inline images from the sender’s
HTML. Web links open in your default browser. Email links open your default mail app.

The inbox and reader toolbars share one background color. Messages without custom colors
blend into the reader in both appearances. In Dark Mode, Delight uses the sender’s dark
design when it can show it in full. Even a colored illustration can give a newsletter like
**Field Notes** a light background. If the words reach the edge of the page, Delight extends
that background into the margin so the text keeps its line breaks.

Some older messages specify a page color but have lost their text color. Delight checks
the background behind the words and uses light or dark text where needed. A white panel
inside a dark newsletter can still have dark text.

Use Tab and Shift-Tab to move between visible links. On a button with generous padding,
the focus outline can move inward to leave room for nearby text. Delight keeps the
sender’s link colors and adjusts the default blue for links on solid backgrounds.

Delight leaves hidden previews out of the links it offers to VoiceOver. When resizing the
window, switching appearances or loading a picture reveals a link, it becomes available again.
If a picture can’t load, its link stays available under its label or alternative text.
When a focused link disappears, Tab continues from the same place. Pressing Return or
clicking the empty space no longer opens the link.

Images included with the message can display offline. To fetch images from the web, choose
**Load Remote Images** on that message. This contacts image hosts directly and can tell the
sender your IP address and when you opened the message. It gives no permission to other
messages, even in the same conversation. Delight never requests images it recognizes as
trackers. Sender scripts, interactive forms and external style sheets stay disabled. Delight accepts direct HTTPS image URLs and skips redirects. It shows
the first frame of supported animations. If none of the remote images load, choose **Try Again**.

After upgrading, refresh the connected inbox with ⌥⌘R. Older cached copies may have already
lost their formatting. The new cache stores the latest message only once. Earlier builds
can’t read the updated inbox snapshot. See [Reading HTML mail in Delight](docs/html-reader.md)
for the design, privacy decisions and test cases.

## Control remote images and tracking links

A small shield under the time marks messages with remote images Delight could load or block.
Click it to see their status and to change the setting for that account. **Accounts** has the same settings.

- **Ask Each Time** is the default. Remote images wait until you choose **Load Remote Images**.
- **Never Load** removes the button and makes no remote image requests.
- **Remove tracking from links you open** is on by default. It drops known campaign fields such as
  `utm_source`. It leaves links alone when they look like sign-in, signed or unsubscribe links.

**Load Privately** is available in the development preview. It fetches images after mail
arrives. The sender sees the gateway’s IP address. Opening the message reads the local cache
and makes no image requests. A unique image URL can still tell a sender which copy arrived.
Normal builds have no relay. To try the preview with synthetic mail and a relay on this Mac, run

```sh
scripts/run.sh --privacy
```

This opens **Delight Privacy Preview**, which keeps its accounts, settings and files apart from
Delight’s and can’t send mail. The first build downloads Apple’s Swift packages.
[Private reading](docs/private-reading.md) has a walkthrough, what each party learns and what still leaks.
[Choosing a relay and gateway](docs/relay-infrastructure.md) covers what a real service needs.
The [image gateway](Services/ImageGateway/README.md) is a first version of the server side. It has only
fetched synthetic test images, on this Mac. It isn’t hosted anywhere and doesn’t change the app.

## Motion

When you settle, move or snooze a conversation, the rows below it close the gap. Undo makes
room for the conversation again. You can click a row or open its menu while it’s moving.
If you move the selection or press Undo again, the first Undo finishes immediately.
The same motion follows a category or Focus change that removes a row. Clear the last
conversation in unfiltered Focus and the checkmark bounces once. Undo brings the
conversation straight back.

The command palette and toasts ease into place. When you open a reply, the message
keeps its line breaks even if macOS adds a scroll bar. In a short window, the editor
leaves room for the message, including when the subject wraps. Adding recipients or
attachments can leave less space for the conversation. In a taller window, attachments
sit below the full editor. Scroll the reader to see more, or press Escape
to fold the reply to a single line. Reopen it and your cursor returns to where you left it.

Showing up to six collapsed messages fades in their headers. Expand one and its arrow
turns as the message opens. If you’re watching
**Asking Delight…** in the reader, the answer fades in.

You can type as soon as you open the palette, search, a new message or a reply. Close the
palette and you can pick up where you left off in a draft or search field. Holding ⌘K or
Escape acts once. Navigation, search, sync, Expand All and closing the palette are immediate.
Filing skips the animation in Zen Mode or when the list has to scroll. Turn on Reduce Motion
in macOS to skip the animations.

## In-app notifications

Toasts appear at the bottom center of the window, including while writing and in Zen Mode.
Switch threads by clicking a row or using J, K or the arrows. Undo settle stays available
for the rest of its original five seconds. During the Send & Settle countdown, **Undo settle**
on the left restores the conversation and leaves the message queued. **Undo send** on the
right restores the draft. The Undo and Dismiss buttons highlight while you hold the mouse
button down. Drag away before releasing to cancel the click.

The seconds tick without animation. Both Undo buttons stay put as the countdown goes from
10 seconds to 9. When the countdown ends, the toast narrows around the remaining controls
and the new status fades in. Connected accounts show **Sending…**
while the message goes out. You can’t undo that send at this point, but Undo settle still
works. Toasts fade when they time out and close immediately when you dismiss them.

Errors stay until dismissed or replaced. They show a red symbol beside the message, as do errors in
Accounts, Rules and image settings. After a filing toast closes, ⌘Z still undoes the
last filing when you’re browsing mail. The Edit menu and ⌘K name the available action,
such as **Undo settle**. While you’re editing text, ⌘Z undoes the text edit.

## Test delivery with sample mail

Choose **Use Sample Mail** in Accounts and check for **Simulation** in the composer.
Use synthetic files and text only. The paperclip adds up to 5 MB in total. Click a file to remove it.
The message body uses macOS spell checking. Drafts, attachments and local delivery records are
unencrypted in the ignored development directory. Use one running copy of Delight.

Press ⌘Return in the composer to queue a message. **Message → Undo Send Delay** offers 5, 10,
20 or 30 seconds. The default is 10 seconds. The countdown stays visible as you navigate
within the sending Space. Press ⌥⌘U or choose **Undo send** in ⌘K or the Message menu.
If several countdowns are running, choose the message by recipient or subject and press
Return. Manage Send Later messages separately in Outbox. **Undo send** restores
the draft, its insertion point and its source conversation unless you’ve moved the thread elsewhere.
**Undo settle** only changes filing.
Outbox keeps pending messages across restarts. Keep the window open for the local simulation.
A failed send can return to drafts. Check delivery resolves a lost acknowledgment against the
isolated recipient’s receipt before any retry. Tests inject both failures.

Settle moves a thread out of Focus into Settled in the sample mailbox. All messages stay
in the cache. Use the reader’s ellipsis menu to simulate blocking a sender or unsubscribing
from a newsletter. Both hide that sender’s messages from Focus in this Space. Reverse the rule under Hidden senders in the sidebar.
These actions never contact a mailing list or a live account.

## Try timing

- In ⌘K or the reader’s ellipsis menu, choose Snooze or Remind me to follow up. Pick one
  hour or 9 AM tomorrow in the local time zone. Snooze hides a thread from Focus until
  it’s due. A follow-up leaves it where it is, even if you move it to Settled.
- Use Reminders in the sidebar to change the time or cancel. When a reminder is due,
  the sidebar shows a count. Open the conversation from Reminders or dismiss it.
  A reminder won’t switch Spaces or interrupt a draft.
- In a draft, press ⇧⌘S and pick a time. The message stays queued on this Mac. Reschedule
  or cancel in Outbox. **Undo send** puts the message back in the editor. Send Later leaves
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
text encodings, HTML alternatives, nested messages and embedded images.
The CLI only accesses sample mail. [Connected mail](docs/accounts.md) uses separate storage in the Mac app.

## Product direction

Start with the [interaction and design brief](docs/product-direction.md) for UI decisions.
Use Linear as the starting point for layout and hierarchy. Keep the visual design native to macOS
while we test how the app feels to use.

The [SwiftUI design system guide](docs/design-system.md) shows how to divide presentation work
between the theme, reusable components and screens. It follows a density change into AppKit.
In the design playground, custom palettes use a more opaque background behind commands and
notifications to keep actions readable over light and dark mail.

The [delivery plan](docs/delivery-plan.md) defines what to build first, what to demonstrate
and where to pause for product decisions.

## Development checks

The [performance review](docs/performance-review.md) covers draft storage, delivery,
search, command filtering and window layout with synthetic mail.

Use Xcode 26.3 with its bundled swift-format and install SwiftLint with `brew install swiftlint`.
CI uses SwiftLint 0.65.1. Run these commands from the repository root.

| Command | What it does |
| --- | --- |
| `scripts/check.sh` | Check scripts, formatting and lint, then build and run every test. Tests run in several processes. Within each process, tests that open windows run in sequence so they can share the macOS event loop. |
| `scripts/check.sh test <filter>...` | Build and run only the matching tests, such as `RowMoveTests`. Use this while editing. |
| `scripts/queue.sh <command>` | Run another heavy command, such as `swift build -c release`, when its turn comes. |
| `DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -c release --filter MailPerformanceTests` | Measure storage, search, command filtering and window updates in isolation. Read the timings in `.local/performance.json`. |
| `DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -c release --filter RulePerformanceTests` | Refresh two synthetic accounts together and measure local sorting through Focus list layout. Read the timings in `.local/rule-performance.json`. |
| `DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -c release --filter HTMLPerformanceTests` | Measure synthetic mail import and WebKit layout in a hidden window. Read the timings in `.local/html-performance.json`. |
| `scripts/check.sh hotkeys` | Exercise app shortcuts in a hidden macOS window. |
| `scripts/check.sh test RowMoveTests` | Check row motion, selection and scrolling during filing and Undo in a transparent macOS window. |
| `scripts/check.sh test ZenLayoutTests` | Check that the list and reader return to the same widths after a long stay in Zen Mode, a narrow window, a hidden sidebar or an account switch. |
| `scripts/check.sh test ReadingPlaceTests` | Check that plain text and HTML stay in place as the window resizes, a reply opens or folds, and you switch Spaces or toggle Zen Mode. The full check runs these tests in a separate process. |
| `scripts/check.sh test MailCoreTests` | Run only the headless core tests. |
| `scripts/check.sh --no-build` | Run the fast checks. The Git pre-commit hook uses the equivalent `--lint-only` option. |
| `scripts/swift-style.sh format` | Format the package manifest and Swift files in Sources and Tests. |
| `scripts/check.sh privacy` | Format-check, lint and test the separate Privacy Lab package. CI runs it as its own job. The default check skips it. |
| `scripts/privacy-lab.sh app-demo` | Run private images through the app’s own sync and reader in a hidden window. Read the requests in `.local/private-reading/app-report.json`. |
| `scripts/privacy-lab.sh demo` | Run the relay, gateway, sender and reader as separate processes and check what each one learns. |
| `scripts/image-gateway.sh rehearse` | Run the Go image gateway with the preview’s own client, then replay, overload, kill and restart it. Needs Go. Read `.local/image-gateway/host/report.json`. |
| `scripts/image-gateway.sh rehearse --linux` | Run the gateway in local Linux containers. Set `IMAGE_GATEWAY_HOST_ADDRESS` to the [verified loopback mapping](Services/ImageGateway/README.md#rehearse-in-linux-containers) for this Docker setup. |
| `scripts/check.sh gateway` | Format-check, vet and test the image gateway, and build it for Linux. The default check skips it. |
| `scripts/run.sh --privacy --build-only` | Build Delight Privacy Preview without opening it. |
| `scripts/check.sh analyze` | Build from scratch and check for unused declarations and imports. It takes several minutes and three cores, so leave it to CI unless you’re reproducing a failure. |
| `scripts/privacy-lab.sh analyze` | Check the Privacy Lab package for unused code, on a clean build. |
| `scripts/check.sh swift build analyze` | Run the app’s pull request job locally. |
| `scripts/check.sh privacy && scripts/privacy-lab.sh analyze && scripts/image-gateway.sh rehearse` | Run the Privacy Lab’s pull request job locally. |

On GitHub, the macOS jobs skip draft pull requests and start when one is marked ready for review. After
that, each push runs them again. The Linux gateway job runs on drafts too.

Builds and tests take turns across every worktree on the same Mac. A waiting command reports who has
the turn, then sleeps on the file lock using the Python 3 bundled with Xcode. The turn ends when
the owner and its children close the lock. Each build runs up to four jobs at a time, although the
compiler can briefly start more. `scripts/check.sh` runs up to seven groups of tests at once. The
longer groups, including `scripts/check.sh hotkeys`, run in sequential batches. Each batch gets a
fresh process and a ten-minute limit. If a process stalls, the script stops it and prints where it
was stuck. Find the group and batch logs in `.local/logs/test-*.log`.

To run the fast checks before each commit, enable the hook in `.githooks/` once per clone:

```sh
git config core.hooksPath .githooks
```

The setting covers every worktree of that clone whose branch contains `.githooks/`. The hook blocks
a commit when the checks fail or when a staged file has later unstaged edits. Git skips it when
a rebase replays commits or a merge has no conflicts. CI still checks those. Turn it off with
`git config --unset core.hooksPath`.

The build treats compiler warnings as errors. Both the default check and CI include the shortcut suite.
It mounts the real SwiftUI window content without showing it, sends AppKit key events through
the app’s local monitor, and inserts sample text via the editor. The suite uses an in-memory draft
library. It requires macOS with a window server and needs no Accessibility or screen recording
permissions. System-wide shortcut conflicts and physical keyboard layouts need a separate check.
Build logs go under `.local/logs/`. No account or mail credentials are needed.

For a command-line executable, put top-level startup code in `main.swift`.
SwiftLint 0.65.1 can flag an explicit `@main` type’s `static func main()` as unused during analysis.
