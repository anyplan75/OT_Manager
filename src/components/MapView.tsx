import { useEffect, useRef } from 'react'
import maplibregl, { type Map as MapLibreMap, type MapMouseEvent } from 'maplibre-gl'
import { TerraDraw } from 'terra-draw'
import { TerraDrawMapLibreGLAdapter } from 'terra-draw-maplibre-gl-adapter'
import {
  TerraDrawLineStringMode,
  TerraDrawPointMode,
  TerraDrawPolygonMode,
  TerraDrawRenderMode,
  TerraDrawSelectMode,
} from 'terra-draw'
import { SAMPLE_CENTER, SAMPLE_ZOOM } from '../data/sampleJeju'
import {
  createBaseStyle,
  ensureDataSources,
  syncFeatureData,
  syncOverlay,
} from '../lib/mapLayers'
import type { OtStore } from '../state/useOtStore'
import type { ContourFeature, ToolMode } from '../types/ot'
import 'maplibre-gl/dist/maplibre-gl.css'

type Props = {
  store: OtStore
  onMapReady?: (map: MapLibreMap) => void
}

function toolToDrawMode(tool: ToolMode): string {
  switch (tool) {
    case 'draw-contour':
      return 'linestring'
    case 'edit-contour':
      return 'select'
    case 'place-rock':
    case 'place-cliff':
    case 'place-control':
      return 'point'
    case 'place-oob':
      return 'polygon'
    default:
      return 'render'
  }
}

/** 태블릿에서 정점을 쉽게 잡도록 포인터 거리 여유 */
const TABLET_POINTER_DISTANCE = 48

export function MapView({ store, onMapReady }: Props) {
  const containerRef = useRef<HTMLDivElement>(null)
  const mapRef = useRef<MapLibreMap | null>(null)
  const drawRef = useRef<TerraDraw | null>(null)
  const storeRef = useRef(store)
  storeRef.current = store

  // 맵·Terra Draw 초기화 (한 번)
  useEffect(() => {
    if (!containerRef.current || mapRef.current) return

    const map = new maplibregl.Map({
      container: containerRef.current,
      style: createBaseStyle() as maplibregl.StyleSpecification,
      center: SAMPLE_CENTER,
      zoom: SAMPLE_ZOOM,
      attributionControl: { compact: true },
      // 태블릿 핀치·드래그 친화
      dragRotate: false,
      pitchWithRotate: false,
    })
    map.addControl(new maplibregl.NavigationControl({ showCompass: false }), 'bottom-right')
    mapRef.current = map

    map.on('load', () => {
      ensureDataSources(map)

      const draw = new TerraDraw({
        adapter: new TerraDrawMapLibreGLAdapter({ map, coordinatePrecision: 7 }),
        modes: [
          new TerraDrawRenderMode({
            modeName: 'render',
            styles: {},
          }),
          new TerraDrawSelectMode({
            pointerDistance: TABLET_POINTER_DISTANCE,
            flags: {
              linestring: {
                feature: {
                  draggable: false,
                  coordinates: {
                    midpoints: true,
                    draggable: true,
                    deletable: true,
                  },
                },
              },
              polygon: {
                feature: {
                  draggable: false,
                  coordinates: {
                    midpoints: true,
                    draggable: true,
                    deletable: true,
                  },
                },
              },
              point: {
                feature: { draggable: true },
              },
            },
            styles: {
              selectedLineStringColor: '#f0a202',
              selectedLineStringWidth: 3.5,
              selectedPointColor: '#3dd6c6',
              selectedPointWidth: 16,
              selectedPointOutlineColor: '#0b1220',
              selectedPointOutlineWidth: 3,
              selectionPointColor: '#f0a202',
              selectionPointWidth: 18,
              selectionPointOutlineColor: '#ffffff',
              selectionPointOutlineWidth: 3,
              midPointColor: '#7a8ba8',
              midPointWidth: 14,
              midPointOutlineColor: '#0b1220',
              midPointOutlineWidth: 2,
            },
          }),
          new TerraDrawLineStringMode({
            pointerDistance: TABLET_POINTER_DISTANCE,
            styles: {
              lineStringColor: '#f0a202',
              lineStringWidth: 3,
              closingPointColor: '#3dd6c6',
              closingPointWidth: 14,
            },
          }),
          new TerraDrawPolygonMode({
            pointerDistance: TABLET_POINTER_DISTANCE,
            styles: {
              fillColor: '#ef4444',
              fillOpacity: 0.25,
              outlineColor: '#f87171',
              outlineWidth: 2,
              closingPointWidth: 14,
              closingPointColor: '#3dd6c6',
            },
          }),
          new TerraDrawPointMode({
            styles: {
              pointColor: '#f0a202',
              pointWidth: 14,
              pointOutlineColor: '#ffffff',
              pointOutlineWidth: 2,
            },
          }),
        ],
      })

      draw.start()
      draw.setMode('render')
      drawRef.current = draw

      // 그리기 완료 → 스토어에 반영
      draw.on('finish', (id) => {
        const s = storeRef.current
        const snapshot = draw.getSnapshotFeature(id)
        if (!snapshot?.geometry) return
        const tool = s.tool

        if (tool === 'draw-contour' && snapshot.geometry.type === 'LineString') {
          const coords = snapshot.geometry.coordinates as [number, number][]
          s.addContour(coords)
          draw.removeFeatures([String(id)])
          s.setTool('select')
          s.setStatus('등고선을 추가했습니다. 속성별에서 고도를 수정하세요.')
          return
        }

        if (tool === 'place-oob' && snapshot.geometry.type === 'Polygon') {
          const ring = snapshot.geometry.coordinates[0] as [number, number][]
          s.addOob(ring)
          draw.removeFeatures([String(id)])
          s.setTool('select')
          s.setStatus('금지영역을 추가했습니다.')
          return
        }

        if (snapshot.geometry.type === 'Point') {
          const coords = snapshot.geometry.coordinates as [number, number]
          if (tool === 'place-rock') s.addPointFeature('rock', coords)
          else if (tool === 'place-cliff') s.addPointFeature('cliff', coords)
          else if (tool === 'place-control') s.addControl(coords)
          draw.removeFeatures([String(id)])
          s.setTool('select')
          s.setStatus('지점을 추가했습니다.')
        }
      })

      // 편집 완료(선택 모드에서 좌표 변경) → 등고선 동기화 + 검증
      draw.on('change', (ids, type) => {
        if (type !== 'update' && type !== 'delete') return
        const s = storeRef.current
        if (s.tool !== 'edit-contour') return
        for (const id of ids) {
          const snap = draw.getSnapshotFeature(id)
          if (!snap || snap.geometry.type !== 'LineString') continue
          const featureId = String(snap.properties?.otId ?? '')
          if (!featureId) continue
          s.updateFeature(
            featureId,
            {},
            {
              type: 'LineString',
              coordinates: snap.geometry.coordinates as [number, number][],
            },
          )
          s.setStatus('등고선 정점을 저장하고 교차 검사를 실행했습니다.')
        }
      })

      // 초기 데이터 동기
      const s = storeRef.current
      syncFeatureData(
        map,
        s.data,
        s.warnings,
        s.selectedControl?.properties.id ?? null,
        s.visibility,
        s.tool === 'edit-contour' ? s.selection.featureId : null,
      )
      syncOverlay(map, s.background, s.visibility.background)
      onMapReady?.(map)
    })

    // 선택/클릭 처리 (맵 피처)
    const onClick = (e: MapMouseEvent) => {
      const s = storeRef.current
      if (
        s.tool !== 'select' &&
        s.tool !== 'edit-contour'
      ) {
        return
      }

      const layers = [
        'ot-course-point',
        'ot-features-point',
        'ot-features-fill',
        'ot-contours-line',
        'ot-warnings-point',
      ].filter((id) => map.getLayer(id))

      const hits = map.queryRenderedFeatures(e.point, { layers })
      if (!hits.length) {
        if (s.tool === 'select') {
          s.setSelection({ featureId: null, layer: null })
        }
        return
      }

      const hit = hits[0]
      const props = hit.properties ?? {}
      const id = String(props.id ?? '')
      if (!id) return

      if (props.kind === 'contour' || hit.layer?.id === 'ot-contours-line') {
        s.setSelection({ featureId: id, layer: 'contours' })
        if (s.tool === 'edit-contour' || s.tool === 'select') {
          // 편집 모드로 올리고 Terra Draw에 로드
          loadContourIntoDraw(id)
          if (s.tool === 'select') s.setTool('edit-contour')
        }
        return
      }
      if (props.kind === 'control') {
        s.setSelection({ featureId: id, layer: 'course' })
        return
      }
      if (props.kind === 'feature') {
        s.setSelection({ featureId: id, layer: 'features' })
      }
    }

    function loadContourIntoDraw(featureId: string) {
      const draw = drawRef.current
      const s = storeRef.current
      if (!draw) return
      const contour = s.data.features.find(
        (f) => f.properties.id === featureId && f.properties.kind === 'contour',
      ) as ContourFeature | undefined
      if (!contour) return

      // 기존 편집용 피처 제거 후 재로드
      const existing = draw.getSnapshot()
      const toRemove = existing
        .filter((f) => f.properties?.otId)
        .map((f) => String(f.id))
      if (toRemove.length) draw.removeFeatures(toRemove)

      draw.addFeatures([
        {
          type: 'Feature',
          geometry: contour.geometry,
          properties: {
            mode: 'linestring',
            otId: contour.properties.id,
          },
        },
      ])
      draw.setMode('select')
      const added = draw.getSnapshot().find(
        (f) => f.properties?.otId === contour.properties.id,
      )
      if (added?.id != null) {
        draw.selectFeature(String(added.id))
      }
    }

    map.on('click', onClick)

    return () => {
      map.off('click', onClick)
      drawRef.current?.stop()
      drawRef.current = null
      map.remove()
      mapRef.current = null
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // 도구 모드 → Terra Draw 모드
  useEffect(() => {
    const draw = drawRef.current
    if (!draw) return
    const mode = toolToDrawMode(store.tool)
    try {
      if (mode === 'render') {
        const existing = draw.getSnapshot()
        const toClear = existing.map((f) => String(f.id))
        if (toClear.length) draw.removeFeatures(toClear)
        draw.setMode('render')
      } else {
        draw.setMode(mode)
      }
    } catch {
      // 모드 전환 실패 시 무시
    }
  }, [store.tool])

  // 데이터·가시성·선택 동기화
  useEffect(() => {
    const map = mapRef.current
    if (!map || !map.isStyleLoaded()) return
    syncFeatureData(
      map,
      store.data,
      store.warnings,
      store.selectedControl?.properties.id ?? null,
      store.visibility,
      store.tool === 'edit-contour' ? store.selection.featureId : null,
    )
  }, [
    store.data,
    store.warnings,
    store.selectedControl,
    store.visibility.contours,
    store.visibility.features,
    store.visibility.course,
    store.tool,
    store.selection.featureId,
  ])

  // 배경 오버레이
  useEffect(() => {
    const map = mapRef.current
    if (!map || !map.isStyleLoaded()) return
    syncOverlay(map, store.background, store.visibility.background)
  }, [store.background, store.visibility.background])

  // 리사이즈 (패널 접기)
  useEffect(() => {
    const map = mapRef.current
    if (!map) return
    const t = window.setTimeout(() => map.resize(), 220)
    return () => window.clearTimeout(t)
  }, [store.leftOpen, store.rightOpen])

  return (
    <div
      ref={containerRef}
      className="absolute inset-0 h-full w-full touch-manipulation"
      aria-label="오리엔티어링 지도"
    />
  )
}

/** 외부에서 GPS 이동에 사용 */
export function flyToUserLocation(
  map: MapLibreMap,
  onStatus: (msg: string) => void,
) {
  if (!navigator.geolocation) {
    onStatus('이 브라우저는 GPS(Geolocation)를 지원하지 않습니다.')
    return
  }
  onStatus('GPS 위치를 읽는 중…')
  navigator.geolocation.getCurrentPosition(
    (pos) => {
      map.flyTo({
        center: [pos.coords.longitude, pos.coords.latitude],
        zoom: 16,
        essential: true,
      })
      onStatus(
        `내 위치로 이동: ${pos.coords.latitude.toFixed(5)}, ${pos.coords.longitude.toFixed(5)}`,
      )
    },
    (err) => {
      onStatus(`GPS 실패: ${err.message}`)
    },
    { enableHighAccuracy: true, timeout: 12000 },
  )
}
