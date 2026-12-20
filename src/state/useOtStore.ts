import { useCallback, useMemo, useReducer } from 'react'
import { SAMPLE_JEJU } from '../data/sampleJeju'
import { validateContours } from '../lib/contourValidation'
import { makeId } from '../lib/ids'
import type {
  AppSelection,
  BackgroundOverlay,
  ContourFeature,
  ContourWarning,
  ControlFeature,
  FeatureSymbol,
  LayerVisibility,
  OtFeature,
  OtFeatureCollection,
  ToolMode,
} from '../types/ot'

type State = {
  data: OtFeatureCollection
  tool: ToolMode
  selection: AppSelection
  visibility: LayerVisibility
  background: BackgroundOverlay
  warnings: ContourWarning[]
  leftOpen: boolean
  rightOpen: boolean
  statusMessage: string | null
}

type Action =
  | { type: 'SET_TOOL'; tool: ToolMode }
  | { type: 'SET_SELECTION'; selection: AppSelection }
  | { type: 'SET_VISIBILITY'; layer: keyof LayerVisibility; value: boolean }
  | { type: 'SET_BACKGROUND'; patch: Partial<BackgroundOverlay> }
  | { type: 'REPLACE_DATA'; data: OtFeatureCollection }
  | { type: 'UPSERT_FEATURE'; feature: OtFeature }
  | {
      type: 'UPDATE_FEATURE'
      id: string
      patch: Partial<OtFeature['properties']> & Record<string, unknown>
      geometry?: OtFeature['geometry']
    }
  | { type: 'DELETE_FEATURE'; id: string }
  | { type: 'REVALIDATE' }
  | { type: 'TOGGLE_PANEL'; side: 'left' | 'right' }
  | { type: 'SET_STATUS'; message: string | null }

function contoursOf(data: OtFeatureCollection): ContourFeature[] {
  return data.features.filter(
    (f): f is ContourFeature => f.properties.kind === 'contour',
  )
}

function withValidation(data: OtFeatureCollection): ContourWarning[] {
  return validateContours(contoursOf(data))
}

const initialData = structuredClone(SAMPLE_JEJU) as OtFeatureCollection

const initialState: State = {
  data: initialData,
  tool: 'select',
  selection: { featureId: null, layer: null },
  visibility: {
    background: true,
    contours: true,
    features: true,
    course: true,
  },
  background: {
    mode: 'xyz',
    xyzUrl: '',
    opacity: 60,
    localImageUrl: null,
    localBounds: [
      [126.525, 33.356],
      [126.535, 33.364],
    ],
  },
  warnings: withValidation(initialData),
  leftOpen: true,
  rightOpen: true,
  statusMessage: null,
}

function reducer(state: State, action: Action): State {
  switch (action.type) {
    case 'SET_TOOL':
      return { ...state, tool: action.tool }
    case 'SET_SELECTION':
      return { ...state, selection: action.selection }
    case 'SET_VISIBILITY':
      return {
        ...state,
        visibility: { ...state.visibility, [action.layer]: action.value },
      }
    case 'SET_BACKGROUND':
      return {
        ...state,
        background: { ...state.background, ...action.patch },
      }
    case 'REPLACE_DATA': {
      const data = action.data
      return {
        ...state,
        data,
        warnings: withValidation(data),
        selection: { featureId: null, layer: null },
      }
    }
    case 'UPSERT_FEATURE': {
      const exists = state.data.features.some(
        (f) => f.properties.id === action.feature.properties.id,
      )
      const features = exists
        ? state.data.features.map((f) =>
            f.properties.id === action.feature.properties.id
              ? action.feature
              : f,
          )
        : [...state.data.features, action.feature]
      const data = { ...state.data, features }
      return {
        ...state,
        data,
        warnings: withValidation(data),
        selection: {
          featureId: action.feature.properties.id,
          layer:
            action.feature.properties.kind === 'contour'
              ? 'contours'
              : action.feature.properties.kind === 'control'
                ? 'course'
                : 'features',
        },
      }
    }
    case 'UPDATE_FEATURE': {
      const features = state.data.features.map((f) => {
        if (f.properties.id !== action.id) return f
        return {
          ...f,
          properties: { ...f.properties, ...action.patch },
          geometry: action.geometry ?? f.geometry,
        } as OtFeature
      })
      const data = { ...state.data, features }
      const kind = features.find((f) => f.properties.id === action.id)
        ?.properties.kind
      const needsValidate = kind === 'contour' || action.geometry != null
      return {
        ...state,
        data,
        warnings: needsValidate ? withValidation(data) : state.warnings,
      }
    }
    case 'DELETE_FEATURE': {
      const features = state.data.features.filter(
        (f) => f.properties.id !== action.id,
      )
      const data = { ...state.data, features }
      return {
        ...state,
        data,
        warnings: withValidation(data),
        selection: { featureId: null, layer: null },
      }
    }
    case 'REVALIDATE':
      return { ...state, warnings: withValidation(state.data) }
    case 'TOGGLE_PANEL':
      return action.side === 'left'
        ? { ...state, leftOpen: !state.leftOpen }
        : { ...state, rightOpen: !state.rightOpen }
    case 'SET_STATUS':
      return { ...state, statusMessage: action.message }
    default:
      return state
  }
}

export function useOtStore() {
  const [state, dispatch] = useReducer(reducer, initialState)

  const selectedFeature = useMemo(() => {
    if (!state.selection.featureId) return null
    return (
      state.data.features.find(
        (f) => f.properties.id === state.selection.featureId,
      ) ?? null
    )
  }, [state.data.features, state.selection.featureId])

  const selectedControl = useMemo((): ControlFeature | null => {
    if (selectedFeature?.properties.kind === 'control') {
      return selectedFeature as ControlFeature
    }
    return null
  }, [selectedFeature])

  const setTool = useCallback(
    (tool: ToolMode) => dispatch({ type: 'SET_TOOL', tool }),
    [],
  )
  const setSelection = useCallback(
    (selection: AppSelection) =>
      dispatch({ type: 'SET_SELECTION', selection }),
    [],
  )
  const setVisibility = useCallback(
    (layer: keyof LayerVisibility, value: boolean) =>
      dispatch({ type: 'SET_VISIBILITY', layer, value }),
    [],
  )
  const setBackground = useCallback(
    (patch: Partial<BackgroundOverlay>) =>
      dispatch({ type: 'SET_BACKGROUND', patch }),
    [],
  )
  const replaceData = useCallback(
    (data: OtFeatureCollection) =>
      dispatch({ type: 'REPLACE_DATA', data }),
    [],
  )
  const upsertFeature = useCallback(
    (feature: OtFeature) => dispatch({ type: 'UPSERT_FEATURE', feature }),
    [],
  )
  const updateFeature = useCallback(
    (
      id: string,
      patch: Partial<OtFeature['properties']> & Record<string, unknown>,
      geometry?: OtFeature['geometry'],
    ) => dispatch({ type: 'UPDATE_FEATURE', id, patch, geometry }),
    [],
  )
  const deleteFeature = useCallback(
    (id: string) => dispatch({ type: 'DELETE_FEATURE', id }),
    [],
  )
  const revalidate = useCallback(
    () => dispatch({ type: 'REVALIDATE' }),
    [],
  )
  const togglePanel = useCallback(
    (side: 'left' | 'right') => dispatch({ type: 'TOGGLE_PANEL', side }),
    [],
  )
  const setStatus = useCallback(
    (message: string | null) =>
      dispatch({ type: 'SET_STATUS', message }),
    [],
  )

  const addContour = useCallback(
    (coordinates: [number, number][], elevation_m = 420) => {
      const id = makeId('contour')
      const feature: ContourFeature = {
        type: 'Feature',
        id,
        properties: { kind: 'contour', id, elevation_m },
        geometry: { type: 'LineString', coordinates },
      }
      dispatch({ type: 'UPSERT_FEATURE', feature })
      return feature
    },
    [],
  )

  const addPointFeature = useCallback(
    (symbol: FeatureSymbol, coordinates: [number, number]) => {
      const id = makeId('feature')
      const feature: OtFeature = {
        type: 'Feature',
        id,
        properties: { kind: 'feature', id, symbol },
        geometry: { type: 'Point', coordinates },
      }
      dispatch({ type: 'UPSERT_FEATURE', feature })
      return feature
    },
    [],
  )

  const addOob = useCallback((coordinates: [number, number][]) => {
    const id = makeId('feature')
    const ring = [...coordinates]
    if (
      ring.length > 0 &&
      (ring[0][0] !== ring[ring.length - 1][0] ||
        ring[0][1] !== ring[ring.length - 1][1])
    ) {
      ring.push(ring[0])
    }
    const feature: OtFeature = {
      type: 'Feature',
      id,
      properties: { kind: 'feature', id, symbol: 'out_of_bounds' },
      geometry: { type: 'Polygon', coordinates: [ring] },
    }
    dispatch({ type: 'UPSERT_FEATURE', feature })
    return feature
  }, [])

  const addControl = useCallback(
    (coordinates: [number, number]) => {
      const existing = state.data.features.filter(
        (f) => f.properties.kind === 'control',
      ) as ControlFeature[]
      const nextSeq =
        existing.reduce((m, c) => Math.max(m, c.properties.seq_order), 0) +
        1
      const id = makeId('control')
      const feature: ControlFeature = {
        type: 'Feature',
        id,
        properties: {
          kind: 'control',
          id,
          code: String(30 + nextSeq),
          seq_order: nextSeq,
          approach_radius_m: 15,
          tag_radius_m: 3,
          score: 10,
          description: '',
        },
        geometry: { type: 'Point', coordinates },
      }
      dispatch({ type: 'UPSERT_FEATURE', feature })
      return feature
    },
    [state.data.features],
  )

  return {
    ...state,
    selectedFeature,
    selectedControl,
    setTool,
    setSelection,
    setVisibility,
    setBackground,
    replaceData,
    upsertFeature,
    updateFeature,
    deleteFeature,
    revalidate,
    togglePanel,
    setStatus,
    addContour,
    addPointFeature,
    addOob,
    addControl,
  }
}

export type OtStore = ReturnType<typeof useOtStore>
