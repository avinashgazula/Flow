// The pure parts of Flow's stream proxy: which hosts and origins are allowed, what is sent upstream
// and which headers come back. worker.js is the thin Cloudflare wrapper around them, and these are
// tested on their own (match.test.js).

/** Splits a comma-separated setting into trimmed, lower-case, non-empty entries. */
export function parseList(value) {
  return String(value ?? '')
    .split(',')
    .map((item) => item.trim().toLowerCase())
    .filter(Boolean)
}

/** True when `host` is one of `patterns`. A pattern is a host name (`files.example.com`) or a
 *  wildcard (`*.example.com`) that matches any subdomain of it, at any depth, but not the bare
 *  domain: list that too if it's wanted. A lone `*` matches nothing, on purpose: it would turn the
 *  proxy into an open one. */
export function hostMatches(host, patterns) {
  const name = String(host ?? '').toLowerCase().replace(/\.$/, '')
  if (!name) return false
  return patterns.some((pattern) => {
    if (pattern.startsWith('*.')) {
      const suffix = pattern.slice(1)
      return suffix.length > 1 && name.length > suffix.length && name.endsWith(suffix)
    }
    return pattern !== '*' && name === pattern
  })
}

const privateIpv4 = (parts) => {
  const [a, b, c] = parts
  if (a === 0 || a === 10 || a === 127) return true
  if (a === 100 && b >= 64 && b <= 127) return true
  if (a === 169 && b === 254) return true
  if (a === 172 && b >= 16 && b <= 31) return true
  if (a === 192 && b === 168) return true
  if (a === 192 && b === 0 && (c === 0 || c === 2)) return true
  if (a === 198 && (b === 18 || b === 19)) return true
  return a >= 224
}

/** True when `hostname` names a local, single-label, loopback, CGNAT, metadata, or private-network address. */
/** True when the address names its server by IP number rather than by name. Cloudflare doesn't let a Worker fetch
 *  those (it answers "error code: 1003" itself), so the Worker says so instead of passing that on. */
export function isIPAddressHost(hostname) {
  const raw = String(hostname ?? '').replace(/^\[|\]$/g, '')
  return /^\d{1,3}(?:\.\d{1,3}){3}$/.test(raw) || raw.includes(':')
}

export function isPrivateOrLocalHost(hostname) {
  const raw = String(hostname ?? '').trim().toLowerCase().replace(/^\[|\]$/g, '').replace(/\.$/, '')
  if (!raw) return true
  if (raw === 'localhost' || raw.endsWith('.localhost') || raw.endsWith('.local') || raw.endsWith('.internal') || raw.endsWith('.home.arpa') || raw.endsWith('.localdomain')) {
    return true
  }
  if (/^(?:\d+|0x[0-9a-f]+)$/i.test(raw)) return true
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(raw)
  if (ipv4Match) {
    const octets = ipv4Match.slice(1).map(Number)
    if (octets.some((n) => n > 255)) return true
    return privateIpv4(octets)
  }
  if (raw.includes(':')) {
    if (raw === '::' || raw === '::1') return true
    const first = raw.split(':').find(Boolean) ?? ''
    if (/^f[cd][0-9a-f]{2}$/i.test(first) || /^fe[89ab][0-9a-f]$/i.test(first)) return true
    const mappedHex = /^::ffff:([0-9a-f]{1,4}):([0-9a-f]{1,4})$/i.exec(raw)
    if (mappedHex) {
      const hi = parseInt(mappedHex[1], 16)
      const lo = parseInt(mappedHex[2], 16)
      return privateIpv4([(hi >> 8) & 0xff, hi & 0xff, (lo >> 8) & 0xff, lo & 0xff])
    }
    const mappedDot = /^::ffff:(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/i.exec(raw)
    if (mappedDot) {
      const octets = mappedDot.slice(1).map(Number)
      return octets.some((n) => n > 255) || privateIpv4(octets)
    }
    return false
  }
  // Single-label hosts ("redis", "metadata", etc.) can only exist on internal networks.
  return !raw.includes('.')
}

/** The address to fetch, or null when it isn't one the proxy will touch: no embedded sign-in and no private/local
 *  hosts. Unauthenticated requests allow https on port 443 only; when `allowHttp` is true (an authenticated request
 *  with TOKEN configured), http:// and custom ports (1–65535) such as IPTV panels are also accepted. A sign-in in the
 *  address is refused here; the first address has its own taken out beforehand (splitSignIn). */
export function parseTarget(raw, { allowHttp = false } = {}) {
  if (!raw) return null
  let url
  try {
    url = new URL(raw)
  } catch {
    return null
  }
  if (url.username || url.password) return null
  if (isPrivateOrLocalHost(url.hostname)) return null
  if (url.protocol === 'https:') {
    if (!allowHttp && url.port && url.port !== '443') return null
  } else if (url.protocol === 'http:') {
    if (!allowHttp) return null
  } else {
    return null
  }
  if (url.port) {
    const port = Number(url.port)
    if (!Number.isInteger(port) || port < 1 || port > 65535) return null
  }
  return url
}

/** Takes the sign-in out of an address (`https://name:secret@host/…`), for a playlist behind a password: the address
 *  without it, and who may be told it. Null for `signIn` when there is none. */
export function splitSignIn(raw) {
  let url
  try {
    url = new URL(raw)
  } catch {
    return { raw, signIn: null }
  }
  if (!url.username && !url.password) return { raw, signIn: null }
  const { username, password, hostname, protocol } = url
  url.username = ''
  url.password = ''
  let header
  try {
    const bytes = new TextEncoder().encode(`${decodeURIComponent(username)}:${decodeURIComponent(password)}`)
    header = `Basic ${btoa(String.fromCharCode(...bytes))}`
  } catch {
    // A stray % in it: not a sign-in that can be read, so the address is refused as it stands.
    return { raw, signIn: null }
  }
  return { raw: url.href, signIn: { username, password, hostname, protocol, header } }
}

/** Whether a server may be told the sign-in: the one it was given for, and never in the clear after https. */
export function signInApplies(signIn, url) {
  return !!signIn && url.hostname === signIn.hostname && (url.protocol === 'https:' || signIn.protocol === 'http:')
}

/** True when the origin a page sends is one the owner listed. Compared without a trailing slash. */
export function originAllowed(origin, allowedOrigins) {
  if (!origin) return false
  const normal = origin.trim().toLowerCase().replace(/\/$/, '')
  return allowedOrigins.includes(normal)
}

/** Hosts the website itself needs read for the viewer, allowed whatever `ALLOWED_HOSTS` says so nobody has to find
 *  them out from an error: OpenSubtitles' download links (the site sends no CORS headers) and IntroDB's skip times
 *  (its CORS header names only its own page). Exact names, no wildcards. Keep in step with `builtInProxyHosts` in
 *  src/lib/subtitles/download.ts, which tells a viewer whose proxy refuses one that it is out of date. */
export const builtInHosts = ['www.opensubtitles.com', 'dl.opensubtitles.org', 'api.introdb.app']

/** Whether the address is allowed as the first request (the built-in hosts or `ALLOWED_HOSTS`) or as a redirect
 *  target (those or `ALLOWED_REDIRECT_HOSTS`). A lone `*` wildcard matches public hosts ONLY when `authenticated` is
 *  true (TOKEN set and matched); unauthenticated proxies never become open proxies. */
export function targetAllowed(url, { allowedHosts = [], redirectHosts = [], authenticated = false }, redirected = false) {
  if (isPrivateOrLocalHost(url.hostname)) return false
  if (authenticated && (allowedHosts.includes('*') || (redirected && redirectHosts.includes('*')))) return true
  return hostMatches(url.hostname, builtInHosts) || hostMatches(url.hostname, allowedHosts) || (redirected && hostMatches(url.hostname, redirectHosts))
}

/** Rewrites URIs inside an HLS (.m3u8) playlist so Safari native HLS loads variants, audio tracks, keys, and media
 *  segments through this proxy with CORS headers. Non-http(s) URIs (data:, skd:) are left untouched. */
export function rewriteHlsPlaylist(text, baseUrl, proxyOrigin, token, signIn = null) {
  const buildProxyUrl = (rawUri, forcePlaylist = false) => {
    let resolved
    try {
      resolved = new URL(rawUri, baseUrl)
    } catch {
      return rawUri
    }
    if (resolved.protocol !== 'http:' && resolved.protocol !== 'https:') return rawUri
    // Pieces on the same server need the same sign-in; any other host isn't told it.
    if (signInApplies(signIn, resolved) && !resolved.username && !resolved.password) {
      resolved.username = signIn.username
      resolved.password = signIn.password
    }
    const target = new URL('/', proxyOrigin)
    target.searchParams.set('url', resolved.href)
    if (token) target.searchParams.set('token', token)
    const isPlaylist = forcePlaylist || /\.m3u8?(?:$|\?)/i.test(resolved.pathname)
    if (isPlaylist) target.searchParams.set('rewrite', 'hls')
    return target.href
  }

  const lines = String(text ?? '').split(/\r?\n/)
  let expectPlaylist = false
  return lines
    .map((line) => {
      const trimmed = line.trim()
      if (!trimmed) return line
      if (trimmed.startsWith('#')) {
        expectPlaylist = /^#EXT-X-(?:STREAM-INF|I-FRAME-STREAM-INF)\b/i.test(trimmed)
        const tagIsPlaylist = /^#EXT-X-(?:MEDIA|I-FRAME-STREAM-INF)\b/i.test(trimmed) && !/TYPE=CLOSED-CAPTIONS/i.test(trimmed)
        return line.replace(/URI="([^"]+)"/gi, (_m, uri) => `URI="${buildProxyUrl(uri, tagIsPlaylist)}"`)
      }
      const rewritten = buildProxyUrl(trimmed, expectPlaylist)
      expectPlaylist = false
      return rewritten
    })
    .join('\n')
}

/** Names the hosts that answered and how, so a failure can be read off Flow's screen and in
 *  `wrangler tail`: only host names and statuses, never a path or query string (those hold tokens
 *  and file ids). */
export const hopsHeader = 'X-Flow-Proxy-Hops'

/** Where a play link ended up, as a proxy address: later pieces of the file can go straight there
 *  instead of through the redirect again (an add-on's play link may look the file up every time). */
export const directHeader = 'X-Flow-Proxy-Direct'

/** `media.example.com 302, files.example.com 403`: one entry per host asked, in order. A status is
 *  a number, or a word when there was no answer (`unreachable`, `not allowed`). */
export function hopsSummary(hops) {
  return hops.map((hop) => `${hop.host} ${hop.status}`).join(', ')
}

/** True for the kinds of error body worth quoting: plain text and JSON. A host's HTML error page is
 *  skipped, since a snippet of it would only be markup. */
export function snippetWanted(contentType) {
  return /^\s*(text\/plain|application\/([\w.-]+\+)?json)\b/i.test(String(contentType ?? ''))
}

/** A host's error text made fit to show: no markup, no links (they may carry a token, so each
 *  becomes its host name), single spaces, and at most `max` characters. Empty when nothing is left. */
export function cleanSnippet(text, max = 160) {
  const clean = String(text ?? '')
    .replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, ' ')
    .replace(/<[^>]*>/g, ' ')
    .replace(/https?:\/\/([^\s/?#"'<>]+)[^\s"'<>]*/gi, '$1')
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
  return clean.length > max ? `${clean.slice(0, max).trimEnd()}…` : clean
}

/** The headers that let a page read the answer, only for an allowed origin: nothing is added for
 *  any other, so the browser keeps blocking it. `Vary: Origin` always goes, since the answer
 *  depends on it. */
export function corsHeaders(origin, allowedOrigins) {
  const headers = { Vary: 'Origin' }
  if (!originAllowed(origin, allowedOrigins)) return headers
  return {
    ...headers,
    'Access-Control-Allow-Origin': origin.trim().replace(/\/$/, ''),
    'Access-Control-Allow-Headers': 'Range',
    'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
    'Access-Control-Expose-Headers': `Content-Range, Content-Length, Accept-Ranges, Content-Type, ETag, Last-Modified, ${hopsHeader}, ${directHeader}`,
    'Access-Control-Max-Age': '86400',
  }
}

/** CORS for the sync routes: the same origin rule, with the methods and headers sync uses. */
export function syncCorsHeaders(origin, allowedOrigins) {
  const headers = corsHeaders(origin, allowedOrigins)
  if (!headers['Access-Control-Allow-Origin']) return headers
  return {
    ...headers,
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Flow-Token',
    'Access-Control-Allow-Methods': 'GET, PUT, DELETE, OPTIONS',
    'Access-Control-Expose-Headers': 'Content-Type',
  }
}

/** CORS for the account routes: no token header, and POST for creating an account. Retry-After is readable so a page can say when to try again. */
export function accountCorsHeaders(origin, allowedOrigins) {
  const headers = corsHeaders(origin, allowedOrigins)
  if (!headers['Access-Control-Allow-Origin']) return headers
  return {
    ...headers,
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
    'Access-Control-Expose-Headers': 'Content-Type, Retry-After',
  }
}

const userAgent = 'Mozilla/5.0 (compatible; FlowStreamProxy)'

/** What goes to the file's host: the Range the page asked for and a plain User-Agent. Never the
 *  page's cookies, authorisation or anything else it sent. */
export function upstreamHeaders(requestHeaders) {
  const headers = { 'User-Agent': userAgent, 'Accept-Encoding': 'identity' }
  const range = requestHeaders.get('Range')
  // A Range is a unit and a list of spans; anything longer than a sane request is dropped.
  if (range && range.length < 200 && /^bytes=[\d,\s-]+$/i.test(range)) headers.Range = range
  return headers
}

const passed = ['Content-Range', 'Content-Length', 'Accept-Ranges', 'Content-Type', 'ETag', 'Last-Modified']

/** The headers of the file's answer worth keeping. */
export function downstreamHeaders(upstream) {
  const headers = {}
  for (const name of passed) {
    const value = upstream.get(name)
    if (value) headers[name] = value
  }
  // A page under cross-origin isolation (needed by some decoders) may only embed what opts in.
  headers['Cross-Origin-Resource-Policy'] = 'cross-origin'
  return headers
}

/** Statuses passed through with the file's own body: the file, a range of it, or a range past its end. */
export const streamStatuses = new Set([200, 206, 416])

/** Redirects the proxy follows itself, so every hop can be checked. */
export const redirectStatuses = new Set([301, 302, 303, 307, 308])

/** Compares the token in the address with the secret, taking the same time whatever matches. With no
 *  secret set there's nothing to check. */
export function tokenMatches(provided, secret) {
  if (!secret) return true
  const a = String(provided ?? '')
  const b = String(secret)
  let diff = a.length ^ b.length
  for (let i = 0; i < b.length; i++) diff |= (a.charCodeAt(i) || 0) ^ b.charCodeAt(i)
  return diff === 0
}

/** For a single range that starts at the beginning (`bytes=0-1023`, or `bytes=0-`), how many bytes
 *  it covers of a file of `total` bytes. Null for anything else: a range further in can't be cut from
 *  an answer that starts at byte 0 without reading everything before it. */
export function rangeFromStart(range, total) {
  const m = /^bytes=0-(\d*)$/i.exec(String(range ?? '').trim())
  if (!m || !(total > 0)) return null
  const end = m[1] === '' ? total - 1 : Math.min(Number(m[1]), total - 1)
  return { length: end + 1 }
}
