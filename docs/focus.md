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

### What matters to you?

[Setup](../README.md#choose-what-matters-to-you) draws examples from each connected account’s
last 30 days of cached mail. The [sampler](../Sources/MailCore/Rules/MailSamples.swift) groups
similar subjects, looks for repeated mail and varies senders. It can show LinkedIn job digests,
direct messages and application updates separately even when they share a sender. If the local
cache has no eligible mail, return to Accounts after a later refresh. Each account starts
selected. Turning one off and saving leaves its existing preferences in effect and keeps
it unchecked next time.

New examples start checked. **Save** records a Focus preference for the type shown below each
example. For LinkedIn, setup recognizes job digests and routine notifications from known
senders. Unchecking application updates can skip a notice that someone viewed your application.
Personal follow-ups, offers and requests to schedule a call should still reach Focus. The local
rules check the sender and subject, so they can’t detect a request made only in the message body.
For other senders a preference matches that address and subject together. A recurring
order with a different number in its subject may still reach Focus. For a broader match, make
a rule using the words that recur. Skipping setup, reading and settling leave preferences alone.

The [review](../Sources/MailCore/Rules/FocusCleanup.swift) lists recent emails still in Focus
that match an exclusion. It leaves out manual corrections, reminders and mail that has
already been settled or snoozed. Return saves preferences. Confirming with **⌘Return** or the
removal button removes only checked messages. Unchecked messages are remembered as individual
exceptions, including in an account where you kept every email. **Keep All** closes the review
without saving exceptions. A later arrival can’t join the review, and a conversation can stay
in Focus through another message. Undo restores the batch in the selected account and leaves
future preferences in place. Each account saves separately. If one fails, Delight tells you
which account was saved and you can retry. If only unchecked emails remain in the review after
a partial save, choose **Retry Saving Exceptions**.

Preferences are visible under **What matters to you** in Rules. You can change your answers in
Accounts. Editing a preference in Rules turns it into a rule with higher priority.

### Local rules

An account can have rules for both category and Focus. Category applies to the conversation.
Focus applies to each incoming email. You can choose either action or both. For example, these
choices keep the job search together without making each vacancy an item to clear.

| Match | Category | Focus |
| --- | --- | --- |
| LinkedIn job alerts and recommendations | Jobs | Skip |
| LinkedIn application updates | Jobs | Include |
| LinkedIn direct messages | Leave unchanged | Include |

These are examples you can choose. Delight starts with no automatic exclusions. A rule for job
alerts checks the sender and the kind of email, so the number of openings can change each day.
An unrecognized subject can still reach Focus. A sender block covers every email from that address.

Explicit rules take priority over setup preferences. For
[custom rules](../README.md#sort-recurring-mail), specify the full sender address. Each
subject phrase is an alternative. Use the words that repeat across messages, leaving off dates
and counts. A sender-and-subject match takes priority over a recognized type, which takes priority
over a sender alone. Longer matching phrases win, then the most recently saved rule. Delight works
out the winner separately for category and Focus.

An incoming reply gets its own Focus decision and keeps the conversation’s category. A category
you picked, including an explicit choice of Uncategorized, takes precedence. A Focus correction
protects the email you corrected. Reading and settling never create rules. A due reminder can
bring back mail a rule kept out of Focus.

Saving a rule affects future arrivals. **Also apply to this mail** adds the changes in the
preview at the time you turn it on. If more mail arrives before you save, it stays out of
that batch. Editing the conditions or actions resets the switch. The preview counts emails
for Focus and conversations for categories. Removing one message can leave another from the
same conversation in Focus. **Undo Rule Change** reverses the last rule edit and its batch
for the account selected in Rules. **⌘Z** in the mail window acts on the account shown there.
Deleting a rule stops it from sorting future mail and leaves earlier decisions in place.

The [connected mail store](../Sources/MailCore/ConnectedStore.swift) checks for arrivals before
writing the new local cache. Each account saves an [arrival boundary](../Sources/MailCore/Rules/ArrivalBoundary.swift)
across refreshes and restarts. It uses Gmail’s received time, iCloud’s mailbox sequence and up
to 2,000 recent message identifiers or fingerprints to recognize returning mail. If you make a rule
before Gmail has loaded any messages, Delight checks the rule’s creation time on subsequent
pages too. A reset of iCloud’s mailbox sequence establishes a new starting point. A message
that returns with a new sequence number after its fingerprint expires can count as new.
If a saved rule can’t be read,
Delight pauses automatic exclusions so a broader rule can’t hide an exception.

[Rules](../Sources/MailCore/Rules/MailRuleSet.swift) use the sender
address and subject. Recognized LinkedIn types cover a set of English notifications. Missing dates,
unfamiliar wording and other languages can leave a digest in Focus. You can create your own rule
for a repeating subject. Automatic filing alone doesn’t extend the account’s [sync window](accounts.md#what-stays-on-this-mac).

Local rules need no API key. If you’ve turned on suggestions, Delight can still ask about
an undecided field. It skips the request when there’s nothing left to decide. Turning off
suggestions leaves your rules and filing in place.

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

**⇧⌘A** opens the [suggestions menu](../Sources/MailApp/Focus/SuggestionCommands.swift) for the email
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

The [local rules benchmark](../Tests/MailAppTests/RulePerformanceTests.swift) sets up a Focus
preference and a category rule, then refreshes two synthetic accounts together 100 times.
Each round delivers 50 six-message Gmail conversations and
50 iCloud messages. It checks every message’s Focus status and the visible conversation counts.
Timing starts with the refresh request and ends after layout of both hidden macOS lists. It includes
message parsing, rule decisions, cache writes and UI updates. The providers return prepared mail
without network delay. Jev stays off.

The [Focus Lab benchmark](../Tests/MailCoreTests/FocusPerformanceTests.swift) counts from ingestion
through queueing and local persistence. The healthy cases use a 10 ms fake classifier. The targets
are a usable Focus decision for 95% of arrivals within one second and 99% within two seconds.
Missing decisions, errors and fallback count as misses. The failure cases check for visibility
by five seconds. Recovery separately checks that all 80 messages stay visible while the sorter
rechecks them and offers cleanup. This test excludes sync, real inference and rendering.

For a real provider trial, measure discovery through display, including network delays,
interruptions and large messages. Track missing sync data separately from classification errors.
Before considering automatic filing by a model, ask the tester to
label a separate sample before revealing suggestions. Include messages the model would hide.
Review every missed must-see message and its consequences, then measure unnecessary interruptions
and how often someone still checks All Mail because they don’t trust Focus.
