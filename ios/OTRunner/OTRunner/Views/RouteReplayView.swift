import SwiftUI

/// 경로 복기 — 등고선·지형지물·컨트롤 위에 지나간 경로(형광선)와 태그 위치, 구간 기록, 재생 슬라이더
///
/// - 기록: 이 기기 세션 파일이 있으면 그것, 없으면 `get_session_replay { p_session_id }`
/// - 지도: 기기에 저장된 코스 자료 (없으면 서버에서 먼저 저장)
/// - iPad(넓은 화면): 오른쪽 패널 / iPhone: 아래 패널
struct RouteReplayView: View {
    let courseId: String
    let sessionId: String

    @EnvironmentObject private var manager: OfflineCourseManager
    @EnvironmentObject private var race: RaceSessionManager
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var data: LocalCourseData?
    @State private var replay: ReplayData?
    @State private var loadError: String?
    /// 재생 시각 (출발 후 초)
    @State private var t: Double = 0
    @State private var isPlaying = false
    @State private var speed: Double = 10

    private static let speeds: [Double] = [1, 10, 30, 60]

    var body: some View {
        Group {
            if let data, let replay {
                content(data: data, replay: replay)
            } else if let loadError {
                ContentUnavailableView("경로를 열 수 없습니다", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView("경로 불러오는 중…")
            }
        }
        .navigationTitle("경로 복기")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task(id: isPlaying) { await playLoop() }
    }

    // MARK: - 화면

    @ViewBuilder
    private func content(data: LocalCourseData, replay: ReplayData) -> some View {
        let map = mapView(data: data, replay: replay)
        if sizeClass == .regular {
            HStack(spacing: 0) {
                map.ignoresSafeArea(edges: [.bottom])
                Divider()
                ScrollView {
                    panel(replay: replay, wide: true).padding()
                }
                .frame(width: 340)
                .background(.background)
            }
        } else {
            // 경로가 패널에 가리지 않도록 지도는 패널 위에서 끝남
            map
                .ignoresSafeArea(edges: .horizontal)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    panel(replay: replay, wide: false)
                        .padding()
                        .background(.ultraThinMaterial)
                }
        }
    }

    private func mapView(data: LocalCourseData, replay: ReplayData) -> some View {
        let controlById = Dictionary(data.controls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let reached = replay.punches.filter { $0.elapsed <= t }
        let marks: [MapOverlay.PunchMark] = replay.punches.compactMap { p in
            let lon = p.longitude ?? controlById[p.controlId]?.longitude
            let lat = p.latitude ?? controlById[p.controlId]?.latitude
            guard let lon, let lat else { return nil }
            return .init(longitude: lon, latitude: lat, label: p.code, reached: p.elapsed <= t)
        }
        return MapLibreMapView(
            features: data.features,
            controls: data.controls,
            punchedIds: Set(reached.map(\.controlId)),
            droneTileUrl: data.manifest.course.droneTileUrl,
            overlay: MapOverlay(
                track: replay.track.map { [$0.longitude, $0.latitude] },
                playedTrack: replay.played(upTo: t),
                cursor: replay.position(at: t),
                punchMarks: marks
            )
        )
    }

    private func panel(replay: ReplayData, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(replay.title).font(.headline)
                HStack(spacing: 8) {
                    if let d = replay.startedAt { Text(OTDate.short(d)) }
                    Text("총 \(RaceSummaryView.clock(replay.totalSeconds))")
                    if let c = replay.controlCount { Text("태그 \(replay.punches.count)/\(c)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button { isPlaying.toggle() } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 36))
                }
                .accessibilityLabel(isPlaying ? "일시 정지" : "재생")
                VStack(spacing: 2) {
                    Slider(value: $t, in: 0...max(replay.totalSeconds, 1))
                    HStack {
                        Text(RaceSummaryView.clock(t))
                        Spacer()
                        Text(RaceSummaryView.clock(replay.totalSeconds))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            Picker("재생 속도", selection: $speed) {
                ForEach(Self.speeds, id: \.self) { Text("\(Int($0))×").tag($0) }
            }
            .pickerStyle(.segmented)

            if replay.track.count < 2 {
                Text("경로 점이 부족해 선을 그릴 수 없습니다 (태그 위치만 표시).")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Text("구간 기록").font(.subheadline.bold())
            if replay.punches.isEmpty {
                Text("태그한 컨트롤이 없습니다.").font(.caption).foregroundStyle(.secondary)
            } else if wide {
                VStack(spacing: 4) {
                    ForEach(replay.punches) { p in splitButton(p, index: p.id) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(replay.punches) { p in splitButton(p, index: p.id) }
                    }
                }
            }
        }
    }

    /// 구간 하나 — 누르면 그 태그 시각으로 이동
    private func splitButton(_ p: ReplayData.Punch, index: Int) -> some View {
        let reached = p.elapsed <= t
        return Button {
            isPlaying = false
            t = p.elapsed
        } label: {
            HStack(spacing: 8) {
                Text("\(index + 1). \(p.code)").font(.subheadline.bold())
                if p.forced {
                    Text("테스트").font(.caption2.bold())
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color.orange.opacity(0.8), in: Capsule())
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 4)
                Text("+\(RaceSummaryView.clock(p.split))").font(.subheadline.monospacedDigit())
                Text(RaceSummaryView.clock(p.elapsed)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(reached ? Color(OTColor.neon).opacity(0.28) : Color.secondary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .foregroundStyle(.primary)
    }

    // MARK: - 동작

    private func load() async {
        guard data == nil || replay == nil else { return }
        do {
            if let local = try? manager.loadLocal(courseId) {
                data = local
            } else if let course = manager.allCourses.first(where: { $0.id == courseId }) {
                try await manager.saveOffline(course)
                data = try manager.loadLocal(courseId)
            } else {
                throw OTRunnerError.notSavedOffline
            }
            if let s = race.session(id: sessionId) {
                replay = ReplayData(session: s)
            } else {
                replay = try await RecordsService.replay(sessionId: sessionId)
            }
            #if DEBUG
            // `-OTSmoke replay`: 60% 지점으로 옮겨 지나온 경로·남은 경로를 함께 보여 줌
            if UserDefaults.standard.string(forKey: "OTSmoke") == "replay", let total = replay?.totalSeconds {
                t = total * 0.6
            }
            #endif
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func playLoop() async {
        guard isPlaying, let total = replay?.totalSeconds, total > 0 else { return }
        if t >= total { t = 0 }
        while isPlaying && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            t = min(total, t + 0.05 * speed)
            if t >= total { isPlaying = false }
        }
    }
}
