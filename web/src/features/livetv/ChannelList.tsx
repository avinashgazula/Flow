import { useVirtualizer } from '@tanstack/react-virtual'
import { useRef } from 'react'
import ContextMenu from '../../components/ContextMenu'
import { nowAndNext } from '../../lib/livetv/epg'
import type { Channel, EPG } from '../../lib/livetv/types'
import { groupsIn } from './logic'
import { ChannelLogo } from './shared'
import s from './ChannelList.module.css'

const rowHeight = 68

/** The channel list as quiet rows: the logo and name, and what is on (when, and what
 *  follows, are the guide's). One row is one channel; its menu makes it a favourite. The list is
 *  virtualised, since a provider can have thousands. */
export function ChannelList({ channels, epg, favourites, now, onPlay, onToggleFavourite }: { channels: Channel[]; epg: EPG; favourites: ReadonlySet<string>; now: number; onPlay: (channel: Channel) => void; onToggleFavourite: (channel: Channel) => void }) {
  const scroller = useRef<HTMLDivElement>(null)
  // A lineup with no logos at all keeps no column for them.
  const logos = channels.some((c) => c.logoURL)
  const virtualizer = useVirtualizer({ count: channels.length, getScrollElement: () => scroller.current, estimateSize: () => rowHeight, overscan: 8 })

  return (
    <div ref={scroller} className={s.scroller} role="list" aria-label="Channels">
      <div style={{ height: virtualizer.getTotalSize(), position: 'relative' }}>
        {virtualizer.getVirtualItems().map((item) => {
          const channel = channels[item.index]!
          const starred = favourites.has(channel.id)
          const { now: on } = nowAndNext(epg, channel.epgID, now)
          return (
            <div key={channel.id} role="listitem" className={s.row} data-first={item.index === 0 ? '' : undefined} style={{ height: item.size, transform: `translateY(${item.start}px)` }}>
              <button type="button" className={s.main} onClick={() => onPlay(channel)}>
                {logos && <ChannelLogo channel={channel} />}
                <span className="sr-only">{`Watch ${channel.name}${on ? `, now ${on.title}` : ''}`}</span>
                <span className={s.text} aria-hidden="true">
                  <span className={s.name}>
                    <span className={s.nameText}>{channel.name}</span>
                  </span>
                  {on ? (
                    <span className={s.now}>{on.title}</span>
                  ) : (
                    <span className={s.group}>{channel.link === 'page' ? 'Web Channel' : groupsIn(channel).join(', ')}</span>
                  )}
                </span>
              </button>
              <ContextMenu className={s.more} label={`More options for ${channel.name}`} items={[{ id: 'favourite', label: starred ? 'Remove from Favourites' : 'Add to Favourites', icon: 'star', onSelect: () => onToggleFavourite(channel) }]} />
            </div>
          )
        })}
      </div>
    </div>
  )
}
