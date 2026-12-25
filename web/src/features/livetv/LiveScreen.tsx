import { ChannelPlaceholders } from '../../components/Loading'
import { Link, useNavigate, useRouter } from '@tanstack/react-router'
import { lazy, Suspense, useEffect, useMemo, useRef, useState } from 'react'
import { Icon } from '../../components/Icon'
import { recordRecent, toggleFavourite, useFavouriteIDs, useProviders } from '../../lib/livetv/favourites'
import { loadLiveTV, useLiveTV } from '../../lib/livetv/load'
import { languagesOf } from '../../lib/livetv/languages'
import type { Channel } from '../../lib/livetv/types'
import { useSettings } from '../../lib/store/settings'
import { ChipRow } from '../explore/ChipRow'
import { Segmented, Select, StateView } from '../explore/Controls'
import { PageHead, Toolbar } from '../explore/PageHead'
import { ChannelList } from './ChannelList'
import { Guide } from './Guide'
import { categoryOptions, favouritesGroup, mostChips, groupsMatching, groupsOf, visibleChannels } from './logic'
import { useNow, usePhone } from './shared'
import s from './LiveScreen.module.css'

const LivePlayer = lazy(() => import('./LivePlayer').then((m) => ({ default: m.LivePlayer })))

export type LiveView = 'guide' | 'channels'
const views = [
  { id: 'guide', label: 'Guide' },
  { id: 'channels', label: 'Channels' },
] as const

export interface LiveSearch {
  view?: LiveView
  /** A channel group, or the favourites chip (`favouritesGroup`). */
  group?: string
  /** A language, by name: only channels in it, and only the groups that have one. */
  lang?: string
  /** The channel that is playing. */
  play?: string
}

/** Live TV: the channel list with what is on now, or the timeline guide, over the same groups and favourites.
 *  A channel plays full screen in `LivePlayer`, reached by `?play=` so Back returns here. */
export function LiveScreen({ search }: { search: LiveSearch }) {
  const navigate = useNavigate()
  const router = useRouter()
  const phone = usePhone()
  const view: LiveView = search.view ?? (phone ? 'channels' : 'guide')
  const providers = useProviders()
  const hours = useSettings((x) => x.liveTV?.epgRefreshHours ?? 12)
  const live = useLiveTV()
  const favouriteIDs = useFavouriteIDs()
  const favourites = useMemo(() => new Set(favouriteIDs), [favouriteIDs])
  const now = useNow(view === 'guide' ? 60_000 : 30_000)
  const [text, setText] = useState('')
  const [searching, setSearching] = useState(false)

  // Loads on arrival and when the providers change; what is kept from before paints first.
  useEffect(() => {
    void loadLiveTV(providers, { refreshHours: hours })
  }, [providers, hours])

  // Hide Empty Groups (on unless turned off): while searching, only the groups that still have a match keep their chip.
  const hideEmpty = useSettings((x) => x.liveTV?.hideEmptyGroups !== false)
  // A language narrows everything below it: the groups offered, favourites and the list. One no channel is in any
  // more (a playlist changed) is let go of, rather than showing nothing.
  const languages = useMemo(() => languagesOf(live.channels), [live.channels])
  const lang = languages.some((l) => l.name === search.lang) ? search.lang : undefined
  const inLanguage = useMemo(() => (lang ? live.channels.filter((c) => c.languages?.includes(lang)) : live.channels), [live.channels, lang])
  const groups = useMemo(() => (hideEmpty ? groupsMatching(inLanguage, text) : groupsOf(inLanguage)), [inLanguage, hideEmpty, text])
  const hasFavourites = inLanguage.some((c) => favourites.has(c.id))
  const group = search.group === favouritesGroup ? (hasFavourites ? favouritesGroup : undefined) : groups.includes(search.group ?? '') ? search.group : undefined
  const visible = useMemo(() => visibleChannels(inLanguage, { group, favourites, search: text }), [inLanguage, group, favourites, text])
  const languageOptions = useMemo(() => [{ id: '', label: 'All Languages' }, ...languages.map((l) => ({ id: l.name, label: l.name }))], [languages])

  // Decided by the whole playlist, so that typing in the search doesn't turn the menu back into chips.
  const isLong = useMemo(() => groupsOf(live.channels).length > mostChips, [live.channels])

  const go = (change: Partial<LiveSearch>, replace = true) =>
    void navigate({ to: '/live', search: (prev) => ({ view: prev.view, group: prev.group, lang: prev.lang, play: typeof prev.play === 'string' ? prev.play : undefined, ...change }) as LiveSearch, replace })

  // The player is a step in history, so Back leaves it; zapping replaces that step.
  const openedHere = useRef(false)
  const play = (channel: Channel) => {
    recordRecent(channel.id)
    openedHere.current = true
    go({ play: channel.id }, false)
  }
  const tune = (channel: Channel) => {
    recordRecent(channel.id)
    go({ play: channel.id })
  }
  const close = () => {
    if (openedHere.current) {
      openedHere.current = false
      router.history.back()
    } else go({ play: undefined })
  }
  const playing = search.play ? live.channels.find((c) => c.id === search.play) : undefined

  if (providers.length === 0) {
    return (
      <div className={s.screen}>
        <PageHead title="Live TV" compact />
        <StateView
          title="No IPTV Providers"
          message="Add an M3U or W3U playlist, or an Xtream Codes login, to watch live channels."
          action={
            <Link to="/settings" hash="livetv" className="btn btn-primary">
              Add Provider
            </Link>
          }
        />
      </div>
    )
  }

  const chips = [
    { id: undefined, label: 'All' },
    ...(hasFavourites ? [{ id: favouritesGroup, label: 'Favourites' }] : []),
    ...groups.map((g) => ({ id: g, label: g })),
  ]

  return (
    <div className={s.screen}>
      {/* Behind the full-screen player nothing here takes focus or a tap. */}
      <div className={s.inner} inert={!!search.play}>
        <PageHead title="Live TV" compact>
          <button type="button" className={`btn btn-secondary btn-circle ${s.searchToggle}`} aria-label="Search channels" aria-expanded={searching} onClick={() => setSearching((x) => !x)}>
            <Icon name="search" size={18} strokeWidth={2.2} />
          </button>
        </PageHead>
        <Toolbar className={s.toolbar}>
          <Segmented className={s.views} options={views} value={view} onChange={(v) => go({ view: v })} label="View" />
          {isLong && <Select className={s.language} options={categoryOptions(groups, hasFavourites)} value={group ?? ''} onChange={(g) => go({ group: g || undefined })} label="Category" />}
          {languages.length > 1 && <Select className={s.language} options={languageOptions} value={lang ?? ''} onChange={(l) => go({ lang: l || undefined })} label="Language" />}
          <label className={s.search} data-open={searching ? '' : undefined}>
            <span className="sr-only">Search channels</span>
            <Icon name="search" size={16} strokeWidth={2.4} />
            <input type="text" role="searchbox" enterKeyHint="search" value={text} onChange={(e) => setText(e.target.value)} placeholder="Channels" autoComplete="off" spellCheck={false} />
          </label>
        </Toolbar>
        {live.channels.length > 0 && !isLong && (
          <div className={s.chips}>
            <ChipRow label="Channel groups">
              {chips.map((chip) => (
                <button key={chip.id ?? 'all'} type="button" className="chip" aria-pressed={group === chip.id} onClick={() => go({ group: chip.id })}>
                  {chip.label}
                </button>
              ))}
            </ChipRow>
          </div>
        )}
        {/* Holds the chips' place while the channels load, so the list doesn't drop when they arrive. */}
        {live.channels.length === 0 && live.status !== 'ready' && !live.error && <div className={s.chipsHold} aria-hidden="true" />}
        {live.error && (
          <p className={s.warning} data-tone="error" role="alert">
            <Icon name="warning" size={16} /> {live.error}
          </p>
        )}
        {!live.error && live.guideError && (
          <p className={s.warning} role="status">
            <Icon name="warning" size={16} /> The guide didn’t load, so channels show no programmes. {live.guideError}
          </p>
        )}
        <div className={`content-arrival ${s.body}`} data-loading={(live.status !== 'ready' && !live.channels.length) || undefined}>
          {live.status !== 'ready' && live.channels.length === 0 ? (
            <div className={s.loading} role="status">
              <span className="sr-only">Loading channels…</span>
              <ChannelPlaceholders guide={view === 'guide'} />
            </div>
          ) : live.channels.length === 0 ? (
            <StateView
              title="No Channels"
              message={live.error ? 'Fix the provider in Settings, then come back.' : 'Your providers are all switched off, or their playlists are empty. Check them in Settings.'}
              action={
                <Link to="/settings" hash="livetv" className="btn btn-secondary">
                  Open Live TV Settings
                </Link>
              }
            />
          ) : visible.length === 0 ? (
            <StateView title="No Channels Found" message={lang ? `Try another name, group or language.` : 'Try another name, or pick a different group.'} />
          ) : view === 'guide' ? (
            <Guide channels={visible} epg={live.epg} now={now} onPlay={play} />
          ) : (
            <ChannelList channels={visible} epg={live.epg} favourites={favourites} now={now} onPlay={play} onToggleFavourite={(c) => toggleFavourite(c.id)} />
          )}
        </div>
      </div>
      {search.play && (
        <Suspense fallback={<div className={s.curtain} />}>
          {playing ? (
            <LivePlayer key="player" channel={playing} lineup={visible.some((c) => c.id === playing.id) ? visible : live.channels} epg={live.epg} onTune={tune} onClose={close} />
          ) : live.status === 'ready' ? (
            <div className={s.curtain}>
              <StateView title="That Channel Isn’t Here" message="It may have been removed from the provider’s list." action={<button type="button" className="btn btn-secondary" onClick={close}>Back to Live TV</button>} />
            </div>
          ) : (
            <div className={s.curtain} />
          )}
        </Suspense>
      )}
    </div>
  )
}
