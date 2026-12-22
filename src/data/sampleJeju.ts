import type { OtFeatureCollection } from '../types/ot'

/**
 * 제주 한라산 인근(대략 lng 126.53, lat 33.36) 샘플 GeoJSON.
 * 등고선 4개(400/405/410/415m), 바위 2, 금지영역 1, 컨트롤 3.
 */
const CENTER = { lng: 126.53, lat: 33.36 }

/** 간단한 타원형 링을 등고선으로 만듦 (고도마다 반지름이 다름) */
function ovalRing(
  radiusLng: number,
  radiusLat: number,
  points = 24,
): [number, number][] {
  const coords: [number, number][] = []
  for (let i = 0; i <= points; i++) {
    const a = (i / points) * Math.PI * 2
    coords.push([
      CENTER.lng + Math.cos(a) * radiusLng,
      CENTER.lat + Math.sin(a) * radiusLat,
    ])
  }
  return coords
}

export const SAMPLE_JEJU: OtFeatureCollection = {
  type: 'FeatureCollection',
  features: [
    // —— 등고선 (5m 간격, 25m마다 주곡선 → 여기서는 400이 주곡선 후보) ——
    {
      type: 'Feature',
      id: 'contour-400',
      properties: {
        kind: 'contour',
        id: 'contour-400',
        elevation_m: 400,
      },
      geometry: {
        type: 'LineString',
        coordinates: ovalRing(0.0048, 0.0036),
      },
    },
    {
      type: 'Feature',
      id: 'contour-405',
      properties: {
        kind: 'contour',
        id: 'contour-405',
        elevation_m: 405,
      },
      geometry: {
        type: 'LineString',
        coordinates: ovalRing(0.0038, 0.0029),
      },
    },
    {
      type: 'Feature',
      id: 'contour-410',
      properties: {
        kind: 'contour',
        id: 'contour-410',
        elevation_m: 410,
      },
      geometry: {
        type: 'LineString',
        coordinates: ovalRing(0.0028, 0.0021),
      },
    },
    {
      type: 'Feature',
      id: 'contour-415',
      properties: {
        kind: 'contour',
        id: 'contour-415',
        elevation_m: 415,
      },
      geometry: {
        type: 'LineString',
        coordinates: ovalRing(0.0018, 0.00135),
      },
    },

    // —— 지형지물: 바위 2 ——
    {
      type: 'Feature',
      id: 'feature-rock-1',
      properties: {
        kind: 'feature',
        id: 'feature-rock-1',
        symbol: 'rock',
        label: '큰 바위',
      },
      geometry: {
        type: 'Point',
        coordinates: [CENTER.lng - 0.0012, CENTER.lat + 0.0008],
      },
    },
    {
      type: 'Feature',
      id: 'feature-rock-2',
      properties: {
        kind: 'feature',
        id: 'feature-rock-2',
        symbol: 'rock',
        label: '작은 바위',
      },
      geometry: {
        type: 'Point',
        coordinates: [CENTER.lng + 0.0015, CENTER.lat - 0.0006],
      },
    },

    // —— 금지영역(Out of Bounds) ——
    {
      type: 'Feature',
      id: 'feature-oob-1',
      properties: {
        kind: 'feature',
        id: 'feature-oob-1',
        symbol: 'out_of_bounds',
        label: '사유지',
      },
      geometry: {
        type: 'Polygon',
        coordinates: [
          [
            [CENTER.lng + 0.0022, CENTER.lat + 0.0018],
            [CENTER.lng + 0.0034, CENTER.lat + 0.0018],
            [CENTER.lng + 0.0034, CENTER.lat + 0.0028],
            [CENTER.lng + 0.0022, CENTER.lat + 0.0028],
            [CENTER.lng + 0.0022, CENTER.lat + 0.0018],
          ],
        ],
      },
    },

    // —— 코스 컨트롤 3개 ——
    {
      type: 'Feature',
      id: 'control-1',
      properties: {
        kind: 'control',
        id: 'control-1',
        code: '31',
        seq_order: 1,
        approach_radius_m: 15,
        tag_radius_m: 3,
        score: 10,
        description: '시작 근처 능선',
      },
      geometry: {
        type: 'Point',
        coordinates: [CENTER.lng - 0.0025, CENTER.lat - 0.0015],
      },
    },
    {
      type: 'Feature',
      id: 'control-2',
      properties: {
        kind: 'control',
        id: 'control-2',
        code: '32',
        seq_order: 2,
        approach_radius_m: 15,
        tag_radius_m: 3,
        score: 20,
        description: '정상부 바위 옆',
      },
      geometry: {
        type: 'Point',
        coordinates: [CENTER.lng + 0.0003, CENTER.lat + 0.0002],
      },
    },
    {
      type: 'Feature',
      id: 'control-3',
      properties: {
        kind: 'control',
        id: 'control-3',
        code: '33',
        seq_order: 3,
        approach_radius_m: 15,
        tag_radius_m: 5,
        score: 15,
        description: '동쪽 계곡 입구',
      },
      geometry: {
        type: 'Point',
        coordinates: [CENTER.lng + 0.0028, CENTER.lat - 0.0012],
      },
    },
  ],
}

export const SAMPLE_CENTER: [number, number] = [CENTER.lng, CENTER.lat]
export const SAMPLE_ZOOM = 15.2
