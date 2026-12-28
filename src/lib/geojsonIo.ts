import type { Feature, FeatureCollection, Geometry } from 'geojson'
import type {
  ContourProps,
  ControlProps,
  FeatureProps,
  OtFeatureCollection,
} from '../types/ot'
import { makeId } from './ids'

type AnyProps = ContourProps | FeatureProps | ControlProps | Record<string, unknown>

/**
 * 외부 GeoJSON을 OT Manager 형식으로 정규화.
 * kind가 없으면 geometry로 추정한다.
 */
export function normalizeImported(
  raw: FeatureCollection,
): OtFeatureCollection {
  const features = raw.features
    .map((f) => normalizeFeature(f as Feature<Geometry | null, AnyProps>))
    .filter((f): f is NonNullable<typeof f> => f !== null)

  return { type: 'FeatureCollection', features }
}

function normalizeFeature(
  f: Feature<Geometry | null, AnyProps>,
): OtFeatureCollection['features'][number] | null {
  if (!f.geometry) return null
  const props = (f.properties ?? {}) as Record<string, unknown>
  const kind = props.kind as string | undefined

  if (kind === 'contour' || (f.geometry.type === 'LineString' && props.elevation_m != null)) {
    const id = String(props.id ?? f.id ?? makeId('contour'))
    return {
      type: 'Feature',
      id,
      properties: {
        kind: 'contour',
        id,
        elevation_m: Number(props.elevation_m ?? 0),
      },
      geometry: f.geometry as GeoJSON.LineString,
    }
  }

  if (kind === 'control' || (f.geometry.type === 'Point' && props.code != null)) {
    const id = String(props.id ?? f.id ?? makeId('control'))
    return {
      type: 'Feature',
      id,
      properties: {
        kind: 'control',
        id,
        code: String(props.code ?? '00'),
        seq_order: Number(props.seq_order ?? 0),
        approach_radius_m: Number(props.approach_radius_m ?? 15),
        tag_radius_m: Number(props.tag_radius_m ?? 3),
        score: Number(props.score ?? 0),
        description: String(props.description ?? ''),
      },
      geometry: f.geometry as GeoJSON.Point,
    }
  }

  if (kind === 'feature' || props.symbol != null) {
    const id = String(props.id ?? f.id ?? makeId('feature'))
    const symbol = String(props.symbol ?? guessSymbol(f.geometry.type))
    return {
      type: 'Feature',
      id,
      properties: {
        kind: 'feature',
        id,
        symbol: symbol as FeatureProps['symbol'],
        label: props.label != null ? String(props.label) : undefined,
      },
      geometry: f.geometry as GeoJSON.Point | GeoJSON.LineString | GeoJSON.Polygon,
    }
  }

  // 추정 실패 → Point는 rock, Polygon은 oob, LineString은 contour
  const id = String(f.id ?? makeId('feat'))
  if (f.geometry.type === 'Point') {
    return {
      type: 'Feature',
      id,
      properties: { kind: 'feature', id, symbol: 'rock' },
      geometry: f.geometry,
    }
  }
  if (f.geometry.type === 'Polygon') {
    return {
      type: 'Feature',
      id,
      properties: { kind: 'feature', id, symbol: 'out_of_bounds' },
      geometry: f.geometry,
    }
  }
  if (f.geometry.type === 'LineString') {
    return {
      type: 'Feature',
      id,
      properties: { kind: 'contour', id, elevation_m: 0 },
      geometry: f.geometry,
    }
  }
  return null
}

function guessSymbol(geomType: string): FeatureProps['symbol'] {
  if (geomType === 'Polygon') return 'out_of_bounds'
  if (geomType === 'LineString') return 'ditch'
  return 'rock'
}

/** 내보내기용 GeoJSON 문자열 */
export function exportGeoJSON(data: OtFeatureCollection): string {
  return JSON.stringify(data, null, 2)
}

export function downloadGeoJSON(data: OtFeatureCollection, filename: string) {
  const blob = new Blob([exportGeoJSON(data)], {
    type: 'application/geo+json',
  })
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  a.click()
  URL.revokeObjectURL(url)
}

export async function readGeoJSONFile(file: File): Promise<OtFeatureCollection> {
  const text = await file.text()
  const parsed = JSON.parse(text) as FeatureCollection
  if (parsed.type !== 'FeatureCollection' || !Array.isArray(parsed.features)) {
    throw new Error('유효한 FeatureCollection GeoJSON이 아닙니다.')
  }
  return normalizeImported(parsed)
}
