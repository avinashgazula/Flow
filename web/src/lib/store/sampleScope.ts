import type { Store } from './createStore'
import { settingsStore } from './settings'

/** The key a store keeps sample data under: `flow.library.v1` becomes `flow.sample.library.v1`. */
export const sampleKeyFor = (key: string) => key.replace(/^flow\./, 'flow.sample.')

/** Keeps a store under its sample key while sample data is on and under its own key otherwise. Every way in and out goes
 *  through the setting (the address, onboarding, Settings, logging in, a reload, another tab), so the person's library is
 *  never written while the sample is showing, and turning the sample off finds it as it was. */
export function followSample<T>(store: Store<T>) {
  const own = store.storageKey
  const sample = sampleKeyFor(own)
  const bind = () => store.rebind(settingsStore.get().demo ? sample : own)
  bind()
  settingsStore.subscribe(bind)
}
