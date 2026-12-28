# Will the images be ready when I open the message?

**Keep reading independent of fetching.** Show the text, embedded artwork and any cached
images immediately. If the next batch is due in ten seconds, leave it due in ten seconds.
When it finishes, fill the reserved spaces in the open message. Selecting a message,
scrolling to a picture or expanding a reply must never bring a request forward.

The [private reading lab](private-reading.md) demonstrates that opening a message can leave the
request count unchanged. It also illustrates a product risk. The window deliberately
accelerates the clock. A user opening a freshly synced email five minutes later would
have only about a **14% chance** of seeing its first batch ready under the original
library defaults, even with an empty queue and an ideal connection.

## What we measured on the Mac

The [Release reader benchmark](../Tests/MailAppTests/HTMLPerformanceTests.swift) opens
eleven synthetic notifications in an offscreen WebKit view. Across three runs on an
M1 Pro with macOS 15.7.9, the first selection was ready in a median **249 ms**. The
remaining 30 selections took a median **125 ms**, including a 4.7 ms median synchronous
update. The body grew from 159 to 182 points at a width of 320 points and returned
to 159 when widened in each run. To repeat it, run
`DELIGHT_BENCHMARK=1 scripts/queue.sh swift test -j 4 -c release --filter HTMLPerformanceTests`.

Those timings include polling for layout and embedded images. They measure the reader
separately from remote delivery. In `scripts/privacy-lab.sh app-demo`, the first private
mail check sent four requests to the local relay. Opening the three-photo newsletter
and reopening it in a fresh session each added zero. When a different message was
already open, two cached photos were visible and a third appeared after a scheduled
batch. Measuring latency over an independent relay still requires a trial.

## Where the time goes

Start the clock when the Mac queues the eligible images. A message can sit on the provider
before the Mac syncs. That extra time doesn’t let the Mac fetch anything. Cached images,
embedded images and blocked trackers take no place in this queue.

The original [schedule](../Sources/MailCore/Privacy/ImageRelay.swift)
waits a uniformly random 60–1,800 seconds for the first batch. The [dispatcher](../Sources/MailCore/Privacy/ImageDispatcher.swift)
starts subsequent batches 5–60 seconds apart, with four requests in each. The
[gateway](../Labs/PrivateReading/Sources/PrivacyParties/Gateway.swift) holds a fast reply
until the next quarter second. The [lab window](../Labs/PrivateReading/Sources/PrivacyLab/LabModel.swift)
and [Delight Privacy Preview](../Labs/PrivateReading/Sources/PrivacyLab/PreviewApp.swift)
use a much shorter 2–5 second initial wait. The headless demo releases batches explicitly.
The ordinary app has no configured relay.

Here’s an estimate for an idle queue with no cache hits. Assume every response fits in
the first 250 ms interval, each batch finishes before the next one starts, all images fit
the cache and nothing fails. Ignore transport and rendering overhead. The last column
models an alternative for testing. Give each account an opportunity to send a batch every
30 seconds, independent of the reader, skipping empty slots. Assume mail joins the queue
at a random point in the interval. The [infrastructure decision](relay-infrastructure.md#privacy-against-convenience)
also considers a five-minute schedule that sends traffic even when the queue is empty.

| New images in the queue | Batches | Mean until all are ready, original defaults | Mean with 30-second slots |
| ---: | ---: | ---: | ---: |
| 1–4 | 1 | 15 min 30 s | 15 s |
| 12 | 3 | 16 min 35 s | 1 min 15 s |
| 32 | 8 | 19 min 18 s | 3 min 45 s |
| 64 | 16 | 23 min 38 s | 7 min 45 s |

For `r` batches, the means in seconds are `930 + 32.5 × (r − 1) + 0.25` and
`15 + 30 × (r − 1) + 0.25`. At five minutes the original first-batch probability is
`(300 − 0.25 − 60) / (1800 − 60)`. These are schedule calculations. They don’t measure
when people actually read their mail. An existing backlog, a sleeping Mac, a slow
image host or a large image can make the wait longer.

## What shorter waits cost

Even with empty slots skipped, a short delay gives anyone who can observe both delivery
and the relay a narrower window for matching the two. A URL unique to a single recipient
can identify the copy that arrived. Keep **Never Load** available for anyone who wants to
avoid sending that signal.

Filling every idle slot with dummy requests would hide quiet periods at a high cost.
In the [lab format](../Labs/PrivateReading/Sources/PrivateReading/Envelope.swift), four
sealed requests and four smallest replies total `4 × (4,151 + 65,568) = 278,876` bytes.
One otherwise idle Mac sending a batch every 30 seconds around the clock would move
**24.1 GB in 30 days** on the Mac-to-relay connection alone. This excludes headers
and transport overhead. The original dispatcher only pads a batch when work is pending.

## How to decide in the beta

Test the original schedule and shorter slots on identical synthetic arrivals. Keep the
same random choices for runs with different reading behavior. Use a small receipt, a
12-image newsletter and a burst of several messages with shared artwork.

1. Open one copy immediately, another at 30 seconds and another at five minutes. Leave a
   control copy unopened. Compare scheduled times, actual departures, destinations, sizes
   and cache eviction order between runs. Repeat with an editor open and after a restart.
2. Count how many messages have the first visible image and how many have every eligible
   image at each deadline. Measure layout shifts when late images appear. Separate cache
   hits from new downloads and blocked images from missing ones.
3. Stop the relay, change the privacy setting mid-load and remove the account. Check for
   direct requests, obsolete images returning, cache writes after erasure and repeated
   fetches caused by a new selection.

Keep these measurements in the local test harness. A server receiving a timestamp for
each first open would recreate the signal we’re trying to protect.
