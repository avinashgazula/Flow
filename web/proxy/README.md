# Flow stream proxy

A small Cloudflare Worker that lets Flow for the web read files from hosts that block web pages.

## What it's for

Flow in a browser reads Matroska files with range requests, and that needs the file's host to send
CORS headers. Most debrid download servers (Real-Debrid and the like) send none, so Flow can't read
them. In that case the browser plays the file by itself, with the first audio track only: TrueHD, DTS
and Dolby Digital come out silent, and there's no choice of audio track.

This Worker sits in between. Flow asks it for a file, it fetches the file from the host, and it
answers with the CORS headers a web page needs. With the bytes readable, Flow can pick an audio
track and convert audio the browser can't decode.

Flow only sends a file through the proxy when it has to: for hosts it knows are blocked, such as the
debrid services, and for add-ons whose links it has learned are blocked. Files from hosts that allow
web pages are read directly and never touch the Worker.

MediaFlow Proxy does the same job if you already run
it. Paste its address into Flow in the same way, as described below.

## Deploy

You need a free [Cloudflare](https://dash.cloudflare.com/sign-up) account and Node.js.

1. Copy the example settings and edit them:

   ```bash
   cd web/proxy
   cp wrangler.toml.example wrangler.toml
   ```

2. Set the values in `wrangler.toml`:

   - `ALLOWED_ORIGINS`: the address Flow is served from, for example `https://flow.example.com`.
     Only pages on these origins can read the proxy's answers. Add `http://localhost:5173` if you
     run Flow locally.
   - `ALLOWED_HOSTS`: the hosts the proxy may fetch from (see below).

3. Deploy it:

   ```bash
   npx wrangler deploy
   ```

   Wrangler asks you to sign in the first time and prints the Worker's address, like
   `https://flow-stream-proxy.example.workers.dev`.

4. Optional, but a good idea: set a token, so only you can use the proxy.

   ```bash
   npx wrangler secret put TOKEN
   ```

   Type a long random value when it asks. Without a token, anyone who finds the Worker's address
   can use it to download from the hosts you allow, and the bandwidth is yours.

## Flow Sync (optional)

The same Worker can keep your keys, sign-ins, add-ons, servers and playback settings the same on
every device, so you don't type an API key on each one. Flow encrypts everything on your device
before it is sent, with a key only your devices hold. The Worker stores one scrambled record and
cannot read it. Setting it up takes three steps, once:

1. Make the place the record is kept (a Cloudflare KV namespace). In `web/proxy` run:

   ```bash
   npx wrangler kv namespace create SYNC
   ```

   Wrangler prints an `id`, a long string of letters and numbers. Copy it.

2. Tell the Worker about it. In your `wrangler.toml`, add this at the end, with your own id:

   ```toml
   [[kv_namespaces]]
   binding = "SYNC"
   id = "the-id-wrangler-printed"
   ```

   The name must be exactly `SYNC`. `wrangler.toml.example` has the same block.

3. Deploy again:

   ```bash
   npx wrangler deploy
   ```

Set a `TOKEN` too (step 4 above). Sync uses the same token as the proxy, and without one anyone who
finds the Worker's address could store data in your account. Don't commit `wrangler.toml` with a
real id in it; it is yours alone.

Then, in Flow's **Settings → Data → Sync**, choose **Turn On Sync**. Flow makes a sync key and shows
a pairing link and a QR code. Open the link on your other devices, or choose **Join a Sync** and paste
it. The Apple apps pair the same way. If sync says "Sync needs a KV namespace", one of the steps above
was missed: check that the binding is called `SYNC` and that you deployed after adding it.

Sync uses the free KV allowance: Flow writes only when something changed, about three seconds after
you stop typing. A record is capped at 256 KB. **Turn Off and Erase** in Flow deletes the record.

## Marquee Accounts (optional)

The same Worker also runs **Marquee Accounts**: a random 16-digit account number instead of a sync key, so a person can
log in on a new device with nothing else, and the library (watchlist, favourites, history, resume points, ratings) syncs
along with the settings. The contract is `docs/SYNC.md`.

Accounts are kept in a free [D1](https://developers.cloudflare.com/d1/) database:

1. **Make the database.** In `web/proxy` run:

   ```sh
   npx wrangler d1 create flow-accounts
   ```

   and paste the block it prints into `wrangler.toml`, with the binding named `ACCOUNTS`:

   ```toml
   [[d1_databases]]
   binding = "ACCOUNTS"
   database_name = "flow-accounts"
   database_id = "PASTE_THE_ID_THAT_WRANGLER_PRINTED"
   ```

   The Worker makes its tables itself the first time it's asked, so there's nothing else to run. Then `npx wrangler deploy`.

   **Already have accounts in KV?** Keep the `SYNC` block too. Each account moves into the database the first time one of
   its devices syncs, with every value and revision, at the same address, so nobody reconnects. (A very big account takes
   a few requests, and answers "try again in a moment" until it's done.) KV keeps its copy as a backup; once every device
   has synced, you can empty it. Without a database, accounts still run on KV as before, but KV's free plan allows only
   1,000 writes a day, and a read can lag a write made elsewhere by a minute, so two devices writing at once can
   overwrite each other. D1 checks the revision in the same statement as the write, and allows 100,000 written rows a day.
2. **`ALLOWED_ORIGINS` must list every page that offers accounts** (the website, and `http://localhost:5173` while you
   develop). Unlike the proxy, a page that isn't listed is refused outright on `/account` routes.
3. **Tell each client where the Worker is.** There is no `TOKEN` on the account routes, because it would have to ship in
   the public website. So the address is built into the clients:
   - the website: build it with `VITE_ACCOUNT_SERVER=https://flow-stream-proxy.example.workers.dev` (the stream proxy's origin is used if you
     leave it out and have set a stream proxy; otherwise Settings → Account asks for the address);
   - the apps: `FLOW_ACCOUNT_SERVER_HOST = flow-stream-proxy.example.workers.dev` in `Config/Secrets.xcconfig` (a host name,
     because `//` starts a comment in an xcconfig). Don't commit it.
4. **Optional, recommended: a rate-limit binding.** The Worker already limits guessing itself with stored counters: more than 20
   failed requests (an account that doesn't exist, a wrong key) from one address in ten minutes answer `429` until the
   window ends, and more than 10 new accounts an hour from one address are refused. Cloudflare's own
   [Rate Limiting binding](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/) adds a flood
   brake in front of that: add the `[[ratelimits]]` block from `wrangler.toml.example`, and the Worker asks it once per
   request, answering `429` when it says no. Leave it out and the stored counters are the only limit.

What the Worker does on `/account/<id>` and `/account/<id>/<section>`: `POST` creates an account (the first request stores
a hash of its key), `GET` lists its values or reads one, `PUT` writes one if the revision the client saw is still current
(`409` with what is stored if not), `DELETE` removes one or the whole account. Every request carries
`Authorization: Bearer <key>`, derived on the device from the account number. An unknown account and a wrong key get the same `404`,
so nothing says which accounts exist. Counters hold a hash of the address, not the address, and expire. Values are at most 256 KB, and an account
holds at most 400 of them.

A device writes only the values that changed, about three seconds after the change (resume points about once a minute
while something plays), so one person's devices use a small part of the free plan. **Delete Account** in Flow deletes the
account's values, in the database and in KV.

SubSource's key is a request header the proxy doesn't pass on, so SubSource can't be used from the website.

## Diagnostics (optional)

With accounts in D1, the Worker also takes diagnostics from apps where Share Diagnostics is on, and keeps them for 30 days.
There is nothing to set up: it makes its table when the first report arrives. Only you can read them, with
`scripts/diagnostics.sh`. See [docs/DIAGNOSTICS.md](../../docs/DIAGNOSTICS.md).

## Hosts that are always allowed

Three hosts the website itself needs are built into the Worker, so you don't list them in `ALLOWED_HOSTS`:

- `www.opensubtitles.com` and `dl.opensubtitles.org`: OpenSubtitles' download links, which send no CORS headers, so Flow
  fetches subtitle files through the proxy.
- `api.introdb.app`: IntroDB's skip times, whose CORS header names only its own page.

They are exact names (no subdomains), and everything else about the proxy is unchanged: GET and HEAD only, https on the
standard port, the same redirect checks and the same token. If Flow says your stream proxy needs updating to download
OpenSubtitles files, the Worker is an older version: run `npx wrangler deploy` again from this folder.

## Which hosts to allow

`ALLOWED_HOSTS` is a comma-separated list of host names, or `*` when you also set a `TOKEN` secret:

```toml
ALLOWED_HOSTS = "*"
```

When `TOKEN` is set, `ALLOWED_HOSTS = "*"` lets the proxy fetch any **public** host automatically—including debrid CDNs, Live TV/IPTV `http://` panels, custom ports (such as `:8080`), and subtitle services—while still blocking localhost, LAN IPs (`10.x`, `192.168.x`, `172.16.x`), and cloud metadata endpoints. Without `TOKEN`, `*` is ignored so an unauthenticated Worker can never become an open proxy.

If you prefer an explicit allowlist, `*.` at the start matches any subdomain, so `*.real-debrid.com` covers every Real-Debrid download server, while `real-debrid.com` matches the bare domain. Add-ons such as AIOStreams redirect to the debrid host, and the proxy checks every hop:

```toml
ALLOWED_HOSTS = "aiostreams.example.com,*.real-debrid.com"
```

You can also separate redirect targets with `ALLOWED_REDIRECT_HOSTS = "*.real-debrid.com"`.

Other debrid services use the same pattern (`*.alldebrid.com`, `*.premiumize.me`, `*.torbox.app`, `*.debrid-link.com`, `*.offcloud.com`, etc.). Note that a few hosts actively block Cloudflare datacenter IPs; for those specific hosts, running MediaFlow Proxy on your own server remains an alternative.

### Skip times

Flow's skip buttons also use the proxy for IntroDB, whose answers a web page can't read directly. Its host is built
in (see above); give Flow its key in **Settings → Playback → Skip Services**. (PublicMetaDB
needs a sign-in header, which the proxy never forwards, so it isn't reachable from a web page.)

## Use it in Flow

Open Flow's **Settings → Playback → Stream Proxy** and paste the Worker's address with `{url}` where
the file's address goes:

```
https://flow-stream-proxy.example.workers.dev/?url={url}
```

With a token:

```
https://flow-stream-proxy.example.workers.dev/?url={url}&token=YOUR_TOKEN
```

If you leave out `{url}`, Flow adds `url=` and the encoded address to the end for you. The setting
stays in your browser (and in Flow's backup file, so keep that private if it holds a token). With
Flow Sync on, it is also kept, encrypted, in your Worker, so your other devices pick it up.

## What it does

- `GET` and `HEAD` to `/?url=<encoded https address>`, and `OPTIONS` for the browser's preflight.
- Adds CORS headers only when the request's `Origin` is in `ALLOWED_ORIGINS`.
- Fetches only `https` addresses, on the standard port, with no sign-in in the address. With a `TOKEN`, a playlist's own
  username and password may be in the address: they go to that server as Basic sign-in and to no other.
- Forwards the `Range` header and a plain `User-Agent`. It never passes on the page's cookies or
  authorisation.
- Streams the answer straight through: the status (200, 206 or 416) and the `Content-Range`,
  `Content-Length`, `Accept-Ranges` and `Content-Type` headers. Other statuses, such as a 404, come
  back with a short message instead of the host's page: which host answered with what, and the
  first 160 characters of its reason when it gave one as plain text or JSON.
- Answers `GET`, `PUT`, `DELETE` and `OPTIONS` on `/sync/<id>` for Flow Sync, ahead of the proxy
  route. It checks the `TOKEN` (`X-Flow-Token` or `?token=`), then that the request's
  `Authorization: Bearer` key is the one the record was created with (`403` if not), refuses a write
  based on an old revision (`409`, with the stored record so the device can merge) or a record over
  256 KB (`413`), and answers `501` when no KV namespace is bound as `SYNC`. The contract is
  `docs/SYNC.md`.
- Answers `GET`, `POST`, `PUT`, `DELETE` and `OPTIONS` on `/account/<id>` and `/account/<id>/<section>` for Marquee
  Accounts, also ahead of the proxy route. No token: the bearer key alone, with per-address rate limits (see above).
  Kept in the D1 database bound as `ACCOUNTS`, or in the `SYNC` KV namespace without one; `501` with neither.
- Adds `X-Flow-Proxy-Hops` (hosts and statuses only) to the answers it fetched, and logs one line a
  request for `wrangler tail`.

## When it doesn’t work

If Flow says "Your stream proxy couldn’t open this file", the reason follows in the same place: in
the audio panel and in the notice about the sound. It comes from the Worker, and it names the host
that answered. To see the same thing from the Worker's side, run this in `web/proxy` and play the
file again:

```bash
npx wrangler tail
```

Each request prints one line: the method, the range asked for, the status the Worker answered with,
and the hosts it talked to, in order. It never prints a path or query string, since those hold
tokens and file ids:

```
GET bytes=0-524287 -> 403 | media.example.com 302, files.example.com 403
```

The same list goes to Flow in an `X-Flow-Proxy-Hops` header. What the messages mean:

- **The file’s host (files.example.com) answered 403.** The download host refused the Worker. If it
  adds what it said, such as an address that isn’t allowed, that is its own reason. Some hosts
  refuse the addresses Cloudflare's servers use. A 404 means the link has expired or the file is
  gone, and a 503 is the host being busy, or turning the Worker away.
- **Couldn’t reach files.example.com.** The Worker couldn’t connect to that host at all.
- **The file redirects to cdn.example.net, which isn’t in ALLOWED_HOSTS or ALLOWED_REDIRECT_HOSTS.**
  Add that host (`*.example.net` covers its subdomains) to one of the two lists and deploy again.
- **files.example.com isn’t in ALLOWED_HOSTS.** The address Flow asked for isn’t on the list.
- **The token is missing or wrong.** The `token=` in Flow's Stream Proxy setting doesn’t match the
  Worker's `TOKEN` secret.
- **This server can’t seek inside the file.** A host on the way sent the whole file when Flow asked
  for a piece of it further in. The Worker skips Cloudflare's own cache (which treats video files as
  cacheable and can do this) and cuts a whole-file answer down when the piece is the file's start,
  so if this still shows, the host named last doesn't take ranges at all.
- **This page isn’t allowed to use this proxy.** Add the address Flow is served from to
  `ALLOWED_ORIGINS`.
- **The stream proxy didn’t answer.** Shown by Flow itself when nothing came back from the Worker at
  all: the address in Settings is wrong, the Worker isn’t deployed, or the browser refused the
  request because `ALLOWED_ORIGINS` doesn’t list this page. `wrangler tail` shows no line for it.

## Limits

Every byte Flow reads through the proxy passes through the Worker, so a long film is a few gigabytes
of traffic through your Cloudflare account. Cloudflare's free plan limits requests per day, and a
film read in chunks makes many of them, so watch the plan's limits if you stream a lot this way.
Anything you set in `ALLOWED_HOSTS` is a host the Worker will fetch for whoever holds the token.

## Tests

```bash
cd web
npm test
```

`match.test.js` covers the host and header rules, `worker.test.js` runs the Worker against a
stand-in for the network, and `sync.test.js` runs the sync routes against an in-memory stand-in for KV.
`account.test.js` runs every account route against both KV and D1 (SQLite in memory), and `accounts-d1.test.js` covers
what only D1 does: moving accounts from KV, two devices writing at once, and the section limit.
