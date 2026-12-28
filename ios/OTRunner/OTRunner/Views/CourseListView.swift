import SwiftUI

/// 첫 화면: 공개 코스 목록
///
/// 행마다 코스 이름·지역·모드(연습/실전)·제한 시간을 보여 주고,
/// [오프라인 저장] 버튼 또는 「저장됨」 배지를 표시합니다.
///
/// 기기 역할(`DeviceRole`)에 따라 앞에 보이는 기능이 다름
/// - iPad(코스 제작·답사): 행마다 [현장 답사] 버튼과 답사 핀 수
/// - iPhone(선수): 행을 누르면 바로 연습·실전 지도, 답사·순위는 길게 누르기 메뉴
struct CourseListView: View {
    @EnvironmentObject private var manager: OfflineCourseManager
    @EnvironmentObject private var race: RaceSessionManager
    @State private var showSettings = false
    @State private var errorMessage: String?
    @State private var path: [AppRoute] = []
    private let role = DeviceRole.current

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !SupabaseConfig.isConfigured {
                    Section {
                        Label("DB 설정이 없어 서버 코스를 불러올 수 없습니다. 기기에 저장된 코스만 보입니다.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                        Button("DB 설정 열기") { showSettings = true }
                    }
                }
                if !race.pending.isEmpty || race.syncMessage != nil {
                    Section {
                        if !race.pending.isEmpty {
                            Button {
                                Task { await race.syncPending() }
                            } label: {
                                HStack {
                                    Label("미전송 기록 동기화 (\(race.pending.count)건)", systemImage: "arrow.triangle.2.circlepath.icloud")
                                    Spacer()
                                    if race.isSyncing { ProgressView() }
                                }
                            }
                            .disabled(race.isSyncing || !SupabaseConfig.isConfigured)
                        }
                        if let message = race.syncMessage {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("내 기록")
                    }
                }
                if let err = manager.lastError {
                    Section {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section {
                    if manager.allCourses.isEmpty && !manager.isLoading {
                        ContentUnavailableView("코스가 없습니다", systemImage: "map", description: Text("아래로 당겨 새로고침하세요."))
                    }
                    ForEach(manager.allCourses) { course in
                        NavigationLink(value: AppRoute.map(course)) {
                            CourseRow(
                                course: course,
                                role: role,
                                isSaved: manager.isSavedOffline(course.id),
                                isSaving: manager.savingIds.contains(course.id),
                                onSave: { save(course) },
                                onSurvey: { path.append(.survey(course)) }
                            )
                        }
                        .swipeActions {
                            if manager.isSavedOffline(course.id) {
                                Button("저장 삭제", role: .destructive) { manager.deleteOffline(course.id) }
                            }
                            Button("순위") { path.append(.leaderboard(course)) }
                                .tint(.yellow)
                        }
                        .contextMenu {
                            Button { path.append(.map(course)) } label: { Label("코스 지도", systemImage: "map") }
                            Button { path.append(.leaderboard(course)) } label: { Label("순위", systemImage: "trophy") }
                            Button { path.append(.survey(course)) } label: {
                                Label(role == .builder ? "현장 답사" : "현장 답사 (iPad 권장)", systemImage: "mappin.and.ellipse")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(role == .builder ? "공개 코스 · 코스 제작·현장 답사" : "공개 코스")
                        if manager.isLoading { ProgressView().controlSize(.small) }
                    }
                }
            }
            .navigationTitle("OT Runner")
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .map(let course): CourseMapView(course: course)
                case .survey(let course): FieldSurveyView(course: course)
                case .leaderboard(let course): LeaderboardView(course: course)
                case .replay(let courseId, let sessionId): RouteReplayView(courseId: courseId, sessionId: sessionId)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("DB 설정")
                }
            }
            .refreshable {
                race.loadPending()
                await manager.refresh()
            }
            .task {
                race.loadPending()
                await manager.refresh()
                #if DEBUG
                // 시뮬레이터 화면 점검용 (디버그 빌드만)
                // `-OTOpenCourse <코스 id>`로 그 코스 지도를 바로 엶. `-OTScreen survey|leaderboard|replay`를 더하면 그 화면
                if path.isEmpty, let id = UserDefaults.standard.string(forKey: "OTOpenCourse"),
                   let course = manager.allCourses.first(where: { $0.id == id }) {
                    switch UserDefaults.standard.string(forKey: "OTScreen") {
                    case "survey": path = [.survey(course)]
                    case "leaderboard": path = [.leaderboard(course)]
                    case "replay":
                        if let s = race.finishedSessions(courseId: id).first {
                            path = [.leaderboard(course), .replay(courseId: id, sessionId: s.id)]
                        }
                    default: path = [.map(course)]
                    }
                }
                #endif
            }
            .sheet(isPresented: $showSettings) {
                SettingsView { Task { await manager.refresh() } }
            }
            .alert("저장 실패", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save(_ course: OTCourse) {
        Task {
            do {
                try await manager.saveOffline(course)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// 코스 한 줄
private struct CourseRow: View {
    let course: OTCourse
    let role: DeviceRole
    let isSaved: Bool
    let isSaving: Bool
    let onSave: () -> Void
    let onSurvey: () -> Void

    /// 이 코스 지도 버전의 답사 핀 (전체, 미전송)
    private var surveyCounts: (total: Int, pending: Int) {
        FieldSurveyManager.counts(versionId: course.resolvedVersionId ?? "course-\(course.id)")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(course.name).font(.headline)
                HStack(spacing: 8) {
                    ModeBadge(mode: course.mode)
                    if let region = course.displayRegion {
                        Label(region, systemImage: "mappin.and.ellipse")
                    }
                    if let limit = course.timeLimitMinutes, limit > 0 {
                        Label("제한 \(limit)분", systemImage: "timer")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let map = course.map {
                    Text("\(map.name) · \(course.version?.label ?? "버전 미정")")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if role == .builder, surveyCounts.total > 0 {
                    Label("답사 핀 \(surveyCounts.total)개 · 미전송 \(surveyCounts.pending)개", systemImage: "mappin.and.ellipse")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if role == .builder {
                Button(action: onSurvey) {
                    Label("현장 답사", systemImage: "mappin.and.ellipse")
                        .font(.caption.bold())
                }
                // List 행 전체 탭(지도 열기)과 겹치지 않게 버튼만 따로 눌리도록
                .buttonStyle(.bordered)
                .tint(.orange)
            }
            if isSaved {
                Label("저장됨", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            } else if isSaving {
                ProgressView()
            } else {
                Button(action: onSave) {
                    Label("오프라인 저장", systemImage: "arrow.down.circle")
                        .font(.caption.bold())
                }
                // List 행 전체 탭(지도 열기)과 겹치지 않게 버튼만 따로 눌리도록
                .buttonStyle(.borderless)
                .disabled(!SupabaseConfig.isConfigured)
            }
        }
        .padding(.vertical, 4)
    }
}

/// 연습/실전 배지
struct ModeBadge: View {
    let mode: CourseMode

    var body: some View {
        Text(mode.label)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(mode == .race ? Color.red.opacity(0.85) : Color.blue.opacity(0.85), in: Capsule())
            .foregroundStyle(.white)
    }
}
