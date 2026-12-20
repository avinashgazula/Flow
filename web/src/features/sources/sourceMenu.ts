import type { Source } from '../../lib/sources'

/* What a source's menu offers, as the apps' source picker does on a long press or right-click: the same pick as a tap,
   and the release's file name, which the rows keep out of sight. The stream's address is never offered: it can be a
   debrid link or carry a key, and a link pasted somewhere else is a link given away. */

export type SourceAction = 'play' | 'copyName' | 'check'

export const sourceActionLabels: Record<SourceAction, string> = { play: 'Play', copyName: 'Copy File Name', check: 'Check File Access' }

export function sourceActions(source: Partial<Source>): SourceAction[] {
  const name = source.filename?.trim()
  const actions: SourceAction[] = source.unsupported ? [] : ['play']
  if (name) actions.push('copyName')
  if (source.url && /^https?:\/\//i.test(source.url) && !source.unsupported && !source.headers && source.engine !== 'hls' &&
      !source.viaProxy && source.cached !== false && !/\.m3u8($|\?)/i.test(source.url)) actions.push('check')
  return actions
}
