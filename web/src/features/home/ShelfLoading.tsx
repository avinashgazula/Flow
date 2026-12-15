import s from './HomeScreen.module.css'

export function PosterGhost() {
  return (
    <li className={s.ghost} aria-hidden="true">
      <span className={s.ghostArt} />
      <span className={s.ghostWords} />
    </li>
  )
}

export function ShelfLoading() {
  return (
    <div className={s.picks} aria-hidden="true">
      <div className={s.waitingTitle} />
      <ul className={s.row} aria-busy="true">
        {Array.from({ length: 7 }, (_, i) => <PosterGhost key={i} />)}
      </ul>
    </div>
  )
}
