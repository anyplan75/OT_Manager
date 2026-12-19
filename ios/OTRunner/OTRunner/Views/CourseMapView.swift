import CoreLocation
import MapLibre
import SwiftUI
import UIKit

/// 코스 지도 화면
///
/// - 기기에 저장된 features.json / controls.json 만으로 그림 (저장 안 됐으면 먼저 저장)
/// - 연습 모드: 내 위치·방향 표시 / 실전 모드: 지도에서 내 위치 숨김
/// - 아래 바: 목표 컨트롤, 거리(m)·정확도, 타이머, [AR 컨트롤 찾기]
/// - [시작] 후 목표 컨트롤 접근 반경 안에 들어가면 진동과 함께 AR 버튼이 켜지고, AR 화면에서 태그
struct CourseMapView: View {
    let course: OTCourse

    /// 실전 모드에서 거리(m)를 보여 줄지 — 거리로 내 위치를 짐작할 수 있어 기본은 숨김
    static let showDistanceInRace = false

    @EnvironmentObject private var manager: OfflineCourseManager
    @EnvironmentObject private var race: RaceSessionManager
    @StateObject private var tracker = LocationTracker()

    @State private var data: LocalCourseData?
    @State private var loadError: String?
    @State private var targetIndex = 0
    @State private var droneOpacity: Double = 0.8
    @State private var recenterToken = 0
    @State private var showAR = false
    @State private var summarySessionId: String?
    /// AR 화면이 닫힌 뒤 띄울 요약
    @State private var pendingSummaryId: String?
    @State private var smokeForceNear = false
    @State private var smokeAutoTag = false

    private var mode: CourseMode { data?.manifest.course.mode ?? course.mode }
    private var controls: [OTControl] { data?.controls ?? [] }
    private var target: OTControl? { controls.indices.contains(targetIndex) ? controls[targetIndex] : nil }
    private var droneUrl: String? { data?.manifest.course.droneTileUrl ?? course.droneTileUrl }
    private var timeLimitMinutes: Int? { data?.manifest.course.timeLimitMinutes ?? course.timeLimitMinutes }
    /// 이 코스의 진행 중 기록
    private var session: RaceSession? { race.active?.courseId == course.id ? race.active : nil }
    /// 태그한 컨트롤 (진행 중 기록, 없으면 이 코스의 마지막 끝난 기록)
    private var punchedIds: Set<String> {
        let finished = race.lastFinished?.courseId == course.id ? race.lastFinished : nil
        return Set((session ?? finished)?.punches.map(\.controlId) ?? [])
    }
    private var canOpenAR: Bool { session != nil && target != nil && tracker.isWithinApproach }

    var body: some View {
        ZStack {
            if let data {
                MapLibreMapView(
                    features: data.features,
                    controls: data.controls,
                    targetControlId: target?.id,
                    punchedIds: punchedIds,
                    droneTileUrl: droneUrl,
                    droneOpacity: droneOpacity,
                    showsUserLocation: mode == .practice,
                    recenterToken: recenterToken
                )
                .ignoresSafeArea(edges: [.horizontal, .bottom])
            } else if let loadError {
                ContentUnavailableView("코스를 열 수 없습니다", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView("코스 불러오는 중…")
            }
        }
        .overlay(alignment: .top) {
            if data != nil, droneUrl != nil { droneOpacityBar }
        }
        .safeAreaInset(edge: .bottom) {
            if data != nil { bottomBar }
        }
        .navigationTitle(course.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    ModeBadge(mode: mode)
                    if mode == .practice {
                        Button { recenterToken += 1 } label: { Image(systemName: "location.north.line") }
                            .accessibilityLabel("내 위치·방향 따라가기")
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showAR, onDismiss: {
            // 전체 화면이 완전히 닫힌 뒤에 요약 시트를 띄워야 SwiftUI 가 무시하지 않음
            if let id = pendingSummaryId {
                pendingSummaryId = nil
                summarySessionId = id
            }
        }) {
            if let target {
                ARControlView(
                    control: target,
                    index: targetIndex,
                    total: controls.count,
                    tracker: tracker,
                    initialForceNear: smokeForceNear,
                    autoTagForSmoke: smokeAutoTag,
                    onTag: handleTag,
                    onClose: { showAR = false }
                )
            }
        }
        .sheet(item: Binding(
            get: { summarySessionId.map(SummaryID.init) },
            set: { summarySessionId = $0?.id }
        )) { item in
            RaceSummaryView(sessionId: item.id)
                .task {
                    #if DEBUG
                    // `-OTSmoke run`: 요약을 잠깐 보여 준 뒤 닫아 지도의 통과 표시를 확인
                    guard smokeAutoTag else { return }
                    try? await Task.sleep(for: .seconds(5))
                    summarySessionId = nil
                    #endif
                }
        }
        .task { await load() }
        .onAppear {
            tracker.onTrackPoint = { point in race.appendTrack(point) }
            tracker.isRecording = session != nil
            tracker.start()
        }
        .onDisappear { tracker.stop() }
        .onChange(of: target?.id) { _, _ in tracker.target = target }
    }

    // MARK: - 화면 조각

    /// 드론 정사영상 투명도 슬라이더
    private var droneOpacityBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "airplane")
            Text("드론")
                .font(.caption.bold())
            Slider(value: $droneOpacity, in: 0...1)
            Text("\(Int(droneOpacity * 100))%")
                .font(.caption.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Button { moveTarget(-1) } label: { Image(systemName: "chevron.left") }
                    .disabled(targetIndex <= 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text("목표 컨트롤").font(.caption).foregroundStyle(.secondary)
                    if let target {
                        Text("\(targetIndex + 1)/\(controls.count) · \(target.code)")
                            .font(.title3.bold())
                    } else {
                        Text(controls.isEmpty ? "컨트롤 없음" : "완주!")
                            .font(.title3.bold())
                    }
                }
                Button { moveTarget(1) } label: { Image(systemName: "chevron.right") }
                    .disabled(targetIndex >= controls.count - 1)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("거리").font(.caption).foregroundStyle(.secondary)
                    Text(distanceText)
                        .font(.title3.bold().monospacedDigit())
                    if let acc = tracker.accuracy {
                        Text("±\(Int(acc.rounded()))m")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(tracker.isAccuracyPoor ? Color.orange : Color.secondary)
                    }
                }
            }

            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    timerLabel(now: context.date)
                }
                Spacer()
                if session == nil {
                    Button("시작") { startRace() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("기록 종료", role: .destructive) { finishRace() }
                        .buttonStyle(.bordered)
                }
            }

            Button { showAR = true } label: {
                Label(arButtonTitle, systemImage: "arkit")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(!canOpenAR)

            if tracker.isDenied {
                Text("위치 권한이 꺼져 있어 거리를 잴 수 없습니다. 설정 앱에서 허용해 주세요.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    private var arButtonTitle: String {
        if session == nil { return "AR 컨트롤 찾기 (시작 후 사용)" }
        guard let target else { return "AR 컨트롤 찾기" }
        return canOpenAR ? "AR 컨트롤 찾기" : "AR 컨트롤 찾기 (\(Int(target.approachRadiusM))m 안에서 켜짐)"
    }

    private var distanceText: String {
        if mode == .race && !Self.showDistanceInRace { return "실전 숨김" }
        guard target != nil, let d = tracker.distanceToTarget else { return "— m" }
        return d >= 1000 ? String(format: "%.2f km", d / 1000) : "\(Int(d.rounded())) m"
    }

    @ViewBuilder
    private func timerLabel(now: Date) -> some View {
        let elapsed = session.map { now.timeIntervalSince($0.startedAt) } ?? 0
        if let limit = timeLimitMinutes, limit > 0 {
            let remaining = Double(limit * 60) - elapsed
            VStack(alignment: .leading, spacing: 2) {
                Text("경과 \(RaceSummaryView.clock(elapsed))").font(.headline.monospacedDigit())
                Text(remaining >= 0 ? "남은 시간 \(RaceSummaryView.clock(remaining))" : "제한 초과 \(RaceSummaryView.clock(-remaining))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining >= 0 ? Color.secondary : Color.red)
            }
        } else {
            Text("경과 \(RaceSummaryView.clock(elapsed))").font(.headline.monospacedDigit())
        }
    }

    // MARK: - 동작

    private func load() async {
        guard data == nil else { return }
        do {
            if !manager.isSavedOffline(course.id) {
                try await manager.saveOffline(course)
            }
            data = try manager.loadLocal(course.id)
            resumeTargetFromSession()
            tracker.target = target
            runSmokeIfRequested()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startRace() {
        race.start(course: data?.manifest.course ?? course, controlCount: controls.count)
        targetIndex = 0
        tracker.target = target
        tracker.isRecording = true
    }

    private func finishRace() {
        tracker.isRecording = false
        guard let s = race.finish() else { return }
        if showAR {
            pendingSummaryId = s.id
            showAR = false
        } else {
            summarySessionId = s.id
        }
    }

    /// 화면을 다시 열었을 때 진행 중 기록이 있으면 다음 컨트롤부터 이어감
    private func resumeTargetFromSession() {
        guard let session else { return }
        let done = Set(session.punches.map(\.controlId))
        targetIndex = controls.firstIndex { !done.contains($0.id) } ?? controls.count
    }

    private func moveTarget(_ delta: Int) {
        guard !controls.isEmpty else { return }
        targetIndex = min(max(0, targetIndex + delta), controls.count - 1)
    }

    /// AR 화면에서 태그했을 때: 기록 → 다음 컨트롤, 마지막이면 완주 처리
    private func handleTag(_ control: OTControl, forced: Bool, distance: Double?) {
        let snapshot = tracker.smoothedLocation.map {
            CLLocationSnapshot(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                               accuracy: tracker.accuracy ?? $0.horizontalAccuracy)
        }
        race.recordPunch(control: control, location: snapshot, distance: distance, forced: forced)
        let done = punchedIds
        if let next = controls.firstIndex(where: { !done.contains($0.id) }) {
            targetIndex = next
        } else {
            targetIndex = controls.count
            finishRace()
        }
    }

    /// 디버그 빌드 화면 점검용 실행 인자
    /// - `-OTSmoke ar`  : 기록 시작 후 AR 화면을 실제 GPS 기준으로 엶 (접근 반경 밖이어도)
    /// - `-OTSmoke run` : [2m 강제 근접]으로 AR 을 열고 컨트롤마다 자동 태그해 완주 요약까지 진행 (요약은 5초 뒤 자동으로 닫힘)
    private func runSmokeIfRequested() {
        #if DEBUG
        guard let smoke = UserDefaults.standard.string(forKey: "OTSmoke"), !controls.isEmpty, session == nil else { return }
        startRace()
        smokeForceNear = smoke == "run"
        smokeAutoTag = smoke == "run"
        showAR = true
        #endif
    }
}

/// sheet(item:)용 감싸개
private struct SummaryID: Identifiable {
    let id: String
}

// MARK: - MapLibre 지도 (UIKit MLNMapView 를 SwiftUI 에 붙임)

struct MapLibreMapView: UIViewRepresentable {
    let features: GeoJSONFeatureCollection
    let controls: [OTControl]
    let targetControlId: String?
    let punchedIds: Set<String>
    let droneTileUrl: String?
    let droneOpacity: Double
    let showsUserLocation: Bool
    /// 값이 바뀔 때마다 내 위치·방향 따라가기를 다시 켬
    let recenterToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MLNMapView {
        let mapView = MLNMapView(frame: .zero, styleURL: BaseMapStyle.fileURL())
        mapView.delegate = context.coordinator
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapView.logoView.isHidden = true
        mapView.maximumZoomLevel = 21
        mapView.showsUserLocation = showsUserLocation
        context.coordinator.appliedRecenter = recenterToken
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

        init(parent: MapLibreMapView) {
            self.parent = parent
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            installLayers(in: style)
            styleReady = true
            appliedControlsKey = nil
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

            // 5) 컨트롤 반경 원: 접근 반경(기본 15m) 점선 / 태그 반경(기본 3m) 실선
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

            // 6) 컨트롤 표시: 기본(자홍 원) / 목표(노란 채움) / 통과(초록 채움) + 코드 라벨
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

        /// 코스 전체(등고선·지형지물·컨트롤)가 화면에 들어오게 카메라 맞춤
        private func fitCamera(_ mapView: MLNMapView) {
            var positions = parent.features.features.flatMap { $0.geometry?.allPositions ?? [] }
            positions += parent.controls.map { [$0.longitude, $0.latitude] }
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
}

private enum OTColor {
    /// 웹 관제 앱(contourStyle.ts)과 같은 호박색 계열
    static let contourIndex = UIColor(red: 0xF0 / 255, green: 0xA2 / 255, blue: 0x02 / 255, alpha: 1)
    static let contourForm = UIColor(red: 0xC4 / 255, green: 0x84 / 255, blue: 0x1A / 255, alpha: 1)
    /// 오리엔티어링 코스 표준색(자홍)
    static let control = UIColor(red: 0xD9 / 255, green: 0x00 / 255, blue: 0x7E / 255, alpha: 1)
    static let oob = UIColor(red: 0xB0 / 255, green: 0x00 / 255, blue: 0x6D / 255, alpha: 1)
    static let ditch = UIColor(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255, alpha: 1)
    static let rock = UIColor(white: 0.15, alpha: 1)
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
