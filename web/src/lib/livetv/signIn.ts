/* The username and password of a protected playlist, carried inside the addresses it applies to
   ("https://name:secret@host/…") as FlowKit's AddressSignIn does. A page can't request such an address: the sign-in
   is taken out and sent as a header instead (fetchPlanned, LivePlayer), or handed whole to the stream proxy. */

export interface Login {
  username?: string
  password?: string
}

const parse = (url: string): URL | undefined => {
  try {
    const u = new URL(url)
    return u.protocol === 'http:' || u.protocol === 'https:' ? u : undefined
  } catch {
    return undefined
  }
}

const decoded = (part: string) => {
  try {
    return decodeURIComponent(part)
  } catch {
    return part
  }
}

/** The address without its sign-in, and the header that says the same. No header when it has none. */
export function splitSignIn(url: string): { url: string; headers?: { Authorization: string }; login?: Required<Login> } {
  const u = parse(url)
  if (!u || (!u.username && !u.password)) return { url }
  const login = { username: decoded(u.username), password: decoded(u.password) }
  u.username = ''
  u.password = ''
  const bytes = new TextEncoder().encode(`${login.username}:${login.password}`)
  return { url: u.toString(), headers: { Authorization: `Basic ${btoa(String.fromCharCode(...bytes))}` }, login }
}

/** True when what may be told to `from`'s server may be told to `to`'s: the same host, and never in the clear after https. */
function sameServer(from: URL, to: URL): boolean {
  return to.hostname === from.hostname && (to.protocol === 'https:' || from.protocol === 'http:')
}

/** `url` with the playlist's sign-in written in, when it is on the playlist's own server. A guide or a channel
 *  somewhere else is never told it, and an address with a sign-in of its own keeps that. */
export function withSignIn(url: string, playlist: string, login: Login): string {
  const [target, own] = [parse(url), parse(playlist)]
  const { username = '', password = '' } = (login.username || login.password ? login : undefined) ?? splitSignIn(playlist).login ?? {}
  if (!target || !own || (!username && !password) || target.username || target.password || !sameServer(own, target)) return url
  target.username = encodeURIComponent(username)
  target.password = encodeURIComponent(password)
  return target.toString()
}

/** For a stream's own pieces: `url` with the sign-in `stream`'s address has. */
export const signedLike = (stream: string, url: string): string => withSignIn(url, stream, {})
