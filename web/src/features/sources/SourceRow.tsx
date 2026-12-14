import type { Source } from '../../lib/sources'
import type { SourceAppearance } from '../../lib/sources/sourceSettings'
import { playFacts } from '../detail/logic'
import { resolutionText, rowText } from './labels'
import s from './SourcePicker.module.css'

export const optionId = (source: Source) => `source-${source.id.replace(/[^a-zA-Z0-9_-]/g, '_')}`

/** One source as a row: its resolution, what the release is, and one muted line of facts, as Settings → Sources →
 *  Appearance says. The whole row plays; one that can't play is dimmed and says why in words.
 *  `providerAbove`: a heading already names the provider. */
export function SourceRow({
  source,
  appearance,
  providerAbove,
  active,
  lastPlayed,
  onPick,
  onHover,
}: {
  source: Source
  appearance: SourceAppearance
  providerAbove: boolean
  active: boolean
  lastPlayed: boolean
  onPick: (s: Source) => void
  onHover: (id: string) => void
}) {
  const text = rowText(source, appearance, providerAbove)
  const facts = source.unsupported ? undefined : playFacts(source)
  const notes = [...(source.cached === false ? [{ text: 'Not cached', tone: 'warn' as const }] : []), ...(facts?.notes ?? [])]
  // The add-on's own text stands in for the facts when it has any; a server's rows have none, so they keep theirs.
  const showMeta = text.meta && text.raw.length === 0
  const line = [text.formats, showMeta ? text.meta : undefined].filter(Boolean).join(' · ')
  return (
    <div
      id={optionId(source)}
      role="option"
      aria-selected={active}
      aria-disabled={source.unsupported ? true : undefined}
      className={s.row}
      data-active={active ? '' : undefined}
      data-compact={appearance.compact ? '' : undefined}
      onClick={() => onPick(source)}
      onPointerEnter={() => !source.unsupported && onHover(source.id)}
    >
      {/* The row is named by what it shows, so a spoken "click 1080p" finds it; what only a mark shows is said here. */}
      {(lastPlayed || source.cached) && <span className="sr-only">{[lastPlayed && 'Last played', source.cached && 'Cached'].filter(Boolean).join(', ')}.</span>}
      <span className={s.resolution}>{resolutionText(source) ?? '–'}</span>
      <span className={s.body}>
        <span className={s.content}>
          <span className={s.release}>{text.title}</span>
          {text.raw.length > 0 && <span className={s.raw}>{text.raw.join('\n')}</span>}
          {line && <span className={s.meta}>{line}</span>}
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
    </div>
  )
}
