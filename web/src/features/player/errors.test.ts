import { describe, expect, it } from 'vitest'
import { PlaybackError, hlsErrorMessage, mediaErrorMessage } from './errors'

describe('PlaybackError', () => {
  it('stores message, name and optional technical detail', () => {
    const err = new PlaybackError('Could not play', 'MEDIA_ERR_DECODE')
    expect(err.name).toBe('PlaybackError')
    expect(err.message).toBe('Could not play')
    expect(err.detail).toBe('MEDIA_ERR_DECODE')
  })
})

describe('mediaErrorMessage', () => {
  it('reports unsupported codec reasons for decode/src errors when flagged', () => {
    expect(mediaErrorMessage(3, { unsupported: 'MKV' })).toBe('This browser can’t play MKV. Pick another source.')
    expect(mediaErrorMessage(4, { unsupported: 'HEVC' })).toBe('This browser can’t play HEVC. Pick another source.')
    expect(mediaErrorMessage(2, { unsupported: 'MKV' })).toBe('The connection to this source dropped. Check your connection, or pick another source.')
  })

  it('explains network, decode, unsupported format and generic failures', () => {
    expect(mediaErrorMessage(2)).toContain('connection to this source dropped')
    expect(mediaErrorMessage(3)).toContain('couldn’t decode this video')
    expect(mediaErrorMessage(4)).toContain('can’t play this file')
    expect(mediaErrorMessage(99)).toContain('stopped playing')
    expect(mediaErrorMessage(undefined)).toContain('stopped playing')
  })
})

describe('hlsErrorMessage', () => {
  it('maps manifest network, transport, key system, media and unknown HLS failures', () => {
    expect(hlsErrorMessage('networkError', 'manifestLoadError')).toContain('expired or moved')
    expect(hlsErrorMessage('networkError', 'fragLoadError')).toContain('stopped loading')
    expect(hlsErrorMessage('keySystemError', 'keySystemNoKeys')).toContain('protected')
    expect(hlsErrorMessage('mediaError', 'bufferAppendError')).toContain('couldn’t play this stream')
    expect(hlsErrorMessage('otherError', 'internalException')).toContain('stopped playing')
  })
})
