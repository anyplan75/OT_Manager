/**
 * 등고선 표시 규칙
 * - 일반곡선(form): 5m 간격
 * - 주곡선(index): 25m마다 → 더 굵고 고도 라벨 표시
 */
export function isIndexContour(elevation_m: number): boolean {
  return elevation_m % 25 === 0
}

export function contourLineWidth(elevation_m: number): number {
  return isIndexContour(elevation_m) ? 3.2 : 1.6
}

export function contourColor(elevation_m: number): string {
  // 어두운 관제실 UI에 맞는 호박색 계열
  return isIndexContour(elevation_m) ? '#f0a202' : '#c4841a'
}
