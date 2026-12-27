# How the cost table is calculated

Supporting notes for the [decision record](../relay-infrastructure.md), 24 December 2026. Every figure is an estimate from published prices. None comes from an invoice.

## Rows in [costs.csv](costs.csv)

- **burst** means fetching on arrival. **base**, **light** and **heavy** are the reader types in the record. **small images** and **large images** use the other two image mixes.
- **fixed 16h** and **fixed 24h** send four requests every five minutes for that many hours a day, with tokens always in stock. Every reply is 262,176 bytes.
- A month is 30 days. Rows with 10,000 or more readers use one CPX21 in Ashburn, and smaller rows use one CPX11. Rows with 100,000 readers aren’t sized for real use.

## Columns

`N` is requests a month and `B` is reply bytes a month. Each figure is rounded once, at the end.

| Column | Calculation |
| --- | --- |
| `relay_low_usd` | Cheapest plan that allows `N`, plus $0.03 per GiB of `B` above its allowance |
| `relay_high_usd` | The same, for 2 × (`B` + 4,151 × `N`) bytes |
| `gateway_ashburn_usd` | €17.99 with 1 TB, or €32.49 with 2 TB, then €1 per TB of 1.05 × `B`, rounded up to 100 MB blocks. €1 = $1.0695, the [ECB reference rate](https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist.xml) for 24 December 2026 |
| `gateway_helsinki_usd` | One CPX12 at €9.99 with 20 TB, for every row |
| `total_…_if_rate_enforced_usd` | The same totals, using the cheapest plan whose advertised average rate also covers `N` spread over 16 waking hours a day, or 24 for `fixed 24h`. Blank if no published plan does |
| `aws_standard_egress_only_usd` | EC2 traffic from Northern Virginia, without a server. 1.05 × `B` in decimal GB, less 100 GB, then $0.09, $0.085, $0.07 and $0.05 per GB with steps at 10,240, 51,200 and 153,600 GB |
| `fastly_cdn_first_tier_usd` | A comparison using Fastly’s public CDN rates. The relay price is unknown. $0.12 per GB of `B` + 4,151 × `N` above 100 GB, plus $0.01 per 10,000 requests above 1 million. Blank above 10 TB or 100 million requests |

The 5% covers headers and retransmission on replies to the relay. Image requests, DNS and TLS handshakes to image hosts also leave the server. They’re small and not modeled. Traffic into Hetzner is free.

**Lightsail** isn’t in the table. The record uses $7, plus $0.09 per GB of outbound traffic above a 2 TB allowance that inbound traffic also uses. Inbound is 4,151 × `N` plus 96 images a day per reader at an assumed 90,000 bytes each. That gives $5,715 for 10,000 readers on the fixed schedule.

## Fixed schedule

- **Wait.** The first batch leaves after 0 to 300 seconds, 150 on average. Each further batch adds 300, and each reply is released 10 seconds after its request. With an empty queue, batch `r` settles after 150 + 300 × (`r` − 1) + 10 seconds on average.
- **Loaded.** With 10% of images too big for a 256 KiB slot and independent sizes, all of `n` images load with a chance of 0.9ⁿ. That’s 28% for 12 and 3.4% for 32.
- **Memory.** 10,000 readers × 768 ÷ 57,600 seconds = 133.3 requests a second. Held for 10 seconds at 262,176 bytes, that’s 350 MB. All 40,000 at once is 10.5 GB.

## Processor figures

Measured on an Apple M1 Pro with OpenSSL 4.1.1 from Homebrew, on one core, while other work was running:

| Command | Result |
| --- | ---: |
| `openssl speed -seconds 3 ecdhx25519` | 32,322 operations a second |
| `openssl speed -seconds 3 -bytes 16384 -evp aes-128-gcm` | 7.808 GB a second |
| `openssl speed -seconds 3 rsa2048` | 1,753 signatures and 67,772 checks a second |

Percent of one core = 100 × (400 ÷ 3) × (1 ÷ 32,322 + (sealed reply bytes + 4,151) ÷ (7.808 × 10⁹)). That’s 0.9% for 256 KiB replies and 7.6% for 4 MiB. Signing 1,152 tokens a day for 10,000 readers averages 133.3 a second, or 7.6% of one core with ordinary RSA. Blind signing may cost more.

## Token traffic

A token request is 259 bytes and its reply 256. At 1,152 a day that’s 17.8 MB a month per reader. A single daily batch under [draft 12](https://www.ietf.org/archive/id/draft-ietf-privacypass-batched-tokens-12.txt) is 298,372 bytes each way, or 179 GB a month for 10,000 readers, before transport.

## Test limits

The limits in the record are the largest counts whose one-sided 95% Clopper–Pearson upper bound stays at or under the target, for 3,000 independent trials. They don’t hold for repeated trials on one device or day. Each pass rate is for one test. Two independent tests at 95% both pass about 90% of the time.

| Target | Chance | Most allowed | Passes if there’s no leak |
| ---: | ---: | ---: | ---: |
| 6.5% | 5% | 172 | 97% |
| 53% | 50% | 1,544 | 95% |
