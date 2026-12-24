import s from './Logo.module.css'

/* Marquee's mark, drawn in the page rather than loaded: the cinema ticket of the app icon, as a flat shape in ink
   (currentColor) with a bite out of each side and two rows of holes, so it sits quietly in the bar of every theme. Static on
   purpose. The apps draw the same one (MarqueeMark in Flow/Design/Theme.swift), and public/icon.svg is it with fewer, larger holes. */

/** The wordmark: the mark, then the name. Sized by the font size of whatever holds it. */
export function Logo() {
  return (
    <span className={s.logo} role="img" aria-label="Marquee">
      <svg className={s.mark} viewBox="0 0 100 54" aria-hidden="true" focusable="false">
        <path fillRule="evenodd" d="M3 0H97A3 3 0 0 1 100 3V18.5A8.5 8.5 0 0 0 100 35.5V51A3 3 0 0 1 97 54H3A3 3 0 0 1 0 51V35.5A8.5 8.5 0 0 0 0 18.5V3A3 3 0 0 1 3 0ZM14.4 6a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM14.4 16.5a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM14.4 27a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM14.4 37.5a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM14.4 48a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM80.4 6a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM80.4 16.5a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM80.4 27a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM80.4 37.5a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0ZM80.4 48a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0Z" />
      </svg>
      <span aria-hidden="true">Marquee</span>
    </span>
  )
}
