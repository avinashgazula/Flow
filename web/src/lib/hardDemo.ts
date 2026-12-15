/* Hard sample data: `?demo=hard`, as `-FlowDemoHard YES` in the apps. The ordinary sample is tidy (every record has its
   artwork, one language of a dozen channels, servers that answer at once), and real accounts are not: a tracker's history
   comes without pictures and with repeats, public playlists run to ten thousand channels in a hundred languages with groups
   like "Undefined", and media servers take seconds to answer. This turns those on, so a change can be checked against the
   data that broke things before, without anyone's account. Kept for the tab, until `?demo` without it. */

const key = 'flow.demo.hard'

function read(): boolean {
  try {
    if (typeof location !== 'undefined') {
      const demo = new URLSearchParams(location.search).get('demo')
      if (demo === 'hard') sessionStorage.setItem(key, '1')
      else if (demo !== null) sessionStorage.removeItem(key)
    }
    return sessionStorage.getItem(key) === '1'
  } catch {
    return false
  }
}

let hard: boolean | undefined
export const isHardDemo = (): boolean => (hard ??= read())

/** A wait as long as a busy server's, the same for the same request every time. */
export function hardDelay(seed: string, shortest = 300, longest = 2500): number {
  let h = 2166136261
  for (let i = 0; i < seed.length; i++) h = Math.imul(h ^ seed.charCodeAt(i), 16777619)
  return shortest + (Math.abs(h) % (longest - shortest))
}

type Record = { key: string; item: { poster?: string; backdrop?: string }; watchedAt?: number }

/** The sample library as a tracker hands it over: every other record without its pictures, and a play recorded twice a
 *  minute apart (History must show it once). */
export function roughen<L extends { history: Record[]; watchlist: Record[]; progress: { [key: string]: Record } }>(library: L): L {
  const bare = <R extends Record>(r: R): R => ({ ...r, item: { ...r.item, poster: undefined, backdrop: undefined } })
  const history = library.history.map((r, i) => (i % 2 === 0 ? bare(r) : r))
  const first = history[0]
  if (first?.watchedAt) history.splice(1, 0, { ...first, watchedAt: first.watchedAt - 60_000 })
  const progress = Object.fromEntries(Object.entries(library.progress).map(([k, r], i) => [k, i === 0 ? bare(r) : r]))
  return { ...library, history, watchlist: library.watchlist.map((r, i) => (i % 2 === 1 ? bare(r) : r)), progress }
}

const languageCodes =
  'aa ab af ak am an ar as av ay az ba be bg bh bi bm bn bo br bs ca ce ch co cr cs cu cv cy da de dv dz ee el en eo es et eu fa ff fi fj fo fr fy ga gd gl gn gu gv ha he hi ho hr ht hu hy hz ia id ie ig ii ik io is it iu ja jv ka kg ki kj kk kl km kn ko kr ks ku kv kw ky la lb lg li ln lo lt lu lv mg mh mi mk ml mn mr ms mt my na nb nd ne ng nl nn no nr nv ny oc oj om or os pa pi pl ps pt qu rm rn ro ru rw sa sc sd se sg si sk sl sm sn so sq sr ss st su sv sw ta te tg th ti tk tl tn to tr ts tt tw ty ug uk ur uz ve vi vo wa wo xh yi yo za zh zu'.split(' ')

const groups = ['News', 'Movies', 'Entertainment;Movies;Music', 'Kids', 'Sports', 'Undefined', 'Religious', 'General', '', 'Music;Entertainment']
const names = ['News 24', 'Cinema', 'Kids Club', 'Sport', 'Music', 'قناة الأخبار', '新闻频道', 'Телеканал', 'A channel with a very long name that never seems to end at all', '📺 TV', 'TV']

/** Ten thousand channels after the sample's own, in every language a display can name, most with no guide. */
export function hardChannels(streams: readonly string[]): string[] {
  const display = new Intl.DisplayNames(['en'], { type: 'language' })
  const languages = languageCodes.map((c) => display.of(c) ?? c)
  const lines: string[] = []
  for (let i = 0; i < 10_000; i++) {
    const language = languages[i % languages.length]!
    const second = i % 7 === 0 ? `;${languages[(i * 3) % languages.length]}` : ''
    const group = groups[i % groups.length]!
    const name = `${names[i % names.length]} ${i + 1}`
    lines.push(`#EXTINF:-1 tvg-language="${language}${second}"${group ? ` group-title="${group}"` : ''},${name}`)
    lines.push(streams[i % streams.length]!)
  }
  return lines
}
