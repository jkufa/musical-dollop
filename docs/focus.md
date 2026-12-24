# Focus decisions and testing

## Main window

[Delight](../README.md#focus-and-all-mail-in-delight) has one Focus list per account. All Mail
shows the account’s local cache. Reading and settling are neutral. A correction changes one message.
The category belongs to the conversation, even after settling or receiving a new reply. For example,
a booking confirmation and a schedule change can share Travel while only the schedule change
appears in Focus. Older Projects and Receipts labels appear as Projects and Shopping.

Focus previews the most recent qualifying email. The row shows a count when there are newer
replies. The reader keeps the full conversation available. Reply and Reply All use the latest
message by default. Right-click an earlier header to target that message explicitly.

### What happens when mail arrives during a reply?

Settle records the messages available in the window. A refresh can reach the disk before
the window shows it. On refresh, deferred display and restart, Delight checks for new incoming
messages against that saved set. It uses iCloud’s message sequence when available to distinguish
older history from new replies, even if the sender’s clock is off. A correction can restore
one older message while its siblings stay settled.

Send & Settle records which delivery made the change. If you cancel a send, Delight restores
the prior filing only if that delivery still owns it. A later queued reply also remembers
what to restore if you cancel it next. Explicit filing changes take precedence.

For older installations, Delight takes the previous cache as the starting point. A legacy
filing without a saved message list or a previous cache uses the first available page. In that
case Delight cannot tell which arrivals came after the original filing.

### How Delight suggests changes

The main window stores choices in local SQLite records scoped to the account and Space.
A damaged record leaves its mail visible and cannot overwrite other conversations’ choices.
[Turn on suggestions for a connected account](../README.md#review-delight-suggestions) to use Jev.
The reader shows the proposed category’s emoji and color under **Delight suggests**.
The account setting authorizes sending message content. Approval authorizes a particular filing change.

1. Delight shows incoming mail immediately. [Local checks](../Sources/MailCore/Focus/MailSuggestion.swift)
   respect sender blocks, Settle, snoozes, reminders and your previous choices. A category or an
   explicit choice of Uncategorized protects the conversation topic. A manual Focus choice protects
   that message. Neither choice decides the other.
2. During refresh, Delight compares arrivals with the previous cache and the account’s consent date.
   It checks provider Inbox membership, message dates and iCloud sequence numbers when available.
   It skips outgoing mail, unknown authorship, placeholders and text it can’t process safely.
   Missing dates or a skewed clock can cause an arrival to be skipped. You can ask manually about
   eligible cached mail. Only the latest email can suggest a category for the conversation.
3. The [adapter](../Sources/MailCore/Focus/JevClassifier.swift) asks about attention and, when a
   category is open, topic in one [System One request](https://docs.typesafe.ai/api/system-one).
   This trial supplies the message’s own subject and readable text plus eligible category names.
   It supplies no separate thread history or examples. A score of 0.2 or below can propose removing
   this email from Focus. This threshold is provisional. A high or uncertain score leaves it visible.
4. [Review](../Sources/MailApp/Focus/JevActions.swift) rechecks the target, content and filing before
   applying a choice. Each approval follows the existing local filing and Undo path. An earlier email
   can keep a conversation in Focus. Dismissing a suggestion changes nothing about future messages.
   Unreviewed suggestions live in memory. Relaunching, replacing the key or turning off suggestions clears them.

The toolbar’s sparkles button asks about the email shown in the row preview, then scrolls the reader to
that email’s header. It appears only while suggestions are on for the account.

**⌘⇧A** opens the [suggestions menu](../Sources/MailApp/Focus/SuggestionCommands.swift) for the email
shown in the row preview. The menu shows the sender, subject and time so you can check which email
you’re acting on. Opening it never requests a suggestion. Press **Return** on **Ask Delight** to
request one. The menu displays progress and then the result in place. **Esc** lets you keep reading
while the request finishes. Reopening the menu for the same email joins a request in progress.
An answer that arrives after you leave never reopens the menu.

Suggestions and retries start with nothing selected. Each approval or dismissal takes effect
immediately. If there’s a second decision, the menu stays on the original email, even when removing
that email from Focus advances the list. **Esc** leaves that suggestion pending. The menu rechecks
consent, selection and the original proposal before each action.

The [request queue](../Sources/MailApp/Focus/JevReview.swift) runs up to four calls per account.
A service failure leaves the mail alone and stops queued automatic requests. Check Accounts for the
error. Ask about an individual message to retry. Authentication or credit failures pause automatic
requests for the session until a successful manual request or key replacement. No automatic backlog
retry runs. The [workflow tests](../Tests/MailAppTests/JevWorkflowTests.swift) use synthetic mail and
an injected classifier. The [adapter tests](../Tests/MailCoreTests/JevClassifierTests.swift) mock HTTP.
Real provider accuracy, latency and account-specific data retention remain unverified.

## Separate sample experiment

[Focus Lab](../README.md#try-focus-with-sample-mail) uses synthetic mail. Its separate app entry
point bypasses account setup, draft loading and sync. Work and Personal each own one sample
inbox in `.local/focus-lab.sqlite`. Run one instance at a time. The database holds unencrypted
sample text, rules and corrections. Keep real mail out of it.

### Which messages belong in Focus Lab?

Only Focus has a queue to clear. This earlier experiment assigns categories per message. Any message can
qualify for Focus. For example, the receipt for a flight and its schedule change share a
conversation. Receipts opens the receipt, Travel opens the change and Focus opens the change.
The conversation stays in Focus while any message in it still needs attention.

| Action | Effect now | Effect on future messages in this Space |
| --- | --- | --- |
| Settle | Finish the messages shown in this conversation. A new reply qualifies independently. | None |
| Add to Focus, Remove from Focus or Keep in Focus | Correct the selected message. Other messages can keep the conversation visible. | Remember the most recent correction for this sender and message type. |
| Change category | Change only the selected message’s category. | Remember that category for this sender and type. Choosing Uncategorized clears the category example. |
| Always… | Save a rule. Earlier messages stay put. | Apply the rule to a sender or to one kind of mail from that sender. |
| Trigger Due Reminder | Bring that message back to Focus. | None |
| Remove suggestions or Dismiss | Accept or decline recovery cleanup. All Mail retains every message. | None |

The [policy](../Sources/MailCore/Focus/FocusPolicy.swift) resolves rules separately for each
decision. A type-specific rule wins over a sender rule. Among equally specific matches the latest
rule for that field wins. A correction can override the current message. An explicit rule still
wins on the next matching arrival.

The [sample sorter](../Sources/MailApp/FocusLab/FocusSamples.swift) uses scripted message types
and scores. It applies matching corrections directly. Real mail won’t arrive with these labels.
The prototype only suppresses unruled mail at an importance score of 0.2 or below. That cutoff
has no live calibration. Uncertainty, missing content and failures keep mail visible unless an
explicit rule excludes it.

## What happens when sorting fails?

[FocusRunner](../Sources/MailCore/Focus/FocusRunner.swift) saves pending mail before calling a
classifier. Reopening the lab turns interrupted work into visible fallback mail. During a simulated
outage, **Resume Sorting** starts a recheck. A low score can suggest cleanup. It can’t silently
remove something already shown. The [inbox](../Sources/MailCore/Focus/FocusInbox.swift) checks
the Space, message IDs and revisions again when applying a cleanup. An edit, reminder or reply
can invalidate the suggestion. A later Undo preserves newer arrivals.

**Decision details** explains each selection. The runner also keeps a bounded, in-memory list of
diagnostics with outcome, phase, timing and failure codes. Those records omit addresses, message
identifiers, text, credentials and raw errors.

## What would prove this works?

The [release benchmark](../Tests/MailCoreTests/FocusPerformanceTests.swift) counts from ingestion
through queueing and local persistence. The healthy cases use a 10 ms fake classifier. The targets
are a usable Focus decision for 95% of arrivals within one second and 99% within two seconds.
Missing decisions, errors and fallback count as misses. The failure cases check for visibility
by five seconds. Recovery separately checks that all 80 messages stay visible while the sorter
rechecks them and offers cleanup. This test excludes sync, real inference and rendering.

The benchmark measures the sample runner. Measure the connected flow separately from discovery
through display, including interruptions, large messages and concurrent Spaces. Track missing sync
data separately from classification errors. Before considering automatic filing, ask the tester to
label a separate sample before revealing suggestions. Include messages the model would hide.
Review every missed must-see message and its consequences, then measure unnecessary interruptions
and how often someone still checks All Mail because they don’t trust Focus.
