import { AlertTriangle, ChevronRight, PanelRight, Trash2 } from 'lucide-react'
import type { OtStore } from '../state/useOtStore'
import type {
  ContourFeature,
  ControlFeature,
  FeatureProps,
} from '../types/ot'

type Props = { store: OtStore }

export function PropertiesPanel({ store }: Props) {
  if (!store.rightOpen) {
    return (
      <button
        type="button"
        className="ot-panel-toggle right-2 top-1/2 z-20 -translate-y-1/2"
        onClick={() => store.togglePanel('right')}
        title="속성 패널 열기"
      >
        <PanelRight className="h-5 w-5" />
      </button>
    )
  }

  const feat = store.selectedFeature

  return (
    <aside className="ot-side-panel relative z-10 flex w-[min(340px,36vw)] shrink-0 flex-col border-l border-[var(--ot-border)] bg-[var(--ot-panel)]">
      <div className="flex items-center justify-between border-b border-[var(--ot-border)] px-3 py-2.5">
        <button
          type="button"
          className="ot-icon-btn"
          onClick={() => store.togglePanel('right')}
          title="접기"
        >
          <ChevronRight className="h-5 w-5" />
        </button>
        <span className="font-[family-name:var(--ot-font-display)] text-base text-[var(--ot-text)]">
          속성
        </span>
        <span className="w-9" />
      </div>

      <div className="flex-1 space-y-4 overflow-y-auto p-3">
        {!feat && (
          <p className="text-sm text-[var(--ot-muted)]">
            지도에서 등고선·지형지물·컨트롤을 선택하면 속성이 여기에 표시됩니다.
          </p>
        )}

        {feat?.properties.kind === 'contour' && (
          <ContourPropsEditor
            feature={feat as ContourFeature}
            store={store}
          />
        )}

        {feat?.properties.kind === 'control' && (
          <ControlPropsEditor
            feature={feat as ControlFeature}
            store={store}
          />
        )}

        {feat?.properties.kind === 'feature' && (
          <FeaturePropsEditor
            props={feat.properties}
            store={store}
            id={feat.properties.id}
          />
        )}

        {/* 경고 목록 */}
        <section className="rounded-xl border border-[var(--ot-border)] bg-[var(--ot-panel-2)] p-3">
          <div className="mb-2 flex items-center gap-2">
            <AlertTriangle className="h-5 w-5 text-red-400" />
            <h2 className="text-sm font-semibold text-[var(--ot-text)]">
              등고선 경고
            </h2>
            <span className="ml-auto rounded-md bg-red-500/15 px-2 py-0.5 text-xs text-red-300">
              {store.warnings.length}
            </span>
          </div>
          {store.warnings.length === 0 ? (
            <p className="text-xs text-[var(--ot-muted)]">
              자기교차·교차 오류가 없습니다.
            </p>
          ) : (
            <ul className="space-y-2">
              {store.warnings.map((w) => (
                <li
                  key={w.id}
                  className="rounded-lg border border-red-500/30 bg-red-500/10 px-2.5 py-2 text-xs text-red-100"
                >
                  <div className="font-medium">{w.message}</div>
                  <div className="mt-1 text-[10px] text-red-200/80">
                    {w.lat.toFixed(6)}, {w.lng.toFixed(6)} ·{' '}
                    {w.type === 'self_intersection'
                      ? '자기교차'
                      : '등고선 교차'}
                  </div>
                </li>
              ))}
            </ul>
          )}
        </section>
      </div>
    </aside>
  )
}

function ContourPropsEditor({
  feature,
  store,
}: {
  feature: ContourFeature
  store: OtStore
}) {
  return (
    <section className="rounded-xl border border-[var(--ot-border)] bg-[var(--ot-panel-2)] p-3 space-y-3">
      <h2 className="text-sm font-semibold text-[var(--ot-accent)]">등고선</h2>
      <label className="ot-label">고도 elevation_m (m)</label>
      <input
        type="number"
        className="ot-input"
        step={5}
        value={feature.properties.elevation_m}
        onChange={(e) =>
          store.updateFeature(feature.properties.id, {
            elevation_m: Number(e.target.value),
          })
        }
      />
      <p className="text-[11px] text-[var(--ot-muted)]">
        5m 간격 일반곡선 · 25m 배수면 주곡선(굵은 선+라벨)
      </p>
      <button
        type="button"
        className="ot-btn ot-btn-danger w-full justify-center"
        onClick={() => store.deleteFeature(feature.properties.id)}
      >
        <Trash2 className="h-4 w-4" />
        등고선 삭제
      </button>
    </section>
  )
}

function ControlPropsEditor({
  feature,
  store,
}: {
  feature: ControlFeature
  store: OtStore
}) {
  const p = feature.properties
  return (
    <section className="rounded-xl border border-[var(--ot-border)] bg-[var(--ot-panel-2)] p-3 space-y-3">
      <h2 className="text-sm font-semibold text-[var(--ot-accent)]">
        코스 컨트롤
      </h2>
      <label className="ot-label">코드</label>
      <input
        className="ot-input"
        value={p.code}
        onChange={(e) =>
          store.updateFeature(p.id, { code: e.target.value })
        }
      />
      <label className="ot-label">순서 seq_order</label>
      <input
        type="number"
        className="ot-input"
        value={p.seq_order}
        onChange={(e) =>
          store.updateFeature(p.id, { seq_order: Number(e.target.value) })
        }
      />
      <label className="ot-label">
        접근 반경 (m) — 기본 15 · 점선 원
      </label>
      <input
        type="number"
        className="ot-input"
        value={p.approach_radius_m}
        onChange={(e) =>
          store.updateFeature(p.id, {
            approach_radius_m: Number(e.target.value),
          })
        }
      />
      <label className="ot-label">
        태그 반경 (m) — {p.tag_radius_m}m · 실선 원
      </label>
      <input
        type="range"
        min={3}
        max={10}
        step={0.5}
        className="ot-range w-full"
        value={p.tag_radius_m}
        onChange={(e) =>
          store.updateFeature(p.id, {
            tag_radius_m: Number(e.target.value),
          })
        }
      />
      <label className="ot-label">점수 score</label>
      <input
        type="number"
        className="ot-input"
        value={p.score}
        onChange={(e) =>
          store.updateFeature(p.id, { score: Number(e.target.value) })
        }
      />
      <label className="ot-label">설명</label>
      <textarea
        className="ot-input min-h-[72px] resize-y"
        value={p.description}
        onChange={(e) =>
          store.updateFeature(p.id, { description: e.target.value })
        }
      />
      <button
        type="button"
        className="ot-btn ot-btn-danger w-full justify-center"
        onClick={() => store.deleteFeature(p.id)}
      >
        <Trash2 className="h-4 w-4" />
        컨트롤 삭제
      </button>
    </section>
  )
}

function FeaturePropsEditor({
  props,
  id,
  store,
}: {
  props: FeatureProps
  id: string
  store: OtStore
}) {
  const symbolLabel: Record<FeatureProps['symbol'], string> = {
    rock: '바위',
    cliff: '절벽',
    ditch: '도랑',
    out_of_bounds: '금지영역',
  }
  return (
    <section className="rounded-xl border border-[var(--ot-border)] bg-[var(--ot-panel-2)] p-3 space-y-3">
      <h2 className="text-sm font-semibold text-[var(--ot-accent)]">
        지형지물
      </h2>
      <p className="text-sm text-[var(--ot-text)]">
        종류: {symbolLabel[props.symbol]}
      </p>
      <label className="ot-label">라벨</label>
      <input
        className="ot-input"
        value={props.label ?? ''}
        onChange={(e) =>
          store.updateFeature(id, { label: e.target.value })
        }
      />
      <button
        type="button"
        className="ot-btn ot-btn-danger w-full justify-center"
        onClick={() => store.deleteFeature(id)}
      >
        <Trash2 className="h-4 w-4" />
        삭제
      </button>
    </section>
  )
}
