import CoreLocation
import SwiftUI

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
                    // 다른 화면으로 넘어가면 GPS·경로 기록이 멈추므로 기록 중에는 숨김
                    if session == nil {
                        NavigationLink(value: AppRoute.leaderboard(course)) {
                            Image(systemName: "trophy")
                        }
                        .accessibilityLabel("순위")
                    }
                    if session == nil, DeviceRole.current == .builder {
                        NavigationLink(value: AppRoute.survey(course)) {
                            Image(systemName: "mappin.and.ellipse")
                        }
                        .accessibilityLabel("현장 답사")
                    }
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
