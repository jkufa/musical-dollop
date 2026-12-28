# Private reading

Loading a remote image directly can tell the host your IP address and the time of the request. In private mode, Delight fetches eligible images after delivery through a relay and a gateway. Opening a message looks up the images in an encrypted cache on this Mac. A URL unique to your copy can still tell a sender that the message arrived.

**Delight has the reading side now. It has no relay.** The app blocks known trackers, cleans links, offers a strict setting and shows what happened to each message’s images. Fetching through a relay works in a development preview with made-up mail. A normal build contains no relay code or address, so it doesn’t offer **Load Privately**. [Choosing a relay and gateway](relay-infrastructure.md) covers what it would take to run one. A separate [image gateway](#the-image-gateway) that could run on a server now works with the preview on one Mac. It isn’t hosted.

## Try it

```sh
scripts/run.sh --privacy           # the real app with two synthetic accounts and a local relay
scripts/privacy-lab.sh app-demo    # the same path in a hidden window, with request counts
scripts/privacy-lab.sh demo        # separate sandboxed processes, about 2 seconds after the build
scripts/privacy-lab.sh             # the smaller Privacy Lab window
scripts/privacy-lab.sh check       # format, lint and tests
scripts/privacy-lab.sh analyze     # unused code, on a clean build
scripts/image-gateway.sh rehearse  # the preview through the Go image gateway. Needs Go
```

The first build downloads Apple’s Swift packages from GitHub. After that, everything runs without the internet. All mail is synthetic. Both demos exit with an error if a check fails, and write what every party received to `.local/private-reading/`.

`scripts/run.sh --privacy` opens **Delight Privacy Preview**. It uses the app’s own windows, sync, storage and reader. Its accounts, settings, Keychain service and files are separate from Delight’s, and it can’t send mail or reach your real accounts.

1. Open **Three walks before the light goes** in Work. The photos are blocked. Click the shield under the message’s time to see why.
2. Choose **Load Remote Images**. The **What Each Party Sees** window shows three requests arriving at the sender from your address.
3. Click the shield again and set **Remote images** to **Load Privately**. Read what it promises and choose **Turn On**. Leave **Include mail already on this Mac** off.
4. In **What Each Party Sees**, choose **Clear**, then **Deliver Mail**. Wait a few seconds without opening the new message. The relay gets four sealed requests and the sender gets its image requests from the gateway.
5. Open the new message. The photos appear and the counts don’t move.
6. Choose **Stop Relay** and **Deliver Mail**, then open the newest message. Two photos it shares with earlier mail come from the cache. The one made for that copy stays missing, and nothing goes to the sender directly. Choose **Start Relay** and refresh with ⌥⌘R after 10 seconds to see it arrive. That works because the preview knows it never sent the request. It tries twice more, 10 and then 30 seconds apart.
7. Set **Remote images** to **Never Load**. The photos disappear from the open message, and delivering more mail causes no requests.
8. Click **Read all three** in the message. The cleaned address appears in **What Each Party Sees**. The preview never opens a browser.
9. Quit and reopen. Each account keeps its own choice. Personal is still set to **Ask Each Time**.

To use another relay, pass a JSON file with `--relay FILE`. The [gateway’s export command](../Services/ImageGateway/README.md#set-up-a-staging-host) writes the two required fields. `relay` is an HTTPS URL without credentials or a fragment. HTTP is allowed only for literal `127.0.0.1` and `[::1]`. An explicit port must be in the range 1–65,535. `keyConfiguration` is the gateway’s RFC 9458 key configuration in Base64. The preview then has no direct loading at all, so it doesn’t offer **Load Remote Images**. **Stop Relay** disconnects the preview from it. A development relay doesn’t hide you from whoever runs it.

## What each setting does

You choose per account, in **Accounts** or from the shield on a message.

| | Ask Each Time | Never Load | Load Privately |
| --- | --- | --- | --- |
| Available in | Every build. The default | Every build | Builds with a relay, after you agree |
| Before you click | Nothing is requested | Nothing is requested | A relay is asked after mail arrives |
| A direct request to the sender | Only when you choose **Load Remote Images**, for that message | Never | Never. There’s no button and no fallback |
| Known trackers | Never requested | Never requested | Never requested |
| Images kept on this Mac | None | None | Encrypted. Removed at the first mail check after 30 days |

By default, **Load Privately** covers new mail from the moment you turn it on. You can also include mail already on the Mac.

Leaving **Load Privately** stops requests, removes remote images from open messages and deletes the cache and its key. If deletion fails, Delight tells you and tries again after the next mail check. Choosing **Never Load** also stops any direct load in progress.

Disconnecting stops image requests first. If the account can’t disconnect, it keeps its setting. If Delight already deleted the images, it treats mail already on the Mac as handled.

**Remove tracking from links you open** is on by default and works in every mode. [Links](#links) covers what it leaves alone.

The shield appears when Delight recognizes at least one image it could request or block. A message whose only remote images use an unsupported address, such as plain HTTP, has none. It says images “were loaded privately” when the cache has every image the message shows. If one is held back, missing or unsupported, it says so. The tracker count covers images Delight recognizes. It can’t count the ones it missed. It remembers a direct load until you quit or disconnect the account.

If a build without a relay opens an account that used **Load Privately**, the setting reads **Saved Images Only**. Saved images still appear and nothing is requested.

## How it fits into the app

| Part | Where | What it does |
| --- | --- | --- |
| Engine | [MailCore/Privacy](../Sources/MailCore/Privacy) | Tracker rules, link cleaning, scheduling, the encrypted cache and the record of which mail was handled. No UI, no networking |
| Relay interface | [ImageRelay](../Sources/MailCore/Privacy/ImageRelay.swift) | The only way out. The app supplies none |
| Account settings | [MailPrivacy](../Sources/MailApp/Privacy/MailPrivacy.swift) | One per account. Opens, erases and switches modes in order |
| Oblivious HTTP | [Labs/PrivateReading](../Labs/PrivateReading) | A separate package that depends on the app. The app never depends on it |

**Fetching follows sync.** After a successful provider refresh, Delight gives the engine the messages it received. That happens even when an open draft, the palette or a search delays showing them, and for accounts that aren’t on screen. The reader has no path to the relay. If images arrive while a message is open, they appear in place.

**Private mode records each attempt before sending.** If Delight can’t save the record, it sends nothing. After that, a dropped connection, a timeout, an error from the relay or gateway, a full disk or quitting partway all count as final. Neither a later mail check nor a restart asks again for that message, so the image stays missing unless other mail brings it in.

That follows [RFC 9458, section 6.5](https://www.rfc-editor.org/rfc/rfc9458.html#section-6.5), which rules out automatic retries unless something confirms the request wasn’t processed. A relay that saw the same request twice could learn from the repeat. The one exception is a relay client that reports it never sent the request. Then that image gets up to three more tries, at least 15 minutes, 1 hour and 6 hours apart, on later mail checks. Messages that use the same image share those tries, and newer mail starts its own once they run out. Restarting Delight doesn’t reset the count.

Delight stops waiting in two cases. One is a message that stays out of the inbox for about three days before its images are done. The other is a Mac whose clock moves back by about two days or more while an image waits for its next try. The images of a message are also settled the first time Delight handles it. If one is held back then, for example because its address contains yours, Delight never requests it for that message, even if you change your addresses later.

Three things can still cause a new request for the same address. A different message can use the same image. If the earlier request may have left your Mac and didn’t bring it back, mail Delight handles within a day goes without the image. Mail it handles later asks again. You can turn private loading off and on and include mail already here, which also covers older mail that comes back later. In **Ask Each Time**, you can choose **Load Remote Images** or **Try Again**, which goes straight to the sender.

**The cache is encrypted per account.** Images are sealed with AES-GCM under a random key in the Keychain that stays on this Mac. File names are keyed hashes, so the folder shows neither URLs nor message IDs. Everything sits in a folder named `delight-image-cache`, and removing the cache deletes only that folder. It holds up to 128 MB and 2,048 images per account for 30 days, and drops the oldest arrivals first. If the index or key is missing or damaged, Delight starts empty and treats every message dated before that moment as handled, so damage can’t repeat a request. Disconnecting an account deletes its images and key.

## Who learns what

```
Reader ──sealed──▶ Relay ──sealed──▶ Image gateway ──image request──▶ Sender
```

The reader seals each request to the gateway’s public key with Oblivious HTTP ([RFC 9458](https://www.rfc-editor.org/rfc/rfc9458)). The relay forwards bytes it can’t read. The gateway opens them, fetches the image and seals the reply.

| | Relay | Gateway | Sender | Sender in the lab’s unfiltered control |
| --- | --- | --- | --- | --- |
| Reader’s network address | learns | | | learns |
| Reader’s email address, written in a URL | | | | learns |
| Image host and URL | | learns | learns | learns |
| A URL unique to this copy | | learns | learns | learns |
| Known tracker requested | | | | learns |
| When the images were loaded by hand | | | | learns |

The lab builds the first five rows from what each process received. The last row follows from the traffic comparison below. For the final column, the lab deliberately requests every test image directly, including trackers. The normal app’s **Ask Each Time** mode still filters known trackers. Choosing **Load Remote Images** reveals your IP address and the time of that click to the remaining image hosts.

The email row covers a literal address. A sender that puts a unique URL in your copy already knows who it mailed, so the fourth row can identify you to the sender.

## What the demos check

`scripts/privacy-lab.sh app-demo` drives the app’s own window, sync, cache and reader against the local services. It covers a direct click, a clicked link, turning private loading on, two accounts, mail held back by a draft or the palette, an image arriving in an open message, a stopped relay, reopening, the strict setting and disconnecting. It compares the exact requests at each party after every step.

`scripts/privacy-lab.sh demo` isolates the parties further, using the lab’s small reader client in place of the app.

The relay, gateway, sender and reader run as separate processes. Each of the three services reports every connection when it opens and every request before it answers. A referee process compares those reports with what should have happened. It also decides when each round of fetching may start, so mail that’s opened and mail that isn’t follow the same schedule.

macOS enforces the route. `sandbox-exec` limits the reader to the relay’s port, the relay to the gateway’s port and the gateway to the sender’s port. The reader’s rule is stricter. It may only open IPv6 TCP connections to the relay’s port. macOS kills it if it tries another port or protocol, listens for connections or uses the system resolver, so a blocked attempt can’t go unnoticed. The rule covers the reader’s own sockets and lookups. It wouldn’t catch code that asked another macOS service to load something. The lab window runs unsandboxed, so rely on the headless demo for this evidence.

| Claim | Evidence | Control |
| --- | --- | --- |
| The reader only talks to the relay | It survives the whole demo | Fresh readers that try the gateway, the sender or a name lookup are killed. Outside the sandbox, the same services answer and notice the bare connections |
| Opening contacts nobody | From delivery until after a second round comes due, four early opens and five later ones add no request or connection at any party | A direct load of the same mail reaches the sender from the reader’s address |
| Reading doesn’t change the traffic | A mailbox that reads and one that never opens mail produce matching requests, sizes, headers and outcomes. The comparison leaves out the sealed date, which is rounded to the minute. Both rounds arrive within 0.3 seconds of coming due | |
| The relay can’t read requests | In every request of the run, it receives eight fixed headers outside the sealed body and nothing else. No image host, reader address or copy token appears in anything it received | The same search finds the reader’s address, the newsletter’s image host and its copy token in the direct load. A unit test plants every other value in a request and confirms the check fails |
| Known trackers stay local | The sender receives exactly the four expected images. It never gets the invisible pixel, the known open-tracking path or the image with the reader’s address | The lab’s unfiltered control requests all three |
| Failures stay closed | With the relay stopped, new images are missing and the gateway and sender hear nothing | Images fetched earlier still open |
| The totals add up | Every connection at every party is one of the requests the demo expects, or one of the referee’s own probes | |
| Never means never | Delivery and two opens cause no requests. The embedded logo still appears | |
| Replays go nowhere | The gateway refuses a request captured by the relay, with a reply of the usual size | |
| The gateway isn’t an open proxy | An unlisted host gets a refusal and no lookup | |

I checked that the demo can fail by breaking the code sixteen ways. Among others, it rejects a client that waits for an open before fetching, fetches on open, falls back to a direct load, slips in one extra request at any stage, opens a bare connection, adds a header the relay could read, or sends an opened mailbox’s round 0.6 seconds late.

Unit tests cover the published RFC 9458 example, tampering, wrong keys, cancellation, cache limits and response validation. They also fail requests in every ambiguous way, quit during one, and confirm that later syncs and a reopened cache never repeat it. One test stalls an open for up to five seconds and confirms that a scheduled round still leaves on time. Another puts the app’s real reader in a hidden window and confirms that cached images decode in WebKit without a new request.

## The image gateway

The lab’s gateway keeps its key and its memory of past requests in one process, so a restart loses both. [Services/ImageGateway](../Services/ImageGateway/README.md) is a separate Go service built to run on a server. It reads the same requests and returns the same replies, and the preview uses it through the same `--relay FILE`.

| | Lab gateway | Image gateway |
| --- | --- | --- |
| Who may connect | Any process on this Mac | A client with the relay’s listed certificate, over TLS 1.3 |
| Private key | Made at each start | A file only the service’s account can read |
| Past requests | In memory, up to 4,096 | On disk, shared by copies on one machine. They survive a crash or restart |
| Image hosts | Two, over loopback HTTP | A list of hosts, addresses and paths, over HTTPS |
| Records | Everything, for the ledger | Hourly totals |
| Stopping | Quit it | One command pauses every copy |

`scripts/image-gateway.sh rehearse` starts two copies with a stand-in relay and image hosts. The preview’s hidden window loads a new message’s three photos through them. The run then repeats every captured request, sends one request 100 times at once, kills a copy partway through a batch, tries certificates that shouldn’t work, and searches the logs and store for planted values. To run the gateway in Linux containers, [confirm the loopback mapping](../Services/ImageGateway/README.md#rehearse-in-linux-containers) before adding `--linux`.

This shows that the pieces fit and that the gateway stops repeats. **It adds no privacy yet**, because one person still runs every party. The preview reaches the stand-in relay over plain loopback HTTP. The gateway checks the relay’s client certificate. We still need to confirm how the hosted relay restricts access to Delight’s account. The [runbook](../Services/ImageGateway/README.md#before-a-networked-beta) lists the remaining work before a beta.

## Decisions

**Opening a message doesn’t schedule a fetch.** Images are queued when mail arrives and leave after a random delay. If you open the message first, you see placeholders until the round finishes. The cache evicts by arrival, never by last use. With the usual least-recently-used rule, rereading a message would change what gets fetched later. Opening a message never asks for a missing image. [Will the images be ready?](private-reading-latency.md) estimates how long the wait is.

Reading runs outside the actor that sends requests. In the first version they shared it, and opening a message with 64 long image URLs held back a due request by almost half a second. The relay could have measured that. Now an open only takes a brief lock to look up what’s cached. Sending takes the same lock for short updates to its records, before and after each round.

**The reader decides what never leaves.** Before anything is queued, the client skips images hidden by the `hidden` attribute or a common inline style such as `display:none`, images declared at two pixels or less, and paths that open-tracking services commonly use. It holds back images whose URL contains the reader’s address, a common hash or Base64 form of it, or a field such as `subscriber_id`. The reader’s addresses include the account’s own and the first 1,024 that mail was delivered to. These are local pattern matches. They miss trackers they don’t recognize, including images hidden by a stylesheet rule or a less common inline style, and they hold some harmless images.

**The relay sees uniform requests.** Each request is padded to 4,096 bytes, which is 4,151 once sealed. Each round carries four requests, with cover requests filling the gaps. Quitting, disconnecting or turning private loading off partway can cut a round short. An image whose URL is too long to fit is never queued, because dropping it later would leave a round short. The gateway answers cover traffic itself. Replies are padded to 64 KB, 256 KB, 1 MB or 4 MB and wait for the next quarter second. One round downloads about 262 KB, even for one small image. That’s the price of hiding how many images are in a round. A message with more than four still needs more rounds, so the relay can estimate how much there was to fetch.

**The gateway has no general way out.** The lab’s gateway accepts two host names, both mapped to a loopback port when it starts. It never resolves a name, follows a redirect or passes on anything the reader sent besides the host, path and query. It only accepts requests that match, byte for byte, what the client would have written. It rejects dates more than five minutes off and remembers sealed keys for that window, so a relay can’t repeat a request. Real mail needs far more hosts. That turns the gateway into a public fetcher, with the abuse controls that implies.

**No homemade cryptography.** [swift-nio-oblivious-http](https://github.com/apple/swift-nio-oblivious-http) from Apple does the sealing and binary HTTP encoding, using X25519, HKDF-SHA256 and AES-128-GCM. The code here parses the RFC’s key configuration format and picks padding sizes.

**Images still go through Delight’s own checks.** Fetched bytes pass the same type, size and pixel limits as any image in the app. [ReaderImages](../Sources/MailCore/ReaderImages.swift) takes their bytes from the cache in place of its network loader, and [ReaderHTML](../Sources/MailCore/ReaderHTML.swift) reports which images nobody is meant to see.

**The relay client stays in a separate package.** The app’s package has no dependencies, and `scripts/check.sh` fails if it gains one. That keeps the lab’s networking out of the app, and avoids a SwiftPM crash in Xcode 26.3 when `scripts/check.sh` passes `-Xcc -Werror` to a package with remote dependencies.

## Compared with Apple’s approach

[Apple says](https://www.apple.com/legal/privacy/data/en/mail-privacy-protection/) Mail downloads remote content in the background whether or not you engage with the message, through two relays run by different companies. The first knows your IP address and the second knows the content.

Delight’s preview demonstrates three behaviors Apple’s page doesn’t describe. It skips recognized trackers, holds back images that visibly name you and seals requests in fixed-size batches. We haven’t tested Apple’s service, so these differences in documentation don’t establish a privacy advantage.

Apple describes separate operators today. The preview runs all parties on one Mac. Anyone controlling it can see both sides.

## What still leaks

- **Unique URLs.** The `meadow.png?c=…` image in the demo looks ordinary, so the gateway fetches it. The sender learns that this copy arrived in a mailbox that prefetches images, and roughly when. The request alone doesn’t tell the sender whether you opened it. No local rule can always tell a tracking token from a content hash. Choose **Never Load** to prevent that request.
- **Content.** The gateway sees the URL and content of every image it fetches. Blocked URLs stay on the Mac. Some URLs describe the message, or you.
- **Collusion.** The relay and gateway can match their records by time and identify you. So can anyone who watches both sides of the relay.
- **Timing.** Requests follow delivery, so a sender or mail provider that can also see the relay’s traffic can link the two. The delay blurs that link. Requests in one round reach the gateway together, which suggests they share a reader.
- **A busy Mac.** Drawing a message uses the processor, and heavy load can delay a request by a little. I removed the direct link between opening and sending, but not this one.
- **Size and speed.** A reply above 64 KB lands in a larger bucket, and a slow sender takes extra quarter seconds. The relay sees both.
- **Links.** Clicking one opens your browser, which contacts the site directly. Cleaning removes known campaign fields only.
- **Mail on its way.** Unless you include existing mail, private loading covers only mail dated after you turned it on. Delight uses the time Gmail received the message or, for iCloud, the date the sender wrote. A message sent earlier but delivered later stays without images, because Delight can’t rule out that it asked for them during an earlier private period.
- **On this Mac.** Someone who can use your account while it’s unlocked can read your mail and these images. The encryption protects copied files, not a running session. It also can’t detect an older copy of the cache folder put back in place. The number and approximate size of cached images stay visible.
- **Very large inboxes.** Delight tracks up to 8,192 unfinished messages, 32,768 pending image references and 24,576 messages in all. Newer mail waits for room. At the message limit some waiting messages can stay without images. This can happen when you include an unusually large inbox or receive many messages during a long backlog.
- **A stuck relay.** A relay client must give up on slow requests. The lab’s stops after 30 seconds. One that never returned would hold up that account’s later images, but not reading or mail.
- **A relay outage.** Images requested while the relay is failing stay missing, because Delight can’t tell whether those requests got through. One can still appear if later mail uses the same image and fetches it.

### Limits to check before connecting a real account

The [record of attempts](../Sources/MailCore/Privacy/MailLedger.swift) assumes a stable date for each provider message. It can drop a record after the message has been absent for 45 days, or earlier under capacity pressure. It remembers the latest date it dropped and treats older unrecorded mail as handled. That can leave a late delivery without images. A returning message with a changed, newer date can look new once its record is gone.

The cache expects one process and a stable folder per account. Restoring an older copy of the folder, moving the Mac’s clock by days and losing the index, or sharing the folder across running copies can invalidate the record of previous attempts. Verify these assumptions before expanding the preview. The [interruption tests](../Tests/MailCoreTests/ImageSimulationTests.swift) exercise cancellations, crashes and partial writes under controlled conditions.

The app walkthrough runs offscreen. Before a beta, check the shield with VoiceOver, keyboard focus and a foreground window. Run the macOS and private reading jobs on a clean CI runner as well.

## Links

[LinkCleaner](../Sources/MailCore/Privacy/LinkCleaner.swift) works offline and applies when you open a link in Delight. It removes known campaign fields such as `utm_source` and `mc_eid` and keeps everything else in its original order and encoding. It leaves the whole link alone if a field looks like a signature, token or expiry, unless it’s a campaign identifier the cleaner lists by name, or if the host, path or a remaining field suggests an action such as unsubscribing, signing in, accepting an invitation or resetting a password. A signature under an unusual name could slip past that check. It also leaves recognized click-tracking redirects alone, because finding their destination means contacting the tracker. It can miss a redirect in a format it doesn’t know.

## Send Later without the Mac

The same separation could let mail leave while the Mac is off. The demo simulates it inside one process and sends nothing.

| Party | Holds | Learns |
| --- | --- | --- |
| Timekeeper | A 15-minute release slot, a random ID, 16,400 sealed bytes, a one-time public key and a hash for checking cancellations | When something is due, and the network address if you contact it directly |
| Courier | The key that opens the message | The full message, from the moment it’s released |

The release time is bound to the sealed message, so the courier rejects a message whose time was changed. It refuses releases that are early, repeated or more than an hour late before it opens them. Cancelling takes a random secret that only the sending device starts with. Anyone who copies the secret can cancel too.

This part uses CryptoKit’s HPKE in a small format I made up for the demo. It isn’t a standard protocol and needs a security review before anyone relies on it. The hard questions are still open:

- The courier needs permission to send as you. Gmail has a [send-only scope](https://developers.google.com/workspace/gmail/api/auth/scopes). I know of no equivalent limit on an iCloud app-specific password.
- A timekeeper can stall or drop a message. The app has to confirm delivery before it says “Sent”.
- Stealing the courier’s key exposes every message waiting for it. A key per release day, deleted afterwards, would limit that.
- If the timekeeper and courier cooperate, they can read a message before its time.

## What’s simulated

| In the demo | In a real service |
| --- | --- |
| Loopback HTTP on every hop. The image gateway’s rehearsal uses HTTPS after the relay | HTTPS on every hop, which RFC 9458 requires between reader, relay and gateway |
| One person runs every process | Independent operators with contracts, audits and separate logs |
| The referee hands the reader the gateway’s key | Authenticated keys, with a way to confirm every reader gets the same one. A gateway could otherwise tag people with unique keys |
| `::1` stands for the reader’s address and `127.0.0.1` for everyone else | Real addresses |
| Services report everything they see, for the ledger | Services that log next to nothing |
| The referee releases each round in the demo. The preview and lab windows wait 2 to 5 seconds, then 0.3 to 0.9 seconds between rounds | The engine defaults to 1 to 30 minutes, then 5 to 60 seconds between rounds |

## Before real mail

1. Find a relay operator who is independent of whoever runs the gateway. Without that, the rest is decoration.
2. Decide how the gateway reaches arbitrary image hosts safely. The image gateway fetches only listed test images. Opening it up needs public-address checks at connection time, rate limits and an abuse contact.
3. Limit abuse without accounts at the gateway. [Privacy Pass](https://www.rfc-editor.org/rfc/rfc9576) tokens fit, and aren’t built here.
4. Publish keys in a way readers can compare. The image gateway can hold an old and a new key during a change, but there’s no [key consistency](https://datatracker.ietf.org/doc/draft-ietf-privacypass-key-consistency/) check. That draft has expired, so treat it as background reading.
5. Measure latency, battery use and traffic with the [proposed 30-second schedule](relay-infrastructure.md#privacy-against-convenience). Test a fixed schedule with dummy traffic separately before claiming to hide delivery timing.
6. Test the tracker and address rules against a large, consented sample of real newsletters.

Builds that anyone can reproduce and verify, and gateways in confidential computing hardware, would reduce how much you have to trust the operators. Neither exists here.
