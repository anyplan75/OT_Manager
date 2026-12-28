import { useState } from 'react'
import { Database, Eye, EyeOff, Loader2, X } from 'lucide-react'
import {
  clearSavedConfig,
  resolveConfig,
  saveConfig,
  testConnection,
  validateConfigInput,
  type SupabaseConfigSource,
} from '../lib/supabase'

type Props = {
  open: boolean
  onClose: () => void
  /** 저장(또는 삭제) 후 호출 → 앱이 DB를 다시 불러옴 */
  onSaved: () => void
}

const SOURCE_LABEL: Record<SupabaseConfigSource, string> = {
  ui: '이 기기에 저장된 값 (DB 설정 창)',
  'vite-env': '.env.local (VITE_SUPABASE_*)',
  'injected-env': '주입된 환경 변수 (SUPABASE_*)',
  none: '설정 없음 — 내장 제주 샘플 사용 중',
}

export function DbSettingsModal({ open, onClose, onSaved }: Props) {
  if (!open) return null
  return <DbSettingsForm onClose={onClose} onSaved={onSaved} />
}

function DbSettingsForm({ onClose, onSaved }: Omit<Props, 'open'>) {
  const current = resolveConfig()
  const [url, setUrl] = useState(current.url)
  const [anonKey, setAnonKey] = useState(current.anonKey)
  const [showKey, setShowKey] = useState(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(
    null,
  )

  const onTest = async () => {
    const err = validateConfigInput({ url, anonKey })
    if (err) return setMessage({ ok: false, text: err })
    setBusy(true)
    setMessage(null)
    const fail = await testConnection({ url, anonKey })
    setBusy(false)
    setMessage(
      fail
        ? { ok: false, text: `연결 실패: ${fail}` }
        : { ok: true, text: '연결 성공 — maps 테이블에 접근할 수 있습니다.' },
    )
  }

  const onSave = () => {
    const err = validateConfigInput({ url, anonKey })
    if (err) return setMessage({ ok: false, text: err })
    saveConfig({ url, anonKey })
    onSaved()
    onClose()
  }

  const onClear = () => {
    clearSavedConfig()
    const next = resolveConfig()
    setUrl(next.url)
    setAnonKey(next.anonKey)
    setMessage({ ok: true, text: '이 기기에 저장된 값을 지웠습니다.' })
    onSaved()
  }

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4 backdrop-blur-sm"
      role="dialog"
      aria-modal="true"
      aria-labelledby="db-settings-title"
    >
      <div className="w-full max-w-lg rounded-2xl border border-[var(--ot-border)] bg-[var(--ot-panel)] shadow-2xl">
        <div className="flex items-center justify-between border-b border-[var(--ot-border)] px-4 py-3">
          <div className="flex items-center gap-2">
            <Database className="h-5 w-5 text-[var(--ot-accent)]" />
            <h2
              id="db-settings-title"
              className="font-[family-name:var(--ot-font-display)] text-base"
            >
              DB 설정 (Supabase)
            </h2>
          </div>
          <button
            type="button"
            className="ot-icon-btn"
            onClick={onClose}
            title="닫기"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="space-y-4 p-4">
          <p className="rounded-lg border border-[var(--ot-border)] bg-[var(--ot-panel-2)] px-3 py-2 text-xs text-[var(--ot-muted)]">
            현재 사용 중: <span className="text-[var(--ot-text)]">{SOURCE_LABEL[current.source]}</span>
          </p>

          <div>
            <label className="ot-label" htmlFor="sb-url">
              Project URL (VITE_SUPABASE_URL)
            </label>
            <input
              id="sb-url"
              className="ot-input"
              placeholder="https://xxxx.supabase.co"
              autoComplete="off"
              spellCheck={false}
              value={url}
              onChange={(e) => setUrl(e.target.value)}
            />
          </div>

          <div>
            <label className="ot-label" htmlFor="sb-key">
              anon public key (VITE_SUPABASE_ANON_KEY)
            </label>
            <div className="flex gap-2">
              <input
                id="sb-key"
                className="ot-input font-mono text-xs"
                type={showKey ? 'text' : 'password'}
                placeholder="eyJhbGciOi..."
                autoComplete="off"
                spellCheck={false}
                value={anonKey}
                onChange={(e) => setAnonKey(e.target.value)}
              />
              <button
                type="button"
                className="ot-icon-btn border-[var(--ot-border)]"
                onClick={() => setShowKey((v) => !v)}
                title={showKey ? '키 숨기기' : '키 보기'}
              >
                {showKey ? <EyeOff className="h-5 w-5" /> : <Eye className="h-5 w-5" />}
              </button>
            </div>
            <p className="mt-1.5 text-[11px] text-[var(--ot-muted)]">
              Supabase 대시보드 → Project Settings → API 에서 복사합니다.
              service_role 키는 절대 넣지 마세요.
            </p>
          </div>

          {message && (
            <p
              className={`rounded-lg px-3 py-2 text-xs ${
                message.ok
                  ? 'border border-emerald-500/30 bg-emerald-500/10 text-emerald-200'
                  : 'border border-red-500/30 bg-red-500/10 text-red-200'
              }`}
            >
              {message.text}
            </p>
          )}

          <p className="text-[11px] text-[var(--ot-muted)]">
            저장한 값은 이 기기(브라우저·Electron)의 localStorage에만 보관되며
            .env.local 값보다 우선합니다.
          </p>
        </div>

        <div className="flex flex-wrap items-center justify-end gap-2 border-t border-[var(--ot-border)] px-4 py-3">
          <button type="button" className="ot-btn mr-auto" onClick={onClear}>
            저장값 지우기
          </button>
          <button
            type="button"
            className="ot-btn"
            onClick={() => void onTest()}
            disabled={busy}
          >
            {busy && <Loader2 className="h-4 w-4 animate-spin" />}
            연결 테스트
          </button>
          <button
            type="button"
            className="ot-btn ot-btn-active"
            onClick={onSave}
          >
            저장
          </button>
        </div>
      </div>
    </div>
  )
}
