# Who can run Delight’s first hop?

This survey supports the [relay decision](../relay-infrastructure.md). The team checked
public offers on 24 December 2026 without creating accounts, contacting vendors or
sending traffic. A public signup page tells us how to apply. It leaves permitted use,
the underlying host, retention and interoperability to confirm.

## What the relay has to do

Route every request to a single Delight gateway over HTTPS. Remove identifying headers,
leave the encrypted body untouched and disable caching and unsolicited retries.
[Oblivious HTTP](https://www.rfc-editor.org/rfc/rfc9458.html#section-6.2) lets the
relay see the gateway and outer traffic. Only the gateway opens the sealed request.
The relay shouldn’t need a private decryption key, a reader ID or any mail credentials.

The [lab client](../../Labs/PrivateReading/Sources/PrivateReading/RelayClient.swift)
expects a successful response with a known length. The
[message format](../../Labs/PrivateReading/Sources/PrivateReading/Envelope.swift) has
four possible reply sizes. Each exceeds the nominal binary size by 32 bytes, so the
largest one fails under a 4 MiB ceiling. Four of those replies together need 16,777,344
bytes before outer headers. Verify all four lengths with simultaneous requests, slow
image hosts and several readers behind one address. The
[lab relay](../../Labs/PrivateReading/Sources/PrivacyParties/Relay.swift) has a
10-second timeout on its gateway connection. Test a longer timeout before any
experiment that holds replies for 10 seconds.

## Oblivious Network

The [provider page](https://oblivious.network/docs/ohttp/providers/),
[quick start](https://oblivious.network/docs/oblivious/quickstart/) and
[domain documentation](https://oblivious.network/docs/oblivious/domain/) describe
public signup and a path on a shared domain for each configured relay. Use the same
path for every reader. The [about page](https://oblivious.network/about) names a US
company and two people. It doesn’t establish ownership or who has administrative access.

The [rate card](https://oblivious.network/pricing) gives request allowances and
regional bandwidth rates. At $15 per month the entry plan includes 2.62 million requests
and 2.63 GiB. A million requests with only the smallest replies total 64.93 GiB if
requests and replies count once each. That costs about $16.87 in North America or
Europe. Using the largest replies instead takes about 3,910 GiB and costs $132.23.
The bandwidth meter and the period over which the provider averages requests per
second are still open questions. See the [cost model](method.md).

- The [protocol reference](https://oblivious.network/docs/oblivious/reference/)
  describes unchanged bodies and request length forwarding. Check response lengths on
  the wire. The [FAQ](https://oblivious.network/faq) describes large messages, optional
  rate limits and client certificates, but the [roadmap](https://oblivious.network/docs/oblivious/roadmap/)
  still lists mutual TLS as planned. Confirm whether our tenant can be distinguished
  from another customer.
- The [privacy notice](https://oblivious.network/privacy) and
  [data processing agreement](https://oblivious.network/data-processing) distinguish
  handling a connection from keeping its records. Confirm how long individual requests
  can be associated with a minute, region, byte count, duration and gateway URL.
  Ask whether only aggregate billing totals survive 90 days.
- Annex 3 lists six potential relay hosts. Require the operator to name its active and
  backup hosts and explain what happens during an emergency. Check the hosts’ own
  logging, TLS termination, support and DNS arrangements.
- Check [the terms](https://oblivious.network/terms) and any plan conditions before
  signing up. The [26 December review](oblivious-terms.md) distinguishes a controlled
  synthetic benchmark from fetching images chosen by real senders. Get written
  answers to the [use and data questions](oblivious-terms.md#the-question-to-send)
  before using real mail.
- The [published software](https://github.com/orgs/obliviousnetwork/repositories)
  includes test and library code. The [OHTTP library](https://github.com/obliviousnetwork/ohttp/blob/2d50174a16abc7ee55586b732f54efb96089e069/README.md)
  doesn’t establish which build runs in production.

## Alternatives with a managed relay

**Fastly** made its [OHTTP Relay generally available](https://www.fastly.com/release-notes/q2-2023).
The [product guide](https://docs.fastly.com/products/oblivious-http-relay) describes
sales onboarding, a customer-operated gateway and a narrow set of forwarded headers.
Its billing units include traffic and blocks of 10,000 requests. Customer metrics omit
identifiers. Internal retention, service minimums, timeouts and response limits still need
a written answer. The [general price list](https://www.fastly.com/pricing) and
[Compute limits](https://docs.fastly.com/products/compute-resource-limits) don’t establish
relay rates or limits. [Firefox](https://www.fastly.com/blog/firefox-fastly-take-another-step-toward-security-upgrade)
and [Chrome](https://www.fastly.com/blog/fastly-and-google-partner-to-enhance-your-privacy-while-protecting-chrome)
are public deployments.

**Cloudflare** requires admission to its
[closed relay beta](https://developers.cloudflare.com/ohttp/relay/get-started/).
Its [retention policy](https://developers.cloudflare.com/ohttp/relay/reference/legal/)
covers device and IP information for about 124 days. That conflicts with Delight’s
proposed retention policy. The [customer metrics](https://developers.cloudflare.com/ohttp/relay/reference/metrics/)
expose a different subset of the data. The
[gateway price](https://developers.cloudflare.com/changelog/post/2026-12-10-ohttp-gateway-launch/)
buys the decrypting service. The [suite documentation](https://developers.cloudflare.com/ohttp/)
excludes putting both roles on Cloudflare.

**[ohttp.io](https://ohttp.io/)** announced a
[private beta](https://ohttp.io/news/ohttp-relay-beta) in October 2026. Verify
ownership, permission to carry mail image requests, fees, hosting and log retention
before testing. Its [service notes](https://ohttp.io/llms.txt) discuss authorization
options and limitations.

## Services with other purposes

The review found no public offer from the following services to relay Delight’s
requests to our own gateway. Private contracts may differ.

| Provider | What the public material covers |
| --- | --- |
| Apple | [Private information retrieval](https://github.com/apple/pir-service-example/blob/441bb43a00ecb4f545f4aa7b8532528149b9fc5d/Sources/PIRService/PIRService.docc/PrivacyExplanation.md) and [onboarding](https://github.com/apple/pir-service-example/blob/31c1258a141c3a7cdd79e840b08f9a0cb29ebb48/Sources/PIRService/PIRService.docc/Onboarding.md) for approved caller identification and URL filtering apps. [Mail Privacy Protection](https://www.apple.com/legal/privacy/data/en/mail-privacy-protection/) describes Apple Mail. |
| Google, Mozilla, ISRG | [Safe Browsing](https://developers.google.com/safe-browsing/ohttp/reference) operates a gateway. [Firefox](https://blog.mozilla.org/en/firefox/partnership-ohttp-prio/) uses a third party. [Divvi Up](https://divviup.org/blog/ohttp-now-available/) asks subscribers to supply their own relay. |
| Akamai, AWS, Microsoft | [Akamai](https://www.akamai.com/blog/cloud/powering-and-protecting-online-privacy-icloud-private-relay) supplies infrastructure to Apple. [CloudFront](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html) forwards the source IP by default. [Azure](https://techcommunity.microsoft.com/blog/azure-ai-foundry-blog/azure-ai-confidential-inferencing-preview/4248181/) describes a confidential inference service. |
| Proton, Brave, DuckDuckGo | [Mail tracker protection](https://proton.me/support/email-tracker-protection), [Leo](https://brave.com/blog/browser-ai-e2ee/) and [Duck.ai](https://duckduckgo.com/duckduckgo-help-pages/duckai/ai-chat-privacy) provide protection inside those products. |
| OpenPCC, Payjoin | [OpenPCC](https://github.com/openpcc/openpcc/blob/95a3ae363b511bc6c0bd244f584e1ee06ddda9f9/README.md) describes a third-party operator. [Payjoin](https://payjoin.org/mailroom/) has a specific protocol and service audience. |
| Other network services | [Obscura and Mullvad](https://mullvad.net/en/blog/2025/2/11/mullvad-partnered-with-obscura-vpn), [Nym](https://nym.com/mixnet) and [Tor](https://community.torproject.org/relay/types-of-relays/) provide different transports. [INVISV](https://invisv.com/articles/service_shutdown.html) announced closure of its consumer relay. |

## Software for an independent operator

An independent company or nonprofit would need its own accounts, root access, TLS, deploy keys, logs, on-call rotation and incident response. Delight should receive aggregate availability and usage only. Keep reader-linked observability, CDN, error reporting and support access separate. The source snapshots below document starting points. Independent review and a maintenance plan are still necessary.

1. **Start with [thibmeu/ohttp-relay](https://github.com/thibmeu/ohttp-relay/blob/15f3373736126c195e622552fed9155e707ced0b/README.md) on a separately owned Node host.** The [core](https://github.com/thibmeu/ohttp-relay/blob/921e60d63fd5ff9c95812703391aa83c5617f4bc/src/core.ts) rebuilds request headers and removes cookies and connection-specific response headers. The [Node server](https://github.com/thibmeu/ohttp-relay/blob/7f4d1ff86842690ef51cb196a68d3b9bfe309b6f/src/server.ts) has a 30-second socket timeout and streams the response. There’s no obvious response ceiling in this path. Test request framing and all four reply lengths through the deployed stack. Use HTTPS on ingress, allow only one HTTPS gateway, narrow methods and headers, and disable access logging.
2. **[Cloudflare’s example Worker](https://github.com/cloudflare/privacy-gateway-relay/blob/f6125d4bfcf9308c8941641c96261ee0865969ad/README.md)** follows an older draft. The [handler](https://github.com/cloudflare/privacy-gateway-relay/blob/02e16fb0a8dc9cf1ca94d1996f2a3f23def6ff79/index.js) checks the request media type and returns the upstream response. Check the [license](https://github.com/cloudflare/privacy-gateway-relay/blob/3aab7f71424e7359f64759e40942b834cc522939/LICENSE) and [runtime limits](https://developers.cloudflare.com/workers/platform/limits/) before adapting it. Verify [which headers the gateway receives](https://developers.cloudflare.com/fundamentals/reference/http-headers/#cf-connecting-ip-in-worker-subrequests), especially the reader’s IP. The [Response API](https://developers.cloudflare.com/workers/runtime-apis/response/#set-the-content-length-header) can preserve a fixed length with a fixed-length stream or value. Measure each path that reconstructs a response.
3. **[o’cloak](https://github.com/kpcyrd/ocloak/blob/1109034d7cf614cd1ba5ff8bbe030e3680703734/Cargo.toml)** supports a [fixed destination and path](https://github.com/kpcyrd/ocloak/blob/965bf8e1b3b64f635868059d7f305493a2c785ff/contrib/ocloak.conf). The [daemon](https://github.com/kpcyrd/ocloak/blob/a7a12eeb887ef6843552c64901db76a540067a2b/src/daemon.rs) streams replies without explicitly carrying over their length. Verify framing and disable request logging before a trial.
4. **[Vauchi](https://github.com/vauchi/ohttp-relay/blob/0a0c57758eaa245b5c694b44233f0b861c34a7c9/README.md)** has a [default reply limit](https://github.com/vauchi/ohttp-relay/blob/1e96aa8706c82c15451454555161ace35675cc53/src/config.rs) of 131,072 bytes. The [upstream client](https://github.com/vauchi/ohttp-relay/blob/1e96aa8706c82c15451454555161ace35675cc53/src/upstream.rs) would reject our three larger replies without configuration changes. Its deployment also needs a separate operator.
5. **A fixed reverse proxy** needs explicit [upstream TLS verification and header policy](https://nginx.org/en/docs/http/ngx_http_proxy_module.html). Disable [access logs](https://nginx.org/en/docs/http/ngx_http_log_module.html) and body spooling, suppress forwarding and tracing headers, restrict methods and media types, and check the load balancer too.

## Alternatives to OHTTP

| Design | Reader-facing operator sees | Other operator sees | Implication for Delight |
|---|---|---|---|
| HTTPS CONNECT to one fixed Delight gateway with end-to-end TLS inside | Reader IP, gateway authority, time, connection reuse and bytes | Delight receives proxy IP, TLS fingerprint, session linkage, image URL and body | Closest simpler alternative. Keep padding, batching, no identifying headers or persistent credentials. A direct CONNECT per image host would expose that host to the first hop. |
| Nested MASQUE or CONNECT through two independent proxies | Reader IP, second proxy, possibly authentication and traffic shape | Exit sees first proxy, destination host/IP, port and timing. HTTPS hides path/content from exit unless it terminates TLS. | Tunnel to a fixed gateway to keep arbitrary destinations off both proxies. Direct to sender instead exposes image hosts to exit and unique tokens to sender. |
| One ordinary VPN or forward proxy to image origins | Reader IP and origin destination, possibly DNS | Image origin sees exit IP and full image request | No split of reader and destination at the proxy. |
| Mixnet or Tor to gateway | Entry sees reader, exit sees gateway | Gateway sees exit IP and full request | Distinct transport and abuse/latency tradeoffs. No fixed 10–15 second guarantee verified. |

These visibility conclusions assume correct nested encryption, no collusion, no identifying authentication at the gateway and no DNS bypass. [RFC 9110 §9.3.6](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.6) (Jun 2022) specifies “blind forwarding of data, in both directions” and a destination identified by the request target. [RFC 9298 §1](https://www.rfc-editor.org/rfc/rfc9298.html#section-1) (Aug 2022) specifies “tunneling UDP to a server acting as a UDP-specific proxy over HTTP”. Neither automatically splits trust. [Apple WWDC23](https://developer.apple.com/videos/play/wwdc2023/10002/) documents “ProxyConfiguration” for “Network framework, URLSession, and WebKit”.

[Cloudflare double-hop](https://developers.cloudflare.com/privacy-proxy/concepts/deployment-models/) (Apr 21, 2026) states “you operate the first proxy (Proxy A), and Cloudflare operates the second proxy (Proxy B)”. That assigns Delight the side that sees readers’ IP addresses if it buys the service directly, in conflict with operating the gateway too. [Fastly](https://www.fastly.com/solutions/privacy-enablement) (n.d.) advertises “MASQUE Relay” for “general purpose web browsing”. Confirm whether it will sell a restricted first hop. No verified first-hop price or ready-made mail arrangement.

## What remains unverified

1. **Oblivious Network** — written approval for this use, binding processing terms and edge retention, active and failover hosting, provider exclusions, ownership independence, uptime history, response length, timeout, billing definition, burst limits and support. The public offer makes this the first vendor to ask.
2. **Fastly and Cloudflare** — small-app acceptance, minimums, onboarding/setup cost, numeric relay-specific limits, regional restrictions and service guarantees. Obtain internal logging/deletion details from Fastly and any shorter contractual retention option from Cloudflare. Confirm gateway hostname/path, TLS authentication and header rules for either.
3. **All operators** — only a future authorized synthetic trial can establish all four lengths, slow first byte, sustained four-request bursts, origin-observed headers, no IP leakage, cancellation, failure without direct retry and viable cost. This review used public documents only.
