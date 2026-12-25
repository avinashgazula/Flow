import { del } from 'idb-keyval'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Icon } from '../../components/Icon'
import { peekLink, takeLink } from '../../lib/hashLink'
import { queryClient } from '../../lib/queryClient'
import { library, libraryStore, useLibrary } from '../../lib/store/library'
import { lastSources } from '../player/session'
import { settingsStore, useSettings } from '../../lib/store/settings'
import { accountIsOn } from '../../lib/account/config'
import { forgetDevice } from '../../lib/forgetDevice'
import { applyBackup, createBackup, parseBackup } from './backup'
import { turnOff } from '../../lib/sync/engine'
import { ConfirmButton, Group, Note, Row, Switch } from './controls'
import { SetupImport } from './SetupImport'
import { createSetup } from './setup'
import { fitsQR, tooLargeForQR } from './setupQr'
import { QRCode, SyncGroup } from './SyncGroup'
import s from './SettingsScreen.module.css'

export function DataSection() {
  const file = useRef<HTMLInputElement>(null)
  const [note, setNote] = useState<{ tone: 'ok' | 'error'; text: string }>()
  const progress = useLibrary((l) => Object.keys(l.progress).length)
  const history = useLibrary((l) => l.history.length)
  const watchlist = useLibrary((l) => l.watchlist.length)
  // What the browser remembers lives outside the stores; it is counted again after each change.
  const [remembered, setRemembered] = useState(() => lastSources.count())
  const [secrets, setSecrets] = useState(false)
  // A setup opened by address (#setup=) lands here with its review already open.
  const [arrived] = useState(() => (peekLink()?.kind === 'setup' ? peekLink()!.link : undefined))
  const review = useRef<HTMLDivElement>(null)
  useEffect(() => {
    takeLink('setup')
    // The section is already scrolled to; the review is further down it.
    if (arrived) review.current?.scrollIntoView({ block: 'center' })
  }, [arrived])
  const shares = useSettings((x) => x.shareDiagnostics === true)
  const account = accountIsOn()
  const [importing, setImporting] = useState(arrived !== undefined)
  const [qr, setQr] = useState(false)
  const [copied, setCopied] = useState(false)
  const setupLink = useMemo(() => (qr ? createSetup(secrets).qrLink : ''), [qr, secrets])
  const items = (n: number) => (n === 1 ? '1 title' : `${n} titles`)

  function exportBackup() {
    const backup = createBackup(settingsStore.get(), libraryStore.get())
    const url = URL.createObjectURL(new Blob([JSON.stringify(backup, null, 2)], { type: 'application/json' }))
    const link = document.createElement('a')
    link.href = url
    link.download = `flow-backup-${backup.exportedAt.slice(0, 10)}.json`
    link.click()
    setTimeout(() => URL.revokeObjectURL(url), 10_000)
    setNote({ tone: 'ok', text: 'Saved a backup. It includes your sign-ins and keys, so keep it private.' })
  }

  function exportSetup() {
    const setup = createSetup(secrets)
    const url = URL.createObjectURL(new Blob([setup.json], { type: 'application/json' }))
    const link = document.createElement('a')
    link.href = url
    link.download = setup.filename
    link.click()
    setTimeout(() => URL.revokeObjectURL(url), 10_000)
    setNote({ tone: 'ok', text: secrets ? 'Saved a setup with your keys and passwords. Keep it private.' : 'Saved a setup without keys or passwords. Open it in the apps with Import Setup.' })
  }

  function copySetupLink() {
    if (!navigator.clipboard) return setNote({ tone: 'error', text: 'This browser won’t let Marquee copy. Use Export Setup instead.' })
    void navigator.clipboard.writeText(createSetup(secrets).link).then(
      () => {
        setCopied(true)
        setTimeout(() => setCopied(false), 2000)
      },
      () => setNote({ tone: 'error', text: 'Couldn’t copy the link. Use Export Setup instead.' }),
    )
  }

  async function importBackup(chosen: File | undefined) {
    if (!chosen) return
    try {
      const parsed = parseBackup(await chosen.text())
      if (!parsed.ok) return setNote({ tone: 'error', text: parsed.error })
      applyBackup(parsed)
      setNote({ tone: 'ok', text: parsed.skipped.length ? `Imported ${chosen.name}. Skipped what couldn’t be read: ${parsed.skipped.join(', ')}.` : `Imported ${chosen.name}.` })
    } catch {
      setNote({ tone: 'error', text: 'Couldn’t read that file. Choose a backup exported from Marquee.' })
    } finally {
      if (file.current) file.current.value = ''
    }
  }

  async function clearCache() {
    queryClient.clear()
    try {
      await del('flow.queries.v1')
    } catch {
      // Without IndexedDB there's no saved copy to remove.
    }
    setNote({ tone: 'ok', text: 'Cleared the cache. Screens load fresh from TMDB.' })
  }

  async function reset() {
    // A reset would otherwise count as clearing every setting, and sync would carry that to your other devices.
    turnOff()
    await forgetDevice()
    setNote({ tone: 'ok', text: 'Marquee is back to a fresh start.' })
  }

  return (
    <>
      <SyncGroup />
      <Group
        title="Setup"
        footer="The same setup file the apps share: shelves, sources, add-ons, servers, IPTV providers, languages and subtitle style. Leave keys out when sharing it. Add-on and playlist addresses can carry keys of their own. Trakt and Simkl sign-ins are never included; Sync carries those."
      >
        <Row label="Include API Keys and Passwords" detail="Keys, server tokens, share and provider logins">
          <Switch checked={secrets} onChange={setSecrets} label="Include API Keys and Passwords" />
        </Row>
        <Row label="Export Setup" detail="A file, or a link the apps paste">
          <button type="button" className="btn btn-secondary btn-compact" onClick={exportSetup}>
            <Icon name="download" size={16} /> Export
          </button>
          <button type="button" className="btn btn-secondary btn-compact" onClick={copySetupLink}>
            <Icon name={copied ? 'check' : 'copy'} size={16} /> {copied ? 'Copied' : 'Copy Link'}
          </button>
        </Row>
        <Row label="QR Code" detail="To scan in the apps or on another device">
          <button type="button" className="btn btn-secondary btn-compact" aria-expanded={qr} onClick={() => setQr((v) => !v)}>
            <Icon name="grid" size={16} /> {qr ? 'Hide QR Code' : 'Show QR Code'}
          </button>
        </Row>
        {qr && (
          <div className={s.pad}>
            {fitsQR(setupLink) ? <QRCode text={setupLink} label="QR code of the setup link" large /> : <Note tone="error">{tooLargeForQR}</Note>}
          </div>
        )}
        <Row label="Import Setup" detail="From the apps or another browser">
          <button type="button" className="btn btn-secondary btn-compact" aria-expanded={importing} onClick={() => setImporting((v) => !v)}>
            <Icon name="upload" size={16} /> Import
          </button>
        </Row>
        {importing && (
          <div className={s.pad} ref={review}>
            <SetupImport
              link={arrived}
              onImported={(text) => (setImporting(false), setNote({ tone: 'ok', text }))}
              onCancel={() => setImporting(false)}
            />
          </div>
        )}
      </Group>
      <Group title="Backup" footer="Save your settings, sign-ins, watchlist, favourites and progress in one file. Importing replaces only the items included in the file.">
        <Row label="Export Backup" detail="Settings and library">
          <button type="button" className="btn btn-secondary btn-compact" onClick={exportBackup}>
            <Icon name="download" size={16} /> Export
          </button>
        </Row>
        <Row label="Import Backup" detail="From a Marquee backup">
          <button type="button" className="btn btn-secondary btn-compact" onClick={() => file.current?.click()}>
            <Icon name="upload" size={16} /> Import
          </button>
          <input ref={file} type="file" accept="application/json,.json" hidden onChange={(e) => void importBackup(e.target.files?.[0])} />
        </Row>
      </Group>
      <Group
        title="Diagnostics"
        footer={`Sends crashes, freezes and playback trouble from all your devices to your Marquee Account’s server, so problems can be found and fixed. Reports hold timings, error codes and the kind of device. They never say what you watch, where it comes from or whose account it is.${account ? '' : ' Log in to a Marquee Account to send them.'}`}
      >
        <Row label="Share Diagnostics" detail="From the apps and this website">
          <Switch label="Share Diagnostics" checked={shares} onChange={(on) => settingsStore.set({ shareDiagnostics: on })} />
        </Row>
      </Group>
      <Group title="On This Device" footer="Clearing the cache leaves your library intact.">
        <Row label="Cached Shelves and Details" detail="Kept so screens open at once">
          <ConfirmButton label="Clear" confirm="Clear Cache" onConfirm={() => void clearCache()} />
        </Row>
        <Row label="Watch History" detail={history ? `${items(history)} watched` : 'Nothing watched yet'}>
          <ConfirmButton label="Clear" confirm="Clear History" disabled={!history} onConfirm={() => (library.clearHistory(), setNote({ tone: 'ok', text: 'Cleared your watch history.' }))} />
        </Row>
        <Row label="Watch Progress" detail={progress ? `Resume points for ${items(progress)}` : 'No resume points'}>
          <ConfirmButton
            label="Reset"
            confirm="Reset Progress"
            disabled={!progress}
            onConfirm={() => (library.resetProgress(), setNote({ tone: 'ok', text: 'Cleared your resume points. Continue Watching is empty; what you watched stays in History.' }))}
          />
        </Row>
        <Row label="Watchlist" detail={watchlist ? items(watchlist) : 'Nothing on it'}>
          <ConfirmButton label="Clear" confirm="Clear Watchlist" disabled={!watchlist} onConfirm={() => (library.clearWatchlist(), setNote({ tone: 'ok', text: 'Cleared your watchlist. Favourites and History are untouched.' }))} />
        </Row>
        <Row label="Remembered Sources" detail={remembered ? `Last source for ${items(remembered)}` : 'None remembered'}>
          <ConfirmButton
            label="Forget"
            confirm="Forget Sources"
            disabled={!remembered}
            onConfirm={() => (lastSources.forgetAll(), setRemembered(0), setNote({ tone: 'ok', text: 'Forgot the sources titles last played from. The picker chooses afresh.' }))}
          />
        </Row>
      </Group>
      <Group footer="Also turns sync off on this device. What is already synced stays where it is.">
        <Row label="Everything on This Device" detail="Settings, sign-ins, library and cache">
          <ConfirmButton label="Reset Everything" confirm="Reset" onConfirm={() => void reset()} />
        </Row>
      </Group>
      {note && <Note tone={note.tone}>{note.text}</Note>}
    </>
  )
}
