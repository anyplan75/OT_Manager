import { useCallback, useEffect, useRef, useState } from 'react'
import { validateContours } from '../lib/contourValidation'
import {
  loadDefaultFromDb,
  nextVersionLabel,
  saveAsNewVersion,
  saveToDb,
  updateDroneTileUrl,
  type DbContext,
} from '../lib/otDb'
import { hasSupabaseConfig } from '../lib/supabase'
import type { ContourFeature } from '../types/ot'
import type { OtStore } from './useOtStore'

export type ToastKind = 'ok' | 'error' | 'info'
export type Notify = (kind: ToastKind, text: string) => void

/** DB 불러오기·저장 상태를 관리하는 훅 */
export function useDbSync(store: OtStore, notify: Notify) {
  const [ctx, setCtx] = useState<DbContext | null>(null)
  const [busy, setBusy] = useState<null | 'load' | 'save' | 'new-version'>(null)
  const storeRef = useRef(store)
  storeRef.current = store

  const reload = useCallback(async () => {
    if (!hasSupabaseConfig()) {
      setCtx(null)
      return
    }
    setBusy('load')
    try {
      const result = await loadDefaultFromDb()
      if (!result) {
        setCtx(null)
        notify('info', 'DB에 지도/버전이 없어 내장 제주 샘플을 사용합니다.')
        return
      }
      const s = storeRef.current
      setCtx(result.context)
      if (result.data.features.length > 0) {
        s.replaceData(result.data)
      } else {
        notify('info', 'DB 버전에 피처가 없어 내장 샘플을 유지합니다.')
      }
      if (result.context.droneTileUrl) {
        s.setBackground({ mode: 'xyz', xyzUrl: result.context.droneTileUrl })
      }
      notify(
        'ok',
        `DB 불러오기: ${result.context.mapName} · ${result.context.versionLabel}`,
      )
    } catch (e) {
      setCtx(null)
      notify(
        'error',
        `DB 연결 실패 — 내장 샘플 사용 (${e instanceof Error ? e.message : String(e)})`,
      )
    } finally {
      setBusy(null)
    }
  }, [notify])

  useEffect(() => {
    void reload()
  }, [reload])

  /** 저장 전 Turf 검사. 오류가 있으면 사용자 확인을 받음 */
  const confirmContourCheck = useCallback((): boolean => {
    const contours = storeRef.current.data.features.filter(
      (f): f is ContourFeature => f.properties.kind === 'contour',
    )
    const warnings = validateContours(contours)
    storeRef.current.revalidate()
    if (warnings.length === 0) return true
    const self = warnings.filter((w) => w.type === 'self_intersection').length
    const cross = warnings.length - self
    return window.confirm(
      `등고선 오류 ${warnings.length}건 (자기교차 ${self}, 교차 ${cross})이 있습니다.\n그래도 저장할까요?`,
    )
  }, [])

  const save = useCallback(async () => {
    if (!ctx) {
      notify('error', 'DB에 연결된 지도 버전이 없습니다. [DB 설정]을 확인하세요.')
      return
    }
    if (!confirmContourCheck()) return
    setBusy('save')
    try {
      await saveToDb(ctx, storeRef.current.data)
      notify(
        'ok',
        ctx.courseId
          ? `DB 저장 완료 (${ctx.versionLabel} + 코스)`
          : `DB 저장 완료 (${ctx.versionLabel}, 코스 없음 — 컨트롤 저장 생략)`,
      )
    } catch (e) {
      notify('error', `DB 저장 실패: ${e instanceof Error ? e.message : String(e)}`)
    } finally {
      setBusy(null)
    }
  }, [ctx, confirmContourCheck, notify])

  const saveNewVersion = useCallback(async () => {
    if (!ctx) {
      notify('error', 'DB에 연결된 지도가 없습니다. [DB 설정]을 확인하세요.')
      return
    }
    if (!confirmContourCheck()) return
    const label = window.prompt('새 버전 이름', nextVersionLabel(ctx.versionLabel))
    if (!label) return
    setBusy('new-version')
    try {
      const next = await saveAsNewVersion(
        ctx,
        storeRef.current.data,
        storeRef.current.background.xyzUrl.trim(),
        label.trim(),
      )
      setCtx(next)
      notify('ok', `새 버전 저장 완료: ${next.versionLabel}`)
    } catch (e) {
      notify('error', `새 버전 저장 실패: ${e instanceof Error ? e.message : String(e)}`)
    } finally {
      setBusy(null)
    }
  }, [ctx, confirmContourCheck, notify])

  // 드론 XYZ URL이 바뀌면 (입력이 멈춘 뒤 1초) map_versions.drone_tile_url 갱신
  const xyzUrl = store.background.xyzUrl.trim()
  useEffect(() => {
    if (!ctx || busy || xyzUrl === ctx.droneTileUrl) return
    const versionId = ctx.versionId
    const t = window.setTimeout(() => {
      updateDroneTileUrl(versionId, xyzUrl)
        .then(() => {
          setCtx((c) => (c && c.versionId === versionId ? { ...c, droneTileUrl: xyzUrl } : c))
          notify('ok', '드론 타일 URL을 DB 버전에 저장했습니다.')
        })
        .catch((e: unknown) =>
          notify('error', e instanceof Error ? e.message : String(e)),
        )
    }, 1000)
    return () => window.clearTimeout(t)
  }, [ctx, busy, xyzUrl, notify])

  return { ctx, busy, reload, save, saveNewVersion }
}
