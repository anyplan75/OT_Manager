import { createClient, type SupabaseClient } from '@supabase/supabase-js'

/**
 * Supabase 접속 정보 관리
 *
 * 우선순위 (먼저 찾은 값을 씀):
 * 1) 앱 안 [DB 설정] 창에서 저장한 값 (localStorage) — Electron에서도 동작
 * 2) Vite 환경 변수 VITE_SUPABASE_URL / VITE_SUPABASE_ANON_KEY (.env.local)
 * 3) 빌드 시 주입된 SUPABASE_URL / SUPABASE_ANON_KEY (Cursor App Secrets 등)
 *
 * anon(공개) 키만 다룬다. service_role 키는 절대 앱에 넣지 않는다.
 */

const STORAGE_KEY = '[OT_Manager]_supabase_config'

export type SupabaseConfigSource = 'ui' | 'vite-env' | 'injected-env' | 'none'

export interface SupabaseConfig {
  url: string
  anonKey: string
}

export interface ResolvedSupabaseConfig extends SupabaseConfig {
  source: SupabaseConfigSource
}

declare const __OT_INJECTED_SUPABASE__: { url: string; anonKey: string }

function clean(v: unknown): string {
  return typeof v === 'string' ? v.trim() : ''
}

/**
 * Project URL 은 `https://xxxx.supabase.co` 까지만 써야 함.
 * 대시보드의 REST 주소(`.../rest/v1/`)를 그대로 붙여 넣으면 라이브러리가 `/rest/v1` 을 한 번 더 붙여
 * 「Invalid path specified in request URL」이 나므로 경로를 떼어 냄.
 */
export function normalizeSupabaseUrl(v: unknown): string {
  const s = clean(v)
  if (!s) return ''
  try {
    return new URL(s).origin
  } catch {
    return s.replace(/\/+$/, '')
  }
}

function isComplete(c: Partial<SupabaseConfig> | null | undefined): c is SupabaseConfig {
  return Boolean(c && clean(c.url) && clean(c.anonKey))
}

export function loadSavedConfig(): SupabaseConfig | null {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as Partial<SupabaseConfig>
    return isComplete(parsed)
      ? { url: normalizeSupabaseUrl(parsed.url), anonKey: clean(parsed.anonKey) }
      : null
  } catch {
    return null
  }
}

export function saveConfig(config: SupabaseConfig) {
  localStorage.setItem(
    STORAGE_KEY,
    JSON.stringify({ url: normalizeSupabaseUrl(config.url), anonKey: clean(config.anonKey) }),
  )
  resetClient()
}

export function clearSavedConfig() {
  localStorage.removeItem(STORAGE_KEY)
  resetClient()
}

function viteEnvConfig(): SupabaseConfig | null {
  const c = {
    url: normalizeSupabaseUrl(import.meta.env.VITE_SUPABASE_URL),
    anonKey: clean(import.meta.env.VITE_SUPABASE_ANON_KEY),
  }
  return isComplete(c) ? c : null
}

function injectedEnvConfig(): SupabaseConfig | null {
  const fromBuild =
    typeof __OT_INJECTED_SUPABASE__ !== 'undefined'
      ? __OT_INJECTED_SUPABASE__
      : null
  // 런타임 주입(예: window.SUPABASE_URL)도 허용
  const w = (typeof window !== 'undefined' ? window : {}) as {
    SUPABASE_URL?: string
    SUPABASE_ANON_KEY?: string
  }
  const c = {
    url: normalizeSupabaseUrl(fromBuild?.url) || normalizeSupabaseUrl(w.SUPABASE_URL),
    anonKey: clean(fromBuild?.anonKey) || clean(w.SUPABASE_ANON_KEY),
  }
  return isComplete(c) ? c : null
}

export function resolveConfig(): ResolvedSupabaseConfig {
  const ui = loadSavedConfig()
  if (ui) return { ...ui, source: 'ui' }
  const vite = viteEnvConfig()
  if (vite) return { ...vite, source: 'vite-env' }
  const injected = injectedEnvConfig()
  if (injected) return { ...injected, source: 'injected-env' }
  return { url: '', anonKey: '', source: 'none' }
}

export function hasSupabaseConfig(): boolean {
  return resolveConfig().source !== 'none'
}

let client: SupabaseClient | null = null
let clientKey = ''

function resetClient() {
  client = null
  clientKey = ''
}

/** 설정이 없으면 null (앱은 내장 제주 샘플로 계속 동작) */
export function getSupabase(): SupabaseClient | null {
  const cfg = resolveConfig()
  if (cfg.source === 'none') return null
  const key = `${cfg.url}|${cfg.anonKey}`
  if (!client || clientKey !== key) {
    client = createClient(cfg.url, cfg.anonKey, {
      auth: { persistSession: false },
    })
    clientKey = key
  }
  return client
}

/** URL 형식 간단 검사 */
export function validateConfigInput(c: SupabaseConfig): string | null {
  if (!clean(c.url)) return 'Project URL을 입력하세요.'
  try {
    const u = new URL(clean(c.url))
    if (!/^https?:$/.test(u.protocol)) return 'URL은 http(s)로 시작해야 합니다.'
  } catch {
    return 'Project URL 형식이 올바르지 않습니다.'
  }
  if (!clean(c.anonKey)) return 'anon public key를 입력하세요.'
  if (/service_role/i.test(c.anonKey)) {
    return 'service_role 키는 넣으면 안 됩니다. anon public 키를 넣으세요.'
  }
  return null
}

/** 연결 확인: maps 테이블 1건 조회 시도 */
export async function testConnection(c: SupabaseConfig): Promise<string | null> {
  try {
    const temp = createClient(normalizeSupabaseUrl(c.url), clean(c.anonKey), {
      auth: { persistSession: false },
    })
    const { error } = await temp.from('maps').select('id').limit(1)
    return error ? error.message : null
  } catch (e) {
    return e instanceof Error ? e.message : String(e)
  }
}
