import SwiftUI

/// 코스 순위표 — `get_course_leaderboard`
///
/// - 1~3위는 금·은·동 배지로 강조, 이 기기에서 뛴 기록(내 기록)은 바탕색으로 표시
/// - 줄을 누르면 경로 복기
/// - DB 설정이 없거나 서버 조회가 실패하면 이 기기 기록만 보여 줌
struct LeaderboardView: View {
    let course: OTCourse

    @EnvironmentObject private var manager: OfflineCourseManager
    @EnvironmentObject private var race: RaceSessionManager
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var entries: [LeaderboardEntry] = []
    @State private var isLocalOnly = false
    @State private var notice: String?
    @State private var isLoading = false
    @State private var mySessionIds: Set<String> = []

    private var isWide: Bool { sizeClass == .regular }

    var body: some View {
        List {
            Section {
                if entries.isEmpty && !isLoading {
                    ContentUnavailableView("아직 기록이 없습니다", systemImage: "trophy", description: Text("코스를 완주하면 여기에 보입니다."))
                }
                if isWide && !entries.isEmpty { headerRow }
                ForEach(entries) { e in
                    NavigationLink(value: AppRoute.replay(courseId: course.id, sessionId: e.sessionId)) {
                        LeaderboardRow(entry: e, isMine: mySessionIds.contains(e.sessionId), isWide: isWide)
                    }
                    .listRowBackground(mySessionIds.contains(e.sessionId) ? Color.accentColor.opacity(0.14) : nil)
                }
            } header: {
                HStack {
                    Text(isLocalOnly ? "이 기기 기록" : "서버 순위")
                    if isLoading { ProgressView().controlSize(.small) }
                }
            } footer: {
                if let notice { Text(notice) }
            }
        }
        .navigationTitle("순위 · \(course.name)")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Text("순위").frame(width: 44)
            Text("닉네임").frame(maxWidth: .infinity, alignment: .leading)
            Text("점수").frame(width: 70, alignment: .trailing)
            Text("시간").frame(width: 90, alignment: .trailing)
            Text("일시").frame(width: 150, alignment: .trailing)
            Spacer().frame(width: 14)
        }
        .font(.caption.bold())
        .foregroundStyle(.secondary)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        mySessionIds = race.localSessionIds()
        if SupabaseConfig.isConfigured {
            do {
                entries = try await RecordsService.leaderboard(courseId: course.id)
                isLocalOnly = false
                notice = nil
                return
            } catch {
                notice = "서버 순위를 불러오지 못해 이 기기 기록만 보여 줍니다. (\(error.localizedDescription))"
            }
        } else {
            notice = "DB 설정이 없어 이 기기 기록만 보여 줍니다."
        }
        isLocalOnly = true
        entries = localEntries()
    }

    /// 이 기기의 끝난 기록 → 순위표 줄 (점수는 저장된 코스의 컨트롤 점수 합)
    private func localEntries() -> [LeaderboardEntry] {
        let controls = (try? manager.loadLocal(course.id))?.controls ?? []
        let scoreById = Dictionary(controls.map { ($0.id, $0.score) }, uniquingKeysWith: { a, _ in a })
        let hasScores = scoreById.values.contains { $0 > 0 }
        return LeaderboardEntry.ranked(race.finishedSessions(courseId: course.id).map { s in
            let score = hasScores ? s.punches.reduce(0) { $0 + (scoreById[$1.controlId] ?? 0) } : nil
            return LeaderboardEntry(session: s, score: score)
        })
    }
}

private struct LeaderboardRow: View {
    let entry: LeaderboardEntry
    let isMine: Bool
    let isWide: Bool

    private var isPodium: Bool { (1...3).contains(entry.rank) }

    var body: some View {
        if isWide {
            HStack(spacing: 12) {
                RankBadge(rank: entry.rank).frame(width: 44)
                nameView.frame(maxWidth: .infinity, alignment: .leading)
                Text(scoreText).frame(width: 70, alignment: .trailing)
                timeView.frame(width: 90, alignment: .trailing)
                Text(dateText).font(.caption).foregroundStyle(.secondary).frame(width: 150, alignment: .trailing)
            }
            .font(isPodium ? .body.bold() : .body)
            .padding(.vertical, isPodium ? 6 : 2)
        } else {
            HStack(spacing: 12) {
                RankBadge(rank: entry.rank)
                VStack(alignment: .leading, spacing: 3) {
                    nameView
                    Text(dateText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    timeView.font(isPodium ? .title3.bold() : .body.bold())
                    Text("점수 \(scoreText)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, isPodium ? 6 : 2)
        }
    }

    private var nameView: some View {
        HStack(spacing: 6) {
            Text(entry.nickname).lineLimit(1)
            if isMine {
                Text("나")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
    }

    private var timeView: some View {
        HStack(spacing: 4) {
            if let p = entry.punchCount, let c = entry.controlCount, c > 0, p < c {
                Text("\(p)/\(c)").font(.caption2).foregroundStyle(.orange)
            }
            Text(entry.totalSeconds.map(RaceSummaryView.clock) ?? "—").monospacedDigit()
        }
    }

    private var scoreText: String {
        guard let s = entry.score else { return "—" }
        return s.rounded() == s ? String(Int(s)) : String(format: "%.1f", s)
    }

    private var dateText: String {
        entry.finishedAt.map(OTDate.short) ?? "—"
    }
}

/// 1~3위 금·은·동 원, 나머지는 숫자만
private struct RankBadge: View {
    let rank: Int

    private var color: Color? {
        switch rank {
        case 1: return Color(red: 1.0, green: 0.78, blue: 0.0)
        case 2: return Color(red: 0.75, green: 0.78, blue: 0.82)
        case 3: return Color(red: 0.80, green: 0.50, blue: 0.20)
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            if let color {
                Circle().fill(color).frame(width: 34, height: 34)
                Text("\(rank)").font(.headline.bold()).foregroundStyle(.white)
            } else {
                Text("\(rank)").font(.body.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityLabel("\(rank)위")
    }
}
