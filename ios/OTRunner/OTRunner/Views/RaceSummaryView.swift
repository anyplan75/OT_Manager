import SwiftUI

/// 완주(또는 기록 종료) 요약: 총 시간, 컨트롤별 구간 기록, 서명, 전송 상태
struct RaceSummaryView: View {
    let sessionId: String

    @EnvironmentObject private var race: RaceSessionManager
    @Environment(\.dismiss) private var dismiss

    /// 전송 성공 시 syncedAt 이 바뀌므로 매번 최신 값을 봄
    private var session: RaceSession? {
        if race.lastFinished?.id == sessionId { return race.lastFinished }
        return race.pending.first { $0.id == sessionId }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let s = session {
                    List {
                        Section {
                            LabeledContent("코스", value: s.courseName)
                            LabeledContent("모드", value: s.mode.label)
                            LabeledContent("총 시간", value: RaceSummaryView.clock(s.totalSeconds ?? 0))
                            LabeledContent("태그", value: "\(s.punches.count) / \(s.controlCount)")
                            LabeledContent("경로 점", value: "\(s.track.count)개")
                        } header: {
                            Text(s.isComplete ? "완주했습니다!" : "기록 종료 (미완주)")
                                .font(.headline)
                        }

                        Section("구간 기록") {
                            if s.punches.isEmpty {
                                Text("태그한 컨트롤이 없습니다.").foregroundStyle(.secondary)
                            }
                            ForEach(Array(s.punches.enumerated()), id: \.offset) { i, p in
                                HStack {
                                    Text("\(i + 1). \(p.code)").font(.body.bold())
                                    if p.forced {
                                        Text("테스트").font(.caption2.bold())
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.8), in: Capsule())
                                    }
                                    Spacer()
                                    Text("+\(RaceSummaryView.clock(p.splitSeconds))")
                                        .font(.body.monospacedDigit())
                                    Text(RaceSummaryView.clock(p.punchedAt.timeIntervalSince(s.startedAt)))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 64, alignment: .trailing)
                                }
                            }
                        }

                        Section {
                            NavigationLink {
                                RouteReplayView(courseId: s.courseId, sessionId: s.id)
                            } label: {
                                Label("경로 복기", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            }
                        }

                        Section("서버 전송") {
                            if s.syncedAt != nil {
                                Label("전송 완료", systemImage: "checkmark.icloud.fill").foregroundStyle(.green)
                            } else {
                                Label("미전송 — 코스 목록의 [미전송 기록 동기화]로 다시 보낼 수 있습니다.",
                                      systemImage: "icloud.slash")
                                    .foregroundStyle(.orange)
                            }
                            if let hash = s.signatureHash {
                                LabeledContent("서명(SHA256)") {
                                    Text(hash.prefix(16) + "…").font(.caption.monospaced())
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("기록을 찾을 수 없습니다", systemImage: "questionmark.circle")
                }
            }
            .navigationTitle("기록 요약")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }
                }
            }
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }
}
