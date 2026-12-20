import { useRef, type CSSProperties } from 'react'
import { defaultSrc, srcSet, type ImageKind } from '../lib/tmdb/images'
import s from './Artwork.module.css'

interface Props {
  path?: string
  kind: ImageKind
  alt: string
  /** CSS `sizes`: how wide the image renders, so the browser fetches only what it needs. */
  sizes: string
  /** The first screen's largest image: fetched before anything else, never lazily. */
  priority?: boolean
  className?: string
  style?: CSSProperties
  /** Shown when there's no artwork. */
  fallback?: string
  /** The element a View Transitions zoom grows from (see markZoomSource). */
  zoom?: boolean
  onSettled?: () => void
}

/** A TMDB image that never shifts layout: its box is sized by CSS before a byte arrives, it fades in
 *  once decoded, and off-screen ones wait until they're near the viewport. */
export function Artwork({ path, kind, alt, sizes, priority, className, style, fallback, zoom, onSettled }: Props) {
  const settledFor = useRef<string | undefined>(undefined)

  if (!path) {
    return (
      <div className={`${s.box} ${s.empty} ${className ?? ''}`} style={style} role={alt ? 'img' : undefined} aria-label={alt || undefined} aria-hidden={alt ? undefined : true} data-zoom={zoom ? '' : undefined}>
        {fallback && <span className={s.fallback}>{fallback}</span>}
      </div>
    )
  }

  const settle = () => {
    if (settledFor.current === path) return
    settledFor.current = path
    onSettled?.()
  }

  return (
    <div className={`${s.box} ${className ?? ''}`} style={style} data-zoom={zoom ? '' : undefined}>
      <img
        key={path}
        className={s.img}
        src={defaultSrc(path, kind)}
        srcSet={srcSet(path, kind)}
        sizes={sizes}
        alt={alt}
        loading={priority ? 'eager' : 'lazy'}
        decoding="async"
        fetchPriority={priority ? 'high' : 'auto'}
        data-priority={priority ? '' : undefined}
        draggable={false}
        // Set straight on the element: a state update per image would re-render whole shelves.
        onLoad={(e) => {
          e.currentTarget.removeAttribute('data-failed')
          e.currentTarget.setAttribute('data-loaded', '')
          settle()
        }}
        onError={(e) => {
          e.currentTarget.removeAttribute('data-loaded')
          e.currentTarget.setAttribute('data-failed', '')
          settle()
        }}
        ref={(img) => {
          if (img?.complete && img.naturalWidth) {
            img.removeAttribute('data-failed')
            img.setAttribute('data-loaded', '')
            settle()
          }
        }}
      />
      {fallback && <span className={s.fallback} aria-hidden="true">{fallback}</span>}
    </div>
  )
}
