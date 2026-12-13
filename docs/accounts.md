# Try Gmail and iCloud in Delight

Quit older builds and run one copy of Delight. Open **Delight → Accounts…** (⌘,) or
choose **Connect an account…** in the sample sidebar. Connect one account at a time.
**Sending starts off for each account at every launch.** Tests use synthetic mail.
Live sign-in, unread state and delivery still need verification.

## Gmail · Work

1. In your Google Cloud project, [enable the Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com).
   Confirm the OAuth audience allows your work account. In **Google Auth Platform → Data Access**,
   check both [Gmail scopes](https://developers.google.com/workspace/gmail/api/auth/scopes).
   Delight requests `https://www.googleapis.com/auth/gmail.readonly` and
   `https://www.googleapis.com/auth/gmail.send` together, even while sending is off in the app.
2. In **Google Auth Platform → Clients**, create a [Desktop app client](https://developers.google.com/identity/protocols/oauth2/native-app).
   Download its JSON and keep it outside the repository. If you already have a desktop client
   for this project, use its JSON.
3. In Accounts, click **Choose Google Desktop client JSON…** and select the file. Sign in
   with the intended account in your browser and approve both permissions. The browser returns
   to a temporary address on this Mac (`127.0.0.1`). Return to Delight and check the address.
   If Workspace blocks consent, ask your administrator to review the client ID and both scopes.

If sign-in fails, check the message in Accounts. When Google asks you to select permissions,
approve both read and send. If the Gmail API is disabled, enable it in the project that issued
the Desktop client. If your organization blocks access, the Workspace administrator can
review that client. Delight reports the failed step without displaying raw Google responses.
For troubleshooting, share the displayed error only. Keep the JSON, browser callback URL,
tokens and passwords private.

## iCloud · Personal

1. With two-factor authentication enabled, sign in at [account.apple.com](https://account.apple.com).
   Under **Sign-In and Security → App-Specific Passwords**, [generate a password for Delight](https://support.apple.com/en-us/102654).
2. In Accounts, enter your primary `@icloud.com`, `@me.com` or `@mac.com` mailbox address
   and that app-specific password. Keep your Apple Account password out of Delight.
   Choose **Connect iCloud**. Delight uses [Apple’s IMAP and SMTP settings](https://support.apple.com/en-us/102525).

### Send from a custom domain

1. Confirm you can already send from the address in [iCloud Mail](https://www.icloud.com/mail/).
   Apple manages [custom domain addresses](https://support.apple.com/en-us/102540).
2. In **Accounts → iCloud**, choose **Add alias…**, enter one address and click **Save**.
   Delight keeps the primary login and makes this address the default for new messages and
   replies. Click **From** in a draft to choose either address. Reply All excludes both of
   your addresses when building the Cc list.
3. Check **From** before enabling sending. Test with a second mailbox and confirm which
   address arrives. If iCloud rejects the alias, Delight won’t retry with the primary address.

Delight remembers one alias per iCloud login on this Mac, including after disconnecting.
Choose **Change…** to replace it, or clear the field and save to return to the primary address.
Changing the alias pauses sending. Undo queued sends first. Outbox items keep the sender
chosen when queued, including across restarts. A draft with a removed alias needs a new
From address before you can send it.

## First checks

1. Leave sending off. Preview an unread message and confirm in webmail that it stays unread.
   Press ⌥⌘R to refresh. While the window is open, Delight also checks about every three minutes.
   With both accounts connected, switch between Work (⌘1) and Personal (⌘2). Check the From
   address in a new draft. Reopen offline and try searching the cache.
2. **Check Outbox before enabling sending.** In Accounts, turn on **Enable real sending for
   this session** for one address. Any overdue messages for that account can go out immediately.
   Switching accounts or choosing **Use Sample Mail** leaves enabled queues running.
3. Address a short test to yourself. Press ⌘Return and then ⌥⌘U during the countdown to restore
   the draft. Verify the recipient again and send once. Check receipt in webmail. Repeat for
   the other account when ready.

Keep the window open and your Mac awake and online for Send Later. After a restart, review
the queue and re-enable sending. If a send fails, you can return it to Drafts. If Outbox says
**Delivery unconfirmed**, check with the recipient or provider before composing another copy.
Delight won’t retry an uncertain send. Delight makes no separate upload to iCloud’s Sent folder.

## What stays on this Mac

- Gmail loads up to 50 recent inbox conversations with up to six messages each. iCloud loads
  up to 50 recent inbox messages. Search covers cached mail. Large messages may show only
  headers. Use webmail for older history, incoming attachments, links and original HTML.
  Outgoing attachments can total up to 5 MB.
- Settle, folder moves, sender rules, snoozes, reminders and drafts are local. Blocking or
  unsubscribing hides a sender in Delight without contacting the list or changing provider rules.
- Keychain stores the Google client credentials and refresh token or the iCloud app-specific
  password. Delight stores cached messages, drafts, attachments and delivery records **without
  app-level encryption** in separate account folders under
  `~/Library/Application Support/Delight Mail/Accounts/`.
- To disconnect, undo any queued sends in Outbox and wait for active sends to finish. Choose
  **Disconnect…** in Accounts. This removes the Keychain login and leaves local mail and drafts
  on disk. Revoke access separately in your Google or Apple account if you’re finished testing.
