import { Icon } from '../../components/Icon'
import type { Source } from '../../lib/sources'
import type { SourceAppearance } from '../../lib/sources/sourceSettings'
import { playFacts } from '../detail/logic'
import { premiumBadges, resolutionText, rowText } from './labels'
import s from './SourcePicker.module.css'

export const optionId = (source: Source) => `source-${source.id.replace(/[^a-zA-Z0-9_-]/g, '_')}`

/** One source as a ruled row: the resolution in red numerals on the left; then the format line in mono
 *  capitals, the row's title, and its facts in muted mono, as Settings → Sources → Appearance says. The best match has
 *  the solid Play (a cue: the whole row plays); one that can't play is dimmed and says why in words.
 *  `providerAbove`: a heading already names the provider. */
export function SourceRow({
  source,
  appearance,
  providerAbove,
  active,
  best,
  lastPlayed,
  divider,
  onPick,
  onHover,
}: {
  source: Source
  appearance: SourceAppearance
  providerAbove: boolean
  active: boolean
  best: boolean
  lastPlayed: boolean
  divider: boolean
  onPick: (s: Source) => void
  onHover: (id: string) => void
}) {
  const text = rowText(source, appearance, providerAbove)
  const facts = source.unsupported ? undefined : playFacts(source)
  const notes = [...(source.cached === false ? [{ text: 'Not cached', tone: 'warn' as const }] : []), ...(facts?.notes ?? [])]
  // The add-on's own text stands in for the facts when it has any; a server's rows have none, so they keep theirs.
  const showMeta = text.meta && text.raw.length === 0
  const isServerSource = source.origin === 'jellyfin' || source.origin === 'emby' || source.origin === 'plex' || source.origin === 'webdav'
  const instantLabel = !source.unsupported ? (isServerSource ? 'Direct' : source.cached === true ? 'Cached' : undefined) : undefined
  const badges = !appearance.showRawText && appearance.badges !== 'none' ? premiumBadges(source).slice(0, 2) : []
  const metaSummary = [text.meta, lastPlayed ? 'Last played' : undefined].filter(Boolean).join(' · ')
  return (
    <div
      id={optionId(source)}
      role="option"
      aria-selected={active}
      aria-disabled={source.unsupported ? true : undefined}
      className={s.row}
      data-active={active ? '' : undefined}
      data-divider={divider ? '' : undefined}
      data-compact={appearance.compact ? '' : undefined}
      onClick={() => onPick(source)}
      onPointerEnter={() => !source.unsupported && onHover(source.id)}
    >
      {/* The row is named by what it shows, so a spoken "click 1080p" finds it; what only a mark shows is said here. */}
      {(lastPlayed || source.cached) && <span className="sr-only">{[lastPlayed && 'Last played', source.cached && 'Cached'].filter(Boolean).join(', ')}.</span>}
      <span className={s.resolution}>
        <span className={s.pill}>{resolutionText(source) ?? '–'}</span>
      </span>
      <span className={s.body}>
        <span className={s.content}>
          {text.formats && <span className={s.formats}>{text.formats}</span>}
          <span className={s.titleRow}>
            <span className={s.release}>{text.title}</span>
            {instantLabel && <span className={s.tag} aria-hidden>{instantLabel}</span>}
            {badges.map((b) => <span key={b.text} className={s.tag} aria-hidden>{b.text}</span>)}
          </span>
          {text.raw.length > 0 && <span className={s.raw}>{text.raw.join('\n')}</span>}
          {showMeta && metaSummary && <span className={s.meta}>{metaSummary}</span>}
          {notes.length > 0 && (
            <span className={s.notesLine}>
              {notes.map((n, i) => (
                <span key={n.text} className={n.tone === 'warn' ? s.warn : undefined}>
                  {i > 0 && ' · '}
                  {n.text}
                </span>
              ))}
            </span>
          )}
        </span>
        {source.unsupported && <span className={s.unsupported}>{source.unsupported}</span>}
      </span>
      {!source.unsupported && (
        <span className={`btn btn-primary btn-compact ${s.play}`} data-best={best ? '' : undefined} aria-hidden>
          <Icon name="play" size={14} /> Play
        </span>
      )}
    </div>
  )
}
