import { Artwork } from '../../components/Artwork'
import { PlayerIcon } from './playerIcons'
import type { Episode } from '../../lib/tmdb/types'
import { keepFocus } from './keepFocus'
import type { PlayerController } from './controller'
import { useSheetClear } from './useSheetClear'
import { usePanelFocus } from './usePanelFocus'
import s from './Controls.module.css'

/** The rest of the season as a flat shelf over the controls, opened scrolled to the episode on
 *  screen so what's next is a glance away. */
export function EpisodeShelf({ controller, season, current, list, onPick, onClose, fallbackStill }: {
  controller: PlayerController
  season: number
  current: number
  list: Episode[] | undefined
  onPick: (episode: Episode) => void
  onClose: () => void
  fallbackStill?: string
}) {
  const clear = useSheetClear<HTMLDivElement>(controller, 'shelf')
  usePanelFocus(clear)
  const today = new Date().toISOString().slice(0, 10)
  return (
    <div ref={clear} className={`${s.shelf} ${s.interactive} liquid-glass`} role="dialog" aria-label={`Season ${season}`}>
      <div className={s.shelfHeader}>
        <h2>Season {season}</h2>
        <button className={s.clusterButton} aria-label="Close Episodes" onClick={onClose} onMouseDown={keepFocus}>
          <PlayerIcon name="close" size={20} />
        </button>
      </div>
      <ol className={s.shelfRow}>
        {(list ?? Array.from({ length: 6 }, () => undefined)).map((e, i) => {
          if (!e) return <li key={i} className={s.shelfGhost} />
          const isCurrent = e.number === current
          const aired = !e.airDate || e.airDate <= today
          return (
            <li
              key={e.id}
              ref={(el) => {
                if (el && isCurrent) el.scrollIntoView({ inline: 'center', block: 'nearest' })
              }}
            >
              <button
                className={s.episodeCard}
                disabled={!aired}
                onClick={() => (isCurrent ? onClose() : onPick(e))}
                onMouseDown={keepFocus}
                aria-current={isCurrent ? 'true' : undefined}
                aria-label={`Episode ${e.number}, ${e.name}${isCurrent ? ', now playing' : aired ? '' : ', not out yet'}`}
              >
                <Artwork
                  className={`${s.still} ${s.episodeStill} art-shape`}
                  path={e.still ?? fallbackStill}
                  kind={e.still ? 'still' : 'backdrop'}
                  alt=""
                  sizes="200px"
                  fallback={`Episode ${e.number}`}
                />
                <span className={s.episodeName}>
                  {e.number}. {e.name}
                </span>
                <span className={s.episodeMeta}>{isCurrent ? 'Now playing' : aired ? (e.runtime ? `${e.runtime} min` : '') : 'Not out yet'}</span>
              </button>
            </li>
          )
        })}
      </ol>
    </div>
  )
}
