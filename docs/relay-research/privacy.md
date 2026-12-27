# What private image loading can protect

Research snapshot from 24 December 2026. The [decision record](../relay-infrastructure.md)
sets the proposed launch tests, key lifetimes and operating rules. The identifiers in
brackets refer to the [source register](#source-register).

## The promise a reader can test

**Opening a message should create no image traffic.** That narrow promise is useful
even when someone has a copy of the newsletter and knows the exact addresses of all its
images. To test it, compare a Mac that opens the newsletter with one that leaves it
unread. Use the same delivery schedule, random choices and controlled responses.
Compare the requested images, network destinations, departure times, sizes, cache
contents and eviction order. A click, a reply or a mail provider syncing read status
can still tell someone what the reader did.

The [local lab](../private-reading.md) separates the processes and uses synthetic mail.
One person can inspect every process. Independent operators, HTTPS between them,
authenticated public keys and the release-build tests in the
[launch plan](../relay-infrastructure.md#launch-gates) all remain necessary.

## What Apple documents

[Mail Privacy Protection](https://www.apple.com/legal/privacy/data/en/mail-privacy-protection/)
describes background downloads through two independent operators. One sees the reader’s
IP address. The other sees the content. Apple says it does not learn third-party mail
content. It gives no Mail-specific deployment diagram, retention periods, guaranteed
download delay or success rate [A1]. Links and attachments have separate risks [A4].
A reader can choose to load content directly after a failure [A5].

The [iCloud Private Relay overview](https://www.apple.com/icloud/docs/iCloud_Private_Relay_Overview_Dec2021.pdf)
describes a different product [A2, A3]. Don’t use its operator names, public address
list [A6] or performance numbers as a specification for Mail. Third-party tests on
early Mail releases found variable delays, caching and exceptions in Junk [T1–T5].
Those observations don’t establish current behavior.

Delight would operate its own image gateway. Even if the relay withholds the IP address,
the gateway still sees every requested image address and the file. Our access service
can also see IP addresses when issuing passes. An unguessable image URL, timing or
operator cooperation could connect those records. Restrict any claim to the behavior
we measured and to what each party learns separately.

## What remains observable

| Observation | Evidence | Consequence for Delight |
| --- | --- | --- |
| The image address can identify a recipient | Comparing two copies of a newsletter can reveal different URLs [P3]. Addresses and their encodings have appeared in requests to third parties [P5]. | Suppress recognized names, hashes, tracking paths and personal fields on the Mac. An ordinary-looking unique URL can still tell the sender that a copy arrived. |
| The query string may contain no clue | The prevalence of tracking pixels without query parameters rose substantially in a four-year sample [P4]. | Removing campaign parameters from links and deciding whether to request an image are separate operations. Compare corresponding images in two copies and report unmatched images separately. |
| A request size hides little about a large reply | The [lab format](../../Labs/PrivateReading/Sources/PrivateReading/Envelope.swift) has one request length and four reply lengths. Dummy requests receive the smallest. | A larger reply indicates a real fetch. Delays, errors, the number of rounds and power-saving pauses still reveal activity. |
| Observing both sides can reveal a connection | Work on iCloud Private Relay demonstrates traffic correlation and shared infrastructure [P1, P2]. That research concerns a different service. | Require independent control and logging. Measure how much timing reveals. A measurement on web traffic cannot establish a probability for mail. |
| Twenty invited readers give a small crowd | Inferring participation from repeated observations is a known risk [P6, P8]. | Report the number of installations receiving passes and separate this from the number of invitations. Avoid per-reader configuration, region codes and small subscription tiers in requests. |

**Never** keeps remote content requests off for readers who want to avoid even the
delivery signal. It still lets the app show images embedded in the message.

## What the standards cover

[Oblivious HTTP](https://www.rfc-editor.org/rfc/rfc9458.html) specifies how to seal
individual requests and replies. It assumes distinct relay and gateway operators.
The two external legs use HTTPS. Authenticate the gateway key, keep application headers
independent of reader identity, and prevent the gateway from serving as an unrestricted
fetcher. A lost connection is insufficient grounds to retry. A client or intermediary
must have positive evidence that the earlier request was never handled [R1, §6.5].
A later scheduled retry has the same problem as an immediate retry.

The lab’s 4,151-byte requests use a 4,096-byte inner message. Adding authorization
reduces the room for URLs. Measure the final serialized size with the actual header.
Discard an oversized candidate locally before it can displace a cover request.
For replies, check the complete length, authenticity and decoded structure before
using the existing image validation path. The proposed fixed schedule would require a
different padding policy and timeout. The current lab uses complete messages. Chunked
OHTTP [D1] and ordinary HTTP transfers with an unknown length are separate concerns.

## Issuing access without attaching an account to each image

[Privacy Pass](https://www.rfc-editor.org/rfc/rfc9576.html) splits enrollment from
token spending [R3–R5]. A blind signature lets an issuer approve a token without
learning the value the gateway later sees. The deployment still has to separate
issuance from redemption in time or network path when one organization operates both.
Use a fixed daily allowance, uniform challenges, and no refill triggered by an open.

| Option | Decision for the beta |
| --- | --- |
| RFC 9578 type 0x0002 | Prefer public verification. The gateway can check the pass without the issuer’s signing secret. |
| Type 0x0001 | Verification needs the issuer’s secret. This gives the gateway more authority than it needs. |
| Batched issuance | Evaluate [draft 12](https://www.ietf.org/archive/id/draft-ietf-privacypass-batched-tokens-12.txt) against published examples before adoption [D5]. A full daily batch needs a separate endpoint and byte budget. |
| Rate-limited tokens, ARC and ACT | Interesting for quotas. Treat the drafts [D6–D10] as research until their status and available implementations warrant adoption. |
| StoreKit, App Attest and DeviceCheck | Verify purchase information at the issuer only. A stable app transaction ID could identify the same user [A7]. Apple gives conflicting guidance about Mac support for App Attest [A8–A10]. DeviceCheck [A11] is a limited abuse signal. |
| Apple Private Access Tokens | Apple describes foreground requirements [A12] that conflict with background image loading. A device check also doesn’t establish a Delight subscription. |

For an invite-only test, keep the installation credential in Keychain and send it only
to the issuer. Use one fresh token **inside** each sealed request, including each dummy
request, and strip it before fetching the image. If a relay needs its own client
authorization, use a separate credential. Presenting the same value on the two legs
would let the parties join records directly.

The [authorization design](../relay-infrastructure.md#authorization) covers daily
keys, the 48-hour cutoff after removal, stockouts and a shared record of spent tokens.
The gateway must refuse a request if it can’t verify the cutoff or record the spend.
A signature alone can’t prevent a second spend on another server.

**Implementation references.** Apple’s swift-crypto includes blind signatures in
CryptoExtras [L1]. Apple’s private information retrieval example [L2, L5] includes a
Privacy Pass library and test vectors. Cloudflare’s TypeScript library [L3] and the Rust
library [L4] offer independent compatibility checks. No token implementation was
selected, audited or deployed during this research.

## How to verify public keys

Use the same documented keys for everyone. Giving each client a different public key
would make requests recognizable. [RFC 9540](https://www.rfc-editor.org/rfc/rfc9540.html)
covers service discovery [R2]. Discovery alone doesn’t show whether all clients received
the same answer. The early key consistency proposals [D2–D4] are expired.

The [key policy](../relay-infrastructure.md#keys) combines public keys in the signed
Mac app with a dated authorization list signed offline. An app may use a built-in key
only while the list permits it. Test fresh installs, rollback, a blocked update, a leaked
key and the case where every built-in key expires. Document how long a stale but
correctly signed list could still work.

For a public service, evaluate a witnessed log such as Sigsum or Rekor [L6, L7].
Clients must check proofs and independent monitors must compare what they see.
The IETF key transparency work [D11, D12] addresses per-user key discovery. Delight
needs to show that the same public deployment keys are available to all readers.
Publishing source code separately helps with review. It can’t establish what any
particular server ran.

## Data handling questions

Ask counsel to review the actual data flow before using personal mail. Map the reader’s
address, network address, images, per-recipient URLs and subscription data to the
operators that process them. Cover both active and backup infrastructure, staff access,
retention, deletion and international transfers [G1–G3]. Check the terms for sensitive
content. Guidance on tracking pixels concerns senders as well as readers’ expectations
[G4–G7]. Third-party summaries and vendor promises need independent confirmation.

## Source register

### Apple

| ID | Source | Date |
| --- | --- | --- |
| A1 | [Mail Privacy Protection & Privacy](https://www.apple.com/legal/privacy/data/en/mail-privacy-protection/) | 2025-12-12 |
| A2 | [iCloud Private Relay & Privacy](https://www.apple.com/legal/privacy/data/en/icloud-relay/) | 2025-12-12 |
| A3 | [iCloud Private Relay Overview (PDF)](https://www.apple.com/icloud/docs/iCloud_Private_Relay_Overview_Dec2021.pdf) | December 2021 |
| A4 | [Use Mail Privacy Protection on iPhone](https://support.apple.com/guide/iphone/use-mail-privacy-protection-iphf084865c7/ios) | Undated, live |
| A5 | [Unable to load remote content privately](https://support.apple.com/en-us/102289) | 2024-03-20 |
| A6 | [Private Relay egress ranges (CSV)](https://mask-api.icloud.com/egress-ip-ranges.csv) | Live |
| A7 | [`appTransactionID`](https://developer.apple.com/documentation/storekit/apptransaction/apptransactionid.md) | Undated, live |
| A8 | [Secure your apps with App Attest, WWDC26](https://developer.apple.com/videos/play/wwdc2026/201/) | 2026 |
| A9 | [`DCAppAttestService.isSupported`](https://developer.apple.com/documentation/devicecheck/dcappattestservice/issupported.md) | Undated, live |
| A10 | [Validating apps that connect to your server](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server.md) | Undated, live |
| A11 | [`DCDevice`](https://developer.apple.com/documentation/devicecheck/dcdevice.md) | Undated, live |
| A12 | [Replace CAPTCHAs with Private Access Tokens, WWDC22](https://developer.apple.com/videos/play/wwdc2022/10077/) | 2022 |

### Standards

| ID | Source | Date |
| --- | --- | --- |
| R1 | [RFC 9458, Oblivious HTTP](https://www.rfc-editor.org/rfc/rfc9458.txt) | January 2024 |
| R2 | [RFC 9540, Discovery of Oblivious Services](https://www.rfc-editor.org/rfc/rfc9540.txt) | February 2024 |
| R3 | [RFC 9576, Privacy Pass Architecture](https://www.rfc-editor.org/rfc/rfc9576.txt) | June 2024 |
| R4 | [RFC 9577, Privacy Pass HTTP Authentication](https://www.rfc-editor.org/rfc/rfc9577.txt) | June 2024 |
| R5 | [RFC 9578, Privacy Pass Issuance](https://www.rfc-editor.org/rfc/rfc9578.txt) | June 2024 |
| D1 | [draft-ietf-ohai-chunked-ohttp-08](https://datatracker.ietf.org/doc/draft-ietf-ohai-chunked-ohttp/) | 2026-02-18, RFC Editor queue |
| D2 | [draft-ietf-privacypass-key-consistency-01](https://datatracker.ietf.org/doc/draft-ietf-privacypass-key-consistency/) | 2023-07-10, expired 2024-01-11 |
| D3 | [draft-ietf-privacypass-consistency-mirror-00](https://datatracker.ietf.org/doc/draft-ietf-privacypass-consistency-mirror/) | 2024-01-30, expired 2024-08-02 |
| D4 | [draft-schwartz-ohai-consistency-doublecheck-03](https://datatracker.ietf.org/doc/draft-schwartz-ohai-consistency-doublecheck/) | 2022-10-19, expired 2023-04-22 |
| D5 | [draft-ietf-privacypass-batched-tokens-12](https://datatracker.ietf.org/doc/draft-ietf-privacypass-batched-tokens/) | 2026-12-22, expires 2027-06-25 |
| D6 | [draft-ietf-privacypass-rate-limit-tokens-06](https://datatracker.ietf.org/doc/draft-ietf-privacypass-rate-limit-tokens/) | 2024-04-01, expired 2024-10-03 |
| D7 | [draft-ietf-privacypass-arc-protocol-01](https://datatracker.ietf.org/doc/draft-ietf-privacypass-arc-protocol/) | 2026-03-02, expired 2026-09-03 |
| D8 | [draft-ietf-privacypass-arc-crypto-01](https://datatracker.ietf.org/doc/draft-ietf-privacypass-arc-crypto/) | 2026-03-02, expired 2026-09-03 |
| D9 | [draft-schlesinger-privacypass-act-01](https://datatracker.ietf.org/doc/draft-schlesinger-privacypass-act/) | 2026-02-13, expired 2026-08-17 |
| D10 | [draft-schlesinger-cfrg-act-01](https://datatracker.ietf.org/doc/draft-schlesinger-cfrg-act/) | 2026-02-13, expired 2026-08-17 |
| D11 | [draft-ietf-keytrans-architecture-13](https://datatracker.ietf.org/doc/draft-ietf-keytrans-architecture/) | 2026-12-03, expires 2027-06-06, RFC Editor queue |
| D12 | [draft-ietf-keytrans-protocol-06](https://datatracker.ietf.org/doc/draft-ietf-keytrans-protocol/) | 2026-11-02, expires 2027-05-06 |

### Research and third-party tests

| ID | Source | Date |
| --- | --- | --- |
| P1 | [Zohaib et al., Traffic Analysis Attacks on Apple iCloud Private Relay, ASIA CCS](https://people.cs.umass.edu/~amir/papers/AsiaCCS23-Private-Relay.pdf) | July 2023 |
| P2 | [Sattler et al., Investigating Apple’s New Relay Network, IMC](https://arxiv.org/pdf/2207.02112) | October 2022 |
| P3 | [Haupt et al., Robust Identification of Email Tracking (preprint)](https://arxiv.org/pdf/1806.04033) | June 2018 |
| P4 | [Cernera et al., Hard to See, Harder to Block, IEEE Access](http://wwwusers.di.uniroma1.it/~mei/ewExternalFiles/Hard_to_See_Harder_to_Block_Exploring_the_Challenges_in_Email_Tracking_Pixels_Detection.pdf) | November 2025 |
| P5 | [Englehardt et al., I never signed up for this!, PoPETs](https://www.petsymposium.org/popets/2018/popets-2018-0006.pdf) | 2018 |
| P6 | [Anonymity Trilemma project page](https://freedom.cs.purdue.edu/projects/trilemma.html) | The paper’s ePrint copy returned 403 |
| P7 | [Hu et al., Characterizing Pixel Tracking, IEEE S&P](https://gangw.cs.illinois.edu/tracking-sp19.pdf) | 2019 |
| P8 | [Danezis, Statistical Disclosure Attacks](https://www.freehaven.net/anonbib/cache/statistical-disclosure.pdf) | 2003 |
| T1 | [Word to the Wise, MPP reporting and geolocation](https://www.wordtothewise.com/2021/09/apple-mpp-reporting-and-geolocation/) | September 2021 |
| T2 | [FreshInbox, A technical take on Mail Privacy Protection](https://freshinbox.com/blog/a-technical-take-on-ios15-mail-privacy-protection/) | Summer 2021, beta |
| T3 | [Word to the Wise, Apple MPP](https://www.wordtothewise.com/2021/09/apple-mpp) | September 2021, beta |
| T4 | [Cordial, observations from the public beta](https://cordial.com/resources/observations-apple-ios-15-mail-privacy-protection-public-beta/) | August 2021 |
| T5 | [MacRumors, watchOS 8.5 fixes MPP loophole](https://www.macrumors.com/2022/03/15/watchos-8-5-fixes-mail-privacy-protection-loophole/) | 2022-03-15 |

### Libraries and vendor pages

| ID | Source | Date |
| --- | --- | --- |
| L1 | [apple/swift-crypto](https://github.com/apple/swift-crypto) | 5.4.0, 2026-12-17 |
| L2 | [apple/pir-service-example](https://github.com/apple/pir-service-example) | Last push 2026-12-21 |
| L3 | [cloudflare/privacypass-ts](https://github.com/cloudflare/privacypass-ts) | 0.9.0, 2026-06-05 |
| L4 | [raphaelrobert/privacypass](https://github.com/raphaelrobert/privacypass) | Last push 2026-12-21 |
| L5 | [Apple, Anonymous Authentication](https://github.com/apple/pir-service-example/blob/main/Sources/PIRService/PIRService.docc/Authentication.md) | main, read 2026-12-24 |
| L6 | [Sigsum](https://www.sigsum.org/) | Live |
| L7 | [Sigstore Rekor](https://docs.sigstore.dev/logging/overview/) | Live |
| V1 | [Cloudflare OHTTP Relay, Legal](https://developers.cloudflare.com/ohttp/relay/reference/legal/) | 2026-12-11. The relay is in closed beta |

### Law and regulators

| ID | Source | Date |
| --- | --- | --- |
| G1 | [GDPR, Regulation (EU) 2016/679](https://eur-lex.europa.eu/eli/reg/2016/679/oj/eng) | 2016-04-27 |
| G2 | [*Breyer*, C-582/14](https://eur-lex.europa.eu/legal-content/EN/TXT/HTML/?uri=CELEX:62014CJ0582) | 2016-10-19 |
| G3 | [*EDPS v SRB*, C-413/23 P](https://eur-lex.europa.eu/legal-content/EN/TXT/HTML/?uri=CELEX:62023CJ0413) | 2025-09-04 |
| G4 | [CNIL recommendation on email tracking pixels (PDF, French)](https://www.cnil.fr/sites/default/files/2026-04/recommandation-pixels_de_suivi.pdf) | Adopted 2026-03-12 |
| G5 | [CNIL call for feedback (French)](https://cnil.fr/fr/recommandation-pixels-retour-dexperience) | Open to 2026-12-31 |
| G6 | [EDPB Guidelines 2/2023, v2.0](https://www.edpb.europa.eu/system/files/2024-10/edpb_guidelines_202302_technical_scope_art_53_eprivacydirective_v2_en_0.pdf) | 2024-10-07 |
| G7 | [Osborne Clarke on the ICO’s final guidance](https://marketinglaw.osborneclarke.com/advertising-regulation/new-exceptions-explained-in-ico-final-guidance-on-storage-and-access-technologies-could-online-advertising-be-next/) | 2026, secondary source |
