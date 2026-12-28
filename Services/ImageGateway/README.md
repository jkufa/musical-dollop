# Delight image gateway

This service opens sealed image requests from one relay, fetches the image from a short list of test hosts, and returns a sealed reply. It speaks the same Oblivious HTTP format as the [Mac preview](../../docs/private-reading.md). The [decision record](../../docs/relay-infrastructure.md) explains why it exists.

**This is a local prototype for a synthetic staging test.** It has only run on one Mac, in local processes and local Linux containers, against a stand-in relay. No vendor account, server or public address has been provisioned. It fetches nothing outside its list. [Before a networked beta](#before-a-networked-beta) lists what’s missing for real mail.

The service is a separate Go module. Delight’s app and its Swift package don’t depend on it.

## Try it

You need Go 1.21 or later, which downloads the version in [go.mod](go.mod). Run these from the repository root.

```sh
scripts/image-gateway.sh rehearse           # the gateway on this Mac, with the Swift preview
scripts/image-gateway.sh rehearse --go      # without Swift. Works on Linux
scripts/image-gateway.sh check              # format, vet, race-detected tests, Linux builds
scripts/image-gateway.sh linux-test         # the four core packages in a Linux container
```

The default rehearsal creates throwaway certificates and keys. It starts two gateway copies, a stand-in relay and an image server with several test host names. It then runs these checks.

1. Drive the preview’s own window and relay client through the gateway until a new message shows its three photos.
2. Open all four reply sizes, covers and refusals. Exercise the length encoding around 63 and 16,383 bytes in both languages.
3. Inspect the headers actually sent by the stand-in relay and the requests received by the image hosts.
4. Repeat each captured request at both gateway copies.
5. Submit one request 100 times at once and check that there’s only one fetch.
6. Kill a copy partway through 60 requests, restart it and repeat all 60.
7. Try to connect without a certificate, with an expired one and with one signed by the same authority but using an unlisted key.
8. Pause and resume both copies. Search the running logs and store for planted values, then repeat the search after shutdown writes the final totals.
9. Remove the processes, containers, volumes, image and keys created for the run.

Reports, logs and a picture of the message go to `.local/image-gateway/host` or `.local/image-gateway/linux`. Any failed check makes the command exit with an error. The `--go` version skips the Swift preview and its screenshot.

### Rehearse in Linux containers

`linux-test`, `rehearse --linux` and `image` require a trusted local Docker daemon. They reject TCP and SSH endpoints, including TCP on loopback. Use a Unix socket that connects directly to this machine’s daemon. The tools can’t detect a socket that forwards to another computer.

The test image server listens only on this Mac’s loopback interface. For `--linux`, first confirm which private IPv4 address your container runtime maps to that interface. An address from someone else’s setup could reach an unrelated machine on your network. If the runtime doesn’t provide a confirmed mapping, use `rehearse` without `--linux`.

```sh
# Replace the placeholder with the address confirmed for this Docker setup.
IMAGE_GATEWAY_HOST_ADDRESS='VERIFIED_PRIVATE_IPV4' scripts/image-gateway.sh rehearse --linux
```

Docker can report that the gateway has started before the Mac can reach its port. After each start or restart, the rehearsal checks the published loopback port with this run’s TLS certificates. It sends no image request during this check.

### What the rehearsal can’t show

- The relay and image hosts are parts of the test program. They model the [documented relay](https://docs.oblivious.network/docs/oblivious/reference/), which drops extra headers. They don’t prove that a hosted relay behaves that way.
- The preview reaches the stand-in relay over loopback HTTP. Using HTTPS there would mean changing this Mac’s trusted certificates. The relay reaches the gateway over TLS, and so does the gateway reach the image hosts.
- One person runs every party, so there’s no privacy between them.

## What it does with a request

| Step | Rule | If it fails |
| --- | --- | --- |
| Connect | TLS 1.3 with a client certificate from the configured authority **and** a listed public key | The connection closes |
| Read | `POST` to one path, type `message/ohttp-req`, 4,151 bytes | A bare status |
| Admit | Not paused, and within the limits below | A bare `503` |
| Open | Sealed to a current gateway key | A bare `422`, whatever the reason |
| Check | Exactly the bytes the preview writes for that host, path and minute | Sealed `400` |
| Claim | Dated within five minutes, and never accepted before | Sealed `400`, or `503` if the store can’t record it |
| Cover | `cover.invalid` | Sealed `204`, no fetch |
| Find | The host and path are listed | Sealed `403`, no lookup |
| Fetch | One attempt | Sealed `502` |

Every sealed reply is an HTTP `200` outside, padded to 65,568, 262,176, 1,048,608 or 4,194,336 bytes. It leaves on a multiple of 250 ms after the request arrived. The relay can’t tell a refusal from a cover or a small, quick image. It can still see that a larger reply is an image, that a slow host took longer, and when the service is busy or paused.

On HTTP/1, the gateway spends up to one second reading and dropping the small body of a request that gets a bare `503`. A relay that’s still sending then gets the answer instead of a broken pipe. With `Connection: close` the `503` leaves first. On a connection that stays open, it can follow the body. With `Expect: 100-continue` it waits only a quarter of a second for the body to start, and takes the rest of the second only if it does. A refused request keeps none of the `requests` places while this happens.

**A claim is written to disk before the fetch.** A crash can lose an image. It can’t repeat a request. If the store can’t record a claim, the gateway fetches nothing. A missing or damaged store stops it from starting.

**Fetches go only where the configuration says.** Each host has a fixed address, so the gateway makes no DNS lookups. Each host’s certificate must come from the authority listed for it. The gateway sends `GET` with a fixed user agent, follows no redirect, keeps no cookies and never retries. A path can take one named parameter, such as `c` in the preview’s `meadow.png?c=…`. Its value is limited to 64 letters, digits or hyphens. The host sees that value and could recognize the specific copy of the message.

**One eight-second deadline covers the queue, connection, TLS handshake, headers and body.** On cancellation or timeout the gateway closes the connection before it gives back the fetch slot. The body limit is 4,000,000 bytes.

**The gateway checks for truncation.** For PNG, JPEG, GIF and WebP, it checks HTTP framing, the declared type and file signature and walks the file structure to its end marker or declared length. It permits trailing bytes. A GIF missing its trailer or an Apple-specific `CgBI` PNG will fail here even if ImageIO could display it. Corrupt compressed data can still pass. The gateway never decodes pixels or verifies image checksums. The [Mac reader](../../Sources/MailCore/ReaderImagesRaster.swift) still has to decode the image and enforce dimension and frame limits before display.

**Logs hold hourly totals.** The gateway writes a line when it starts, a line of totals for each hour, and two lines when it stops. Totals count outcomes and reply sizes. Only the totals written at shutdown have `final` set to `true`, even if the hour just changed. The first line includes the gateway’s own listening address. The gateway omits TLS errors, caller addresses, request times, image hosts, paths and query values. Startup errors identify configuration fields by index. An unknown JSON field produces a generic error to avoid printing the supplied name.

## Limits

| Name | Standard | Most | Covers |
| --- | ---: | ---: | --- |
| `connections` | 128 | 1,024 | One copy |
| `requests` | 32 | 128 | One copy, at the same time |
| `fetches` | 16 | 32 | One copy, at the same time |
| `hostFetches` | 8 | 32 | One copy, to one host |
| `perSecond`, `burst` | 20, 80 | 200, 400 | One copy |
| `claims` | 32,768 | 262,144 | Every copy. The store’s size |
| `daily` | 20,000 | 1,000,000 | Every copy, each UTC day |

The Linux rehearsal used two containers with 512 MiB each. It submitted 60 concurrent requests for 4 MB images, 30 per copy, in each of three rounds. It kept the standard concurrency limits and raised `perSecond` to 200 and `burst` to 400 to exercise the gateway under load. Test again before raising `requests`.

### Reading a load-test result

All 180 images must arrive. Run the rehearsal separately from heavy builds. Each round transfers roughly 240 MB from a single synthetic origin, and only eight fetches per copy can reach it at once. Later requests spend part of their eight seconds waiting. A successful local run checks that workload on that machine. It doesn’t establish the capacity of a hosted gateway.

Some runs missed the target. Examples include 178 and 179 deliveries on Colima and 172 in an earlier Go-only test. Other runs delivered all 180. In a separate diagnostic build, three requests spent less than 0.6 seconds in the queue and reached the eight-second deadline while establishing the connection. The next two runs passed. We haven’t established why those connections stalled or whether every miss had the same cause.

The report shows the duration of each round and groups misses by reason. A gateway `502` in a sealed reply means the fetch failed. A `502` from the stand-in relay means it couldn’t complete the exchange with the gateway. The durations cover the whole round trip, so timing alone can’t identify the cause. Save the failed report before running another rehearsal. Don’t retry the same request or load an image directly to make up for a miss.

## Set up a staging host

These steps assume one Linux server with a local disk. The container checks ran on a Mac. Hosted routing, the real relay and the sample’s `journald` logging remain untested. Before provisioning anything, confirm the [account terms and spending stop](../../docs/relay-research/oblivious-terms.md) and get the owner’s approval.

1. Build the image for the server’s processor and push it to a registry you control. Deploy it by digest.

   ```sh
   scripts/image-gateway.sh image amd64 REGISTRY/image-gateway:VERSION
   ```

2. Create `config` and `state` folders owned by user and group 65532, with mode `0700`. The gateway refuses to run as root, and refuses a secret that another account can open.
3. Copy [gateway.sample.json](deploy/gateway.sample.json) to `config/gateway.json` and replace every `REPLACE`. As shipped, neither sample can run. Keep private keys readable only by their owner.
   - `tls` is the gateway’s own certificate. A hosted relay needs one from an authority it trusts.
   - `relay.authority` is the PEM authority that signs the relay’s client certificate.
   - `relay.keys` lists the exact keys to accept, as `sha256/` and the Base64 SHA-256 of the public key. For a certificate you’ve confirmed with the relay, this prints one:

     ```sh
     openssl x509 -in relay-client.pem -pubkey -noout | openssl pkey -pubin -outform der |
         openssl dgst -sha256 -binary | base64
     ```

   - For each origin, set `address` to a fixed public address on port 443 under your control. Leave `rehearsal` out. That option allows only local addresses.
   - The sample’s two `.example` names and four paths match the [preview’s synthetic mail](../../Labs/PrivateReading/Sources/PrivacyLab/SyntheticMail.swift). Keep the names for the preview. The gateway connects to the configured IP and uses the name for TLS and the HTTP host. Use a dedicated test authority to issue certificates for these names and put its public certificate in `origins[].authority`. Only the gateway needs to trust it. Serve the listed pictures from these test hosts, accepting the synthetic `c` parameter on `meadow.png`. Keep the tracker, address-bearing and unlisted fixtures blocked.
4. Save [compose.sample.yaml](deploy/compose.sample.yaml) as `compose.yaml` and fill in its placeholders. From that folder, create the store and the first key. `init` and `keygen` never replace a file.

   ```sh
   docker compose run --rm first init -config /config/gateway.json
   docker compose run --rm first keygen -config /config/gateway.json -id 1 -out /state/key-1.json
   docker compose run --rm first check -config /config/gateway.json
   ```

5. Start one copy with `docker compose up -d first`. The sample listens on the host’s loopback interface. Configure a TCP forwarder on that host to pass TLS through to `127.0.0.1:8443` so the gateway sees the relay’s certificate. Restrict the firewall to the relay’s addresses if it publishes them. For two copies, start `second` as well and balance TCP connections across loopback ports 8443 and 8444.
6. Export the public file for the preview, using the provider’s client-facing HTTPS relay URL. Credentials and fragments are refused. Plain HTTP works only on `127.0.0.1` and `[::1]` for local tests. Export checks every key against the configured store and writes the first public key. Transfer only `relay.json` to the Mac and run the preview command from the checkout there. The private key stays on the gateway.

   ```sh
   docker compose run --rm -T first export -config /config/gateway.json -relay https://RELAY/PATH >relay.json
   scripts/run.sh --privacy --relay /path/to/relay.json
   ```

The sample turns off swap, extra privileges and writes outside `/state`. The gateway turns off its own core dumps. Turn off crash dumps and connection logs in the load balancer, firewall and hosting account too. Set `MaxRetentionSec=30day` in the host’s `journald.conf`, so the hourly totals expire.

### What the relay’s certificate proves

The gateway verifies the client certificate chain and checks the public key of the leaf certificate against the configured list. The rehearsal proves that a different key signed by the same authority is refused. **This check alone can’t identify our account if the relay uses the same key for multiple customers.** Another customer could then consume the gateway’s limits and fetch listed test images. The path isn’t a password.

On 26 December 2026, the [client chain published by Oblivious Network](https://docs.oblivious.network/docs/oblivious/mutual_tls/) passed an offline `openssl verify -purpose sslclient` check. The vendor recommends pinning the intermediate. This gateway pins the leaf key as well as verifying the chain, so a leaf key change needs an update. Before connecting, confirm the actual keys, rotation procedure and how the relay restricts access to our account. The offline check can’t answer those questions.

### First hosted check

This check is still pending. Use only the approved test hosts and synthetic preview, with a spending limit in place at the relay. Start with an empty preview cache on a test Mac. A previously cached picture can make a disconnected gateway look healthy.

1. In Work, choose **Load Privately** from a message’s shield. Leave **Include mail already on this Mac** off. Choose **Deliver Mail** once and leave the new message closed.
2. Confirm that the test hosts receive the expected image requests from the gateway. Count requests in memory without saving addresses or query values. The meadow image is unique to this delivery. No tracker should arrive.
3. Open **Three walks before the light goes**. Confirm that all three photos display and the host counters stay unchanged. Reopen the message and check again.
4. Pause the gateway, deliver a fresh message and leave time for its scheduled batch. The new meadow photo should stay missing. Opening the message must never cause a direct fetch. Stop the relay separately to stop billing.

Record the build and configuration versions, aggregate counts and pass or fail for each step. A successful check covers one delivery. The [launch tests](../../docs/relay-infrastructure.md#launch-gates) still require byte-for-byte checks at every reply size, billing verification, failure cases and separate operators.

## Run it

### Pause

```sh
docker compose run --rm first pause -config /config/gateway.json
docker compose run --rm first resume -config /config/gateway.json
```

This reaches every copy that shares the store, at the next request. It survives restarts. Fetches already under way finish. If the command fails, stop the containers. The preview then shows placeholders, and never loads an image directly. The relay has its own bill, so stop it there as well.

### Roll back

1. Pause.
2. Put the previous image digest in the compose file, and restart one copy at a time.
3. Run `check`, then resume.

**Keep the current `state` folder. Never restore an old one.** An older store has forgotten recent requests and would accept them again. A version that doesn’t understand the store refuses to start. If you need such a version, make a new store and key.

### If the store is lost, damaged or restored

A key only works with the store it was made for, so an empty replacement can’t reopen old requests.

1. Stop every copy. Move `state` aside.
2. Run `init`, then `keygen` with an ID you haven’t used.
3. Export the new key to every reader. Delete the old folder.

The gateway can’t detect an old store and its key restored together. Leave `state` out of backups and server snapshots. If someone restores a snapshot, follow these steps.

### Replace a key

1. Run `keygen` with a new ID. List the new key first in `keys` and the old one second.
2. Run `check`, then restart one copy at a time. Both keys now work.
3. Export the new key to readers. When they have it, remove the old key from the list, restart and delete its file.

If a key leaks, pause first and skip the overlap. Anyone holding both the key and recorded traffic can read those requests, because the format has no forward secrecy.

### Replace a certificate

If the relay announces a new client key, add its hash to `relay.keys`, restart, and remove the old one after the change. A renewed certificate with the same key needs nothing. If the relay changes keys without notice, requests fail until you confirm the new one with the company. Don’t copy it from a failed connection.

Restart the copies after renewing the gateway’s own certificate. `check` prints its end date.

### If the clock is wrong

The store remembers the latest time it has seen and never goes back. After a jump forward, the gateway refuses current requests as stale until the real time catches up. `check` reports the gap. Fix the host’s clock. If you can’t wait, make a new store and key.

### Move to another host

Two copies may share a store only on one machine’s local disk. SQLite’s shared memory doesn’t work across a network drive. To move, stop every copy, make a new store and key on the new host, and export it. If you copy the old `state` instead, make sure the old host never starts again.

## Before a networked beta

| Open question | Why it matters |
| --- | --- |
| Relay terms and budget | Check the account terms and spending cap before a [synthetic benchmark](../../docs/relay-research/oblivious-terms.md). For real newsletters, get written clarification on proxying and automated requests. Obtain written consent for protected health information or reliably exclude it |
| Tests through the hosted relay | It must keep `Content-Length`, carry 4,194,336-byte replies, wait for slow images and never retry. None of that has been tried |
| Our account’s identity | We haven’t verified how the provider limits this route to our account |
| Tokens | Anyone with the public file can use the gateway through the relay. One-use tokens, their issuer and a shared record of spent tokens don’t exist yet. The replay store stops a repeated request. It doesn’t limit a person |
| Fetching from any host | Real mail names thousands of hosts. That needs DNS checks, public certificate authorities, per-network limits, an abuse contact and written approval from the hosting company |
| Keys readers can compare | A gateway could give each reader a different key. A signed, public key list would expose that |
| A second machine | Both copies share one server, so it’s a single point of failure. More machines need a database that can’t accept the same request twice during a failover |
| Alerts | A monitor should watch hourly totals, the certificate’s end date and the daily limit |
| Independent review | An outside reviewer needs to see the client, gateway and deployment together |

Until the relay and gateway have separate operators, this is a systems test and gives readers no privacy from whoever runs both.

## Code

| Folder | Contents |
| --- | --- |
| [cmd/image-gateway](cmd/image-gateway) | The command |
| [internal/wire](internal/wire) | The sealed format. [wire.json](testdata/wire.json) holds hashes that the Swift and Go tests both check |
| [internal/spent](internal/spent) | The record of accepted requests, in SQLite |
| [internal/origin](internal/origin) | The list of images and the fetcher |
| [internal/gateway](internal/gateway) | Configuration, TLS, limits, replies and totals |
| [internal/rehearsal](internal/rehearsal), [cmd/rehearsal](cmd/rehearsal) | Stand-ins and the end-to-end run. Neither is in the gateway binary |

The Swift and Go clients compare the binary HTTP messages byte for byte. At lengths of 63 and 16,383, the pinned Swift serializer uses a longer length field than Go normally does. The gateway matches that choice. Before changing either library, run both the shared [fixtures](testdata/wire.json) and the [Swift round trips](../../Labs/PrivateReading/Tests/PrivacyPreviewTests/GatewayRehearsal.swift) with the gateway.

[twoway](https://github.com/openpcc/twoway) and [bhttp](https://github.com/openpcc/bhttp) handle sealing and binary HTTP, on [CIRCL](https://github.com/cloudflare/circl)’s HPKE. I chose them because the older `ohttp-go` misread the requests Apple’s library writes. `twoway` reproduces the published RFC 9458 example here. Both libraries are young and need their own review before real mail.
