# Does Oblivious Network allow Delight’s private image loading?

26 December 2026 · Review of public terms for the [relay proposal](../relay-infrastructure.md) · No vendor contact, sign-up or relay use

**The grey area is whether fetching images chosen by senders makes Delight a VPN-like proxy under §2.2.1(j).** Our reading leans toward ordinary application use. The vendor hasn’t confirmed that interpretation. Its [Terms of Service](https://www.oblivious.network/terms) also impose a separate written-consent requirement for protected health information.

| Activity | What the public terms support | Decision |
| --- | --- | --- |
| Local development with our own relay, keys and synthetic mail | This path doesn’t use the hosted service. | Proceed locally. |
| Benchmark on Oblivious Network using only controlled test images | §2.2.2 expressly allows benchmarks. The other service restrictions still apply. §2.6 describes free or trial plans if offered. It gives no general exemption. | A bounded benchmark appears permissible. Before sign-up, approve the cost and terms, check any extra conditions and agree on a spending stop. |
| Internal mailboxes with real newsletters, then an invited beta | Senders select the destinations. The proxy restriction could apply. URLs or images could identify a recipient or reveal protected information. | Get a written answer on proxying, background and cover traffic. Obtain written consent before transmitting any protected health information or reliably exclude it. Review the content obligations with counsel. |

This is a product risk assessment. The vendor’s written answer and applicable law determine what we can ship. An internal newsletter trial crosses the same destination boundary as customer mail.

## Why the proxy question is close

**For permission.** Delight sends sealed requests to one gateway we operate. Readers opt in to images in their inbox. We provide no browser tunnel, general forwarding endpoint or direct access to the relay. The vendor’s [quick start](https://docs.oblivious.network/docs/oblivious/quickstart/) even demonstrates a gateway calling a third-party test service, httpbin.org. Its [data processing agreement, Annex 1](https://www.oblivious.network/data-processing), describes receiving encrypted traffic from customers’ end users.

**For caution.** The quick start uses one known destination. With real email a sender can name any number of external hosts. Our gateway would retrieve those images and conceal the reader’s network address. That function resembles the “other similar proxy services” restricted by §2.2.1(j). The vendor doesn’t define where ordinary application use ends. A test with fixed destinations provides no answer for arbitrary sender-selected hosts. [RFC 9458 §6.3](https://www.rfc-editor.org/rfc/rfc9458.html#section-6.3) also recommends controls on a gateway’s destinations.

## Other conditions

- **Automatic and dummy requests, §2.2.1(e).** The clause covers software that generates automated requests among other activities. The [FAQ](https://www.oblivious.network/faq) instructs developers to integrate a software client, and the [examples](https://docs.oblivious.network/docs/ohttp/uses/) include background telemetry and safety lookups. A prohibition on every programmatic request would make the service hard to use. The public pages don’t settle whether dummy requests that fill a batch are acceptable. Disclose them and stay within plan limits. Seek clarification before a hosted test if it goes beyond a bounded benchmark.
- **Protected health information, §2.2.1(i).** The clause requires written consent to store or transmit data meeting the [45 CFR §160.103 definition](https://www.law.cornell.edu/cfr/text/45/160.103). A generic clinic logo alone tells us little. An image or URL linking an identifiable patient to treatment could qualify. The clause states no encryption exception. The [data agreement](https://www.oblivious.network/data-processing) acknowledges the possibility of sensitive data inside sealed messages without expressly giving this consent. [HHS guidance](https://www.hhs.gov/hipaa/for-professionals/faq/does-a-hipaa-covered-entity-bear-liability.html) distinguishes independent consumer apps from apps acting for a covered entity. That distinction alone cannot resolve what the vendor’s contract allows. Tracker filtering and user opt-in cannot guarantee exclusion.
- **Resale and load, §2.2.1(a)–(c).** Delight users get a mail client and no right to resell or configure relay capacity. Respect [plan and rate limits](https://www.oblivious.network/pricing), including cover traffic. Confirm how the provider counts four-request bursts.
- **Rights to images, §§2.5.1–2.5.4, 2.7 and 10.1.** The terms place rights and compliance obligations on customers for transmitted content, including images. They also impose indemnity obligations. Ask counsel how these apply when someone else chose the image and we can’t inspect it before retrieval. The data agreement §3.4 separately assigns responsibility for payload data.
- **Service continuity and costs, §§2.4, 4 and 8.** Paid plans can renew, refunds are limited and the provider may suspend or end service without notice. Preserve the ability to disable fetching. A failed private fetch must leave a placeholder without contacting the sender directly.
- **Publishing benchmarks, §2.2.2.** Disclosing results carries reproducibility and reciprocal benchmarking conditions. Keep any external benchmark report internal until those requirements are checked.

## The question to send

> Delight is a Mac mail app. When readers opt in, the app sends encrypted OHTTP requests after mail syncs to a gateway we operate. The gateway retrieves only images referenced in received messages from public HTTPS hosts chosen by senders. We send batches of four, including dummy requests to fill incomplete batches. Users can’t route browsing traffic through our service or buy access to your relay.
>
> Could you confirm in writing that §2.2.1(e) and (j) permit this use, including background and dummy requests? If the encrypted image URLs or replies contain protected health information, would you grant written consent under §2.2.1(i)? If you require exclusions or a separate agreement, what would they cover?

Get an answer from someone authorized to speak for the vendor that identifies the account and permitted scope. If consent is unavailable and exclusion cannot be guaranteed, keep that traffic off the service. Consent alone doesn’t satisfy any other legal obligations.

## What remains unknown

Section 1 incorporates additional terms and product limits. We couldn’t locate a complete service-specific agreement or abuse policy in the public material. Check the actual order terms, plan limits and any account-only conditions before accepting. The public examples don’t establish that an email image service has been approved. No subscription or trial has been requested.
