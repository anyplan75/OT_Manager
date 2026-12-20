import { useCallback, useEffect, useRef, useState } from 'react'
import type { Map as MapLibreMap } from 'maplibre-gl'
import { DbSettingsModal } from './components/DbSettingsModal'
import { LayerPanel } from './components/LayerPanel'
import { MapView, flyToUserLocation } from './components/MapView'
import { PropertiesPanel } from './components/PropertiesPanel'
import { Toast, type ToastState } from './components/Toast'
import { Toolbar } from './components/Toolbar'
import { hasSupabaseConfig } from './lib/supabase'
import { useDbSync, type ToastKind } from './state/useDbSync'
import { useOtStore } from './state/useOtStore'

export default function App() {
  const store = useOtStore()
  const mapRef = useRef<MapLibreMap | null>(null)
  const [dbConfigured, setDbConfigured] = useState(hasSupabaseConfig)
  // 접속 정보가 없으면 첫 실행 때 설정 창을 바로 띄움
  const [dbSettingsOpen, setDbSettingsOpen] = useState(() => !hasSupabaseConfig())
  const [toast, setToast] = useState<ToastState | null>(null)

  const notify = useCallback((kind: ToastKind, text: string) => {
    setToast({ kind, text, at: Date.now() })
  }, [])

  useEffect(() => {
    if (!toast) return
    const t = window.setTimeout(() => setToast(null), toast.kind === 'error' ? 7000 : 3500)
    return () => window.clearTimeout(t)
  }, [toast])

  const db = useDbSync(store, notify)

  const onGoGps = useCallback(() => {
    if (!mapRef.current) {
      store.setStatus('지도가 아직 준비되지 않았습니다.')
      return
    }
    flyToUserLocation(mapRef.current, store.setStatus)
  }, [store])

  const { reload } = db
  const onDbSaved = useCallback(() => {
    const ok = hasSupabaseConfig()
    setDbConfigured(ok)
    if (ok) void reload()
    else notify('info', 'DB 설정이 없어 내장 샘플을 사용합니다.')
  }, [reload, notify])

  return (
    <div className="ot-app flex h-full min-h-full w-full flex-col overflow-hidden bg-[var(--ot-bg)] text-[var(--ot-text)]">
      <Toolbar
        store={store}
        onGoGps={onGoGps}
        onOpenDbSettings={() => setDbSettingsOpen(true)}
        dbConfigured={dbConfigured}
        dbContext={db.ctx}
        dbBusy={db.busy}
        onDbSave={() => void db.save()}
        onDbSaveNewVersion={() => void db.saveNewVersion()}
      />

      <div className="relative flex min-h-0 flex-1">
        <LayerPanel store={store} />

        <main className="relative min-w-0 flex-[3] basis-[75%]">
          <div className="pointer-events-none absolute inset-0 z-[1] bg-[radial-gradient(ellipse_at_top,rgba(61,214,198,0.06),transparent_55%)]" />
          <MapView
            store={store}
            onMapReady={(map) => {
              mapRef.current = map
            }}
          />
          {store.statusMessage && (
            <div className="pointer-events-none absolute bottom-4 left-1/2 z-10 max-w-[90%] -translate-x-1/2 rounded-lg border border-[var(--ot-border)] bg-[var(--ot-panel)]/95 px-3 py-2 text-center text-sm text-[var(--ot-text)] shadow-lg backdrop-blur">
              {store.statusMessage}
            </div>
          )}
          <Toast toast={toast} onClose={() => setToast(null)} />
        </main>

        <PropertiesPanel store={store} />
      </div>

      <DbSettingsModal
        open={dbSettingsOpen}
        onClose={() => setDbSettingsOpen(false)}
        onSaved={onDbSaved}
      />
    </div>
  )
}
