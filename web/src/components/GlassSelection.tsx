import { motion, useReducedMotion } from 'motion/react'
import s from './Nav.module.css'

export default function GlassSelection({ dock, animate }: { dock: 'top' | 'bottom'; animate: boolean }) {
  const reduce = useReducedMotion()
  return (
    <motion.span
      aria-hidden="true"
      data-glass-selection=""
      className={s.selection}
      layoutId={reduce ? undefined : `marquee-glass-${dock}`}
      style={{ borderRadius: 50 }}
      // Moving between tabs, the pane swells a little and settles, like a drop of the glass flowing across.
      initial={animate && !reduce ? { scaleX: 1.14, scaleY: 1.1 } : false}
      animate={{ scaleX: 1, scaleY: 1 }}
      transition={animate && !reduce ? { type: 'spring', duration: 0.42, bounce: 0.22 } : { duration: 0 }}
    />
  )
}
