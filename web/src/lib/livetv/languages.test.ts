import { describe, expect, it } from 'vitest'
import { languageName, languagesOf, lookUp, needsTable, readFeeds, readLanguageNames, readTvgLanguage, withLanguages } from './languages'
import { parseM3U } from './m3u'
import type { Channel } from './types'

const channel = (id: string, epgID?: string, languages?: string[]): Channel => ({ id, providerID: 'p', name: id, group: 'General', streamURL: `https://example.com/${id}.m3u8`, hasCatchup: false, ...(epgID ? { epgID } : {}), ...(languages ? { languages } : {}) })

describe('channel languages', () => {
  it('names a language from its code, or keeps a name, and leaves out what it can’t name', () => {
    expect(languageName('tel')).toBe('Telugu')
    expect(languageName('hi')).toBe('Hindi')
    expect(languageName('english')).toBe('English')
    expect(languageName('und')).toBeUndefined()
    expect(languageName('xyz')).toBeUndefined()
    expect(languageName(' ')).toBeUndefined()
  })

  it('reads tvg-language, which may list several', () => {
    expect(readTvgLanguage('English;Hindi')).toEqual(['English', 'Hindi'])
    expect(readTvgLanguage('eng, hin')).toEqual(['English', 'Hindi'])
    expect(readTvgLanguage('')).toBeUndefined()
    const { channels } = parseM3U('#EXTM3U\n#EXTINF:-1 tvg-id="A.in" tvg-language="Telugu",A\nhttps://example.com/a.m3u8\n#EXTINF:-1,B\nhttps://example.com/b.m3u8', 'p')
    expect(channels.map((c) => c.languages)).toEqual([['Telugu'], undefined])
  })

  it('reads iptv-org’s feeds: a feed’s own languages, the main feed’s for the channel, and names the browser lacks', () => {
    const table = readFeeds(
      [
        { channel: 'ZeeTelugu.in', id: 'HD', is_main: false, languages: ['tel', 'eng'] },
        { channel: 'ZeeTelugu.in', id: 'SD', is_main: true, languages: ['tel'] },
        { channel: 'Two.ch', id: 'A', is_main: false, languages: ['deu'] },
        { channel: 'Two.ch', id: 'B', is_main: false, languages: ['fra', 'und'] },
        { channel: 'Island.cw', id: 'SD', is_main: true, languages: ['pap'] },
        { channel: 'Unknown.xx', id: 'SD', is_main: true, languages: ['und'] },
        { channel: 5, languages: ['eng'] },
      ],
      readLanguageNames([{ code: 'pap', name: 'Papiamento' }, { code: 7 }]),
    )
    expect(lookUp('ZeeTelugu.in@HD', table)).toEqual(['Telugu', 'English'])
    expect(lookUp('ZeeTelugu.in@SD', table)).toEqual(['Telugu'])
    expect(lookUp('ZeeTelugu.in', table)).toEqual(['Telugu'])
    expect(lookUp('ZeeTelugu.in@4K', table)).toEqual(['Telugu'])
    expect(lookUp('Two.ch', table)).toEqual(['German', 'French'])
    expect(lookUp('Island.cw@SD', table)).toEqual(['Papiamento'])
    expect(lookUp('Unknown.xx', table)).toBeUndefined()
    expect(lookUp('zee telugu', table)).toBeUndefined()
    expect(lookUp(undefined, table)).toBeUndefined()
    expect(readFeeds(null)).toEqual({})
  })

  it('fills in only channels without languages, and needs the table only for iptv-org ids', () => {
    const table = { 'ZeeTelugu.in': ['Telugu'] }
    const own = channel('a', 'ZeeTelugu.in@SD', ['Hindi'])
    const plain = channel('b', 'custom-id')
    const filled = withLanguages([own, plain, channel('c', 'ZeeTelugu.in@SD')], table)
    expect(filled.map((c) => c.languages)).toEqual([['Hindi'], undefined, ['Telugu']])
    const none = [own, plain]
    expect(withLanguages(none, table)).toBe(none)
    expect(needsTable(none)).toBe(false)
    expect(needsTable([channel('c', 'ZeeTelugu.in@SD')])).toBe(true)
  })

  it('lists the languages by name, with how many channels each has', () => {
    expect(languagesOf([channel('a', undefined, ['Telugu']), channel('b', undefined, ['Hindi', 'Telugu']), channel('c', undefined, ['English']), channel('d')])).toEqual([
      { name: 'English', count: 1 },
      { name: 'Hindi', count: 1 },
      { name: 'Telugu', count: 2 },
    ])
  })
})

describe('a slow language list', () => {
  it('gives up at its deadline instead of holding Live TV up', async () => {
    const { vi } = await import('vitest')
    vi.stubGlobal('fetch', (_: string, init: RequestInit) => new Promise((_resolve, reject) => init.signal?.addEventListener('abort', () => reject(init.signal?.reason))))
    const started = Date.now()
    const { loadLanguageTable } = await import('./languages')
    expect(await loadLanguageTable(undefined, 50)).toBeUndefined()
    expect(Date.now() - started).toBeLessThan(2000)
    vi.unstubAllGlobals()
  })
})
