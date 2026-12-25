import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import worker from './worker.js'

const env = { ALLOWED_ORIGINS: 'https://flow.example.com', ALLOWED_HOSTS: 'play.example.com, *.files.example.net' }
const page = { Origin: 'https://flow.example.com' }

/** A request to the Worker for a file address. */
const ask = (target, { headers = {}, method = 'GET', token, rewrite, extra = env } = {}) => {
  const url = new URL('https://proxy.example.com/')
  if (target !== undefined) url.searchParams.set('url', target)
  if (token !== undefined) url.searchParams.set('token', token)
  if (rewrite !== undefined) url.searchParams.set('rewrite', rewrite)
  return worker.fetch(new Request(url, { method, headers }), extra)
}

/** Stands in for the network: each call takes the next answer, and the calls are kept for checking. */
function network(...answers) {
  const calls = []
  vi.stubGlobal(
    'fetch',
    vi.fn(async (url, init) => {
      calls.push({ url: String(url), headers: init.headers, method: init.method, redirect: init.redirect, cache: init.cache })
      const next = answers.shift()
      return typeof next === 'function' ? next() : next
    }),
  )
  return calls
}

const file = (status = 206, headers = {}) =>
  new Response('bytes', { status, headers: { 'Content-Range': 'bytes 0-4/100', 'Content-Length': '5', 'Accept-Ranges': 'bytes', 'Content-Type': 'video/x-matroska', 'Set-Cookie': 'a=b', ...headers } })
const redirect = (to, status = 302) => new Response(null, { status, headers: { Location: to } })

let log
beforeEach(() => {
  log = vi.spyOn(console, 'log').mockImplementation(() => {})
})
afterEach(() => {
  vi.unstubAllGlobals()
  log.mockRestore()
})

const hopsOf = (res) => res.headers.get('X-Flow-Proxy-Hops')

describe('the Worker', () => {
  it('skips Cloudflare’s cache, and still fetches where the cache option isn’t known', async () => {
    const calls = network(file())
    await ask('https://play.example.com/f.mkv', { headers: { ...page, Range: 'bytes=0-4' } })
    expect(calls[0].cache).toBe('no-store')

    let tries = 0
    vi.stubGlobal(
      'fetch',
      vi.fn(async (_url, init) => {
        tries++
        if (init.cache) throw new TypeError("The 'cache' field on 'RequestInitializerDict' is not implemented.")
        return file()
      }),
    )
    const res = await ask('https://play.example.com/f.mkv', { headers: { ...page, Range: 'bytes=0-4' } })
    expect(res.status).toBe(206)
    expect(tries).toBe(2)
  })

  it('gives a playlist its own sign-in, only with the token, and never past a redirect to another host', async () => {
    const locked = 'https://me:p%40ss@play.example.com/tv.m3u'
    const withToken = { token: 's3cret', extra: { ...env, TOKEN: 's3cret' } }
    const calls = network(redirect('https://a1.files.example.net/tv.m3u'), file())
    await ask(locked, withToken)
    expect(new Headers(calls[0].headers).get('Authorization')).toBe(`Basic ${btoa('me:p@ss')}`)
    expect(new Headers(calls[1].headers).get('Authorization')).toBeNull()
    const none = network(file())
    expect((await ask(locked)).status).toBe(400)
    expect(none).toHaveLength(0)
  })

  it('says where a play link led, as a proxy address with the same token', async () => {
    network(redirect('https://a1.files.example.net/d/f.mkv'), file())
    const res = await ask('https://play.example.com/play/1', { headers: { ...page, Range: 'bytes=0-4' }, token: 's3cret', extra: { ...env, TOKEN: 's3cret' } })
    const direct = new URL(res.headers.get('X-Flow-Proxy-Direct'))
    expect(direct.origin).toBe('https://proxy.example.com')
    expect(direct.searchParams.get('url')).toBe('https://a1.files.example.net/d/f.mkv')
    expect(direct.searchParams.get('token')).toBe('s3cret')
    expect(res.headers.get('Access-Control-Expose-Headers')).toContain('X-Flow-Proxy-Direct')
  })

  it('keeps a redirect-only host behind its redirect, and says nothing without a redirect', async () => {
    network(redirect('https://cdn.example.org/f.mkv'), file())
    const behind = await ask('https://play.example.com/play/1', { headers: { ...page, Range: 'bytes=0-4' }, extra: { ...env, ALLOWED_REDIRECT_HOSTS: 'cdn.example.org' } })
    expect(behind.status).toBe(206)
    expect(behind.headers.get('X-Flow-Proxy-Direct')).toBeNull()
    network(file())
    const plain = await ask('https://play.example.com/f.mkv', { headers: { ...page, Range: 'bytes=0-4' } })
    expect(plain.headers.get('X-Flow-Proxy-Direct')).toBeNull()
  })

  it('cuts a whole-file answer down to a range from the start, so the player can still seek', async () => {
    network(new Response('0123456789', { status: 200, headers: { 'Content-Length': '10', 'Content-Type': 'video/x-matroska' } }))
    const res = await ask('https://play.example.com/f.mkv', { headers: { ...page, Range: 'bytes=0-3' } })
    expect(res.status).toBe(206)
    expect(res.headers.get('Content-Range')).toBe('bytes 0-3/10')
    expect(res.headers.get('Content-Length')).toBe('4')
    expect(await res.text()).toBe('0123')
  })

  it('passes a whole-file answer on as it is when the range starts further in', async () => {
    network(new Response('0123456789', { status: 200, headers: { 'Content-Length': '10' } }))
    const res = await ask('https://play.example.com/f.mkv', { headers: { ...page, Range: 'bytes=5-9' } })
    expect(res.status).toBe(200)
    expect(await res.text()).toBe('0123456789')
  })

  it('answers a preflight for a listed page, and refuses any other', async () => {
    const ok = await worker.fetch(new Request('https://proxy.example.com/?url=x', { method: 'OPTIONS', headers: { ...page, 'Access-Control-Request-Headers': 'range' } }), env)
    expect(ok.status).toBe(204)
    expect(ok.headers.get('Access-Control-Allow-Origin')).toBe('https://flow.example.com')
    expect(ok.headers.get('Access-Control-Allow-Headers')).toBe('Range')
    const refused = await worker.fetch(new Request('https://proxy.example.com/?url=x', { method: 'OPTIONS', headers: { Origin: 'https://evil.example.org' } }), env)
    expect(refused.status).toBe(403)
    expect(refused.headers.get('Access-Control-Allow-Origin')).toBeNull()
  })

  it('streams a range of the file, with only the headers a player needs', async () => {
    const calls = network(file())
    const res = await ask('https://play.example.com/f.mkv', { headers: { ...page, Range: 'bytes=0-4', Cookie: 'sid=1', Authorization: 'Bearer x' } })
    expect(res.status).toBe(206)
    expect(await res.text()).toBe('bytes')
    expect(res.headers.get('Content-Range')).toBe('bytes 0-4/100')
    expect(res.headers.get('Accept-Ranges')).toBe('bytes')
    expect(res.headers.get('Access-Control-Allow-Origin')).toBe('https://flow.example.com')
    expect(res.headers.get('Access-Control-Expose-Headers')).toContain('Content-Range')
    expect(res.headers.get('Vary')).toBe('Origin')
    expect(res.headers.get('Set-Cookie')).toBeNull()
    const sent = new Headers(calls[0].headers)
    expect(sent.get('Range')).toBe('bytes=0-4')
    expect(sent.get('Cookie')).toBeNull()
    expect(sent.get('Authorization')).toBeNull()
    expect(sent.get('Origin')).toBeNull()
    expect(calls[0].redirect).toBe('manual')
  })

  it('keeps a 200 and a 416 as they are, and answers HEAD without a body', async () => {
    network(file(200), file(416, { 'Content-Range': 'bytes */100' }), file(200))
    expect((await ask('https://play.example.com/f.mkv')).status).toBe(200)
    const past = await ask('https://play.example.com/f.mkv', { headers: { Range: 'bytes=500-' } })
    expect(past.status).toBe(416)
    expect(past.headers.get('Content-Range')).toBe('bytes */100')
    const head = await ask('https://play.example.com/f.mkv', { method: 'HEAD' })
    expect(head.status).toBe(200)
    expect(await head.text()).toBe('')
  })

  it('adds no CORS headers for a page that isn’t listed', async () => {
    network(file())
    const res = await ask('https://play.example.com/f.mkv', { headers: { Origin: 'https://evil.example.org' } })
    expect(res.headers.get('Access-Control-Allow-Origin')).toBeNull()
    expect(res.headers.get('Vary')).toBe('Origin')
  })

  it('refuses hosts that aren’t listed, and addresses that aren’t plain https', async () => {
    const calls = network()
    expect((await ask('https://elsewhere.example.org/f.mkv')).status).toBe(403)
    expect((await ask('http://play.example.com/f.mkv')).status).toBe(400)
    expect((await ask(undefined)).status).toBe(400)
    expect((await ask('https://play.example.com/f.mkv', { extra: { ...env, ALLOWED_HOSTS: '' } })).status).toBe(403)
    expect((await ask('https://play.example.com/f.mkv', { method: 'POST' })).status).toBe(405)
    expect(calls).toHaveLength(0)
  })

  it('always fetches the hosts the website needs, whatever ALLOWED_HOSTS lists, and still only with GET or HEAD', async () => {
    const bare = { ALLOWED_ORIGINS: env.ALLOWED_ORIGINS }
    const calls = network(file(200), file(200), file(200))
    for (const host of ['www.opensubtitles.com', 'dl.opensubtitles.org', 'api.introdb.app']) {
      expect((await ask(`https://${host}/f`, { extra: bare })).status).toBe(200)
    }
    expect(calls.map((c) => new URL(c.url).hostname)).toEqual(['www.opensubtitles.com', 'dl.opensubtitles.org', 'api.introdb.app'])
    expect((await ask('https://www.opensubtitles.com/f', { extra: bare, method: 'POST' })).status).toBe(405)
    expect((await ask('https://elsewhere.example.org/f', { extra: bare })).status).toBe(403)
  })

  it('follows a redirect from a built-in host only to a host that is listed', async () => {
    const bare = { ALLOWED_ORIGINS: env.ALLOWED_ORIGINS }
    network(redirect('https://elsewhere.example.org/f'))
    expect((await ask('https://www.opensubtitles.com/f', { extra: bare })).status).toBe(403)
    network(redirect('https://dl.opensubtitles.org/f'), file(200))
    expect((await ask('https://www.opensubtitles.com/f', { extra: bare })).status).toBe(200)
  })

  it('asks for the token when one is set', async () => {
    const secret = { ...env, TOKEN: 'abc123' }
    network(file())
    expect((await ask('https://play.example.com/f.mkv', { extra: secret })).status).toBe(401)
    expect((await ask('https://play.example.com/f.mkv', { extra: secret, token: 'nope' })).status).toBe(401)
    expect((await ask('https://play.example.com/f.mkv', { extra: secret, token: 'abc123' })).status).toBe(206)
  })

  it('follows a redirect to another allowed host, checking each hop', async () => {
    const calls = network(redirect('https://store-1.files.example.net/blob?x=1'), file())
    const res = await ask('https://play.example.com/resolve/1', { headers: { Range: 'bytes=0-4' } })
    expect(res.status).toBe(206)
    expect(calls.map((c) => c.url)).toEqual(['https://play.example.com/resolve/1', 'https://store-1.files.example.net/blob?x=1'])
    // The Range goes on to every hop.
    expect(new Headers(calls[1].headers).get('Range')).toBe('bytes=0-4')
  })

  it('refuses a redirect to a host nobody listed, unless ALLOWED_REDIRECT_HOSTS covers it', async () => {
    const calls = network(redirect('https://elsewhere.example.org/blob'))
    const refused = await ask('https://play.example.com/resolve/1')
    expect(refused.status).toBe(403)
    expect(await refused.text()).toContain('elsewhere.example.org')
    expect(calls).toHaveLength(1)

    network(redirect('https://elsewhere.example.org/blob'), file())
    const allowed = await ask('https://play.example.com/resolve/1', { extra: { ...env, ALLOWED_REDIRECT_HOSTS: 'elsewhere.example.org' } })
    expect(allowed.status).toBe(206)
  })

  it('does not follow a redirect to plain http, or one that never ends', async () => {
    network(redirect('http://play.example.com/blob'))
    expect((await ask('https://play.example.com/resolve/1')).status).toBe(502)
    network(...Array.from({ length: 10 }, () => redirect('https://play.example.com/again')))
    expect((await ask('https://play.example.com/resolve/1')).status).toBe(502)
  })

  it('passes on a status like 404 without the host’s page, and says which host answered', async () => {
    network(new Response('<html>nope</html>', { status: 404, headers: { 'Content-Type': 'text/html' } }))
    const gone = await ask('https://play.example.com/f.mkv', { headers: page })
    expect(gone.status).toBe(404)
    const body = await gone.text()
    expect(body).toBe('The file’s host (play.example.com) answered 404.\n')
    expect(gone.headers.get('Access-Control-Allow-Origin')).toBe('https://flow.example.com')
    expect(hopsOf(gone)).toBe('play.example.com 404')
  })

  it('quotes a short text or JSON reason from the host, cleaned', async () => {
    network(new Response('  IP address\n not allowed  ', { status: 403, headers: { 'Content-Type': 'text/plain' } }))
    const banned = await ask('https://play.example.com/f.mkv', { headers: page })
    expect(banned.status).toBe(403)
    expect(await banned.text()).toBe('The file’s host (play.example.com) answered 403. It said: “IP address not allowed”\n')

    network(new Response('{"error":"ip_banned","link":"https://play.example.com/d/x?token=secret"}', { status: 403, headers: { 'Content-Type': 'application/json' } }))
    const json = await (await ask('https://play.example.com/f.mkv')).text()
    expect(json).toContain('ip_banned')
    expect(json).not.toContain('token=secret')
    expect(json).not.toContain('/d/x')

    network(new Response('x'.repeat(5000), { status: 503, headers: { 'Content-Type': 'text/plain' } }))
    const long = await (await ask('https://play.example.com/f.mkv')).text()
    expect(long.length).toBeLessThan(260)
    expect(long).toContain('…')
  })

  it('explains that Cloudflare won’t let it fetch an address given as an IP number, without asking', async () => {
    let asked = false
    network(() => {
      asked = true
      return new Response('error code: 1003', { status: 403 })
    })
    const open = { ...env, TOKEN: 'abc', ALLOWED_HOSTS: '*' }
    const res = await ask('http://45.142.104.86/stream/25/index.m3u8', { token: 'abc', extra: open })
    expect(res.status).toBe(403)
    expect(await res.text()).toContain('45.142.104.86 is an IP address, and Cloudflare doesn’t let a Worker fetch an IP address.')
    expect(asked).toBe(false)
    // A name is fetched as before.
    network(new Response('#EXTM3U\n', { status: 200 }))
    expect((await ask('http://play.example.com/stream/index.m3u8', { token: 'abc', extra: open })).status).toBe(200)
  })

  it('names the host that can’t be reached, and the one that wasn’t listed', async () => {
    network(() => {
      throw new TypeError('fetch failed')
    })
    const down = await ask('https://play.example.com/f.mkv')
    expect(down.status).toBe(502)
    expect(await down.text()).toBe('Couldn’t reach play.example.com.\n')
    expect(hopsOf(down)).toBe('play.example.com unreachable')

    network()
    const unlisted = await ask('https://elsewhere.example.org/f.mkv')
    expect(await unlisted.text()).toBe('elsewhere.example.org isn’t in ALLOWED_HOSTS.\n')
    expect(hopsOf(unlisted)).toBe('elsewhere.example.org not allowed')

    const wrong = await ask('https://play.example.com/f.mkv', { extra: { ...env, TOKEN: 'abc' } })
    expect(await wrong.text()).toBe('The token is missing or wrong.\n')
    expect(hopsOf(wrong)).toBeNull()
  })

  it('lists every host asked, on a refused redirect and on a failure after one', async () => {
    network(redirect('https://elsewhere.example.org/blob?token=secret'))
    const refused = await ask('https://play.example.com/resolve/1?key=secret')
    expect(await refused.text()).toBe('The file redirects to elsewhere.example.org, which isn’t in ALLOWED_HOSTS or ALLOWED_REDIRECT_HOSTS.\n')
    expect(hopsOf(refused)).toBe('play.example.com 302, elsewhere.example.org not allowed')

    network(redirect('https://store-1.files.example.net/blob'), new Response('Not permitted from this address', { status: 403, headers: { 'Content-Type': 'text/plain' } }))
    const res = await ask('https://play.example.com/resolve/1', { headers: page })
    expect(res.status).toBe(403)
    expect(await res.text()).toBe('The file’s host (store-1.files.example.net) answered 403. It said: “Not permitted from this address”\n')
    expect(hopsOf(res)).toBe('play.example.com 302, store-1.files.example.net 403')
  })

  it('adds the hops to a successful answer, and lets the page read them', async () => {
    network(redirect('https://store-1.files.example.net/blob'), file())
    const res = await ask('https://play.example.com/resolve/1', { headers: { ...page, Range: 'bytes=0-4' } })
    expect(res.status).toBe(206)
    expect(hopsOf(res)).toBe('play.example.com 302, store-1.files.example.net 206')
    expect(res.headers.get('Access-Control-Expose-Headers')).toContain('X-Flow-Proxy-Hops')
  })

  it('logs one line a request with hosts and statuses, and no path, query or token', async () => {
    network(redirect('https://store-1.files.example.net/blob?sig=secret'), file())
    await ask('https://play.example.com/resolve/1?key=secret', { headers: { Range: 'bytes=0-4' }, token: 'tok' })
    expect(log).toHaveBeenCalledTimes(1)
    const line = log.mock.calls[0][0]
    expect(line).toBe('GET bytes=0-4 -> 206 | play.example.com 302, store-1.files.example.net 206')
    for (const secret of ['secret', 'tok', 'resolve', 'blob']) expect(line).not.toContain(secret)

    await ask(undefined)
    expect(log.mock.calls[1][0]).toBe('GET no range -> 400 | no hops')
  })

  it('allows wildcard * and http/custom ports when TOKEN is configured, while blocking private IPs', async () => {
    const starEnv = { ALLOWED_ORIGINS: 'https://flow.example.com', ALLOWED_HOSTS: '*', TOKEN: 'tok' }
    network(file(200))
    const ok = await ask('http://iptv.example.com:8080/live/stream.ts', { token: 'tok', extra: starEnv })
    expect(ok.status).toBe(200)

    const noTokenEnv = { ALLOWED_ORIGINS: 'https://flow.example.com', ALLOWED_HOSTS: '*' }
    const refusedStar = await ask('https://any.example.com/file.mkv', { extra: noTokenEnv })
    expect(refusedStar.status).toBe(403)
    expect(await refusedStar.text()).toContain('TOKEN secret')

    expect((await ask('https://169.254.169.254/latest/meta-data', { token: 'tok', extra: starEnv })).status).toBe(400)
    expect((await ask('http://127.0.0.1:8080/secret', { token: 'tok', extra: starEnv })).status).toBe(400)

    network(redirect('http://10.0.0.1/internal'))
    expect((await ask('https://iptv.example.com/play', { token: 'tok', extra: starEnv })).status).toBe(502)
  })

  it('rewrites HLS playlists when rewrite=hls is requested', async () => {
    const starEnv = { ALLOWED_ORIGINS: 'https://flow.example.com', ALLOWED_HOSTS: '*', TOKEN: 'tok' }
    network(new Response('#EXTM3U\n#EXTINF:4.0,\nseg1.ts\n', { status: 200, headers: { 'Content-Type': 'application/vnd.apple.mpegurl', 'Content-Length': '24' } }))
    const res = await ask('http://tv.example.com:8080/live/master.m3u8', { headers: page, token: 'tok', rewrite: 'hls', extra: starEnv })
    expect(res.status).toBe(200)
    const body = await res.text()
    expect(body).toContain('https://proxy.example.com/?url=http%3A%2F%2Ftv.example.com%3A8080%2Flive%2Fseg1.ts&token=tok')
  })
})
