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
      transition={animate && !reduce ? { type: 'spring', duration: 0.29, bounce: 0.08 } : { duration: 0 }}
    />
  )
}
