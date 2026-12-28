import type { Map as MapLibreMap } from 'maplibre-gl'
import { circle, featureCollection } from '@turf/turf'
import type {
  BackgroundOverlay,
  ContourFeature,
  ContourWarning,
  ControlFeature,
  OtFeatureCollection,
  OtFeatureFeature,
} from '../types/ot'
import { contourColor, contourLineWidth, isIndexContour } from './contourStyle'
import { warningsToGeoJSON } from './contourValidation'

export const SOURCE = {
  contours: 'ot-contours',
  features: 'ot-features',
  course: 'ot-course',
  radii: 'ot-radii',
  warnings: 'ot-warnings',
  overlayXyz: 'ot-overlay-xyz',
  overlayImage: 'ot-overlay-image',
} as const

/** MapLibre 기본 스타일: 위성 + 어두운 라벨 대비 */
export function createBaseStyle() {
  return {
    version: 8 as const,
    glyphs: 'https://demotiles.maplibre.org/font/{fontstack}/{range}.pbf',
    sources: {
      'ot-satellite': {
        type: 'raster' as const,
        tiles: [
          'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
        ],
        tileSize: 256,
        attribution: '© Esri',
        maxzoom: 19,
      },
      'ot-terrain-ref': {
        type: 'raster' as const,
        tiles: [
          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        ],
        tileSize: 256,
        attribution: '© OpenStreetMap',
        maxzoom: 19,
      },
    },
    layers: [
      {
        id: 'ot-satellite-layer',
        type: 'raster' as const,
        source: 'ot-satellite',
      },
      {
        id: 'ot-terrain-ref-layer',
        type: 'raster' as const,
        source: 'ot-terrain-ref',
        paint: {
          'raster-opacity': 0.22,
        },
      },
    ],
  }
}

function emptyFc(): GeoJSON.FeatureCollection {
  return { type: 'FeatureCollection', features: [] }
}

export function ensureDataSources(map: MapLibreMap) {
  if (!map.getSource(SOURCE.contours)) {
    map.addSource(SOURCE.contours, { type: 'geojson', data: emptyFc() })
    map.addLayer({
      id: 'ot-contours-line',
      type: 'line',
      source: SOURCE.contours,
      paint: {
        'line-color': ['get', 'color'],
        'line-width': ['get', 'width'],
        'line-opacity': 0.95,
      },
      layout: { 'line-cap': 'round', 'line-join': 'round' },
    })
    map.addLayer({
      id: 'ot-contours-label',
      type: 'symbol',
      source: SOURCE.contours,
      filter: ['==', ['get', 'isIndex'], true],
      layout: {
        'symbol-placement': 'line',
        'text-field': ['concat', ['to-string', ['get', 'elevation_m']], ' m'],
        'text-size': 13,
        'text-font': ['Open Sans Regular'],
        'text-allow-overlap': false,
      },
      paint: {
        'text-color': '#f5e6c8',
        'text-halo-color': '#0b1220',
        'text-halo-width': 1.4,
      },
    })
  }

  if (!map.getSource(SOURCE.features)) {
    map.addSource(SOURCE.features, { type: 'geojson', data: emptyFc() })
    map.addLayer({
      id: 'ot-features-fill',
      type: 'fill',
      source: SOURCE.features,
      filter: ['==', ['geometry-type'], 'Polygon'],
      paint: {
        'fill-color': '#ef4444',
        'fill-opacity': 0.28,
      },
    })
    map.addLayer({
      id: 'ot-features-outline',
      type: 'line',
      source: SOURCE.features,
      filter: ['==', ['geometry-type'], 'Polygon'],
      paint: {
        'line-color': '#f87171',
        'line-width': 2,
        'line-dasharray': [2, 1.5],
      },
    })
    map.addLayer({
      id: 'ot-features-ditch',
      type: 'line',
      source: SOURCE.features,
      filter: ['==', ['get', 'symbol'], 'ditch'],
      paint: {
        'line-color': '#60a5fa',
        'line-width': 3,
      },
    })
    map.addLayer({
      id: 'ot-features-point',
      type: 'circle',
      source: SOURCE.features,
      filter: ['==', ['geometry-type'], 'Point'],
      paint: {
        'circle-radius': [
          'match',
          ['get', 'symbol'],
          'cliff',
          9,
          7,
        ],
        'circle-color': [
          'match',
          ['get', 'symbol'],
          'cliff',
          '#a78bfa',
          'rock',
          '#d6d3d1',
          '#94a3b8',
        ],
        'circle-stroke-width': 2,
        'circle-stroke-color': '#0b1220',
      },
    })
  }

  if (!map.getSource(SOURCE.course)) {
    map.addSource(SOURCE.course, { type: 'geojson', data: emptyFc() })
    map.addLayer({
      id: 'ot-course-point',
      type: 'circle',
      source: SOURCE.course,
      paint: {
        'circle-radius': 10,
        'circle-color': '#f0a202',
        'circle-stroke-width': 3,
        'circle-stroke-color': '#ffffff',
      },
    })
    map.addLayer({
      id: 'ot-course-label',
      type: 'symbol',
      source: SOURCE.course,
      layout: {
        'text-field': ['get', 'code'],
        'text-offset': [0, 1.4],
        'text-size': 14,
        'text-font': ['Open Sans Regular'],
        'text-allow-overlap': true,
      },
      paint: {
        'text-color': '#fff7e6',
        'text-halo-color': '#0b1220',
        'text-halo-width': 1.5,
      },
    })
  }

  if (!map.getSource(SOURCE.radii)) {
    map.addSource(SOURCE.radii, { type: 'geojson', data: emptyFc() })
    map.addLayer({
      id: 'ot-radii-approach',
      type: 'line',
      source: SOURCE.radii,
      filter: ['==', ['get', 'kind'], 'approach'],
      paint: {
        'line-color': '#f0a202',
        'line-width': 2,
        'line-dasharray': [2, 2],
        'line-opacity': 0.9,
      },
    })
    map.addLayer({
      id: 'ot-radii-tag',
      type: 'line',
      source: SOURCE.radii,
      filter: ['==', ['get', 'kind'], 'tag'],
      paint: {
        'line-color': '#3dd6c6',
        'line-width': 2.5,
        'line-opacity': 0.95,
      },
    })
  }

  if (!map.getSource(SOURCE.warnings)) {
    map.addSource(SOURCE.warnings, { type: 'geojson', data: emptyFc() })
    map.addLayer({
      id: 'ot-warnings-halo',
      type: 'circle',
      source: SOURCE.warnings,
      paint: {
        'circle-radius': 14,
        'circle-color': '#ef4444',
        'circle-opacity': 0.25,
      },
    })
    map.addLayer({
      id: 'ot-warnings-point',
      type: 'circle',
      source: SOURCE.warnings,
      paint: {
        'circle-radius': 7,
        'circle-color': '#ef4444',
        'circle-stroke-width': 2,
        'circle-stroke-color': '#ffffff',
      },
    })
  }
}

export function syncOverlay(
  map: MapLibreMap,
  background: BackgroundOverlay,
  visible: boolean,
) {
  // XYZ 오버레이
  const hasXyz = Boolean(background.xyzUrl.trim())
  if (hasXyz && visible) {
    if (map.getLayer('ot-overlay-xyz-layer')) {
      map.removeLayer('ot-overlay-xyz-layer')
    }
    if (map.getSource(SOURCE.overlayXyz)) {
      map.removeSource(SOURCE.overlayXyz)
    }
    map.addSource(SOURCE.overlayXyz, {
      type: 'raster',
      tiles: [background.xyzUrl],
      tileSize: 256,
    })
    map.addLayer(
      {
        id: 'ot-overlay-xyz-layer',
        type: 'raster',
        source: SOURCE.overlayXyz,
        paint: {
          'raster-opacity': background.opacity / 100,
        },
      },
      'ot-contours-line',
    )
  } else {
    if (map.getLayer('ot-overlay-xyz-layer')) map.removeLayer('ot-overlay-xyz-layer')
    if (map.getSource(SOURCE.overlayXyz)) map.removeSource(SOURCE.overlayXyz)
  }

  // 로컬 이미지 좌표 매핑 테스트
  const hasLocal =
    background.mode === 'local' &&
    background.localImageUrl &&
    background.localBounds
  if (hasLocal && visible) {
    if (map.getLayer('ot-overlay-image-layer')) {
      map.removeLayer('ot-overlay-image-layer')
    }
    if (map.getSource(SOURCE.overlayImage)) {
      map.removeSource(SOURCE.overlayImage)
    }
    const [[west, south], [east, north]] = background.localBounds!
    map.addSource(SOURCE.overlayImage, {
      type: 'image',
      url: background.localImageUrl!,
      coordinates: [
        [west, north],
        [east, north],
        [east, south],
        [west, south],
      ],
    })
    map.addLayer(
      {
        id: 'ot-overlay-image-layer',
        type: 'raster',
        source: SOURCE.overlayImage,
        paint: {
          'raster-opacity': background.opacity / 100,
        },
      },
      'ot-contours-line',
    )
  } else {
    if (map.getLayer('ot-overlay-image-layer')) {
      map.removeLayer('ot-overlay-image-layer')
    }
    if (map.getSource(SOURCE.overlayImage)) {
      map.removeSource(SOURCE.overlayImage)
    }
  }
}

export function syncFeatureData(
  map: MapLibreMap,
  data: OtFeatureCollection,
  warnings: ContourWarning[],
  selectedControlId: string | null,
  visibility: {
    contours: boolean
    features: boolean
    course: boolean
  },
  /** Terra Draw로 편집 중인 등고선은 맵 레이어에서 잠시 숨김 */
  editingContourId: string | null = null,
) {
  const contours = data.features.filter(
    (f): f is ContourFeature =>
      f.properties.kind === 'contour' &&
      f.properties.id !== editingContourId,
  )
  const features = data.features.filter(
    (f): f is OtFeatureFeature => f.properties.kind === 'feature',
  )
  const controls = data.features.filter(
    (f): f is ControlFeature => f.properties.kind === 'control',
  )

  const contourFc: GeoJSON.FeatureCollection = {
    type: 'FeatureCollection',
    features: contours.map((c) => ({
      ...c,
      properties: {
        ...c.properties,
        color: contourColor(c.properties.elevation_m),
        width: contourLineWidth(c.properties.elevation_m),
        isIndex: isIndexContour(c.properties.elevation_m),
      },
    })),
  }

  const featureFc: GeoJSON.FeatureCollection = {
    type: 'FeatureCollection',
    features: features.map((f) => ({
      ...f,
      properties: { ...f.properties },
    })),
  }

  const courseFc: GeoJSON.FeatureCollection = {
    type: 'FeatureCollection',
    features: controls.map((c) => ({
      ...c,
      properties: { ...c.properties },
    })),
  }

  // 선택 컨트롤의 접근/태그 반경
  const radiusFeatures: GeoJSON.Feature[] = []
  const selected = controls.find((c) => c.properties.id === selectedControlId)
  if (selected) {
    const [lng, lat] = selected.geometry.coordinates
    const approach = circle(
      [lng, lat],
      selected.properties.approach_radius_m / 1000,
      { steps: 64, units: 'kilometers' },
    )
    approach.properties = { kind: 'approach' }
    const tag = circle(
      [lng, lat],
      selected.properties.tag_radius_m / 1000,
      { steps: 64, units: 'kilometers' },
    )
    tag.properties = { kind: 'tag' }
    radiusFeatures.push(approach, tag)
  }

  setSourceData(map, SOURCE.contours, contourFc)
  setSourceData(map, SOURCE.features, featureFc)
  setSourceData(map, SOURCE.course, courseFc)
  setSourceData(map, SOURCE.radii, featureCollection(radiusFeatures))
  setSourceData(map, SOURCE.warnings, warningsToGeoJSON(warnings))

  setLayerVis(map, 'ot-contours-line', visibility.contours)
  setLayerVis(map, 'ot-contours-label', visibility.contours)
  setLayerVis(map, 'ot-features-fill', visibility.features)
  setLayerVis(map, 'ot-features-outline', visibility.features)
  setLayerVis(map, 'ot-features-ditch', visibility.features)
  setLayerVis(map, 'ot-features-point', visibility.features)
  setLayerVis(map, 'ot-course-point', visibility.course)
  setLayerVis(map, 'ot-course-label', visibility.course)
  setLayerVis(map, 'ot-radii-approach', visibility.course)
  setLayerVis(map, 'ot-radii-tag', visibility.course)
}

function setSourceData(
  map: MapLibreMap,
  id: string,
  data: GeoJSON.FeatureCollection,
) {
  const src = map.getSource(id) as
    | { setData: (d: GeoJSON.FeatureCollection) => void }
    | undefined
  src?.setData(data)
}

function setLayerVis(map: MapLibreMap, id: string, visible: boolean) {
  if (!map.getLayer(id)) return
  map.setLayoutProperty(id, 'visibility', visible ? 'visible' : 'none')
}
