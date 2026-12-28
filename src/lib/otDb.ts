import type { FeatureCollection } from 'geojson'
import type { SupabaseClient } from '@supabase/supabase-js'
import type {
  ControlFeature,
  OtFeatureCollection,
} from '../types/ot'
import { normalizeImported } from './geojsonIo'
import { getSupabase } from './supabase'

/**
 * Supabase DB 연동 (maps / map_versions / courses + RPC)
 *
 * 실제 스키마가 조금 달라도 동작하도록 "방어적으로" 작성했다.
 * - 컬럼 이름이 여러 후보 중 하나일 수 있음 (예: version_label / label / name)
 * - is_default 컬럼이 없으면 최신(created_at) 또는 첫 행을 씀
 * - RPC 반환이 FeatureCollection 객체이든 JSON 문자열이든 모두 처리
 * 기대하는 RPC 인자·반환 형식은 전체구조안내서.md 「Supabase 연동」 절 참고.
 */

type Row = Record<string, unknown>

export interface DbContext {
  mapId: string
  mapName: string
  versionId: string
  versionLabel: string
  courseId: string | null
  courseName: string | null
  droneTileUrl: string
}

export interface DbLoadResult {
  context: DbContext
  data: OtFeatureCollection
}

function pick(row: Row | null | undefined, keys: string[], fallback = ''): string {
  if (!row) return fallback
  for (const k of keys) {
    const v = row[k]
    if (v != null && v !== '') return String(v)
  }
  return fallback
}

function requireClient(): SupabaseClient {
  const c = getSupabase()
  if (!c) throw new Error('DB 설정(Supabase URL·anon key)이 없습니다.')
  return c
}

type Filter = { column: string; value: unknown }

/**
 * 조건 후보를 차례대로 시도해 첫 번째 행을 반환.
 * 컬럼이 없어 오류가 나면 다음 후보로 넘어간다.
 */
async function firstRow(
  sb: SupabaseClient,
  table: string,
  attempts: { filters?: Filter[]; orderBy?: string }[],
): Promise<Row | null> {
  let lastError: string | null = null
  for (const a of attempts) {
    let q = sb.from(table).select('*')
    for (const f of a.filters ?? []) q = q.eq(f.column, f.value)
    if (a.orderBy) q = q.order(a.orderBy, { ascending: false })
    const { data, error } = await q.limit(1)
    if (error) {
      lastError = error.message
      continue
    }
    if (data && data.length > 0) return data[0] as Row
  }
  if (lastError) console.warn(`[OT_Manager] ${table} 조회 경고:`, lastError)
  return null
}

/** RPC 결과를 FeatureCollection으로 정규화 */
function toFeatureCollection(raw: unknown): FeatureCollection {
  let v = raw
  if (typeof v === 'string') {
    try {
      v = JSON.parse(v)
    } catch {
      v = null
    }
  }
  // 래핑된 경우 { geojson: {...} } 또는 [{ get_version_geojson: {...} }]
  if (Array.isArray(v) && v.length === 1 && v[0] && typeof v[0] === 'object') {
    const only = v[0] as Row
    const inner = Object.values(only).find(
      (x) => x && typeof x === 'object' && (x as Row).type === 'FeatureCollection',
    )
    if (inner) v = inner
  }
  if (v && typeof v === 'object' && (v as Row).type !== 'FeatureCollection') {
    const inner = (v as Row).geojson ?? (v as Row).data
    if (inner) v = typeof inner === 'string' ? JSON.parse(inner) : inner
  }
  if (
    v &&
    typeof v === 'object' &&
    (v as Row).type === 'FeatureCollection' &&
    Array.isArray((v as FeatureCollection).features)
  ) {
    return v as FeatureCollection
  }
  return { type: 'FeatureCollection', features: [] }
}

/** 앱 시작 시: 기본 지도 → 최신 버전 → 기본 코스 + 피처·컨트롤 */
export async function loadDefaultFromDb(): Promise<DbLoadResult | null> {
  const sb = requireClient()

  const map = await firstRow(sb, 'maps', [
    { filters: [{ column: 'is_default', value: true }] },
    { orderBy: 'created_at' },
    {},
  ])
  if (!map) return null
  const mapId = pick(map, ['id'])

  const version = await firstRow(sb, 'map_versions', [
    { filters: [{ column: 'map_id', value: mapId }], orderBy: 'created_at' },
    { filters: [{ column: 'map_id', value: mapId }] },
  ])
  if (!version) return null
  const versionId = pick(version, ['id'])

  const course = await firstRow(sb, 'courses', [
    {
      filters: [
        { column: 'map_id', value: mapId },
        { column: 'is_default', value: true },
      ],
    },
    {
      filters: [{ column: 'map_version_id', value: versionId }],
      orderBy: 'created_at',
    },
    { filters: [{ column: 'map_id', value: mapId }], orderBy: 'created_at' },
    { filters: [{ column: 'map_id', value: mapId }] },
  ])
  const courseId = course ? pick(course, ['id']) : null

  const data = await loadVersionAndCourse(versionId, courseId)

  return {
    context: {
      mapId,
      mapName: pick(map, ['name', 'title'], '이름 없는 지도'),
      versionId,
      versionLabel: pick(version, ['version_label', 'label', 'name', 'version'], 'v?'),
      courseId,
      courseName: course ? pick(course, ['name', 'title'], '이름 없는 코스') : null,
      droneTileUrl: pick(version, ['drone_tile_url']),
    },
    data,
  }
}

export async function loadVersionAndCourse(
  versionId: string,
  courseId: string | null,
): Promise<OtFeatureCollection> {
  const sb = requireClient()

  const { data: vRaw, error: vErr } = await sb.rpc('get_version_geojson', {
    p_version_id: versionId,
  })
  if (vErr) throw new Error(`get_version_geojson 실패: ${vErr.message}`)
  const versionFc = normalizeImported(toFeatureCollection(vRaw))
  // 버전 피처에는 컨트롤을 넣지 않음 (코스 쪽에서 관리)
  const baseFeatures = versionFc.features.filter(
    (f) => f.properties.kind !== 'control',
  )

  let controls: OtFeatureCollection['features'] = []
  if (courseId) {
    const { data: cRaw, error: cErr } = await sb.rpc(
      'get_course_controls_geojson',
      { p_course_id: courseId },
    )
    if (cErr) throw new Error(`get_course_controls_geojson 실패: ${cErr.message}`)
    const raw = toFeatureCollection(cRaw)
    // 컨트롤 RPC 결과는 kind가 없어도 컨트롤로 취급
    raw.features = raw.features.map((f) => ({
      ...f,
      properties: { kind: 'control', ...(f.properties ?? {}) },
    }))
    controls = normalizeImported(raw).features.filter(
      (f) => f.properties.kind === 'control',
    )
  }

  return { type: 'FeatureCollection', features: [...baseFeatures, ...controls] }
}

/** 현재 데이터를 (지도 피처, 코스 컨트롤) 두 묶음으로 나눔 */
export function splitForSave(data: OtFeatureCollection) {
  const features: FeatureCollection = {
    type: 'FeatureCollection',
    features: data.features.filter((f) => f.properties.kind !== 'control'),
  }
  const controls: FeatureCollection = {
    type: 'FeatureCollection',
    features: data.features.filter(
      (f): f is ControlFeature => f.properties.kind === 'control',
    ),
  }
  return { features, controls }
}

export async function saveToDb(
  ctx: Pick<DbContext, 'versionId' | 'courseId'>,
  data: OtFeatureCollection,
) {
  const sb = requireClient()
  const { features, controls } = splitForSave(data)

  const { error: vErr } = await sb.rpc('save_version_features', {
    p_version_id: ctx.versionId,
    p_geojson: features,
  })
  if (vErr) throw new Error(`save_version_features 실패: ${vErr.message}`)

  if (ctx.courseId) {
    const { error: cErr } = await sb.rpc('save_course_controls', {
      p_course_id: ctx.courseId,
      p_geojson: controls,
    })
    if (cErr) throw new Error(`save_course_controls 실패: ${cErr.message}`)
  }
}

/** "v1.0" → "v1.1", "v2" → "v2.1", 그 밖 → "<label>.1" */
export function nextVersionLabel(label: string): string {
  const m = /^(v?)(\d+)(?:\.(\d+))?$/i.exec(label.trim())
  if (!m) return `${label.trim() || 'v1'}.1`
  const minor = m[3] != null ? Number(m[3]) + 1 : 1
  return `${m[1] || 'v'}${m[2]}.${minor}`
}

/** 새 map_versions 행을 만들고 현재 데이터를 그 버전에 저장 */
export async function saveAsNewVersion(
  ctx: DbContext,
  data: OtFeatureCollection,
  droneTileUrl: string,
  label = nextVersionLabel(ctx.versionLabel),
): Promise<DbContext> {
  const sb = requireClient()

  // version_label 컬럼이 없을 수 있어 후보 컬럼으로 재시도
  const base: Row = { map_id: ctx.mapId, drone_tile_url: droneTileUrl || null }
  const candidates: Row[] = [
    { ...base, version_label: label, parent_version_id: ctx.versionId },
    { ...base, version_label: label },
    { ...base, label },
    { ...base, name: label },
  ]
  let created: Row | null = null
  let lastErr = ''
  for (const row of candidates) {
    const { data: ins, error } = await sb
      .from('map_versions')
      .insert(row)
      .select('*')
      .single()
    if (!error && ins) {
      created = ins as Row
      break
    }
    lastErr = error?.message ?? '알 수 없는 오류'
  }
  if (!created) throw new Error(`새 버전 생성 실패: ${lastErr}`)

  const next: DbContext = {
    ...ctx,
    versionId: pick(created, ['id']),
    versionLabel: pick(created, ['version_label', 'label', 'name'], label),
    droneTileUrl,
  }
  await saveToDb(next, data)
  return next
}

export async function updateDroneTileUrl(versionId: string, url: string) {
  const sb = requireClient()
  const { error } = await sb
    .from('map_versions')
    .update({ drone_tile_url: url || null })
    .eq('id', versionId)
  if (error) throw new Error(`drone_tile_url 저장 실패: ${error.message}`)
}
