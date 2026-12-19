import {
  Database,
  Crosshair,
  Download,
  LocateFixed,
  Mountain,
  MousePointer2,
  Pentagon,
  Pencil,
  CircleDot,
  Upload,
  Triangle,
} from 'lucide-react'
import type { OtStore } from '../state/useOtStore'
import type { ToolMode } from '../types/ot'
import { downloadGeoJSON, readGeoJSONFile } from '../lib/geojsonIo'
import { useRef } from 'react'

type Props = {
  store: OtStore
  onGoGps: () => void
  onOpenDbSettings: () => void
  dbConfigured: boolean
}

const TOOLS: {
  id: ToolMode
  label: string
  icon: typeof MousePointer2
  group?: string
}[] = [
  { id: 'select', label: '선택/이동', icon: MousePointer2 },
  { id: 'draw-contour', label: '등고선 그리기', icon: Mountain },
  { id: 'edit-contour', label: '등고선 편집', icon: Pencil },
  { id: 'place-rock', label: '바위', icon: Triangle, group: 'feature' },
  { id: 'place-cliff', label: '절벽', icon: Pentagon, group: 'feature' },
  { id: 'place-oob', label: '금지영역', icon: Crosshair, group: 'feature' },
  { id: 'place-control', label: '컨트롤', icon: CircleDot },
]

export function Toolbar({
  store,
  onGoGps,
  onOpenDbSettings,
  dbConfigured,
}: Props) {
  const fileRef = useRef<HTMLInputElement>(null)

  const onImport = async (file: File | undefined) => {
    if (!file) return
    try {
      const data = await readGeoJSONFile(file)
      store.replaceData(data)
      store.setStatus(`GeoJSON 가져오기 완료 (${data.features.length}개 피처)`)
    } catch (e) {
      store.setStatus(
        `가져오기 실패: ${e instanceof Error ? e.message : String(e)}`,
      )
    }
  }

  return (
    <header className="ot-toolbar flex flex-wrap items-center gap-2 border-b border-[var(--ot-border)] bg-[var(--ot-panel)] px-3 py-2">
      <div className="mr-2 flex items-center gap-2 pr-2 border-r border-[var(--ot-border)]">
        <img src={`${import.meta.env.BASE_URL}ot-mark.svg`} alt="" className="h-8 w-8 rounded-lg" />
        <div className="leading-tight">
          <div className="font-[family-name:var(--ot-font-display)] text-lg tracking-wide text-[var(--ot-accent)]">
            OT Manager
          </div>
          <div className="text-[10px] uppercase tracking-[0.18em] text-[var(--ot-muted)]">
            Control Room · Stage 1
          </div>
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-1.5">
        {TOOLS.map((t) => {
          const Icon = t.icon
          const active = store.tool === t.id
          return (
            <button
              key={t.id}
              type="button"
              title={t.label}
              onClick={() => store.setTool(t.id)}
              className={`ot-btn ${active ? 'ot-btn-active' : ''}`}
            >
              <Icon className="h-5 w-5" />
              <span className="hidden sm:inline">{t.label}</span>
            </button>
          )
        })}
      </div>

      <div className="ml-auto flex flex-wrap items-center gap-1.5">
        <input
          ref={fileRef}
          type="file"
          accept=".json,.geojson,application/geo+json,application/json"
          className="hidden"
          onChange={(e) => {
            void onImport(e.target.files?.[0])
            e.target.value = ''
          }}
        />
        <button
          type="button"
          className="ot-btn"
          onClick={() => fileRef.current?.click()}
        >
          <Upload className="h-5 w-5" />
          <span className="hidden md:inline">GeoJSON Import</span>
        </button>
        <button
          type="button"
          className="ot-btn"
          onClick={() => {
            downloadGeoJSON(
              store.data,
              `[OT_Manager]_map_${new Date().toISOString().slice(0, 10)}.geojson`,
            )
            store.setStatus('GeoJSON을 내보냈습니다.')
          }}
        >
          <Download className="h-5 w-5" />
          <span className="hidden md:inline">GeoJSON Export</span>
        </button>
        <button type="button" className="ot-btn" onClick={onGoGps}>
          <LocateFixed className="h-5 w-5" />
          <span className="hidden md:inline">내 GPS로</span>
        </button>
        <button
          type="button"
          className={`ot-btn ${dbConfigured ? '' : 'ot-btn-warn'}`}
          onClick={onOpenDbSettings}
          title="Supabase 접속 정보"
        >
          <Database className="h-5 w-5" />
          <span>DB 설정</span>
        </button>
      </div>
    </header>
  )
}
