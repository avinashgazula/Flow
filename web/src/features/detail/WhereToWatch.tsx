import { SectionHeader } from '../../components/SectionHeader'
import { brandName, providerLogo } from '../../lib/providers'
import type { MediaDetail, Provider } from '../../lib/tmdb/types'
import s from './DetailScreen.module.css'

const kinds = [
  { keys: ['stream', 'free'], label: 'Stream' },
  { keys: ['rent', 'buy'], label: 'Rent or Buy' },
] as const

/** The services for these ways to watch, each once. */
const listOf = (p: MediaDetail['providers'], keys: readonly ('stream' | 'free' | 'rent' | 'buy')[]) => [...new Map(keys.flatMap((k) => p[k] ?? []).map((x) => [x.id, x])).values()]

/** True when there is a service to show: what decides whether the section is there at all. */
export const hasProviders = (p: MediaDetail['providers']) => kinds.some((k) => listOf(p, k.keys).length > 0)

/** The services carrying the title in the viewer's region, one row for what is included and one for what is paid for (as the apps), each service a small square logo. The name is the link's spoken name and
 *  its tooltip; a service with no logo is its name set in the square. Every square opens JustWatch's page. */
export function WhereToWatch({ providers }: { providers: MediaDetail['providers'] }) {
  return (
    <section className={s.section} aria-labelledby="where-title">
      <SectionHeader id="where-title" title="Where to Watch" />
      <dl className={s.providers}>
        {kinds.map(({ keys, label }) => {
          const list = listOf(providers, keys)
          return list.length ? (
            <div key={label}>
              <dt>{label}</dt>
              <dd>
                <ul className={s.services}>
                  {list.map((p) => (
                    <li key={p.id}>
                      <Service provider={p} label={label} href={providers.link} />
                    </li>
                  ))}
                </ul>
              </dd>
            </div>
          ) : null
        })}
      </dl>
      <p className={s.attribution}>Data from JustWatch</p>
    </section>
  )
}

function Service({ provider, label, href }: { provider: Provider; label: string; href?: string }) {
  const name = brandName(provider.name)
  const logo = providerLogo(provider.logo)
  const inside = logo ? <img src={logo.src} srcSet={logo.srcSet} width={44} height={44} alt="" loading="lazy" decoding="async" draggable={false} /> : <span className={s.serviceName}>{name}</span>
  const spoken = `${name}, ${label.toLowerCase()}`
  return href ? (
    <a className={`${s.service} art-shape`} href={href} target="_blank" rel="noreferrer" title={name} aria-label={`${spoken}. Opens JustWatch.`}>
      {inside}
    </a>
  ) : (
    <span className={`${s.service} art-shape`} role="img" title={name} aria-label={spoken}>
      {inside}
    </span>
  )
}
