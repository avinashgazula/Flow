import { useQuery } from '@tanstack/react-query'
import { Link } from '@tanstack/react-router'
import { useVirtualizer } from '@tanstack/react-virtual'
import { useCallback, useEffect, useMemo, useRef, useState, type KeyboardEvent, type ReactNode, type RefObject } from 'react'
import { Artwork } from '../../components/Artwork'
import { MenuPanel, useMenuTriggers, type MenuItem } from '../../components/ContextMenu'
import { flash } from '../../components/flash'
import { Icon } from '../../components/Icon'
import type { Anchor } from '../../components/menuPlace'
import type { PlaybackRequest, Source } from '../../lib/sources'
import { searchSources, type SearchUpdate } from '../../lib/sources/index'
import { lastSourceFor, rememberSource } from '../../lib/sources/lastSource'
import { q } from '../../lib/queries'
import { useSettings } from '../../lib/store/settings'
import { today } from '../../lib/tmdb/released'
import { homeReleaseStatus, noSourcesNotice } from '../../lib/tmdb/homeRelease'
import { userLocale } from '../../lib/time'
import { categoryOf } from '../../lib/sources/order'
import { categoryNames, normaliseSourceOrdering, type SourceAppearance } from '../../lib/sources/sourceSettings'
import { optionId, SourceRow } from './SourceRow'
import { sourceActionLabels, sourceActions } from './sourceMenu'
import { useLeave } from '../../lib/leave'
import s from './SourcePicker.module.css'

type Filter = { kind: 'all' } | { kind: 'cached' } | { kind: 'resolution'; value: NonNullable<Source['resolution']> } | { kind: 'provider'; value: string }

const isInstantSource = (source: Source) => !source.unsupported && (source.origin !== undefined || source.cached === true)

const resolutionChips: { value: NonNullable<Source['resolution']>; label: string }[] = [
  { value: '2160p', label: '2160p' },
  { value: '1440p', label: '1440p' },
  { value: '1080p', label: '1080p' },
  { value: '720p', label: '720p' },
  { value: 'SD', label: 'SD' },
]

const empty: SearchUpdate = { sources: [], providers: [], torrents: 0, finished: false }

/** Lists what every add-on and server offers for the request, best first, and calls `onPick`.
 *  A square, 2px-ruled dialog: each source is a ruled row, the best
 *  match carries the solid Play and is one tap (or Enter) away, arrows move through the rest, Esc
 *  closes. `seed` is a finished search the title page already ran, so opening doesn't ask every
 *  add-on again. */
export function SourcePicker({ request, seed, onPick, onClose: closeNow }: { request: PlaybackRequest; seed?: SearchUpdate; onPick: (source: Source, candidates: Source[]) => void; onClose: () => void }) {
  const [onClose, leaving] = useLeave(closeNow)
  const [localSearch, setSearch] = useState<SearchUpdate>(empty)
  const [reload, setReload] = useState(0)
  const usesSeed = reload === 0 && seed !== undefined
  const search = usesSeed ? seed : localSearch
  // The virtualised rows need the scroller to exist when they first render.
  const [mounted, setMounted] = useState(false)
  useEffect(() => {
    setMounted(true)
  }, [])
  const [filter, setFilter] = useState<Filter>({ kind: 'all' })
  const [activeId, setActiveId] = useState<string>()
  const remember = useSettings((x) => x.rememberLastSource)
  const saved = useSettings((x) => x.sources)
  const appearance = useMemo(() => normaliseSourceOrdering(saved).appearance, [saved])
  const listRef = useRef<HTMLDivElement>(null)
  const overlayRef = useRef<HTMLDivElement>(null)
  // A parent may build the request afresh on every render; only a different title searches again.
  const requestRef = useRef(request)
  requestRef.current = request
  const requestKey = `${request.type}:${request.tmdbId}:${request.season ?? ''}:${request.episode ?? ''}`

  useEffect(() => {
    // Follow the title page's live results until the viewer asks for a new lookup.
    if (usesSeed) return
    const controller = new AbortController()
    setSearch(empty)
    searchSources(requestRef.current, { signal: controller.signal, fresh: reload > 0, onUpdate: setSearch }).catch(() => {
      // Closed or searched again: the newer search reports instead.
    })
    return () => controller.abort()
  }, [requestKey, reload, usesSeed])

  // The sheet owns the keyboard and the page behind it stays put; focus goes back where it was.
  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null
    const overflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    // With a keyboard and mouse the list takes focus, so arrows and Enter work at once; on touch
    // screens that would only draw a focus ring nobody asked for. The sheet itself still takes it, so a keyboard on a
    // tablet or a screen reader lands inside the sheet (and Escape closes it) instead of on the page behind.
    if (matchMedia('(pointer: fine)').matches) listRef.current?.focus({ preventScroll: true })
    else overlayRef.current?.focus({ preventScroll: true })
    return () => {
      document.body.style.overflow = overflow
      previous?.focus?.({ preventScroll: true })
    }
  }, [])

  const all = search.sources
  const lastPlayed = remember ? lastSourceFor(request, all) : undefined
  const best = lastPlayed ?? all.find((x) => !x.unsupported)
  const providerNames = useMemo(() => [...new Set(all.map((x) => x.provider))], [all])
  const hasCachedChoice = useMemo(() => all.some(isInstantSource) && all.some((x) => !isInstantSource(x)), [all])
  const resolutions = resolutionChips.filter((r) => all.some((x) => (x.resolution === '480p' ? 'SD' : x.resolution) === r.value))
  const list = useMemo(() => {
    if (filter.kind === 'all') return all
    if (filter.kind === 'cached') return all.filter(isInstantSource)
    return all.filter((x) => filter.kind === 'provider' ? x.provider === filter.value : (x.resolution === '480p' ? 'SD' : x.resolution) === filter.value)
  }, [all, filter])
  const active = list.find((x) => x.id === activeId) ?? (best && list.includes(best) ? best : list.find((x) => !x.unsupported))
  const loading = search.providers.filter((p) => p.state === 'loading')
  const failures = search.providers.filter((p) => p.state === 'failed')
  const noProviders = search.finished && search.providers.length === 0
  const byProvider = appearance.titleDisplay === 'provider'
  const entries = useMemo(() => grouped(list, best, lastPlayed?.id, byProvider), [list, best, lastPlayed?.id, byProvider])
  const hidden = search.hidden ?? 0
  // A film that is still in cinemas has no sources because nothing is out at home yet. Its release dates come with the
  // title page's details, so they are usually cached already; a failed lookup keeps the ordinary wording.
  const region = useSettings((x) => x.region)
  const noSources = search.finished && !noProviders && all.length === 0 && hidden === 0
  const movie = request.type === 'movie'
  const releaseDetail = useQuery({ ...q.detail('movie', request.tmdbId), enabled: noSources && movie })
  const notice = noSources && movie && releaseDetail.data ? noSourcesNotice(homeReleaseStatus(releaseDetail.data.releases ?? [], region, today()), today(), userLocale) : undefined

  function pick(source: Source | undefined) {
    if (!source || source.unsupported) return
    rememberSource(request, source)
    onPick(source, all)
  }

  function move(delta: number) {
    const playable = list.filter((x) => !x.unsupported)
    if (playable.length === 0) return
    const index = active ? playable.indexOf(active) : -1
    const next = playable[Math.max(0, Math.min(playable.length - 1, index < 0 ? 0 : index + delta))]!
    setActiveId(next.id)
    listRef.current?.dispatchEvent(new CustomEvent('flow:reveal', { detail: entries.findIndex((e) => e.kind === 'row' && e.source.id === next.id) }))
  }

  // The apps' long-press menu: Play and Copy File Name. A right-click, a long press or the menu key opens it on the row.
  const [menu, setMenu] = useState<{ source: Source; anchor: Anchor }>()
  const closeMenu = useCallback(() => setMenu(undefined), [])
  useMenuTriggers(
    () => listRef.current,
    (anchor, target) => {
      const id = target.closest('[role="option"]')?.id
      const source = (id ? list.find((x) => optionId(x) === id) : undefined) ?? active
      if (source) setMenu({ source, anchor })
    },
    () => (active && document.getElementById(optionId(active))?.getBoundingClientRect()) || listRef.current!.getBoundingClientRect(),
  )
  const menuItems = (source: Source): MenuItem[] =>
    sourceActions(source).map((id) => ({
      id,
      label: sourceActionLabels[id],
      icon: id === 'play' ? 'play' : 'copy',
      onSelect: () => {
        if (id === 'play') return pick(source)
        const name = source.filename!.trim()
        void navigator.clipboard?.writeText(name).then(
          () => flash('File name copied.'),
          () => flash('Couldn’t copy the file name.'),
        )
      },
    }))

  function onKeyDown(event: KeyboardEvent) {
    event.stopPropagation()
    const target = event.target as HTMLElement
    const inControl = target !== listRef.current && target.closest('button, a, input, select')
    switch (event.key) {
      case 'Tab': {
        const root = overlayRef.current
        if (!root) break
        const stops = Array.from(root.querySelectorAll<HTMLElement>('button:not(:disabled), [href], input:not(:disabled), select:not(:disabled), [tabindex]:not([tabindex="-1"])')).filter(
          (el) => el.offsetParent !== null || el === document.activeElement,
        )
        if (!stops.length) break
        const first = stops[0]!
        const last = stops[stops.length - 1]!
        if (event.shiftKey && (document.activeElement === first || document.activeElement === root)) {
          event.preventDefault()
          last.focus()
        } else if (!event.shiftKey && document.activeElement === last) {
          event.preventDefault()
          first.focus()
        }
        break
      }
      case 'Escape':
        event.preventDefault()
        onClose()
        break
      case 'ArrowDown':
      case 'ArrowUp':
        event.preventDefault()
        if (target !== listRef.current) listRef.current?.focus({ preventScroll: true })
        move(event.key === 'ArrowDown' ? 1 : -1)
        break
      case 'Home':
      case 'End':
        if (inControl) break
        event.preventDefault()
        move(event.key === 'Home' ? -Infinity : Infinity)
        break
      case 'Enter':
        if (inControl) break
        event.preventDefault()
        pick(active)
        break
    }
  }

  const status =
    loading.length > 0 ? (
      <span className={s.searching}>
        <span className={s.spinner} aria-hidden /> Searching {listFormat(loading.map((p) => p.name))}…
      </span>
    ) : noProviders ? null : search.finished ? (
      `${all.length} source${all.length === 1 ? '' : 's'}${hidden > 0 ? `, ${hidden} hidden by your settings` : ''}`
    ) : (
      'Finding sources…'
    )

  return (
    <div ref={overlayRef} tabIndex={-1} className={s.overlay} data-leaving={leaving ? '' : undefined} role="dialog" aria-modal="true" aria-label={`Sources for ${request.item.title}`} onKeyDown={onKeyDown}>
      <div className={s.scrim} onClick={onClose} aria-hidden />
      <div className={`${s.sheet} liquid-glass`}>
        <div className={s.controls}>
          <button className="btn btn-secondary btn-circle btn-compact" onClick={() => setReload((n) => n + 1)} disabled={!search.finished} aria-label="Search Again">
            <Icon name="refresh" size={18} strokeWidth={2.2} />
          </button>
          <button className="btn btn-secondary btn-circle btn-compact" onClick={onClose} aria-label="Close">
            <Icon name="close" size={18} strokeWidth={2.4} />
          </button>
        </div>

        <header className={s.header}>
          <Artwork path={request.item.poster} kind="poster" alt="" sizes="48px" className={`${s.poster} art-shape`} fallback={request.item.title.slice(0, 1)} />
          <div className={s.heading}>
            <h2 className={s.title}>{request.item.title}</h2>
            {request.type === 'show' && request.season !== undefined && (
              <p className={s.episode}>
                Season {request.season}, Episode {request.episode ?? 1}
              </p>
            )}
            <p className={s.status} aria-live="polite">
              {status}
            </p>
          </div>
        </header>

        {all.length > 0 && (hasCachedChoice || resolutions.length > 1 || providerNames.length > 1) && (
          <div className={s.chips} role="toolbar" aria-label="Filter sources">
            <button className="chip" aria-pressed={filter.kind === 'all'} onClick={() => setFilter({ kind: 'all' })}>
              All
            </button>
            {hasCachedChoice && (
              <button className="chip" aria-pressed={filter.kind === 'cached'} onClick={() => setFilter({ kind: 'cached' })}>
                Cached
              </button>
            )}
            {resolutions.length > 1 &&
              resolutions.map((r) => (
                <button key={r.value} className="chip" aria-pressed={filter.kind === 'resolution' && filter.value === r.value} onClick={() => setFilter({ kind: 'resolution', value: r.value })}>
                  {r.label}
                </button>
              ))}
            {providerNames.length > 1 &&
              providerNames.map((name) => (
                <button key={name} className="chip" aria-pressed={filter.kind === 'provider' && filter.value === name} onClick={() => setFilter({ kind: 'provider', value: name })}>
                  {name}
                </button>
              ))}
          </div>
        )}

        <div className={s.scroller} ref={listRef} tabIndex={0} role="listbox" aria-label="Sources" aria-activedescendant={active ? optionId(active) : undefined}>
          {all.length === 0 && !search.finished && <Placeholder />}
          {noProviders && (
            <Empty title="No Sources Yet" text="Add a stream add-on or media server in Settings.">
              <Link to="/settings" className="btn btn-secondary btn-compact">
                Open Settings
              </Link>
            </Empty>
          )}
          {noSources && (!movie || !releaseDetail.isPending || releaseDetail.failureCount > 0) && <Empty title={notice?.title ?? 'No Sources'} text={notice?.text ?? 'None of your sources have this title yet.'} />}
          {search.finished && all.length === 0 && hidden > 0 && (
            <Empty title="No Sources Shown" text={`${hidden} source${hidden === 1 ? ' was' : 's were'} found, and your filters hide ${hidden === 1 ? 'it' : 'them'}. Loosen the filters or the result cap in Settings.`}>
              <Link to="/settings" hash="sources" className="btn btn-secondary btn-compact">
                Open Sources Settings
              </Link>
            </Empty>
          )}
          {mounted && list.length > 0 && <Rows entries={entries} appearance={appearance} best={best} active={active} lastPlayedId={lastPlayed?.id} onPick={pick} onHover={setActiveId} scroller={listRef} />}
          {(search.torrents > 0 || failures.length > 0) && (
            <div className={s.notes}>
              {search.torrents > 0 && (
                <p>
                  <Icon name="info" size={14} strokeWidth={2} /> {search.torrents} torrent result{search.torrents === 1 ? '' : 's'} need a debrid service. Add one in your add-on’s configure page to play them here.
                </p>
              )}
              {failures.map((f) => (
                <p key={f.id}>
                  <Icon name="warning" size={14} strokeWidth={2} className={s.warn} /> {f.name}: {f.state === 'failed' ? f.error : ''}
                </p>
              ))}
            </div>
          )}
        </div>
      </div>
      {menu && <MenuPanel label={`Options for ${menu.source.title}`} items={menuItems(menu.source)} anchor={menu.anchor} onClose={closeMenu} />}
    </div>
  )
}

function listFormat(names: string[]): string {
  try {
    return new Intl.ListFormat('en', { style: 'long', type: 'conjunction' }).format(names)
  } catch {
    return names.join(', ')
  }
}

type Entry = { kind: 'heading'; id: string; text: string; count?: number; note?: string } | { kind: 'row'; source: Source; providerAbove: boolean }

/** The list in plain groups: the match Play would start, the other sources that play, then those that
 *  can't play in this browser. A group with nothing in it has no heading. With rows titled by provider (the
 *  default), the others sit under their provider's name in the order Settings → Sources gives, with the
 *  category beside it when there's more than one. */
function grouped(list: Source[], best: Source | undefined, lastPlayedId: string | undefined, byProvider: boolean): Entry[] {
  const top = best && list.includes(best) ? best : undefined
  const rest = list.filter((x) => x !== top && !x.unsupported)
  const blocked = list.filter((x) => x.unsupported)
  const rows = (sources: Source[], providerAbove = false): Entry[] => sources.map((source) => ({ kind: 'row', source, providerAbove }))
  const out: Entry[] = []
  if (top) out.push({ kind: 'heading', id: 'best', text: top.id === lastPlayedId ? 'Last Played' : 'Best Match' }, ...rows([top]))
  if (rest.length && byProvider) {
    const several = new Set(rest.map((x) => categoryOf(x.origin))).size > 1
    // Runs, not groups: the demotions can leave one provider's sources in two places.
    const runs: Source[][] = []
    for (const source of rest) {
      const last = runs.at(-1)
      if (last && (last[0]!.providerId ?? last[0]!.provider) === (source.providerId ?? source.provider)) last.push(source)
      else runs.push([source])
    }
    runs.forEach((run, i) => out.push({ kind: 'heading', id: `provider-${i}`, text: run[0]!.provider, count: run.length, note: several ? categoryNames[categoryOf(run[0]!.origin)] : undefined }, ...rows(run, true)))
  } else if (rest.length) out.push({ kind: 'heading', id: 'rest', text: top ? 'Other Sources' : 'Sources' }, ...rows(rest))
  if (blocked.length) out.push({ kind: 'heading', id: 'blocked', text: 'Can’t Play in This Browser' }, ...rows(blocked))
  return out
}

/** The rows, virtualised: add-ons often answer with a hundred or more. */
function Rows({ entries, appearance, best, active, lastPlayedId, onPick, onHover, scroller }: { entries: Entry[]; appearance: SourceAppearance; best?: Source; active?: Source; lastPlayedId?: string; onPick: (s: Source) => void; onHover: (id: string) => void; scroller: RefObject<HTMLDivElement | null> }) {
  'use no memo'
  const virtualizer = useVirtualizer({
    count: entries.length,
    getScrollElement: () => scroller.current,
    estimateSize: (i) => (entries[i]!.kind === 'heading' ? 44 : appearance.showRawText ? 150 : appearance.compact ? 72 : 92),
    overscan: 8,
    getItemKey: (i) => {
      const e = entries[i]!
      return e.kind === 'heading' ? `heading-${e.id}` : e.source.id
    },
    // The table starts at the top of the scroller.
    scrollMargin: 0,
  })

  // Keyboard moves bring the active row into view.
  useEffect(() => {
    const el = scroller.current
    if (!el) return
    const reveal = (e: Event) => virtualizer.scrollToIndex((e as CustomEvent<number>).detail, { align: 'auto' })
    el.addEventListener('flow:reveal', reveal)
    return () => el.removeEventListener('flow:reveal', reveal)
  }, [scroller, virtualizer])

  const items = virtualizer.getVirtualItems()
  const margin = virtualizer.options.scrollMargin
  return (
    <div className={s.table} style={{ height: virtualizer.getTotalSize() }}>
      {items.map((v) => {
        const entry = entries[v.index]!
        return (
          <div key={v.key} data-index={v.index} ref={virtualizer.measureElement} className={s.slot} style={{ transform: `translateY(${v.start - margin}px)` }}>
            {entry.kind === 'heading' ? (
              <h3 className={s.group} role="presentation">
                {entry.text}
                {entry.count !== undefined && <span className={s.count}>{entry.count}</span>}
                {entry.note && <span className={s.groupNote}>{entry.note}</span>}
              </h3>
            ) : (
              <SourceRow
                source={entry.source}
                appearance={appearance}
                providerAbove={entry.providerAbove}
                active={entry.source.id === active?.id}
                best={entry.source === best}
                lastPlayed={entry.source.id === lastPlayedId}
                divider={entries[v.index - 1]?.kind === 'row'}
                onPick={onPick}
                onHover={onHover}
              />
            )}
          </div>
        )
      })}
    </div>
  )
}

function Placeholder() {
  return (
    <div className={`${s.table} ${s.placeholder}`} aria-hidden>
      {[0, 1, 2].map((i) => (
        <div key={i} className={s.row} data-divider={i > 0 ? '' : undefined}>
          <span className={s.bar} style={{ width: 48, height: 18 }} />
          <span className={s.body}>
            <span className={s.content}>
              <span className={s.bar} style={{ width: '46%', height: 12 }} />
              <span className={s.bar} style={{ width: '70%', height: 14 }} />
              <span className={s.bar} style={{ width: '34%', height: 12 }} />
            </span>
          </span>
        </div>
      ))}
    </div>
  )
}

function Empty({ title, text, children }: { title: string; text: string; children?: ReactNode }) {
  return (
    <div className={s.empty}>
      <h3>{title}</h3>
      <p>{text}</p>
      {children}
    </div>
  )
}
