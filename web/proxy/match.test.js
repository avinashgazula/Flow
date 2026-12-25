import { describe, expect, it } from 'vitest'
import { builtInHosts, cleanSnippet, corsHeaders, downstreamHeaders, hopsSummary, hostMatches, isPrivateOrLocalHost, originAllowed, parseList, parseTarget, rangeFromStart, rewriteHlsPlaylist, signInApplies, splitSignIn, snippetWanted, targetAllowed, tokenMatches, upstreamHeaders } from './match.js'

describe('parseList', () => {
  it('splits, trims and lower-cases', () => {
    expect(parseList(' A.example.com, *.B.example.com ,, ')).toEqual(['a.example.com', '*.b.example.com'])
    expect(parseList(undefined)).toEqual([])
    expect(parseList('')).toEqual([])
  })
})

describe('hostMatches', () => {
  it('matches a host exactly', () => {
    expect(hostMatches('files.example.com', ['files.example.com'])).toBe(true)
    expect(hostMatches('FILES.example.com.', ['files.example.com'])).toBe(true)
    expect(hostMatches('other.example.com', ['files.example.com'])).toBe(false)
  })

  it('lets a wildcard cover subdomains at any depth, but not the bare domain or a lookalike', () => {
    const list = ['*.real-debrid.com']
    expect(hostMatches('cdn.real-debrid.com', list)).toBe(true)
    expect(hostMatches('a.b.download.real-debrid.com', list)).toBe(true)
    expect(hostMatches('real-debrid.com', list)).toBe(false)
    expect(hostMatches('evilreal-debrid.com', list)).toBe(false)
    expect(hostMatches('real-debrid.com.evil.example', list)).toBe(false)
  })

  it('never treats a lone star or an empty host as a match', () => {
    expect(hostMatches('anything.example', ['*'])).toBe(false)
    expect(hostMatches('anything.example', ['*.'])).toBe(false)
    expect(hostMatches('', ['*.example.com'])).toBe(false)
    expect(hostMatches('example.com', [])).toBe(false)
  })
})

describe('a playlist behind a password', () => {
  it('takes the sign-in out of the address, symbols and all, and tells only its own server', () => {
    const { raw, signIn } = splitSignIn('https://me:p%40ss%3Aw%2F1@tv.example.com/tv.m3u')
    expect(raw).toBe('https://tv.example.com/tv.m3u')
    expect(atob(signIn.header.slice(6))).toBe('me:p@ss:w/1')
    expect(signInApplies(signIn, new URL('https://tv.example.com:9443/a.ts'))).toBe(true)
    expect(signInApplies(signIn, new URL('https://cdn.example.net/a.ts'))).toBe(false)
    expect(signInApplies(signIn, new URL('http://tv.example.com/a.ts'))).toBe(false)
    expect(splitSignIn('https://tv.example.com/tv.m3u').signIn).toBeNull()
  })

  it('signs the pieces of a stream that are on the same server', () => {
    const { signIn } = splitSignIn('https://me:p%40ss@tv.example.com/a.m3u8')
    const out = rewriteHlsPlaylist('#EXTM3U\nseg0.ts\nhttps://cdn.example.net/seg1.ts', 'https://tv.example.com/a.m3u8', 'https://proxy.example.com', 'tok', signIn)
    const urls = out.split('\n').slice(1).map((l) => new URL(l).searchParams.get('url'))
    expect(urls).toEqual(['https://me:p%40ss@tv.example.com/seg0.ts', 'https://cdn.example.net/seg1.ts'])
  })
})

describe('parseTarget', () => {
  it('takes plain https addresses', () => {
    expect(parseTarget('https://cdn.example.com/a/b.mkv?x=1')?.hostname).toBe('cdn.example.com')
    expect(parseTarget('https://cdn.example.com:443/a')?.hostname).toBe('cdn.example.com')
  })

  it('refuses anything else when unauthenticated, and opens http + custom ports when authenticated', () => {
    for (const bad of [undefined, '', 'not a url', 'http://cdn.example.com/a', 'ftp://cdn.example.com/a', 'file:///etc/passwd', 'https://user:pw@cdn.example.com/a', 'https://cdn.example.com:8443/a', 'https://localhost/a', 'https://127.0.0.1/a', 'https://169.254.169.254/latest']) {
      expect(parseTarget(bad)).toBeNull()
    }
    expect(parseTarget('http://iptv.example.com:8080/live/stream.m3u8', { allowHttp: true })?.href).toBe('http://iptv.example.com:8080/live/stream.m3u8')
    expect(parseTarget('http://10.0.0.5:8080/live.m3u8', { allowHttp: true })).toBeNull()
    expect(parseTarget('ftp://iptv.example.com/a', { allowHttp: true })).toBeNull()
  })
})

describe('isPrivateOrLocalHost', () => {
  it('blocks loopback, private IPv4/IPv6, link-local metadata, and local hostnames', () => {
    for (const h of ['', 'localhost', 'foo.localhost', 'nas.local', 'metadata.google.internal', 'redis', '127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.1', '192.168.1.1', '100.64.0.5', '169.254.169.254', '0.0.0.0', '224.0.0.1', '[::1]', '[fc00::1]', '[fe80::1]', '[::ffff:127.0.0.1]', '2130706433']) {
      expect(isPrivateOrLocalHost(h)).toBe(true)
    }
    for (const h of ['cdn.example.com', '172.32.0.1', '8.8.8.8', 'stream.real-debrid.com']) {
      expect(isPrivateOrLocalHost(h)).toBe(false)
    }
  })
})

describe('targetAllowed', () => {
  const hosts = { allowedHosts: ['play.example.com'], redirectHosts: ['*.cdn.example.net'] }
  it('needs the first host in ALLOWED_HOSTS', () => {
    expect(targetAllowed(new URL('https://play.example.com/x'), hosts)).toBe(true)
    expect(targetAllowed(new URL('https://a.cdn.example.net/x'), hosts)).toBe(false)
  })

  it('accepts a redirect to ALLOWED_HOSTS or ALLOWED_REDIRECT_HOSTS', () => {
    expect(targetAllowed(new URL('https://a.cdn.example.net/x'), hosts, true)).toBe(true)
    expect(targetAllowed(new URL('https://play.example.com/x'), hosts, true)).toBe(true)
    expect(targetAllowed(new URL('https://elsewhere.example.org/x'), hosts, true)).toBe(false)
  })

  it('allows wildcard * only when authenticated and never for private/local hosts', () => {
    const star = { allowedHosts: ['*'], redirectHosts: [], authenticated: false }
    expect(targetAllowed(new URL('https://anything.example.org/x'), star)).toBe(false)
    const authedStar = { allowedHosts: ['*'], redirectHosts: [], authenticated: true }
    expect(targetAllowed(new URL('https://anything.example.org/x'), authedStar)).toBe(true)
    expect(targetAllowed(new URL('http://192.168.1.50/x'), authedStar)).toBe(false)
    expect(targetAllowed(new URL('https://169.254.169.254/x'), authedStar)).toBe(false)
  })
})

describe('rewriteHlsPlaylist', () => {
  it('rewrites variant playlists with rewrite=hls and segments/keys with proxy URL', () => {
    const m3u8 = [
      '#EXTM3U',
      '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="English",URI="audio/en.m3u8"',
      '#EXT-X-KEY:METHOD=AES-128,URI="https://keys.example/k.bin"',
      '#EXT-X-STREAM-INF:BANDWIDTH=1200000',
      'v1/index.m3u8?token=x',
      '#EXTINF:4.0,',
      'seg-001.ts',
    ].join('\n')
    const out = rewriteHlsPlaylist(m3u8, 'https://tv.example.com/live/master.m3u8', 'https://proxy.example.com', 'tok')
    expect(out).toContain('URI="https://proxy.example.com/?url=https%3A%2F%2Ftv.example.com%2Flive%2Faudio%2Fen.m3u8&token=tok&rewrite=hls"')
    expect(out).toContain('URI="https://proxy.example.com/?url=https%3A%2F%2Fkeys.example%2Fk.bin&token=tok"')
    expect(out).toContain('https://proxy.example.com/?url=https%3A%2F%2Ftv.example.com%2Flive%2Fv1%2Findex.m3u8%3Ftoken%3Dx&token=tok&rewrite=hls')
    expect(out).toContain('https://proxy.example.com/?url=https%3A%2F%2Ftv.example.com%2Flive%2Fseg-001.ts&token=tok')
  })
})

describe('built-in hosts', () => {
  const none = { allowedHosts: [] }
  it('are allowed with an empty ALLOWED_HOSTS, as a first request and as a redirect', () => {
    for (const host of builtInHosts) {
      expect(targetAllowed(new URL(`https://${host}/x`), none)).toBe(true)
      expect(targetAllowed(new URL(`https://${host}/x`), none, true)).toBe(true)
    }
  })

  it('are exact names: no subdomain, no sibling, no other OpenSubtitles host', () => {
    expect(builtInHosts).toEqual(['www.opensubtitles.com', 'dl.opensubtitles.org', 'api.introdb.app'])
    for (const host of ['evil.www.opensubtitles.com', 'opensubtitles.com', 'api.opensubtitles.com', 'www.opensubtitles.com.evil.net', 'introdb.app']) {
      expect(targetAllowed(new URL(`https://${host}/x`), none, true)).toBe(false)
    }
  })
})

describe('CORS headers', () => {
  const allowed = parseList('https://flow.example.com, http://localhost:5173')

  it('are added only for a listed origin', () => {
    const h = corsHeaders('https://flow.example.com', allowed)
    expect(h['Access-Control-Allow-Origin']).toBe('https://flow.example.com')
    expect(h['Access-Control-Allow-Headers']).toBe('Range')
    expect(h['Access-Control-Expose-Headers']).toBe('Content-Range, Content-Length, Accept-Ranges, Content-Type, ETag, Last-Modified, X-Flow-Proxy-Hops, X-Flow-Proxy-Direct')
    expect(h.Vary).toBe('Origin')
    expect(corsHeaders('http://localhost:5173/', allowed)['Access-Control-Allow-Origin']).toBe('http://localhost:5173')
  })

  it('leave an unlisted or missing origin with Vary alone', () => {
    expect(corsHeaders('https://evil.example.org', allowed)).toEqual({ Vary: 'Origin' })
    expect(corsHeaders(null, allowed)).toEqual({ Vary: 'Origin' })
    expect(corsHeaders('https://flow.example.com', [])).toEqual({ Vary: 'Origin' })
    expect(originAllowed('https://flow.example.com.evil.example', allowed)).toBe(false)
  })
})

describe('upstreamHeaders', () => {
  it('sends the Range and a plain User-Agent, and nothing else of the page’s', () => {
    const sent = new Headers({ Range: 'bytes=100-199', Cookie: 'a=b', Authorization: 'Bearer x', Origin: 'https://flow.example.com', Referer: 'https://flow.example.com/', 'X-Api-Key': 'k' })
    const h = upstreamHeaders(sent)
    expect(h.Range).toBe('bytes=100-199')
    expect(Object.keys(h).sort()).toEqual(['Accept-Encoding', 'Range', 'User-Agent'])
    expect(h['User-Agent']).toMatch(/^Mozilla/)
  })

  it('drops a Range that isn’t bytes', () => {
    expect(upstreamHeaders(new Headers({ Range: 'items=1-2' })).Range).toBeUndefined()
    expect(upstreamHeaders(new Headers()).Range).toBeUndefined()
    expect(upstreamHeaders(new Headers({ Range: 'bytes=0-' })).Range).toBe('bytes=0-')
  })
})

describe('downstreamHeaders', () => {
  it('keeps the headers a player needs and leaves cookies and the rest', () => {
    const up = new Headers({ 'Content-Range': 'bytes 0-9/100', 'Content-Length': '10', 'Accept-Ranges': 'bytes', 'Content-Type': 'video/x-matroska', ETag: '"abc"', 'Last-Modified': 'Wed, 21 Oct 2015 07:28:00 GMT', 'Set-Cookie': 'a=b', 'Content-Disposition': 'attachment', Server: 'x' })
    const h = downstreamHeaders(up)
    expect(h).toMatchObject({ 'Content-Range': 'bytes 0-9/100', 'Content-Length': '10', 'Accept-Ranges': 'bytes', 'Content-Type': 'video/x-matroska', ETag: '"abc"', 'Last-Modified': 'Wed, 21 Oct 2015 07:28:00 GMT' })
    expect(Object.keys(h).map((k) => k.toLowerCase())).not.toContain('set-cookie')
    expect(Object.keys(h).map((k) => k.toLowerCase())).not.toContain('content-disposition')
  })
})

describe('tokenMatches', () => {
  it('passes everything when no secret is set', () => {
    expect(tokenMatches(null, undefined)).toBe(true)
    expect(tokenMatches('anything', '')).toBe(true)
  })

  it('needs the exact secret otherwise', () => {
    expect(tokenMatches('s3cret', 's3cret')).toBe(true)
    expect(tokenMatches('s3cre', 's3cret')).toBe(false)
    expect(tokenMatches('s3cret!', 's3cret')).toBe(false)
    expect(tokenMatches(null, 's3cret')).toBe(false)
    expect(tokenMatches('', 's3cret')).toBe(false)
  })
})

describe('hopsSummary', () => {
  it('lists each host with the status it gave, and nothing else', () => {
    expect(hopsSummary([{ host: 'media.example.com', status: 302 }, { host: 'files.example.com', status: 403 }])).toBe('media.example.com 302, files.example.com 403')
    expect(hopsSummary([{ host: 'files.example.com', status: 'unreachable' }])).toBe('files.example.com unreachable')
    expect(hopsSummary([])).toBe('')
  })
})

describe('snippetWanted', () => {
  it('takes plain text and JSON, and skips HTML and files', () => {
    for (const type of ['text/plain', 'text/plain; charset=utf-8', 'application/json', 'application/problem+json; charset=utf-8']) expect(snippetWanted(type)).toBe(true)
    for (const type of ['text/html', 'video/x-matroska', 'application/octet-stream', '', null, undefined]) expect(snippetWanted(type)).toBe(false)
  })
})

describe('cleanSnippet', () => {
  it('collapses whitespace and strips markup', () => {
    expect(cleanSnippet('  IP\n\taddress   not   allowed \r\n')).toBe('IP address not allowed')
    expect(cleanSnippet('<h1>Forbidden</h1><script>alert(1)</script><p>IP   banned</p>')).toBe('Forbidden IP banned')
    expect(cleanSnippet('a\u0000b\u0007c')).toBe('a b c')
  })

  it('keeps a link’s host and drops its path and query, which can hold a token', () => {
    expect(cleanSnippet('Link https://files.example.com/d/abc123?token=secret expired')).toBe('Link files.example.com expired')
  })

  it('cuts a long answer at 160 characters', () => {
    const out = cleanSnippet('word '.repeat(100))
    expect(out.length).toBeLessThanOrEqual(161)
    expect(out.endsWith('…')).toBe(true)
    expect(cleanSnippet('x'.repeat(160))).toBe('x'.repeat(160))
  })

  it('is empty when nothing is left', () => {
    expect(cleanSnippet('')).toBe('')
    expect(cleanSnippet('<br><br>')).toBe('')
    expect(cleanSnippet(undefined)).toBe('')
  })
})

describe('rangeFromStart', () => {
  it('measures a single range from the first byte, capped at the file', () => {
    expect(rangeFromStart('bytes=0-1023', 5000)).toEqual({ length: 1024 })
    expect(rangeFromStart('bytes=0-', 5000)).toEqual({ length: 5000 })
    expect(rangeFromStart('bytes=0-9999', 5000)).toEqual({ length: 5000 })
  })

  it('leaves anything else alone', () => {
    expect(rangeFromStart('bytes=10-20', 5000)).toBeNull()
    expect(rangeFromStart('bytes=0-1,5-9', 5000)).toBeNull()
    expect(rangeFromStart(undefined, 5000)).toBeNull()
    expect(rangeFromStart('bytes=0-10', 0)).toBeNull()
  })
})
