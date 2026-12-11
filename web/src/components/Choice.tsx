import { Select, type SelectVariant } from './Select'
import s from './Choice.module.css'

export interface ChoiceOption<T extends string | number> {
  id: T
  label: string
}

/** A segmented control: bordered cells that share their borders, the current choice inverted. Arrow
 *  keys move along it. For a few choices (up to four or five); use `ChoiceSelect` for more. */
export function Segmented<T extends string | number>({ options, value, onChange, label }: { options: readonly ChoiceOption<T>[]; value: T; onChange: (value: T) => void; label: string }) {
  return (
    <div
      className={s.segmented}
      role="radiogroup"
      aria-label={label}
      onKeyDown={(e) => {
        const step = e.key === 'ArrowRight' || e.key === 'ArrowDown' ? 1 : e.key === 'ArrowLeft' || e.key === 'ArrowUp' ? -1 : 0
        if (!step) return
        e.preventDefault()
        const group = e.currentTarget
        const i = options.findIndex((o) => o.id === value)
        onChange(options[(i + step + options.length) % options.length]!.id)
        requestAnimationFrame(() => group.querySelector<HTMLElement>('[aria-checked="true"]')?.focus())
      }}
    >
      {options.map((o) => (
        <button key={o.id} type="button" role="radio" aria-checked={o.id === value} tabIndex={o.id === value ? 0 : -1} className={s.segment} onClick={() => onChange(o.id)}>
          {o.label}
        </button>
      ))}
    </div>
  )
}

/** Shared custom menu in pill or field form for choosing among many options. */
export function ChoiceSelect<T extends string | number>({ options, value, onChange, label, className, variant = 'pill' }: { options: readonly ChoiceOption<T>[]; value: T; onChange: (value: T) => void; label: string; className?: string; variant?: SelectVariant }) {
  return <Select className={className} variant={variant} value={value} onChange={onChange} options={options.map((o) => ({ value: o.id, label: o.label }))} label={label} />
}
