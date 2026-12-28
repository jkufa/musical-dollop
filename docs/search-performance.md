# Search performance with 10,000 threads

## Summary

The largest measured delay came from filtering in the mail model on each keystroke.
In an optimized local benchmark, ten successive queries took 53 ms in total, down
from 462 ms. The benchmark measured model work. It excluded AppKit layout, SwiftUI
updates and the time between pressing a key and seeing a frame.

## Findings

1. Each thread used to split and interpret the same query and run localized string
   matching on individual fields. [MailQuery](../Sources/MailCore/MailQuery.swift) now
   parses the query once. Each account builds a reusable text index on sample load or
   replacement. Simple searches use the index. More complex Unicode text and changes
   to the system locale use Foundation’s localized matching. This keeps accented names
   searchable, though those searches can take longer.
2. The recipient menu used to flatten every message and deduplicate its aliases when
   SwiftUI asked for the menu contents. [AccountMail](../Sources/MailCore/Filing.swift)
   now reads the aliases prepared with the index.

## Measurements

Median of five runs after one warmup on an M1 Pro with macOS 15.7.9, using Swift 6
with optimization and whole-module compilation. Both versions used the same synthetic
Work data, including the longer conversation. Result counts matched in all ten cases.

| Model operation | Before | After |
| --- | ---: | ---: |
| All ten queries including alias reads | 461.6 ms | 53.5 ms |
| `proof` | 56.9 ms | 5.9 ms |
| `to:proofs@example.com` | 20.8 ms | 1.6 ms |
| Construct account from prepared threads | <0.1 ms | 28.7 ms |

For the same workload, create an account with `SampleMail.work(count: 10_000)`, select
thread 9999, and time each call to `filter` together with reading the result count and
the aliases. Use `p`, `pr`, `pro`, `proo`, `proof`, `proof #42`, `to:proofs@example.com`,
`cafe`, `absent` and the empty string, in order. Time account creation separately.

## Validation

Run `scripts/check.sh test MailSearchTests` for localized result parity, Space boundaries
and selection after filing. For a rendering check, open the optimized bundle, press
⇧⌘L in Work, then type the same sequence into ⌘F. To investigate remaining hitches,
record the interaction with the SwiftUI and Time Profiler instruments. Frame drops and
peak memory haven’t been measured.
