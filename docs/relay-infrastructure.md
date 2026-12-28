# A private image relay for Delight

Decision record · 24 December 2026 · Terms reviewed 26 December 2026 · Proposed architecture

**Evaluate [Oblivious Network](https://www.oblivious.network/faq) as the relay and run a Delight image gateway on [Hetzner Cloud](https://www.hetzner.com/cloud/regular-performance/) in Ashburn, Virginia.** Start locally with synthetic mail. The [terms review](relay-research/oblivious-terms.md) separates a controlled benchmark from fetching images chosen by real senders. No vendor has been contacted, no service has been provisioned and no real mail has gone through this design.

The [Mac preview](private-reading.md) already demonstrates the central interaction. Images arrive in the background. Opening a message reads the cache. The normal app offers **Ask Each Time** and **Never Load**. Keep private fetching out of ordinary builds until we have two independent operators and pass the [launch tests](#launch-gates).

**Built and tested locally on 26 December.** The Mac preview now works with a separate [image gateway](../Services/ImageGateway/README.md) running on macOS or in Linux containers. Two copies on one machine share a record of requests they’ve accepted. They fetch only from configured test hosts. The relay and image hosts are stand-ins, so this proves compatibility with the preview. Operator independence and the hosted relay’s behavior remain unverified.

## Decision in brief

- **Use 30-second opportunities to send pending batches.** Skip empty slots. This keeps the test affordable and lets an empty queue start quickly. The relay can still estimate when mail with images arrives. An open must leave the schedule unchanged.
- **Defer constant cover traffic.** Sending dummy requests even when there’s no mail takes the modeled download from 0.8 to 6 GB a month per reader. With the proposed fixed reply length, a 12-image newsletter has only a 28% chance of fitting every image under the assumed size distribution.
- **Confirm the operator split.** [Oblivious Network’s agreement](https://www.oblivious.network/data-processing) names six possible hosts, including Fly.io, Cloudflare and Fastly. Hetzner is outside that list. Check the actual hosts, emergency routing and staff access in writing. A vendor name alone doesn’t establish independence.
- **Distinguish a benchmark from real mail.** The [relay terms](https://www.oblivious.network/terms) allow benchmarks under §2.2.2. Review the account terms, approve the test budget and verify a hard spending limit before using a hosted relay. Get written clarification before fetching images from real newsletters. The [short question](relay-research/oblivious-terms.md#the-question-to-send) covers the contract, and the [ten questions](#questions-for-the-relay) cover the operating details.

### Monthly budget

| Typical readership | 200 | 1,000 | 10,000 |
| --- | ---: | ---: | ---: |
| Send only when images are waiting | $38–43 | $90–112 | $497–718 |
| Send every five minutes for 16 hours a day | $103–138 | $436–610 | $2,030–4,449 |

The [model](#costs) assumes eight newsletters with twelve new images per reader per day. These are **relay and single-server estimates**. The relay’s bandwidth meter is unconfirmed. The upper 10,000-reader estimate for the fixed schedule also allows for a more expensive request-rate tier.

For 200 readers, keeping a second CPX11 up all month adds about **$19.24** at the assumed exchange rate. The two-server estimate for arrival-based loading is **$58–62** before the issuer, shared storage, monitoring, backups, taxes, incident response and independent review. These estimates use published prices. Set a maximum spend before provisioning.

### What readers could rely on after verification

> Your Mac fetches eligible images in the background. Opening a message uses the saved copies. The relay sees your IP address. Delight’s image gateway sees the image addresses, and our access service may see your IP address when issuing passes. An image address can identify your copy of the email. Choose Never Load to keep all remote images off.

This is a narrower promise than anonymity. An explicit direct load can reveal an IP address and time to the image host. Two cooperating operators could also correlate the sides of the service. See [what each party learns](#who-can-learn-what).

### Terms used in the plan

| Term | Meaning |
| --- | --- |
| Relay | An independent service that forwards a sealed request. It sees the reader’s IP address. |
| Gateway | Delight’s service that opens the request, fetches the image and seals the reply. |
| Oblivious HTTP | [RFC 9458](https://www.rfc-editor.org/rfc/rfc9458.html) defines the protocol between these parties. |
| Cover request | An encrypted request for a placeholder reply. It has the same length as an image request. Timing and reply length may still distinguish it. |
| Slot | A place for one request and reply in a batch of four. The proposed 30-second schedule offers a new batch every 30 seconds. |
| Pass | A one-use token authorizing an image request without sending an account identifier to the gateway. |

## Decision

| Role | First choice | If that fails |
| --- | --- | --- |
| Relay | [Oblivious Network](https://www.oblivious.network/pricing), with its active and backup hosts agreed in writing | 1. [Fastly](https://docs.fastly.com/products/oblivious-http-relay), if the quote fits the budget. 2. [ohttp.io](https://ohttp.io/), once it shows who runs it and where. 3. A separate company running [open source relay code](https://github.com/thibmeu/ohttp-relay) on its own accounts |
| Gateway | Hetzner Cloud CPX11 in Ashburn, €17.99 a month with 2 GB of memory, IPv4 and 1 TB out | [AWS Lightsail](https://aws.amazon.com/lightsail/pricing/) in Northern Virginia, $7 a month with 1 GB of memory and 2 TB in and out combined |
| Image fetching | Our own small fetcher in the gateway | Pause the feature and show placeholders |

**Region.** Ashburn assumes most beta readers are in North America. Image availability by country and hosting provider is unmeasured. If most readers are in Europe, use CPX12 in Helsinki at €9.99 with 20 TB out. The [gateway research](relay-research/gateway.md) preferred Helsinki on price, but at beta size the difference is about $9 a month. Test both locations for speed and blocked images before committing.

**Lightsail** costs about $12 less at beta size. It has half the memory, and it charges $0.09 per GB above its allowance, which would cost about $5,700 a month for 10,000 readers on the fixed schedule. It’s a good backup.

**Cloudflare’s relay** is in [closed beta](https://developers.cloudflare.com/ohttp/relay/). It also [keeps relay logs](https://developers.cloudflare.com/ohttp/relay/reference/legal/), including the reader’s IP address and a timestamp, for “approximately 124 days”.

**Cloudflare’s [managed gateway](https://developers.cloudflare.com/ohttp/gateway/)** limits standard messages to 1 MB, so our larger replies don’t fit. It needs a paid CDN plan, then costs $5 per million requests after the first million. It forwards only to hosts in [your own zone](https://blog.cloudflare.com/announcing-cloudflare-ohttp-gateway/), so we’d still need our own fetcher behind it. Cloudflare would hold the decryption key and see every image address. It also refuses relays that Cloudflare operates.

## Who sells a relay today

A CDN, VPN or reverse proxy isn’t an Oblivious HTTP relay. This table lists services that offer the relay role to outside customers.

| Operator | How to get it | Price | What it says it keeps | Size and time limits |
| --- | --- | --- | --- | --- |
| [Oblivious Network LLC](https://www.oblivious.network/about) | Self-serve signup, with an [API](https://www.oblivious.network/faq) | [$15 to $1,000 a month](https://www.oblivious.network/pricing), then $0.03 per GiB in North America and Europe | Minute, duration, our gateway’s URL, bytes, status and region for [up to 90 days](https://www.oblivious.network/data-processing). Billing totals [indefinitely](https://www.oblivious.network/faq). “We do not log IP addresses” | “[There are no hard limits](https://www.oblivious.network/faq)” on size. No published timeout |
| [Fastly](https://docs.fastly.com/products/oblivious-http-relay) | Generally available. Bought through sales, then its staff configure it | Not published. Billed per GB and per 10,000 requests | The customer sees aggregate data. Internal retention needs confirmation | None published for this product |
| [Cloudflare](https://developers.cloudflare.com/ohttp/relay/) | Closed beta, by application | Not published | IP address, device details and timestamp for about 124 days | None published for this product |
| [ohttp.io](https://ohttp.io/) | Private beta, by application | No public general release price confirmed | [Verify logging and retention](https://ohttp.io/llms.txt) | None published |

- **Fastly** has the strongest public record. [Chrome](https://www.fastly.com/blog/fastly-and-google-partner-to-enhance-your-privacy-while-protecting-chrome) and [Firefox](https://www.fastly.com/blog/firefox-fastly-take-another-step-toward-security-upgrade) have used its relay. Oblivious Network, a competitor, [says](https://docs.oblivious.network/docs/ohttp/providers/) Fastly requires a support contract of “$2,000 per month or more”. I couldn’t confirm that.
- **ohttp.io** opened its beta on [3 October 2026](https://ohttp.io/news/ohttp-relay-beta). It names a founder but no legal entity or hosting company on the pages I read. Its relay supports Privacy Pass, by arrangement.
- **Apple** runs a relay for caller ID and URL filtering. I found no way to use it for mail.
- **Google, Mozilla, Akamai, Microsoft, AWS, Mullvad, Proton and others**: I found no public offer of a relay we could use. The [operator research](relay-research/relays.md) covers each one, along with other proxy designs.

### Risks with Oblivious Network

- **Use restrictions.** [Section 2.2.1](https://www.oblivious.network/terms) addresses automated activity in (e), protected health information in (i) and proxy services in (j). An email sender can choose a third-party URL. Confirm that the vendor permits that use, including automatic and dummy requests. Written consent is required to transmit protected health information. If consent is unavailable, the service must reliably exclude that traffic.
- **Overlapping hosts.** Annex 3 of its [data processing agreement](https://www.oblivious.network/data-processing) lists Fly.io, Fastly, Cloudflare, Akamai, Vultr and Gcore as possible relay hosts. Our main gateway, backup gateway, CDN, DNS and logging must all stay off those six.
- **Hosts can change.** Section 6.3 allows prior notice via changes to Annex 3 and gives us 14 days from notice to raise a data protection objection. If we can’t agree, our only remedy is to leave. The annex can be updated up to 30 days after a change. Nothing I read fixes which listed host carries our traffic. Ask for named active and backup hosts, and for our approval before a change.
- **Senders use the same CDNs.** Cloudflare, Fastly and Akamai also deliver many senders’ images. If one of them hosts the relay and serves the image, it sees the reader’s IP address in one place and the image request in another. Matching them would take timing analysis. Ask to be hosted only on Fly.io, Vultr or Gcore. Some senders use those too, so this lowers the overlap without ending it.
- **A different host isn’t proof of a separate operator.** The host list doesn’t say who owns the relay company, who can log in to its servers or how traffic moves in an emergency. The [independence conditions](#independence-conditions) cover that.
- **Its certificate may not identify us.** The [mutual TLS page](https://docs.oblivious.network/docs/oblivious/mutual_tls/) publishes one certificate chain for the whole service. I found nothing that stops another customer from pointing a relay at our gateway. Treat that as open until the relay answers. The [roadmap](https://docs.oblivious.network/docs/oblivious/roadmap/) still lists mutual TLS as planned, so test that it works.
- **Reply length.** Our [relay client](../Labs/PrivateReading/Sources/PrivateReading/RelayClient.swift) rejects any reply whose `Content-Length` is missing or isn’t one of our four sizes. The [reference](https://docs.oblivious.network/docs/oblivious/reference/) says that header is forwarded “if it is provided by the client”, which doesn’t settle replies. Support for chunked Oblivious HTTP doesn’t settle it either.
- **One-sided contract.** It can end service “with or without notice” and caps its liability at 12 months of fees. The terms name Wyoming, the data agreement names California, and there are two arbitration clauses. One lets us opt out within 30 days. A lawyer should read these before anyone signs up, along with card and renewal charges, cancellation, how it may use network data (§2.5.5) and limits on publishing test results (§2.2.2).

### Questions for the relay

The [two-part terms question](relay-research/oblivious-terms.md#the-question-to-send) is the short version for Oblivious Network. Use the following list for broader diligence once contact is approved.

1. Do your terms, including §2.2.1(a), (e) and (j), allow an opt-in mail app to fetch images from sender-selected hosts in the background and send cover requests? Will you grant written consent under (i) for protected health information in encrypted requests and replies? What exclusions, additional terms or suspension conditions apply to benchmarks, real newsletters and invited readers?
2. Who owns and controls your company? Who can log in to the relay servers?
3. Which companies host our relay, including failover? Can you name fixed active and backup hosts, exclude Hetzner, AWS, Cloudflare, Fastly and Akamai, and wait for our approval before changing them, even in an emergency?
4. Do those hosts keep reader IP addresses in their own logs, support records or backups? For how long? Are aggregate billing totals the only thing kept indefinitely?
5. Which bytes do you bill, in which direction and on which leg? Can we see separate counters? What happens above the plan’s request count or average rate, and over what period do you average?
6. Can you stop our service at a set spend, and limit invalid requests before they’re billed?
7. Do you preserve `Content-Length` on replies of 65,568, 262,176, 1,048,608 and 4,194,336 bytes? Can a reply take 15 seconds to start?
8. Can only our account send to our gateway? Can we have a client certificate of our own, and how is it replaced?
9. Does your relay ever retry a request?
10. Can a second relay address carry pass requests of about 300 KB each way? Would it need its own plan?

Ask Fastly, ohttp.io or any contracted operator the same questions.

### Independence conditions

If Delight administered both servers it could pair the reader’s IP address with the URL even across different cloud providers. [RFC 9458 §6](https://www.rfc-editor.org/rfc/rfc9458.html#section-6) calls for independent operators. A local or controlled hosted benchmark can demonstrate interoperability. Before any real mail goes through, get these conditions in writing from this relay or any fallback.

- It isn’t owned or controlled by us, or by anyone who controls our gateway.
- No person, account or support team has access to both ends. That includes hosting, encryption keys, logs and emergency routing.
- Its active and backup hosts are named, and none of them hosts our gateway, backup gateway, CDN, DNS or logging.
- It won’t change hosts without our approval. If that promise fails, we can stop traffic first, and we’ve tested that stop.

If we move our gateway, update the relay’s list of excluded hosts before any traffic moves.

## What the relay and gateway must carry

The ordinary app has no configured relay. These development values come from [Envelope.swift](../Labs/PrivateReading/Sources/PrivateReading/Envelope.swift), [ImageRelay.swift](../Sources/MailCore/Privacy/ImageRelay.swift) and [ImageDispatcher.swift](../Sources/MailCore/Privacy/ImageDispatcher.swift).

| Item | Value |
| --- | --- |
| Sealed request | 4,151 bytes, `message/ohttp-req` |
| Sealed replies | 65,568, 262,176, 1,048,608 or 4,194,336 bytes, `message/ohttp-res` |
| Batch | 4 requests at once. The smallest reply set is 262,272 bytes |
| Slowest reply | 8 seconds for the image host, then up to 250 ms, then transfer. The lab’s relay gives up after 10 seconds, so raise that before testing 10-second replies |
| Encryption | X25519, HKDF-SHA256 and AES-128-GCM, between the reader and gateway only |

A 4 MiB limit anywhere on the path breaks the largest reply by 32 bytes. We don’t need chunked Oblivious HTTP. It’s [still a draft](https://datatracker.ietf.org/doc/draft-ietf-ohai-chunked-ohttp/), and whole padded replies hide more.

### Checks before connecting the gateway

- **Ambiguous failures.** [RFC 9458 §6.5](https://www.rfc-editor.org/rfc/rfc9458.html#section-6.5) limits automatic retries. The [Mac dispatcher](../Sources/MailCore/Privacy/ImageDispatcher.swift) saves a record before sending. It can retry only when the client confirms that nothing was sent. An interrupted connection, a timeout or a failed cache write after sending leaves the image missing. Verify that the HTTP transport, relay, gateway and any intermediaries also avoid automatic retries, including after a restart.
- **Reply sizes reveal image activity.** Cover replies are always the smallest size, so any larger reply means a real image. If 70% of images fit the smallest size and sizes are independent, a newsletter with 12 new images has a 0.7¹² chance of using only small replies, which is 1.4%. The relay learns when the Mac fetches, which is some time after the mail arrives.
- **Reply times reveal image activity.** The gateway answers a cover request at the first 250 ms mark. A real image takes as long as its host does. On arrival, this adds little to what the relay already sees. The fixed schedule can’t work without one release time for every reply, failures and covers included.
- **Size the replay store for bursts.** The Swift lab keeps 4,096 claims in memory. The [Go gateway](../Services/ImageGateway/README.md#limits) defaults to 32,768 on disk across both copies and 20,000 admissions per UTC day. A claim can last 600 seconds if the reader’s clock is five minutes ahead. The gateway refuses new work when either limit is reached. These limits protect the local test. They don’t cap what the relay can bill.
- **The image cache may be too small.** The [shared settings](../Sources/MailCore/Privacy/ImageRelay.swift) allow 128 MB, 2,048 images and 30 days. The cache counts real image bytes. I have no measured average, so I use the padded reply average of 266 KB, which overstates it. On that basis 96 images a day fill it in 5 days, and a heavy reader’s 350 fill it in 1.4 days. Two weeks of typical mail needs about 360 MB. Opening a message must never refill the cache. Set the final size from beta measurements.

## Costs

### Prices used

| Item | Price | Source |
| --- | --- | --- |
| Relay plans | $15 for 2.62 million requests and 2.63 GiB. $50 for 13.14 million and 13.14 GiB. $250 for 262.8 million and 263.8 GiB. $1,000 for 2.63 billion and 2.63 TiB | [Pricing](https://www.oblivious.network/pricing) |
| Relay bandwidth above the plan | $0.03 per GiB in North America and Europe, $0.05 in Asia, Oceania and South America, $0.15 in Africa and India | Same page |
| Gateway in Ashburn | CPX11 €17.99 with 1 TB out, CPX21 €32.49 with 2 TB, then €1 per TB. Traffic in is free | [Prices](https://www.hetzner.com/cloud/regular-performance/), [billing](https://docs.hetzner.com/cloud/billing/faq/) |
| Exchange rate | €1 = $1.0695 | [ECB](https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist.xml), 24 December 2026 |

Hetzner’s page labels the €1 as “per hour” beside “each additional TB”. Its billing page charges by volume, so I treat it as €1 per TB.

### Workload assumptions for testing

| Reader | Newsletters a day | New images in each | Images a day |
| --- | ---: | ---: | ---: |
| Light | 3 | 8 | 24 |
| Typical | 8 | 12 | 96 |
| Heavy | 25 | 14 | 350 |

The model uses a [2018 study](https://arxiv.org/pdf/1806.04033) as a reference. It found a median of 18 external images per newsletter and a mean of 37. I use 12 because the app skips trackers and reuses cached images. Each newsletter is fetched on its own, so its last batch is filled with covers.

Reply sizes are in KiB and MiB, where 1 KiB is 1,024 bytes. An image has to be slightly smaller than its slot, because the reply also carries headers. An image of exactly 256 KiB doesn’t fit a 256 KiB slot.

| Image mix | 64 KiB | 256 KiB | 1 MiB | 4 MiB | Mean reply |
| --- | ---: | ---: | ---: | ---: | ---: |
| Small only | 100% | 0 | 0 | 0 | 65,568 bytes |
| Typical | 70% | 20% | 8% | 2% | 266,108 bytes |
| Large | 50% | 30% | 15% | 5% | 478,445 bytes |

For comparison, images on mobile web pages had a [75th percentile of 56 KB and a 90th of 177 KB](https://almanac.httparchive.org/en/2024/media) in 2024. I assume email images run larger, because we skip the tiny ones.

**Two schedules**

- **On arrival.** The app sends batches of four only when images are waiting. This is what the lab does.
- **Fixed.** While the Mac is awake, the app sends four requests every five minutes, with or without mail. Every reply is 256 KiB. That’s 768 replies in a 16-hour day, if tokens never run out. Images that don’t fit show a placeholder. This isn’t built, and it needs a new message format, because the [current one](../Labs/PrivateReading/Sources/PrivateReading/Envelope.swift) rejects extra padding.

I dropped two earlier fixed plans that mixed reply sizes. One couldn’t keep up with a heavy reader. The other had to fetch some images from the sender twice. One size costs more bandwidth and fetches each image at most once.

### Formulas

```
N  requests a month = readers × requests a day × 30
B  reply bytes      = readers × 30 × Σ(replies of each size × that size)

On arrival  requests a day = newsletters × ⌈images ÷ 4⌉ × 4
Fixed       reply bytes a day = 768 × 262,176 = 201,351,168

Metered, low   = B                    each reply counted once
Metered, mid   = B + 4,151 × N        each request and reply counted once
Metered, high  = 2 × (B + 4,151 × N)  every byte counted in and out
Relay   = lowest of: plan + $0.03 × max(0, metered ÷ 2³⁰ − included GiB), for plans that allow N
Gateway = 1.0695 × (server + €1 × max(0, 1.05 × B ÷ 10¹² − included TB))
```

The gateway adds 5% for headers and retransmission. The relay figures don’t. Every padded reply crosses both networks, so both bills include it. I assume all traffic is in North America or Europe. Token traffic isn’t included. The [method notes](relay-research/method.md) explain every column in the cost table.

### Monthly results for a typical reader

| Readers | Schedule | Requests | Replies | Relay | Gateway | Total | Per reader |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 50 | On arrival | 0.14 million | 0.04 TB | $16–17 | $19 | $35–36 | $0.70–0.73 |
| 50 | Fixed | 1.2 million | 0.30 TB | $23–32 | $19 | $43–51 | $0.85–1.03 |
| 200 | On arrival | 0.58 million | 0.15 TB | $19–24 | $19 | $38–43 | $0.19–0.21 |
| 200 | Fixed | 4.6 million | 1.2 TB | $83–118 | $20 | $103–138 | $0.51–0.69 |
| 1,000 | On arrival | 2.9 million | 0.77 TB | $71–93 | $19 | $90–112 | $0.09–0.11 |
| 1,000 | Fixed | 23 million | 6.0 TB | $411–585 | $25 | $436–610 | $0.44–0.61 |
| 10,000 | On arrival | 29 million | 7.7 TB | $456–677 | $41 | $497–718 | $0.05–0.07 |
| 10,000 | Fixed, $250 plan | 230 million | 60 TB | $1,930–3,671 | $100 | $2,030–3,771 | $0.20–0.38 |
| 10,000 | Fixed, $1,000 plan | 230 million | 60 TB | $2,607–4,348 | $100 | $2,707–4,449 | $0.27–0.44 |

**Why 10,000 fixed readers have two rows.** The plans also advertise an average request rate: 1, 5, 100 and 1,000 a second. These readers average 89 a second over the month and 133 while awake. The $250 plan advertises 100. The relay doesn’t say how it averages. The same question affects heavy readers in a beta: 200 of them average 1.4 a second while awake, above the $15 plan’s 1. If that rate is enforced, their total rises from $50–67 to $85–102.

The 10,000-reader rows use the larger CPX21. The [full table](relay-research/costs.csv) also has 100,000 readers. Those rows only extend the formulas to one server, and the fixed one exceeds every published rate. Size the real thing and negotiate before relying on them.

### What moves the total

| Change | 1,000 readers | 10,000 readers |
| --- | ---: | ---: |
| On arrival, typical | $90–112 | $497–718 |
| Light readers | $40–45 | $138–193 |
| Heavy readers | $152–235, or $344–428 if the average rate is enforced | $1,115–1,951 |
| Only small images | $74–80 | $330–389 |
| More large images | $108–147 | $675–1,067 |
| Fixed, 16 hours awake | $436–610 | $2,030–3,771, or $2,707–4,449 if the average rate is enforced |
| Fixed, always awake | $524–785 | $3,585–6,197 |

- **Cache.** On arrival, a hit saves less than you’d expect. If a newsletter’s 12 images include one hit, the app still sends 12 requests, because a cover fills the gap. Four hits save a whole batch. On a fixed schedule a hit saves nothing on either bill. A shared cache at the gateway wouldn’t help either, because every reader still gets a full reply. It would also be a store of image addresses, so don’t build one.
- **Invalid traffic.** Anyone who finds the relay address can send it junk, and our gateway rejects it only after the relay has counted it. Turning off the gateway doesn’t stop that bill. Hetzner’s cost alerts aren’t caps either.
- **Tokens.** Each reader needs about 18 MB a month of token traffic for 1,152 tokens a day. At 10,000 readers that’s about 180 GB, or $5–10 if it goes through a relay at $0.03 per GiB. It may also need its own relay plan, from $15. Issue tokens in daily batches. One request per token would add 346 million relay requests a month. Batching doesn’t reduce signing: 10,000 readers need 133 signatures a second on average, about 8% of one core on this Mac.
- **Processing.** On this Mac, `openssl speed` ran 32,322 X25519 operations a second and AES-128-GCM at 7.8 GB a second. By that measure, 133 fixed-schedule requests a second need 0.9% of one core, or 7.6% if every reply were 4 MiB. This counts only one key exchange and the encryption. Benchmark tokens, TLS, DNS and image checks on the real server.
- **Memory.** Holding fixed replies until a common release time takes about 350 MB on average for 10,000 readers. If they all sent at once, it would take 10.5 GB, and the CPX21 has 4 GB. Test bursts and overload before growing, on the backup gateway too.
- **Unknown charges.** I have no quote from Fastly, Cloudflare or ohttp.io. As an illustration only, Fastly’s [public CDN rates](https://www.fastly.com/pricing) are $0.12 per GB after 100 GB and $0.01 per 10,000 requests after 1 million. For B + 4,151N bytes, that gives $139 for 200 readers and $746 for 1,000 on the fixed schedule, before any minimum. Those rates stop at 10 TB and 100 million requests, so I left larger cases blank.

## Privacy against convenience

The [latency note](private-reading-latency.md) works out the first two columns. All three start when the Mac queues the images, and assume an awake Mac, an empty queue and no failures. The 30-second and fixed schedules are proposals.

| | Current defaults | On arrival, 30-second slots | Fixed, every five minutes |
| --- | --- | --- | --- |
| Mean wait for the first batch | 15 min 30 s | 15 s | 2 min 40 s |
| Mean wait until 12 images are settled | 16 min 35 s | 1 min 15 s | 12 min 40 s |
| Mean wait until 32 images are settled | 19 min 18 s | 3 min 45 s | 37 min 40 s |
| Images too big to load, in my typical mix | None | None | 10% |
| Chance that all 12 images load | All, unless a host fails | All, unless a host fails | 28% |
| Downloads per typical reader a month | 0.8 GB | 0.8 GB | 6.0 GB, or 9.1 GB always awake |
| Relay can tell when images are fetched | Yes. That’s up to 30 minutes after sync | Yes, soon after sync | Not from counts or sizes. Times and errors may still show it |
| Relay can estimate how many images | Yes, in batches of four | Yes, in batches of four | Counts and sizes are fixed. Timing, failures and missed intervals can still give clues |
| Opening a message changes image traffic | Not in lab tests | Must be tested | Must be tested |

“Settled” means each image has loaded or become a placeholder. For `r` batches, the fixed mean is 150 + 300 × (r − 1) + 10 seconds. The 28% is 0.9¹², which treats image sizes as independent.

**Test 30-second intervals first.** The fixed schedule stays an internal experiment until it passes the [traffic test](#extra-tests-for-stronger-claims) and shows acceptable image coverage and battery use.

**Rules for the fixed schedule**

- **One release time.** Release every reply 10 seconds after its request arrives. That covers the 8-second limit for image hosts. Send covers, errors and full-queue replies at the same moment.
- **One fetch per image.** If an image and its headers are over 256 KiB, the reply says so, padded like any other, and the app shows a placeholder for good. It never asks again. Shrinking images at the gateway would fix most of these, but adds image decoding to a server that handles hostile files. If the internal test shows too many placeholders, try it in a separate process with no network access.
- **Backlogs.** A 16-hour day has 768 slots, so a heavy reader’s 350 images fit. A burst late in the day can wait until morning. The queue holds 512 images now. Turn away images above that limit, drop any that have waited a day, and count both as missing. Never send extra batches to catch up.
- **Phase.** Give each Mac a random offset within the five minutes, and change it daily. One steady offset can help the gateway link a reader’s requests. Send one batch per interval at that offset, whether or not earlier batches have finished, and skip intervals the Mac slept through. Use offsets for 30-second slots too.
- **Battery.** Nobody has measured it. Pause on Low Power Mode and on expensive or constrained networks. The relay will see those pauses.

## Who can learn what

| Party | Learns | Doesn’t learn on its own |
| --- | --- | --- |
| Relay | Reader’s IP address, that they use Delight, times, sizes, and fetch volume when fetching on arrival | Image addresses or contents |
| Relay’s host | The same connection details, plus whatever it logs | Image addresses, unless it also serves the image |
| Our gateway | Image address, image, time, and which requests came together | Reader’s IP address |
| Our token issuer | Account or invite, and the reader’s IP address unless passes are fetched through a relay | Which images the tokens paid for |
| Image host | Our gateway’s address, the image address, when it was fetched | Reader’s IP address, or whether they opened the message |
| Mail provider | Everything it already sees, including read status | Image fetches, unless it also hosts the image |

**Our company sits in two of those rows.** In the beta we see a reader’s IP address when we issue passes and image addresses at the gateway. Blind tokens stop us matching the two by token alone. Timing, a unique image address or a support request could still connect them. Fetching passes through a relay narrows this, so do it in the beta if the relay allows a second gateway address.

**Two operators can undo the split.** The relay and gateway could match times and sizes and link readers to images. So could someone watching both networks. In one test on Apple’s iCloud Private Relay, researchers who saw both sides matched flows with a [97% true positive rate](https://people.cs.umass.edu/~amir/papers/AsiaCCS23-Private-Relay.pdf), using 100 packets per flow and a false positive rate of 1 in 1,000. That isn’t a figure for mail images. Contracts and separate hosting lower the risk but can’t remove it.

**An ordinary-looking image address can identify a recipient.** In a 2018 study, [69% of HTML newsletters](https://arxiv.org/pdf/1806.04033) contained tracking elements. In a 2025 study, nearly 90% of tracking pixels at the end of its sample, December 2024, had [no URL parameters](http://wwwusers.di.uniroma1.it/~mei/ewExternalFiles/Hard_to_See_Harder_to_Block_Exploring_the_Challenges_in_Email_Tracking_Pixels_Detection.pdf). Our [image policy](../Sources/MailCore/Privacy/ImagePolicy.swift) looks for the reader’s address, in several encodings, in the host, path and query. It looks for named recipient fields only in the query, and it can’t recognize a random token in a path. Measure how much addresses vary between readers, and keep **Never Load** for people who don’t want to send this signal. Links, replies and read receipts can still send others.

**A small beta is a small crowd.** With 20 invited readers, we know all of them by name. Tell people roughly how many Macs drew passes this week, not just how many enrolled. That count says nothing about who fetched images.

## Compared with Apple

| | Apple says | A Delight beta could say |
| --- | --- | --- |
| Operators | “[two separate relays operated by different entities](https://www.apple.com/legal/privacy/data/en/mail-privacy-protection/)” | One independent relay, plus a gateway we run |
| Who reads the image | Apple says it doesn’t learn the content | Our gateway does |
| Opening | Content loads in the background “regardless of whether you engage with the email” | Eligible images are fetched ahead of time when the Mac is awake and online. Opening doesn’t change that, once the release build passes its tests |
| Direct loading | When private loading fails, a reader can [choose to load content without it](https://support.apple.com/en-us/102289) | A similar choice, one message at a time, with a warning. Not built for private mode yet |
| Not covered | [Links and attachments](https://support.apple.com/guide/iphone/use-mail-privacy-protection-iphf084865c7/ios) | The same |
| Known trackers | Not described | We skip the ones we recognize |
| Unique addresses | Not described | The sender can learn that your copy arrived |
| Request sizes | Not described | Requests have a fixed size. Replies come in a few sizes |
| Crowd | No figure | The number of Macs that drew passes |
| Logs | Not described on the Mail page | Each operator’s written retention period |

Apple’s Mail page doesn’t name the two operators. In the proposed beta, Delight knows the customer and also operates the gateway that reads image addresses. Blind tokens protect one part of the exchange. We have no basis for claiming equivalent or stronger privacy.

## Controls the gateway needs

### Authorization

Use one [Privacy Pass](https://www.rfc-editor.org/rfc/rfc9578.txt) token of type 0x0002 for every request, including cover requests. The issuer signs it blind, so a spent token doesn’t show who received it.

1. An invite code becomes a random credential for that installation, kept in Keychain.
2. A separate issuer service checks it and signs the same number of tokens a day for every installation: 1,152 on the fixed schedule, or 600 on arrival, where a heavy reader uses 400. If the two schedules run together, give both 1,152, so the count doesn’t reveal the schedule.
3. **Tokens don’t expire on their own**, so use a new issuer key for each UTC day. Sign only with today’s key, never tomorrow’s. The gateway accepts a key from midnight that day up to, but not including, midnight two days later. After someone is removed, their last token stops working in under 48 hours. There’s no grace period: the clock allowance in the lab covers request dates only.
4. Each installation gets a fixed, randomly chosen five-minute mark in the UTC day for its refill, so refills are 24 hours apart. A new installation gets that day’s batch at once, and starts the fixed schedule only at its next scheduled refill. Spend the oldest valid tokens first. If a refill fails, keep using valid tokens until they run out or expire, then show placeholders. A Mac that wakes with no valid tokens fetches that day’s batch after a few random minutes, which can leave a gap before its next refill. Opening a message never triggers one.
5. The gateway records each token as spent before it fetches, in one step that can’t succeed twice. That record must survive a restart, and every gateway that accepts the same issuer key must share it. If the record is unavailable, refuse the request. A second encryption key doesn’t stop someone spending one token twice.
6. Issuing, removal, key cutoffs and the spent record all follow one trusted clock. If a gateway can’t confirm the time, it refuses the token. Delete a day’s spent records only after every gateway has stopped accepting that day’s key.
7. Every token names the same issuer, the same gateway and an [empty redemption context](https://www.rfc-editor.org/rfc/rfc9577.html#section-2.1.1). Nothing in the challenge may differ between readers.
8. The token goes inside the sealed request. Never show the same token to the relay, or the two operators could join their records on it. Remove it before contacting the image host. The header takes 509 of the 4,096 bytes, so a few more long addresses won’t fit.

At 32 bytes a token, two days of spent records for 10,000 readers take 492 MB if each sends 768 a day, or 737 MB if each spends all 1,152. Indexing and disk copies come on top.

**Issuing needs its own path.** A full daily batch is about 298 KB each way, so it can’t use the 4,096-byte image request. Give the issuer its own address, size limit, rate limit and budget. [Batched issuance](https://datatracker.ietf.org/doc/draft-ietf-privacypass-batched-tokens/) is still a draft, in the RFC Editor’s queue.

We’d run both the issuer and the gateway. [RFC 9576 §4.1](https://www.rfc-editor.org/rfc/rfc9576.html#section-4.1) says that arrangement needs issuing and spending to be separated, for example in time or network path. That’s a condition for the privacy claim, not proof of it. The issuer still knows the account, and image addresses or timing can still identify a reader. For the public release, fetching tokens through a relay is required. Private Access Tokens don’t fit, because they [fail when the app is in the background](https://developer.apple.com/videos/play/wwdc2022/10077/). Apple’s pages disagree about App Attest on the Mac, so don’t depend on it. The [privacy research](relay-research/privacy.md) compares every option.

### Fetching safely

[RFC 9458](https://www.rfc-editor.org/rfc/rfc9458.html#section-6.3) recommends a mechanism such as an allowlist, so gateways aren’t misused to reach arbitrary hosts. Real mail needs any public host, so these replace it:

- Accept only `GET` over HTTPS on port 443, to a DNS name. Reject IP addresses, credentials and other ports.
- Look the name up once. Reject the request if any returned address is private or special-purpose under the IANA [IPv4](https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry.xhtml) and [IPv6](https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry.xhtml) lists, including IPv4 addresses mapped into IPv6. Also block multicast, cloud metadata services and our own public addresses, which those lists don’t cover.
- Connect to the exact address that was checked, and verify the certificate against the original name. Don’t look it up again. Enforce the same rules in a separate firewall.
- Don’t follow redirects at first. If too many images need them, allow two and repeat every check.
- Return only common raster images, up to 4,000,000 bytes, within 8 seconds. Send no cookies, referrer or reader details.
- Limit requests per host, per network and overall. Have a switch that stops fetching at the gateway and a second one that stops the relay, because each bills separately.
- Use an honest user agent, publish an abuse address, and don’t evade sites that block us.

The [full checklist](relay-research/gateway.md#safe-outbound-fetch) has the details. Some sites act on a plain `GET`, such as an unsubscribe link, so nothing here makes a fetch harmless. Queue only addresses that appear as images.

**Hetzner could still object.** Its [cloud terms](https://www.hetzner.com/legal/cloud-server/) forbid “The scanning of foreign networks or foreign IP addresses”, and it can [lock a server without notice](https://www.hetzner.com/legal/terms-and-conditions/). Someone abusing our gateway could look like a scanner. Get its written view before opening the gateway to any host. OVHcloud US bans anonymization services and public proxies on its [VPS and public cloud](https://us.ovhcloud.com/legal/service-specific-terms/), and Railway [bans operating proxies](https://railway.com/legal/acceptable-use), so I ruled them out.

### Keys

- **What ships in the app.** Only public parts: the gateway’s current and next public keys, and the public half of our signing key. The private signing key stays offline. The gateway’s private keys stay on the gateway.
- **Key list.** From the beta on, the offline key signs a list of the issuer keys and the gateway keys the app may use. A built-in gateway key works only while the list includes it. Each list has a version number and is valid for 8 days, and we sign a new one weekly. The app gets a fresh list before first use and at least every 24 hours, including after sleep. If it can’t, or the list is older than one it has seen, fetching stops.
- **Rotation and leaks.** Rotate gateway keys monthly with a short overlap, then delete the old private key. Publish fingerprints somewhere we don’t host. If a gateway key leaks, switch it off and publish a higher version without it. Apps move to another listed key or wait for an update. Someone who can replay an old list to an app could keep the leaked key in use there for up to 8 days.
- **Expired app.** If the built-in gateway keys have expired, private images stay off until the app updates. The updater doesn’t depend on the relay.
- **Public.** Record each list in a public log. Fetch the list and the log proof through the relay, so the check doesn’t reveal the reader. Two matching copies from places we control prove little. The log is what lets others spot a key made for one reader.
- **Always.** If every key has expired, or the copies differ, stop fetching. Different keys for different readers would let us recognize them.

### Logs

| Party | Keep | Never keep in logs |
| --- | --- | --- |
| Gateway | Hourly counts by outcome and reply size, for 30 days | Image addresses, hosts, tokens, IP addresses, per-request times |
| Gateway, to work at all | Spent tokens until that day’s key retires, at most two days. Replay entries for up to 10 minutes | Which image a token paid for |
| Issuer | The account while it’s active, and tokens issued per day for 30 days. Delete the account within 30 days of removal, including from support records. Let backups expire within another 30 | IP addresses, or anything about spending |
| Relay | What its agreement allows: request records for 90 days, billing totals indefinitely | IP addresses in its own or its hosts’ logs, support records and backups. Get that in writing. It has to handle them briefly to pass traffic and limit abuse |

The Swift lab reports each request to its test ledger. The separate Go service logs aggregate counts and [checks for expired claims](../Services/ImageGateway/internal/gateway/service.go) every 30 seconds while running. A claim’s expiry determines whether the gateway accepts a request. Deletion from disk may take longer. Verify retention on the deployed storage, turn off access logs and crash dumps throughout the hosting stack, and keep the state directory out of backups. Only the relay and its hosts can attest to their own logging practices.

### Proving what runs

An ordinary server can’t prove what software it runs. We can publish the source and a reproducible build, and that still won’t show what’s deployed. [Google Confidential Space](https://docs.cloud.google.com/confidential-computing/confidential-space/docs/confidential-space-overview) could tie the gateway’s key to a published build and isn’t one of the relay’s hosts. It wouldn’t prevent timing analysis or prove the operators are independent. Consider it after the beta, before making any claim that readers can verify the gateway.

### When something fails

The app shows placeholders if the relay, gateway, key or tokens fail. It never loads directly on its own. A direct load would be a separate choice for each message that says it reveals your IP address. The app offers direct loading only in **Ask** mode today.

## Plan

Run `scripts/image-gateway.sh rehearse` from the repository root to repeat the local test. The [runbook](../Services/ImageGateway/README.md#try-it) describes the checks, reports and remaining requirements, including the [loopback mapping for Linux containers](../Services/ImageGateway/README.md#rehearse-in-linux-containers). A passing rehearsal doesn’t authorize a vendor account or live traffic.

| Stage | Work | Move on when |
| --- | --- | --- |
| 0. Local | Rehearse the managed relay interface and gateway with our own services and synthetic images. Check the applicable account terms and set a spending stop before sign-up | The local path works, the owner approves the account and budget, and the planned benchmark fits the terms and limits. Clarify anything outside that scope first |
| 1. Hosted benchmark | Accept authenticated relay traffic and fetch only from test hosts we own. Verify retry behavior, then add tokens, keys, log rules and safe fetching, with two gateway copies sharing the spent-token record. Get the [independence conditions](#independence-conditions) in writing | Gates 1–9 pass with test images. Review the contracts, data agreement, third-party content obligations and privacy assessment with counsel. Get written confirmation for real newsletters from the relay and Hetzner, plus consent under §2.2.1(i) or effective exclusion of covered data |
| 2. Internal | Open the fetcher to any public host. Use new test mailboxes subscribed to real newsletters | Gates 10 and 12 pass. An outside review of the client, gateway and issuer has no serious finding open. Both written clearances also cover invited readers |
| 3. Beta | Invite 20 to 200 people who opt in, using 30-second slots | Gate 10 holds for four weeks. The synthetic versions of gates 5 and 6 pass on every release |
| 4. Public | Issue tokens through a relay, log keys publicly, run the second gateway in earnest | The four cases below pass |

**The fixed schedule is optional.** If selected, test it internally in stage 2. Set its target for missing images on one set of data and pass it on another. Then it needs gate 11 and the traffic test. Only then offer it to volunteers, who should be told that senders still see each fetch and that some images won’t load.

**Four cases for stage 4**

| Case | Must hold |
| --- | --- |
| Everything healthy, under expected load and a burst | Gates 1–10 and 12 |
| One gateway down | Start with both up and run gate 8. Then stop one. Gates 1–7, 9, 10 and 12 pass on the other. It refuses tokens already spent and accepts fresh ones. So does the stopped one when it returns |
| Issuer down, tokens in stock | Images keep loading until the tokens run out or expire |
| Issuer down, no tokens, or a new install | Placeholders only, and no direct request |

Go back to placeholders at any stage if the app makes a direct request nobody asked for, or if a planted value in a log, a double-spent token or an unapproved relay host turns up.

### Launch gates

These thresholds are engineering proposals. Agree on them before collecting results. If 1,000 independent tries have no failure, the true failure rate could still be up to 0.3%, with 95% confidence. Report the sample size with every result.

| # | Must be true | Test |
| ---: | --- | --- |
| 1 | The signed release build works end to end | It fetches and shows planted images through the real relay and gateway. Without this, a disconnected build would pass gates 5 and 6. 1,000 replies of each size arrive byte for byte. The largest request that fits, with its token, works, and one byte more is never queued. The same goes for the largest reply. A reply that’s cut short, too long or altered is refused |
| 2 | Slow images work | 100 of the largest replies, each held for 10 seconds, arrive with time to spare at every timeout. Separately, 80 requests at once from 20 readers behind one IP address aren’t blocked |
| 3 | Each side sees only its half | In 1,000 requests with planted values, no reader IP address reaches the gateway and no planted image address reaches the relay leg. A different relay account is refused |
| 4 | We know what’s billed | The relay gives a written definition or separate counters. Run equal numbers of requests with 65,568-byte and 4,194,336-byte replies, separately. Both must match the same one of our three formulas within 2%, in bytes, before any allowance. Valid and invalid traffic both stop at the agreed spend |
| 5 | Opening changes no image traffic | Under a controlled clock, run 500 synthetic messages opened, and again with a click elsewhere instead. The images requested, slot order, lookups, message lengths, saved images and evictions match, on open connections too. The sealed bytes always differ, so don’t compare those. With a live clock, times stay within a limit set beforehand. Track mail sync separately |
| 6 | Failures stay closed | With the relay, gateway, keys and tokens each off, 100 opens cause no direct request. Repeat after a restart, a sign-out and a mode change |
| 7 | The fetcher resists misuse, and nothing retries | Forbidden destinations are refused before any connection. Bad certificates, wrong file types, oversized and slow replies are refused from a permitted test host. Test the production rules, not the stage 1 list of allowed hosts. Each image reaches the test host at most once: never if the failure came before forwarding, once if it came after |
| 8 | A token works once, and keys can be withdrawn | 100 different sealed requests spend one token at the same moment across two running gateway copies. Exactly one succeeds. None succeeds later, after a restart or a failover. An unused token works just before its key’s cutoff and fails just after, with the copies’ clocks set apart. A withdrawn gateway key, an older list and a blocked list refresh each stop fetching. Fresh tokens and keys work each time |
| 9 | Our logs match the promise | A scan of every log we control finds no planted address, token or IP address. Records expire on time in a test with shortened periods, and the live settings match. Restoring a backup doesn’t bring expired records back. The relay’s promise is in writing, including that only billing totals are kept for good |
| 10 | Images are ready | At least 95% of eligible images are saved 15 minutes after the Mac queues them. Decide what’s eligible first, and count failures and dropped images as misses. Use at least 2,000 images. Report each reader, first and later runs, backlog, power state, times the Mac ran out of tokens, and time to a complete message |
| 11 | The fixed schedule is cheap on battery | Over 8 idle hours it uses at most 2 percentage points more than having it off. Use the same Mac and settings, alternate the two, repeat at least five times and report the spread |
| 12 | We know how much addresses vary | Two accounts subscribe to 100 newsletters. Line up matching parts of each message, then publish the share of matched images whose addresses differ. Report unmatched images separately. Some differ for other reasons, such as language, and identical addresses can still track |

### Extra tests for stronger claims

Both use made-up traffic. Choose the models, groups and limits first, and test on Macs and days that weren’t used for tuning. Publish the score and its upper bound, not just a pass.

| Claim | Test | Pass |
| --- | --- | --- |
| “In our test, the records we keep didn’t link a pass to a person” | Give 20 test installations on one schedule equal activity. Using only the issuer and gateway records we keep, guess who spent each token. Report a guess from metadata alone, and a separate result for live observation, which may do better | At most 172 right out of 3,000 independent guesses. Chance is 150. That keeps the matcher’s true rate under 6.5% |
| “In our test, traffic near the Mac didn’t show when mail arrived” | Capture equal numbers of mail and no-mail hours at a point we control in front of the relay. This stands in for the relay’s view, which we can’t see. Include slow images, first-byte times, errors, reconnections and sleep. Train a classifier, then test it on new hours. Repeat for light against heavy hours | At most 1,544 right out of 3,000 independent hours, for each comparison. Chance is 1,500. That keeps the classifier’s true rate under 53% |

Both limits use one-sided 95% confidence bounds and hold only for independent trials. Repeated guesses about one Mac or one day aren’t independent. Use a bound that allows for that grouping, and hold it to the same 6.5% or 53%. If there’s nothing to find, each test passes about 97% or 95% of the time.

A pass doesn’t prove that records can’t be linked or that arrival times are hidden. It shows that these methods didn’t do much better than guessing. The first test is about our own company, because we hold both sets of records. The relay never sees a pass.

Private test results stay on the tester’s Mac. A server that received the time of each open would recreate the signal we’re trying to hide.

### When to change course

| If | Then |
| --- | --- |
| Oblivious Network won’t permit this use, or won’t meet the independence conditions by the date you set | Ask Fastly for a quote, then ohttp.io. They must meet the same conditions |
| Its hosts include Hetzner | Move the gateway to Lightsail, once the relay has excluded AWS in writing |
| `Content-Length` is missing | Change our client to read to the end of the reply, refuse anything past 4,194,336 bytes, require the final size to be one we expect, then decrypt and check the format. On the fixed schedule, only 262,176 bytes is right |
| Hetzner objects | Move the gateway to Lightsail, after checking its terms for this use |
| Blocked images alone push gate 10 below 95% | Try one other hosting company, then show placeholders. Don’t disguise the gateway |
| The fixed schedule fails its traffic test, or you decline it | Keep 30-second slots and keep saying the relay can estimate image activity |
| No independent relay agrees | Don’t ship. Running both ends ourselves gives no protection from us |

## Legal points for a lawyer

This isn’t legal advice. The relay handles reader IP addresses for us, and those can be personal data, so sign its data agreement before real newsletters. Image addresses can hint at health, politics or religion. Write a privacy assessment, and have counsel check the privacy notice, transfers between countries and what mail the service may carry. Some health mail may fall under the relay’s protected-health clause. France’s regulator published a [recommendation on email tracking pixels](https://www.cnil.fr/sites/default/files/2026-04/recommandation-pixels_de_suivi.pdf) in April 2026. It mainly concerns senders.

## What I couldn’t verify

- Oblivious Network’s uptime, timeout, billing direction, live hosts, ownership, staff access or how it applies its request rates. I read its pages and sent nothing through its relay.
- Prices, minimums and internal log retention for Fastly. Prices and limits for Cloudflare’s relay and ohttp.io.
- How many image hosts block data centers, and whether US or European addresses do better.
- The real number and size of images in readers’ mail. The cost table and the waits both depend on them.
- Battery use, and whether any of the token libraries have had an independent security review.

Send Later is a separate project and isn’t covered here.

## Verification

Separate investigators checked managed relays, gateway hosting and privacy claims. Three subsequent reviews covered the cost model, proof of operator independence, billing uncertainty, reply sizing, key retirement, token reuse after failover and statistical limits. A final independent calculation matched all 350 numeric or intentionally blank fields in the 25 cost scenarios. The [method](relay-research/method.md) states the units, limits and assumptions.

The revised design requires both issuer and gateway keys in the signed authorization list from the beta onward. It also separates the strict token expiry cutoff from the allowance for request clock differences. These are design decisions. A successful key withdrawal and a failed spend past the cutoff still need to be demonstrated in a deployment.

## Research notes

- [Oblivious Network terms and a proposed question for the vendor](relay-research/oblivious-terms.md)
- [Relay operators](relay-research/relays.md)
- [Gateway hosting, terms and safe fetching](relay-research/gateway.md)
- [Privacy claims, tokens and keys](relay-research/privacy.md)
- [Cost table](relay-research/costs.csv) and [how it’s calculated](relay-research/method.md)

The notes compare alternatives and document sources. This decision record defines the proposed beta.
