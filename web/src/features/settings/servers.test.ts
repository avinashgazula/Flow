import { beforeEach, describe, expect, it } from 'vitest'
import { settingsStore, type ServerConfig } from '../../lib/store/settings'
import { resetStores } from '../../lib/store/createStore'
import { renameServer } from './servers'

const server = (id: string, name: string): ServerConfig => ({ id, kind: 'jellyfin', name, url: 'https://media.example.com', token: 'fake-token', enabled: true })

beforeEach(() => {
  resetStores()
  settingsStore.set({ servers: [server('a', 'Jellyfin'), server('b', 'Basement')] })
})

describe('renaming a server', () => {
  it('changes only that server’s name, without spaces around it', () => {
    renameServer('a', '  Living Room ')
    expect(settingsStore.get().servers.map((x) => x.name)).toEqual(['Living Room', 'Basement'])
    expect(settingsStore.get().servers[0]).toMatchObject({ url: 'https://media.example.com', token: 'fake-token', enabled: true })
  })

  it('keeps the old name when the new one is empty', () => {
    renameServer('b', '   ')
    expect(settingsStore.get().servers.map((x) => x.name)).toEqual(['Jellyfin', 'Basement'])
  })
})
