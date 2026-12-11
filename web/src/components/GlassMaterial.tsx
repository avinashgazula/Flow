/** The frosted backdrop behind floating navigation controls. Keeps `.liquid-glass` styling without SVG displacement warp. */
export function GlassMaterial({ className }: { className?: string }) {
  return <span className={`${className ?? ''} liquid-glass`} aria-hidden="true" />
}
