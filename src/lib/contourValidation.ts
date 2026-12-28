import {
  featureCollection,
  kinks,
  lineIntersect,
  lineString,
} from '@turf/turf'
import type { ContourFeature, ContourWarning } from '../types/ot'
import { makeId } from './ids'

/**
 * 등고선 자동 오류 검사
 * 1) 자기교차 (Turf kinks)
 * 2) 서로 다른 고도 등고선끼리 교차 (Turf lineIntersect)
 */
export function validateContours(
  contours: ContourFeature[],
): ContourWarning[] {
  const warnings: ContourWarning[] = []

  // 1) 자기교차
  for (const c of contours) {
    if (c.geometry.coordinates.length < 3) continue
    try {
      const kinkResult = kinks(c)
      for (const kink of kinkResult.features) {
        const [lng, lat] = kink.geometry.coordinates
        warnings.push({
          id: makeId('warn'),
          type: 'self_intersection',
          message: `등고선 ${c.properties.elevation_m}m 자기교차`,
          lng,
          lat,
          contourIds: [c.properties.id],
          elevations: [c.properties.elevation_m],
        })
      }
    } catch {
      // 잘못된 기하가 있어도 앱이 죽지 않도록 무시
    }
  }

  // 2) 다른 고도 등고선과 교차
  for (let i = 0; i < contours.length; i++) {
    for (let j = i + 1; j < contours.length; j++) {
      const a = contours[i]
      const b = contours[j]
      if (a.properties.elevation_m === b.properties.elevation_m) continue
      if (
        a.geometry.coordinates.length < 2 ||
        b.geometry.coordinates.length < 2
      ) {
        continue
      }
      try {
        const hits = lineIntersect(
          lineString(a.geometry.coordinates),
          lineString(b.geometry.coordinates),
        )
        for (const hit of hits.features) {
          const [lng, lat] = hit.geometry.coordinates
          warnings.push({
            id: makeId('warn'),
            type: 'cross_contour',
            message: `${a.properties.elevation_m}m ↔ ${b.properties.elevation_m}m 교차`,
            lng,
            lat,
            contourIds: [a.properties.id, b.properties.id],
            elevations: [
              a.properties.elevation_m,
              b.properties.elevation_m,
            ],
          })
        }
      } catch {
        // 무시
      }
    }
  }

  return dedupeWarnings(warnings)
}

/** 거의 같은 위치의 경고를 하나로 합침 */
function dedupeWarnings(warnings: ContourWarning[]): ContourWarning[] {
  const out: ContourWarning[] = []
  const EPS = 1e-7
  for (const w of warnings) {
    const dup = out.find(
      (o) =>
        o.type === w.type &&
        Math.abs(o.lng - w.lng) < EPS &&
        Math.abs(o.lat - w.lat) < EPS,
    )
    if (!dup) out.push(w)
  }
  return out
}

/** 경고 포인트 FeatureCollection (맵 마커용) */
export function warningsToGeoJSON(warnings: ContourWarning[]) {
  return featureCollection(
    warnings.map((w) => ({
      type: 'Feature' as const,
      properties: {
        id: w.id,
        type: w.type,
        message: w.message,
      },
      geometry: {
        type: 'Point' as const,
        coordinates: [w.lng, w.lat],
      },
    })),
  )
}
