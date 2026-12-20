import {
  ChevronLeft,
  Eye,
  EyeOff,
  Image as ImageIcon,
  Layers,
  Mountain,
  Flag,
  Shapes,
} from 'lucide-react'
import type { OtStore } from '../state/useOtStore'
import type { LayerId } from '../types/ot'
import { useRef } from 'react'

type Props = { store: OtStore }

const LAYERS: {
  id: LayerId
  title: string
  desc: string
  icon: typeof Layers
}[] = [
  {
    id: 'background',
    title: '배경',
    desc: '위성·지형 + 드론 정사영상',
    icon: ImageIcon,
  },
  {
    id: 'contours',
    title: '등고선',
    desc: '5m 간격 · 25m 주곡선',
    icon: Mountain,
  },
  {
    id: 'features',
    title: '지형지물',
    desc: '바위·절벽·도랑·금지영역',
    icon: Shapes,
  },
  {
    id: 'course',
    title: '코스',
    desc: '가상 레이스 컨트롤',
    icon: Flag,
  },
]

export function LayerPanel({ store }: Props) {
  const localFileRef = useRef<HTMLInputElement>(null)

  if (!store.leftOpen) {
    return (
      <button
        type="button"
        className="ot-panel-toggle left-2 top-1/2 z-20 -translate-y-1/2"
        onClick={() => store.togglePanel('left')}
        title="레이어 패널 열기"
      >
        <Layers className="h-5 w-5" />
      </button>
    )
  }

  return (
    <aside className="ot-side-panel relative z-10 flex w-[min(320px,34vw)] shrink-0 flex-col border-r border-[var(--ot-border)] bg-[var(--ot-panel)]">
      <div className="flex items-center justify-between border-b border-[var(--ot-border)] px-3 py-2.5">
        <div className="flex items-center gap-2 text-[var(--ot-text)]">
          <Layers className="h-5 w-5 text-[var(--ot-accent)]" />
          <span className="font-[family-name:var(--ot-font-display)] text-base">
            레이어
          </span>
        </div>
        <button
          type="button"
          className="ot-icon-btn"
          onClick={() => store.togglePanel('left')}
          title="접기"
        >
          <ChevronLeft className="h-5 w-5" />
        </button>
      </div>

      <div className="flex-1 space-y-3 overflow-y-auto p-3">
        {LAYERS.map((layer) => {
          const Icon = layer.icon
          const on = store.visibility[layer.id]
          return (
            <section
              key={layer.id}
              className="rounded-xl border border-[var(--ot-border)] bg-[var(--ot-panel-2)] p-3"
            >
              <div className="flex items-start gap-2">
                <Icon className="mt-0.5 h-5 w-5 text-[var(--ot-accent-2)]" />
                <div className="min-w-0 flex-1">
                  <div className="flex items-center justify-between gap-2">
                    <h2 className="text-sm font-semibold text-[var(--ot-text)]">
                      {layer.title}
                    </h2>
                    <button
                      type="button"
                      className="ot-icon-btn"
                      onClick={() => store.setVisibility(layer.id, !on)}
                      title={on ? '숨기기' : '보이기'}
                    >
                      {on ? (
                        <Eye className="h-5 w-5" />
                      ) : (
                        <EyeOff className="h-5 w-5 text-[var(--ot-muted)]" />
                      )}
                    </button>
                  </div>
                  <p className="mt-0.5 text-xs text-[var(--ot-muted)]">
                    {layer.desc}
                  </p>
                </div>
              </div>

              {layer.id === 'background' && (
                <div className="mt-3 space-y-2 border-t border-[var(--ot-border)] pt-3">
                  <label className="ot-label">모드</label>
                  <div className="flex gap-2">
                    <button
                      type="button"
                      className={`ot-chip ${store.background.mode === 'xyz' ? 'ot-chip-on' : ''}`}
                      onClick={() => store.setBackground({ mode: 'xyz' })}
                    >
                      XYZ 타일
                    </button>
                    <button
                      type="button"
                      className={`ot-chip ${store.background.mode === 'local' ? 'ot-chip-on' : ''}`}
                      onClick={() => store.setBackground({ mode: 'local' })}
                    >
                      로컬 이미지
                    </button>
                  </div>

                  {store.background.mode === 'xyz' ? (
                    <>
                      <label className="ot-label">드론 정사 XYZ URL</label>
                      <input
                        className="ot-input"
                        placeholder="https://…/{z}/{x}/{y}.png"
                        value={store.background.xyzUrl}
                        onChange={(e) =>
                          store.setBackground({ xyzUrl: e.target.value })
                        }
                      />
                    </>
                  ) : (
                    <>
                      <label className="ot-label">로컬 이미지 (좌표 매핑 테스트)</label>
                      <input
                        ref={localFileRef}
                        type="file"
                        accept="image/*"
                        className="hidden"
                        onChange={(e) => {
                          const file = e.target.files?.[0]
                          if (!file) return
                          const url = URL.createObjectURL(file)
                          store.setBackground({ localImageUrl: url })
                          store.setStatus('로컬 이미지를 배경에 올렸습니다.')
                        }}
                      />
                      <button
                        type="button"
                        className="ot-btn w-full justify-center"
                        onClick={() => localFileRef.current?.click()}
                      >
                        이미지 선택
                      </button>
                      <p className="text-[11px] text-[var(--ot-muted)]">
                        기본 경계: 126.525–126.535 / 33.356–33.364
                      </p>
                    </>
                  )}

                  <label className="ot-label">
                    투명도 {store.background.opacity}%
                  </label>
                  <input
                    type="range"
                    min={0}
                    max={100}
                    value={store.background.opacity}
                    onChange={(e) =>
                      store.setBackground({
                        opacity: Number(e.target.value),
                      })
                    }
                    className="ot-range w-full"
                  />
                </div>
              )}

              {layer.id === 'contours' && (
                <p className="mt-2 text-[11px] text-[var(--ot-muted)]">
                  주곡선(25m)은 굵은 선 + 고도 라벨로 표시됩니다.
                </p>
              )}
            </section>
          )
        })}
      </div>
    </aside>
  )
}
