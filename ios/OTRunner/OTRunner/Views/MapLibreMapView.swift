import CoreLocation
import MapLibre
import SwiftUI
import UIKit

// MARK: - 지도 위에 덧그리는 자료

/// 코스 지도 위에 덧그리는 자료 (현장 답사 핀·경로 복기)
struct MapOverlay: Equatable {
    /// 현장 답사 핀 (주황 원 — 미전송은 점선, 전송 완료는 실선)
    var surveyPins: [SurveyPin] = []
    /// 전체 경로 [경도, 위도] — 흐린 형광선
    var track: [[Double]] = []
    /// 지금까지 지나온 경로 [경도, 위도] — 진한 형광선
    var playedTrack: [[Double]] = []
    /// 재생 위치 [경도, 위도]
    var cursor: [Double]?
    /// 태그한 위치
    var punchMarks: [PunchMark] = []

    static let none = MapOverlay()

    struct SurveyPin: Equatable {
        var id: String
        var longitude: Double
        var latitude: Double
        var type: SurveyType
        var synced: Bool
        var selected: Bool
    }

    struct PunchMark: Equatable {
        var longitude: Double
        var latitude: Double
        var label: String
        /// 재생 시각이 이 태그를 지났는지
        var reached: Bool
    }
}

// MARK: - MapLibre 지도 (UIKit MLNMapView 를 SwiftUI 에 붙임)

/// 코스 지도 · 현장 답사 · 경로 복기 화면이 함께 쓰는 지도
///
/// 위성 배경 위에 드론 타일, 지형지물, 등고선, 컨트롤(반경 원·번호)을 그리고,
/// `overlay`로 답사 핀·경로·태그 위치를 덧그립니다.
struct MapLibreMapView: UIViewRepresentable {
    let features: GeoJSONFeatureCollection
    let controls: [OTControl]
    var targetControlId: String?
    var punchedIds: Set<String> = []
    var droneTileUrl: String?
    var droneOpacity: Double = 0.8
    var showsUserLocation = false
    /// 값이 바뀔 때마다 내 위치·방향 따라가기를 다시 켬
    var recenterToken = 0
    var overlay: MapOverlay = .none
    /// 지도를 한 번 탭했을 때: (탭한 좌표, 탭한 답사 핀 id — 없으면 nil)
    var onMapTap: ((CLLocationCoordinate2D, String?) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MLNMapView {
        let mapView = MLNMapView(frame: .zero, styleURL: BaseMapStyle.fileURL())
        mapView.delegate = context.coordinator
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapView.logoView.isHidden = true
        mapView.maximumZoomLevel = 21
        mapView.showsUserLocation = showsUserLocation
        context.coordinator.appliedRecenter = recenterToken

        // 한 번 탭 — 두 번 탭(확대)과 겹치지 않게 두 번 탭이 실패했을 때만 받음
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        for recognizer in mapView.gestureRecognizers ?? [] {
            if let t = recognizer as? UITapGestureRecognizer, t.numberOfTapsRequired == 2 {
                tap.require(toFail: t)
            }
        }
        mapView.addGestureRecognizer(tap)
        return mapView
    }

    func updateUIView(_ mapView: MLNMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(to: mapView)
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: MapLibreMapView
        var appliedRecenter = 0
        private var styleReady = false
        private var didFitCamera = false
        private var appliedControlsKey: String?
        private var appliedOverlay: MapOverlay?

        init(parent: MapLibreMapView) {
            self.parent = parent
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            installLayers(in: style)
            styleReady = true
            appliedControlsKey = nil
            appliedOverlay = nil
            apply(to: mapView)
            if !didFitCamera {
                didFitCamera = true
                // 첫 레이아웃이 끝난 뒤 화면 크기에 맞춰 코스 전체가 보이게 함
                DispatchQueue.main.async { [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.fitCamera(mapView)
                }
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let mapView = gesture.view as? MLNMapView,
                  let onMapTap = parent.onMapTap else { return }
            let point = gesture.location(in: mapView)
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            var hitId: String?
            if styleReady {
                let rect = CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
                hitId = mapView.visibleFeatures(in: rect, styleLayerIdentifiers: [LayerID.surveyIcon])
                    .first?.attribute(forKey: "id") as? String
            }
            onMapTap(coordinate, hitId)
        }

        /// SwiftUI 상태 → 지도 반영 (바뀐 것만)
        func apply(to mapView: MLNMapView) {
            if mapView.showsUserLocation != parent.showsUserLocation {
                mapView.showsUserLocation = parent.showsUserLocation
            }
            mapView.showsUserHeadingIndicator = parent.showsUserLocation
            if !parent.showsUserLocation, mapView.userTrackingMode != .none {
                mapView.userTrackingMode = .none
            }
            if parent.recenterToken != appliedRecenter {
                appliedRecenter = parent.recenterToken
                if parent.showsUserLocation {
                    mapView.userTrackingMode = .followWithHeading
                }
            }

            guard styleReady, let style = mapView.style else { return }
            if let drone = style.layer(withIdentifier: LayerID.droneLayer) as? MLNRasterStyleLayer {
                drone.rasterOpacity = NSExpression(forConstantValue: parent.droneOpacity)
            }
            let key = "\(parent.targetControlId ?? "-")|\(parent.punchedIds.sorted().joined(separator: ","))|\(parent.controls.count)"
            if key != appliedControlsKey {
                appliedControlsKey = key
                updateControlSources(in: style)
            }
            updateOverlay(in: style)
        }

        // MARK: 레이어 설치

        private func installLayers(in style: MLNStyle) {
            // 1) 드론 정사영상 (XYZ 타일) — 위성 배경 바로 위
            if let url = parent.droneTileUrl, !url.isEmpty {
                let source = MLNRasterTileSource(
                    identifier: LayerID.droneSource,
                    tileURLTemplates: [url],
                    options: [.tileSize: 256, .maximumZoomLevel: 22]
                )
                style.addSource(source)
                let layer = MLNRasterStyleLayer(identifier: LayerID.droneLayer, source: source)
                layer.rasterOpacity = NSExpression(forConstantValue: parent.droneOpacity)
                style.addLayer(layer)
            }

            // 2) 지형지물: 금지구역(면), 도랑(선), 바위·절벽(점)
            let featureFC = GeoJSONFeatureCollection(features: parent.features.features.filter { $0.kind == "feature" })
            if let shape = Self.shape(featureFC) {
                let source = MLNShapeSource(identifier: LayerID.featureSource, shape: shape, options: nil)
                style.addSource(source)

                let oobFill = MLNFillStyleLayer(identifier: "ot-oob-fill", source: source)
                oobFill.predicate = NSPredicate(format: "symbol == 'out_of_bounds' AND $geometryType == 'Polygon'")
                oobFill.fillColor = NSExpression(forConstantValue: OTColor.oob)
                oobFill.fillOpacity = NSExpression(forConstantValue: 0.35)
                style.addLayer(oobFill)

                let oobLine = MLNLineStyleLayer(identifier: "ot-oob-line", source: source)
                oobLine.predicate = NSPredicate(format: "symbol == 'out_of_bounds' AND $geometryType == 'Polygon'")
                oobLine.lineColor = NSExpression(forConstantValue: OTColor.oob)
                oobLine.lineWidth = NSExpression(forConstantValue: 2)
                style.addLayer(oobLine)

                let ditch = MLNLineStyleLayer(identifier: "ot-ditch", source: source)
                ditch.predicate = NSPredicate(format: "symbol == 'ditch' AND $geometryType == 'LineString'")
                ditch.lineColor = NSExpression(forConstantValue: OTColor.ditch)
                ditch.lineWidth = NSExpression(forConstantValue: 1.6)
                ditch.lineDashPattern = NSExpression(forConstantValue: [2, 1.5])
                style.addLayer(ditch)
            }

            // 3) 등고선: 주곡선(index, 25m 배수) 굵게 + 고도 라벨 / 일반곡선(form) 가늘게
            let contourFC = GeoJSONFeatureCollection(features: parent.features.features.compactMap { f in
                guard f.kind == "contour" else { return nil }
                var f = f
                let elevation = f.properties["elevation_m"]?.doubleValue ?? 0
                let isIndex = elevation.truncatingRemainder(dividingBy: 25) == 0
                f.properties["index_flag"] = .number(isIndex ? 1 : 0)
                f.properties["elevation_label"] = .string("\(Int(elevation.rounded()))")
                return f
            })
            if let shape = Self.shape(contourFC) {
                let source = MLNShapeSource(identifier: LayerID.contourSource, shape: shape, options: nil)
                style.addSource(source)

                let form = MLNLineStyleLayer(identifier: "ot-contour-form", source: source)
                form.predicate = NSPredicate(format: "index_flag == 0")
                form.lineColor = NSExpression(forConstantValue: OTColor.contourForm)
                form.lineWidth = NSExpression(forConstantValue: 1.4)
                form.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(form)

                let index = MLNLineStyleLayer(identifier: "ot-contour-index", source: source)
                index.predicate = NSPredicate(format: "index_flag == 1")
                index.lineColor = NSExpression(forConstantValue: OTColor.contourIndex)
                index.lineWidth = NSExpression(forConstantValue: 2.8)
                index.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(index)

                let label = MLNSymbolStyleLayer(identifier: "ot-contour-label", source: source)
                label.predicate = NSPredicate(format: "index_flag == 1")
                label.text = NSExpression(forKeyPath: "elevation_label")
                label.symbolPlacement = NSExpression(forConstantValue: "line")
                label.textFontNames = NSExpression(forConstantValue: BaseMapStyle.fontStack)
                label.textFontSize = NSExpression(forConstantValue: 11)
                label.textColor = NSExpression(forConstantValue: OTColor.contourIndex)
                label.textHaloColor = NSExpression(forConstantValue: UIColor.black)
                label.textHaloWidth = NSExpression(forConstantValue: 1.2)
                style.addLayer(label)
            }

            // 4) 바위·절벽 (점) — 등고선 위에 보이도록 나중에 추가
            if let source = style.source(withIdentifier: LayerID.featureSource) as? MLNShapeSource {
                let rock = MLNCircleStyleLayer(identifier: "ot-rock", source: source)
                rock.predicate = NSPredicate(format: "symbol == 'rock' AND $geometryType == 'Point'")
                rock.circleRadius = NSExpression(forConstantValue: 4.5)
                rock.circleColor = NSExpression(forConstantValue: OTColor.rock)
                rock.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
                rock.circleStrokeWidth = NSExpression(forConstantValue: 1)
                style.addLayer(rock)

                let cliff = MLNCircleStyleLayer(identifier: "ot-cliff", source: source)
                cliff.predicate = NSPredicate(format: "symbol == 'cliff' AND $geometryType == 'Point'")
                cliff.circleRadius = NSExpression(forConstantValue: 5.5)
                cliff.circleColor = NSExpression(forConstantValue: UIColor.black)
                cliff.circleStrokeColor = NSExpression(forConstantValue: OTColor.contourIndex)
                cliff.circleStrokeWidth = NSExpression(forConstantValue: 2)
                style.addLayer(cliff)
            }

            // 5) 경로 복기: 전체 경로(흐림) / 지나온 경로(형광) — 컨트롤 아래에 깔림
            installTrackLayers(in: style)

            // 6) 컨트롤 반경 원: 접근 반경(기본 15m) 점선 / 태그 반경(기본 3m) 실선
            let ringSource = MLNShapeSource(identifier: LayerID.ringSource, shape: nil, options: nil)
            style.addSource(ringSource)

            let approach = MLNLineStyleLayer(identifier: "ot-ring-approach", source: ringSource)
            approach.predicate = NSPredicate(format: "ring == 'approach'")
            approach.lineColor = NSExpression(forConstantValue: OTColor.control)
            approach.lineWidth = NSExpression(forConstantValue: 1.6)
            approach.lineDashPattern = NSExpression(forConstantValue: [2, 2])
            style.addLayer(approach)

            let tag = MLNLineStyleLayer(identifier: "ot-ring-tag", source: ringSource)
            tag.predicate = NSPredicate(format: "ring == 'tag'")
            tag.lineColor = NSExpression(forConstantValue: OTColor.control)
            tag.lineWidth = NSExpression(forConstantValue: 2.2)
            style.addLayer(tag)

            // 7) 컨트롤 표시: 기본(자홍 원) / 목표(노란 채움) / 통과(초록 채움) + 코드 라벨
            let controlSource = MLNShapeSource(identifier: LayerID.controlSource, shape: nil, options: nil)
            style.addSource(controlSource)

            let marker = MLNCircleStyleLayer(identifier: "ot-control", source: controlSource)
            marker.circleRadius = NSExpression(forConstantValue: 10)
            marker.circleColor = NSExpression(forConstantValue: UIColor.clear)
            marker.circleStrokeColor = NSExpression(forConstantValue: OTColor.control)
            marker.circleStrokeWidth = NSExpression(forConstantValue: 3)
            style.addLayer(marker)

            let punched = MLNCircleStyleLayer(identifier: "ot-control-punched", source: controlSource)
            punched.predicate = NSPredicate(format: "punched == 1")
            punched.circleRadius = NSExpression(forConstantValue: 10)
            punched.circleColor = NSExpression(forConstantValue: UIColor.systemGreen)
            punched.circleOpacity = NSExpression(forConstantValue: 0.55)
            style.addLayer(punched)

            let targetLayer = MLNCircleStyleLayer(identifier: "ot-control-target", source: controlSource)
            targetLayer.predicate = NSPredicate(format: "is_target == 1")
            targetLayer.circleRadius = NSExpression(forConstantValue: 13)
            targetLayer.circleColor = NSExpression(forConstantValue: UIColor.systemYellow)
            targetLayer.circleOpacity = NSExpression(forConstantValue: 0.45)
            targetLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemYellow)
            targetLayer.circleStrokeWidth = NSExpression(forConstantValue: 3)
            style.addLayer(targetLayer)

            let code = MLNSymbolStyleLayer(identifier: "ot-control-code", source: controlSource)
            code.text = NSExpression(forKeyPath: "label")
            code.textFontNames = NSExpression(forConstantValue: BaseMapStyle.fontStack)
            code.textFontSize = NSExpression(forConstantValue: 13)
            code.textColor = NSExpression(forConstantValue: OTColor.control)
            code.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            code.textHaloWidth = NSExpression(forConstantValue: 1.5)
            code.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: -1.8)))
            code.textAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(code)

            // 8) 태그 위치·재생 위치·답사 핀 — 맨 위
            installMarkLayers(in: style)
        }

        private func installTrackLayers(in style: MLNStyle) {
            let full = MLNShapeSource(identifier: LayerID.trackSource, shape: nil, options: nil)
            style.addSource(full)
            let fullLine = MLNLineStyleLayer(identifier: "ot-track-full", source: full)
            fullLine.lineColor = NSExpression(forConstantValue: OTColor.neon)
            fullLine.lineOpacity = NSExpression(forConstantValue: 0.35)
            fullLine.lineWidth = NSExpression(forConstantValue: 3)
            fullLine.lineJoin = NSExpression(forConstantValue: "round")
            fullLine.lineCap = NSExpression(forConstantValue: "round")
            style.addLayer(fullLine)

            let played = MLNShapeSource(identifier: LayerID.playedSource, shape: nil, options: nil)
            style.addSource(played)
            let casing = MLNLineStyleLayer(identifier: "ot-track-casing", source: played)
            casing.lineColor = NSExpression(forConstantValue: UIColor.black)
            casing.lineOpacity = NSExpression(forConstantValue: 0.55)
            casing.lineWidth = NSExpression(forConstantValue: 7.5)
            casing.lineJoin = NSExpression(forConstantValue: "round")
            casing.lineCap = NSExpression(forConstantValue: "round")
            style.addLayer(casing)
            let playedLine = MLNLineStyleLayer(identifier: "ot-track-played", source: played)
            playedLine.lineColor = NSExpression(forConstantValue: OTColor.neon)
            playedLine.lineWidth = NSExpression(forConstantValue: 4.5)
            playedLine.lineJoin = NSExpression(forConstantValue: "round")
            playedLine.lineCap = NSExpression(forConstantValue: "round")
            style.addLayer(playedLine)
        }

        private func installMarkLayers(in style: MLNStyle) {
            // 태그 위치: 지나간 태그는 형광 채움, 아직이면 흰 채움
            let punchSource = MLNShapeSource(identifier: LayerID.punchSource, shape: nil, options: nil)
            style.addSource(punchSource)
            let punch = MLNCircleStyleLayer(identifier: "ot-punch", source: punchSource)
            punch.circleRadius = NSExpression(forConstantValue: 5.5)
            punch.circleColor = NSExpression(
                forMLNConditional: NSPredicate(format: "reached == 1"),
                trueExpression: NSExpression(forConstantValue: OTColor.neon),
                falseExpression: NSExpression(forConstantValue: UIColor.white)
            )
            punch.circleStrokeColor = NSExpression(forConstantValue: UIColor.black)
            punch.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(punch)
            let punchLabel = MLNSymbolStyleLayer(identifier: "ot-punch-label", source: punchSource)
            punchLabel.predicate = NSPredicate(format: "reached == 1")
            punchLabel.text = NSExpression(forKeyPath: "label")
            punchLabel.textFontNames = NSExpression(forConstantValue: BaseMapStyle.fontStack)
            punchLabel.textFontSize = NSExpression(forConstantValue: 11)
            punchLabel.textColor = NSExpression(forConstantValue: UIColor.black)
            punchLabel.textHaloColor = NSExpression(forConstantValue: OTColor.neon)
            punchLabel.textHaloWidth = NSExpression(forConstantValue: 2)
            punchLabel.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.4)))
            punchLabel.textAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(punchLabel)

            // 재생 위치
            let cursorSource = MLNShapeSource(identifier: LayerID.cursorSource, shape: nil, options: nil)
            style.addSource(cursorSource)
            let cursor = MLNCircleStyleLayer(identifier: "ot-cursor", source: cursorSource)
            cursor.circleRadius = NSExpression(forConstantValue: 8)
            cursor.circleColor = NSExpression(forConstantValue: UIColor.white)
            cursor.circleStrokeColor = NSExpression(forConstantValue: OTColor.neon)
            cursor.circleStrokeWidth = NSExpression(forConstantValue: 4)
            style.addLayer(cursor)

            // 답사 핀: 선택 표시(파란 원) 아래 + 아이콘(주황 점선/실선 원)
            for type in SurveyType.allCases {
                for synced in [false, true] {
                    style.setImage(Self.surveyImage(type, synced: synced), forName: Self.surveyImageName(type, synced: synced))
                }
            }
            let surveySource = MLNShapeSource(identifier: LayerID.surveySource, shape: nil, options: nil)
            style.addSource(surveySource)
            let selected = MLNCircleStyleLayer(identifier: "ot-survey-selected", source: surveySource)
            selected.predicate = NSPredicate(format: "selected == 1")
            selected.circleRadius = NSExpression(forConstantValue: 24)
            selected.circleColor = NSExpression(forConstantValue: UIColor.systemBlue)
            selected.circleOpacity = NSExpression(forConstantValue: 0.25)
            selected.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemBlue)
            selected.circleStrokeWidth = NSExpression(forConstantValue: 3)
            style.addLayer(selected)
            let icon = MLNSymbolStyleLayer(identifier: LayerID.surveyIcon, source: surveySource)
            icon.iconImageName = NSExpression(forKeyPath: "icon")
            icon.iconAllowsOverlap = NSExpression(forConstantValue: true)
            icon.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            style.addLayer(icon)
        }

        /// 목표·통과 상태가 바뀔 때 컨트롤·반경 원 다시 그림
        private func updateControlSources(in style: MLNStyle) {
            let controls = parent.controls
            let controlFC = GeoJSONFeatureCollection(features: controls.enumerated().map { i, c in
                GeoJSONFeature(
                    geometry: .point([c.longitude, c.latitude]),
                    properties: [
                        "id": .string(c.id),
                        "label": .string("\(i + 1) · \(c.code)"),
                        "is_target": .number(c.id == parent.targetControlId ? 1 : 0),
                        "punched": .number(parent.punchedIds.contains(c.id) ? 1 : 0),
                    ]
                )
            })
            let ringFC = GeoJSONFeatureCollection(features: controls.flatMap { c in
                [
                    GeoJSONFeature(geometry: .lineString(Self.circleRing(c.coordinate, radiusM: c.approachRadiusM)),
                                   properties: ["ring": .string("approach")]),
                    GeoJSONFeature(geometry: .lineString(Self.circleRing(c.coordinate, radiusM: c.tagRadiusM)),
                                   properties: ["ring": .string("tag")]),
                ]
            })
            (style.source(withIdentifier: LayerID.controlSource) as? MLNShapeSource)?.shape = Self.shape(controlFC)
            (style.source(withIdentifier: LayerID.ringSource) as? MLNShapeSource)?.shape = Self.shape(ringFC)
        }

        /// 덧그림 자료 중 바뀐 부분만 다시 그림 (재생 중에는 지나온 경로·재생 위치만 바뀜)
        private func updateOverlay(in style: MLNStyle) {
            let new = parent.overlay
            let old = appliedOverlay
            guard new != old else { return }
            appliedOverlay = new

            if old?.track != new.track {
                setShape(LayerID.trackSource, in: style, Self.lineFC(new.track))
            }
            if old?.playedTrack != new.playedTrack {
                setShape(LayerID.playedSource, in: style, Self.lineFC(new.playedTrack))
            }
            if old?.cursor != new.cursor {
                let fc = GeoJSONFeatureCollection(features: new.cursor.map { [GeoJSONFeature(geometry: .point($0), properties: [:])] } ?? [])
                setShape(LayerID.cursorSource, in: style, fc)
            }
            if old?.punchMarks != new.punchMarks {
                let fc = GeoJSONFeatureCollection(features: new.punchMarks.map { m in
                    GeoJSONFeature(geometry: .point([m.longitude, m.latitude]), properties: [
                        "label": .string(m.label),
                        "reached": .number(m.reached ? 1 : 0),
                    ])
                })
                setShape(LayerID.punchSource, in: style, fc)
            }
            if old?.surveyPins != new.surveyPins {
                let fc = GeoJSONFeatureCollection(features: new.surveyPins.map { p in
                    GeoJSONFeature(geometry: .point([p.longitude, p.latitude]), properties: [
                        "id": .string(p.id),
                        "icon": .string(Self.surveyImageName(p.type, synced: p.synced)),
                        "selected": .number(p.selected ? 1 : 0),
                    ])
                })
                setShape(LayerID.surveySource, in: style, fc)
            }
        }

        private func setShape(_ sourceId: String, in style: MLNStyle, _ fc: GeoJSONFeatureCollection) {
            (style.source(withIdentifier: sourceId) as? MLNShapeSource)?.shape = Self.shape(fc)
        }

        /// 코스 전체(등고선·지형지물·컨트롤)가 화면에 들어오게 카메라 맞춤
        private func fitCamera(_ mapView: MLNMapView) {
            var positions = parent.features.features.flatMap { $0.geometry?.allPositions ?? [] }
            positions += parent.controls.map { [$0.longitude, $0.latitude] }
            positions += parent.overlay.track
            positions += parent.overlay.surveyPins.map { [$0.longitude, $0.latitude] }
            let valid = positions.filter { $0.count >= 2 }
            guard let first = valid.first else {
                // 자료가 없으면 웹 샘플과 같은 제주 한라산 인근
                mapView.setCenter(CLLocationCoordinate2D(latitude: 33.36, longitude: 126.53), zoomLevel: 14, animated: false)
                return
            }
            var minLon = first[0], maxLon = first[0], minLat = first[1], maxLat = first[1]
            for p in valid {
                minLon = min(minLon, p[0]); maxLon = max(maxLon, p[0])
                minLat = min(minLat, p[1]); maxLat = max(maxLat, p[1])
            }
            if maxLon - minLon < 1e-5 && maxLat - minLat < 1e-5 {
                mapView.setCenter(CLLocationCoordinate2D(latitude: minLat, longitude: minLon), zoomLevel: 17, animated: false)
                return
            }
            let bounds = MLNCoordinateBounds(
                sw: CLLocationCoordinate2D(latitude: minLat, longitude: minLon),
                ne: CLLocationCoordinate2D(latitude: maxLat, longitude: maxLon)
            )
            mapView.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 80, left: 40, bottom: 60, right: 40), animated: false, completionHandler: nil)
        }

        // MARK: 도우미

        private static func shape(_ fc: GeoJSONFeatureCollection) -> MLNShape? {
            guard let data = try? fc.encoded() else { return nil }
            return try? MLNShape(data: data, encoding: String.Encoding.utf8.rawValue)
        }

        private static func lineFC(_ coordinates: [[Double]]) -> GeoJSONFeatureCollection {
            guard coordinates.count >= 2 else { return .empty }
            return GeoJSONFeatureCollection(features: [GeoJSONFeature(geometry: .lineString(coordinates), properties: [:])])
        }

        static func surveyImageName(_ type: SurveyType, synced: Bool) -> String {
            "ot-survey-\(type.rawValue)-\(synced ? "synced" : "pending")"
        }

        /// 답사 핀 그림: 흰 원 + 주황 테두리(미전송은 점선) + 종류 아이콘
        static func surveyImage(_ type: SurveyType, synced: Bool) -> UIImage {
            let size = CGSize(width: 40, height: 40)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let circle = UIBezierPath(ovalIn: CGRect(x: 4, y: 4, width: 32, height: 32))
                UIColor.white.withAlphaComponent(0.92).setFill()
                circle.fill()
                circle.lineWidth = 3
                if !synced {
                    let dash: [CGFloat] = [5, 3.5]
                    circle.setLineDash(dash, count: dash.count, phase: 0)
                }
                OTColor.survey.setStroke()
                circle.stroke()
                let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
                if let symbol = UIImage(systemName: type.systemImage, withConfiguration: config)?
                    .withTintColor(OTColor.surveyDark, renderingMode: .alwaysOriginal) {
                    let s = symbol.size
                    symbol.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2, width: s.width, height: s.height))
                }
            }
        }

        /// 중심에서 반경(m)만큼 떨어진 원을 선(64점)으로 근사 — 수 m~수십 m 범위라 평면 근사로 충분
        static func circleRing(_ center: CLLocationCoordinate2D, radiusM: Double, segments: Int = 64) -> [[Double]] {
            let metersPerDegLat = 111_320.0
            let metersPerDegLon = metersPerDegLat * cos(center.latitude * .pi / 180)
            return (0...segments).map { i in
                let angle = Double(i) / Double(segments) * 2 * .pi
                return [
                    center.longitude + radiusM * sin(angle) / metersPerDegLon,
                    center.latitude + radiusM * cos(angle) / metersPerDegLat,
                ]
            }
        }
    }
}

// MARK: - 지도 스타일·색

private enum LayerID {
    static let droneSource = "ot-drone"
    static let droneLayer = "ot-drone-layer"
    static let featureSource = "ot-features"
    static let contourSource = "ot-contours"
    static let ringSource = "ot-control-rings"
    static let controlSource = "ot-controls"
    static let trackSource = "ot-track"
    static let playedSource = "ot-track-played-src"
    static let punchSource = "ot-punches"
    static let cursorSource = "ot-cursor-src"
    static let surveySource = "ot-survey"
    static let surveyIcon = "ot-survey-icon"
}

enum OTColor {
    /// 웹 관제 앱(contourStyle.ts)과 같은 호박색 계열
    static let contourIndex = UIColor(red: 0xF0 / 255, green: 0xA2 / 255, blue: 0x02 / 255, alpha: 1)
    static let contourForm = UIColor(red: 0xC4 / 255, green: 0x84 / 255, blue: 0x1A / 255, alpha: 1)
    /// 오리엔티어링 코스 표준색(자홍)
    static let control = UIColor(red: 0xD9 / 255, green: 0x00 / 255, blue: 0x7E / 255, alpha: 1)
    static let oob = UIColor(red: 0xB0 / 255, green: 0x00 / 255, blue: 0x6D / 255, alpha: 1)
    static let ditch = UIColor(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255, alpha: 1)
    static let rock = UIColor(white: 0.15, alpha: 1)
    /// 경로 복기 형광선
    static let neon = UIColor(red: 0x39 / 255, green: 0xFF / 255, blue: 0x14 / 255, alpha: 1)
    /// 현장 답사 핀
    static let survey = UIColor(red: 0xFF / 255, green: 0x7A / 255, blue: 0x00 / 255, alpha: 1)
    static let surveyDark = UIColor(red: 0xB3 / 255, green: 0x4A / 255, blue: 0x00 / 255, alpha: 1)
}

/// 기본 배경 스타일: Esri World Imagery 위성 (웹 관제 앱과 같은 배경)
///
/// MapLibre 는 스타일을 URL 로 받으므로, 앱 캐시 폴더에 JSON 파일로 써서 넘깁니다.
/// 위성 타일·글꼴(라벨용)은 인터넷이 필요합니다. 한 번 본 영역은 MapLibre 캐시에 남습니다.
enum BaseMapStyle {
    static let fontStack = ["Open Sans Semibold"]

    static func fileURL() -> URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ot-base-style.json")
        let style: [String: Any] = [
            "version": 8,
            "name": "OTRunner 위성",
            "glyphs": "https://demotiles.maplibre.org/font/{fontstack}/{range}.pbf",
            "sources": [
                "esri-imagery": [
                    "type": "raster",
                    "tiles": ["https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"],
                    "tileSize": 256,
                    "maxzoom": 19,
                    "attribution": "Esri World Imagery",
                ],
            ],
            "layers": [
                ["id": "background", "type": "background", "paint": ["background-color": "#1b2b1f"]],
                ["id": "esri-imagery", "type": "raster", "source": "esri-imagery"],
            ],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: style, options: [.sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
        return url
    }
}
