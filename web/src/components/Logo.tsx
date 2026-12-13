import s from './Logo.module.css'

/* Marquee's mark, drawn in the page rather than loaded: two pause bars with a play triangle turned down between them, which
   together make an M. The bars and the name are ink (currentColor) and only the triangle is coloured, in the theme's
   mark (--red), so the logo sits quietly in the bar of every theme. Static on purpose.
   The app icon is the same drawing: design/icon/marquee.svg, rendered by scripts/render-icons.mjs. */

/** The wordmark: the mark, then the name. Sized by the font size of whatever holds it. */
export function Logo() {
  return (
    <span className={s.logo} role="img" aria-label="Marquee">
      <svg className={s.mark} viewBox="5 14 90 72" aria-hidden="true" focusable="false">
        <rect x="5" y="14" width="17" height="72" rx="4" />
        <rect x="78" y="14" width="17" height="72" rx="4" />
        <path className={s.play} d="M34 14H66A4 4 0 0 1 69.714 19.486L53.714 59.486A4 4 0 0 1 46.286 59.486L30.286 19.486A4 4 0 0 1 34 14Z" />
      </svg>
      <span aria-hidden="true">Marquee</span>
    </span>
  )
}
