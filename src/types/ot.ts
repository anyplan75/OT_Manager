import type {
  Feature,
  FeatureCollection,
  LineString,
  Point,
  Polygon,
} from 'geojson'

/** 도구 모드 (상단 툴바) */
export type ToolMode =
  | 'select'
  | 'draw-contour'
  | 'edit-contour'
  | 'place-rock'
  | 'place-cliff'
  | 'place-oob'
  | 'place-control'

/** 레이어 종류 */
export type LayerId = 'background' | 'contours' | 'features' | 'course'

/** 지형지물 심볼 */
export type FeatureSymbol = 'rock' | 'cliff' | 'ditch' | 'out_of_bounds'

/** 등고선 속성 */
export interface ContourProps {
  kind: 'contour'
  elevation_m: number
  id: string
}

/** 지형지물 속성 */
export interface FeatureProps {
  kind: 'feature'
  symbol: FeatureSymbol
  id: string
  label?: string
}

/** 코스 컨트롤 속성 */
export interface ControlProps {
  kind: 'control'
  id: string
  code: string
  seq_order: number
  approach_radius_m: number
  tag_radius_m: number
  score: number
  description: string
}

export type ContourFeature = Feature<LineString, ContourProps>
export type RockOrCliffFeature = Feature<Point, FeatureProps>
export type DitchFeature = Feature<LineString, FeatureProps>
export type OobFeature = Feature<Polygon, FeatureProps>
export type OtFeatureFeature =
  | RockOrCliffFeature
  | DitchFeature
  | OobFeature
export type ControlFeature = Feature<Point, ControlProps>

export type OtFeature =
  | ContourFeature
  | OtFeatureFeature
  | ControlFeature

export type OtFeatureCollection = FeatureCollection<
  LineString | Point | Polygon,
  ContourProps | FeatureProps | ControlProps
>

/** 교차·자기교차 경고 */
export interface ContourWarning {
  id: string
  type: 'self_intersection' | 'cross_contour'
  message: string
  lng: number
  lat: number
  contourIds: string[]
  elevations?: number[]
}

/** 배경 오버레이 설정 */
export interface BackgroundOverlay {
  mode: 'xyz' | 'local'
  /** XYZ 타일 URL 템플릿 (예: https://.../{z}/{x}/{y}.png) */
  xyzUrl: string
  opacity: number
  /** 로컬 이미지 좌표 매핑 테스트용 */
  localImageUrl: string | null
  localBounds: [[number, number], [number, number]] | null
}

export interface LayerVisibility {
  background: boolean
  contours: boolean
  features: boolean
  course: boolean
}

export interface AppSelection {
  featureId: string | null
  layer: LayerId | null
}
