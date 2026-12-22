import { CheckCircle2, Info, X, XCircle } from 'lucide-react'
import type { ToastKind } from '../state/useDbSync'

export interface ToastState {
  kind: ToastKind
  text: string
  at: number
}

const STYLE: Record<ToastKind, string> = {
  ok: 'border-emerald-500/40 bg-emerald-950/90 text-emerald-100',
  error: 'border-red-500/50 bg-red-950/90 text-red-100',
  info: 'border-[var(--ot-border)] bg-[var(--ot-panel)]/95 text-[var(--ot-text)]',
}

export function Toast({
  toast,
  onClose,
}: {
  toast: ToastState | null
  onClose: () => void
}) {
  if (!toast) return null
  const Icon = toast.kind === 'ok' ? CheckCircle2 : toast.kind === 'error' ? XCircle : Info
  return (
    <div
      role="status"
      aria-live="polite"
      className={`absolute right-4 top-4 z-30 flex max-w-[min(440px,90%)] items-start gap-2 rounded-xl border px-3 py-2.5 text-sm shadow-xl backdrop-blur ${STYLE[toast.kind]}`}
    >
      <Icon className="mt-0.5 h-5 w-5 shrink-0" />
      <span className="flex-1 break-words">{toast.text}</span>
      <button type="button" className="shrink-0 opacity-70 hover:opacity-100" onClick={onClose} title="닫기">
        <X className="h-4 w-4" />
      </button>
    </div>
  )
}
