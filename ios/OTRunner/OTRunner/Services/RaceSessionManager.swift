import CryptoKit
import Foundation
import Supabase
import UIKit

// MARK: - 기록 모델

/// 컨트롤 하나를 태그한 기록
struct RacePunch: Codable, Hashable {
    var controlId: String
    var code: String
    var seqOrder: Int
    var punchedAt: Date
    /// 앞 컨트롤(또는 출발)부터 걸린 시간(초)
    var splitSeconds: Double
    /// 태그할 때의 보정 위치
    var latitude: Double?
    var longitude: Double?
    /// 태그할 때의 GPS 오차(m)
    var accuracyM: Double?
    /// 태그할 때 컨트롤까지 거리(m)
    var distanceM: Double?
    /// [테스트: 2m 강제 근접]으로 태그했는지
    var forced: Bool

    enum CodingKeys: String, CodingKey {
        case controlId = "control_id", code, seqOrder = "seq_order", punchedAt = "punched_at"
        case splitSeconds = "split_seconds", latitude, longitude, accuracyM = "accuracy_m"
        case distanceM = "distance_m", forced
    }
}

/// 한 번의 코스 기록 (Documents/sessions/{id}.json)
struct RaceSession: Codable, Hashable, Identifiable {
    var id: String
    var courseId: String
    var courseName: String
    var mode: CourseMode
    var startedAt: Date
    var finishedAt: Date?
    var controlCount: Int
    var punches: [RacePunch]
    /// 경로 [경도, 위도, 고도, 출발 후 경과 초] 목록 (예전 기록은 경과 초 없이 3칸)
    var track: [[Double]]
    var totalSeconds: Double?
    /// 무결성 확인용 SHA256 (완주·종료 시 계산)
    var signatureHash: String?
    /// 서버 전송 성공 시각. nil 이면 미전송
    var syncedAt: Date?
    var appVersion: String
    var deviceModel: String
    /// 순위표에 보일 이름 ([DB 설정]의 닉네임, 없으면 nil)
    var nickname: String?

    var isFinished: Bool { finishedAt != nil }
    var isComplete: Bool { punches.count >= controlCount && controlCount > 0 }

    enum CodingKeys: String, CodingKey {
        case id, courseId = "course_id", courseName = "course_name", mode
        case startedAt = "started_at", finishedAt = "finished_at", controlCount = "control_count"
        case punches, track, totalSeconds = "total_seconds", signatureHash = "signature_hash"
        case syncedAt = "synced_at", appVersion = "app_version", deviceModel = "device_model", nickname
    }

    /// 서명에 쓰는 정해진 문자열 (서버에서 같은 규칙으로 다시 계산해 비교할 수 있음)
    ///
    /// `v1|세션id|코스id|모드|시작|종료|컨트롤수` 뒤에
    /// 태그마다 `|P:컨트롤id,순서,시각,위도,경도,강제(0/1)`, 경로마다 `|T:경도,위도,고도`
    /// (시각은 ISO8601 초 단위 UTC, 좌표는 소수 6자리, 고도는 소수 1자리)
    var canonicalString: String {
        let iso = RaceSession.isoFormatter
        var parts = [
            "v1", id, courseId, mode.rawValue,
            iso.string(from: startedAt),
            finishedAt.map { iso.string(from: $0) } ?? "",
            String(controlCount),
        ]
        for p in punches {
            parts.append(String(
                format: "P:%@,%d,%@,%.6f,%.6f,%d",
                p.controlId, p.seqOrder, iso.string(from: p.punchedAt),
                p.latitude ?? 0, p.longitude ?? 0, p.forced ? 1 : 0
            ))
        }
        for t in track where t.count >= 2 {
            parts.append(String(format: "T:%.6f,%.6f,%.1f", t[0], t[1], t.count > 2 ? t[2] : 0))
        }
        return parts.joined(separator: "|")
    }

    func computeSignature() -> String {
        let digest = SHA256.hash(data: Data(canonicalString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()
}

/// `save_race_result` RPC 인자
private struct SaveRaceResultParams: Encodable, Sendable {
    let p_session_id: String
    let p_course_id: String
    let p_signature_hash: String
    let p_result: RaceSession
}

// MARK: - 기록 관리

/// 코스 기록 시작·태그·완주·저장·서버 전송
///
/// - 기록은 태그할 때마다, 그리고 경로 20점마다 `Documents/sessions/{id}.json`에 저장 (앱이 꺼져도 남음)
/// - 완주(또는 [기록 종료]) 때 서명(SHA256)을 계산하고 `save_race_result` RPC로 전송
/// - 전송 실패·오프라인이면 「미전송」으로 남고, 코스 목록의 [미전송 기록 동기화]로 다시 보냄
@MainActor
final class RaceSessionManager: ObservableObject {
    static let shared = RaceSessionManager()

    /// 지금 진행 중인 기록
    @Published private(set) var active: RaceSession?
    /// 마지막으로 끝난 기록 (완주 요약 화면용)
    @Published private(set) var lastFinished: RaceSession?
    /// 끝났지만 서버에 못 보낸 기록
    @Published private(set) var pending: [RaceSession] = []
    @Published private(set) var isSyncing = false
    @Published var syncMessage: String?

    private let fm = FileManager.default
    private var unsavedTrackPoints = 0

    private init() {
        loadPending()
        resumeUnfinished()
    }

    /// 앱이 기록 중에 꺼졌으면 가장 최근의 끝나지 않은 기록을 이어서 진행
    private func resumeUnfinished() {
        active = allSessions()
            .filter { !$0.isFinished }
            .max { $0.startedAt < $1.startedAt }
    }

    // MARK: 기록 진행

    /// 새 기록 시작. 다른 기록이 진행 중이면 먼저 [기록 종료] 처리
    func start(course: OTCourse, controlCount: Int) {
        if active != nil { _ = finish() }
        active = RaceSession(
            id: UUID().uuidString.lowercased(),
            courseId: course.id,
            courseName: course.name,
            mode: course.mode,
            startedAt: Self.nowRounded(),
            finishedAt: nil,
            controlCount: controlCount,
            punches: [],
            track: [],
            totalSeconds: nil,
            signatureHash: nil,
            syncedAt: nil,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            deviceModel: UIDevice.current.model,
            nickname: RunnerProfile.nickname
        )
        unsavedTrackPoints = 0
        saveActive()
    }

    /// 경로 한 점 [경도, 위도, 고도] 추가 — 경로 복기용으로 출발 후 경과 초를 넷째 칸에 붙임
    func appendTrack(_ point: [Double]) {
        guard let s = active, !s.isFinished else { return }
        let elapsed = (Date().timeIntervalSince(s.startedAt) * 10).rounded() / 10
        active?.track.append(Array(point.prefix(3)) + [elapsed])
        unsavedTrackPoints += 1
        if unsavedTrackPoints >= 20 { saveActive() }
    }

    /// 컨트롤 태그 기록. 이미 태그한 컨트롤이면 무시
    func recordPunch(control: OTControl, location: CLLocationSnapshot?, distance: Double?, forced: Bool) {
        guard var s = active, !s.punches.contains(where: { $0.controlId == control.id }) else { return }
        let now = Self.nowRounded()
        let previous = s.punches.last?.punchedAt ?? s.startedAt
        s.punches.append(RacePunch(
            controlId: control.id,
            code: control.code,
            seqOrder: control.seqOrder,
            punchedAt: now,
            splitSeconds: now.timeIntervalSince(previous),
            latitude: location?.latitude,
            longitude: location?.longitude,
            accuracyM: location?.accuracy,
            distanceM: distance,
            forced: forced
        ))
        active = s
        saveActive()
    }

    /// 완주 또는 [기록 종료]. 서명 계산 → 저장 → (가능하면) 서버 전송
    @discardableResult
    func finish() -> RaceSession? {
        guard var s = active else { return nil }
        let end = Self.nowRounded()
        s.finishedAt = end
        s.totalSeconds = end.timeIntervalSince(s.startedAt)
        s.signatureHash = s.computeSignature()
        active = nil
        lastFinished = s
        write(s)
        loadPending()
        Task { await upload(s) }
        return s
    }

    // MARK: 서버 전송

    /// 미전송 기록 모두 다시 보내기
    func syncPending() async {
        guard SupabaseConfig.isConfigured else {
            syncMessage = OTRunnerError.notConfigured.localizedDescription
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        var ok = 0, failed = 0
        for s in pending {
            if await upload(s) { ok += 1 } else { failed += 1 }
        }
        syncMessage = failed == 0 ? "\(ok)건 전송 완료" : "\(ok)건 전송, \(failed)건 실패 — 잠시 후 다시 시도하세요."
    }

    /// 기록 하나를 `save_race_result` RPC로 전송. 성공하면 syncedAt 을 적어 저장
    @discardableResult
    func upload(_ session: RaceSession) async -> Bool {
        guard session.isFinished, session.syncedAt == nil,
              let sb = SupabaseManager.shared.client else { return false }
        let params = SaveRaceResultParams(
            p_session_id: session.id,
            p_course_id: session.courseId,
            p_signature_hash: session.signatureHash ?? session.computeSignature(),
            p_result: session
        )
        do {
            try await sb.rpc("save_race_result", params: params).execute()
        } catch {
            return false
        }
        var synced = session
        synced.syncedAt = Date()
        write(synced)
        if lastFinished?.id == synced.id { lastFinished = synced }
        loadPending()
        return true
    }

    // MARK: 파일

    /// Documents/sessions 에서 끝났지만 미전송인 기록을 읽음
    func loadPending() {
        pending = allSessions()
            .filter { $0.isFinished && $0.syncedAt == nil }
            .sorted { $0.startedAt > $1.startedAt }
    }

    /// 이 기기에 있는 끝난 기록 (최근 것 먼저)
    func finishedSessions(courseId: String) -> [RaceSession] {
        allSessions()
            .filter { $0.courseId == courseId && $0.isFinished }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func session(id: String) -> RaceSession? {
        if active?.id == id { return active }
        if lastFinished?.id == id { return lastFinished }
        return allSessions().first { $0.id == id }
    }

    /// 순위표에서 「내 기록」을 찾는 데 쓰는 이 기기 기록 id
    func localSessionIds() -> Set<String> {
        Set(allSessions().map(\.id))
    }

    private func allSessions() -> [RaceSession] {
        guard let dir = try? sessionsDirectory(),
              let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? Self.decoder.decode(RaceSession.self, from: Data(contentsOf: $0)) }
    }

    private func saveActive() {
        guard let s = active else { return }
        write(s)
        unsavedTrackPoints = 0
    }

    private func write(_ s: RaceSession) {
        guard let dir = try? sessionsDirectory(), let data = try? Self.encoder.encode(s) else { return }
        try? data.write(to: dir.appendingPathComponent("\(s.id).json"), options: .atomic)
    }

    private func sessionsDirectory() throws -> URL {
        let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = docs.appendingPathComponent("sessions", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 서명 문자열과 저장 파일의 시각이 똑같도록 초 단위로 자름
    private static func nowRounded() -> Date {
        Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// 태그 순간의 위치 (CLLocation 대신 값만 담음)
struct CLLocationSnapshot: Hashable {
    var latitude: Double
    var longitude: Double
    var accuracy: Double
}

/// 선수 프로필 (기기에만 저장)
enum RunnerProfile {
    static let nicknameKey = "[OT_Manager]_runner_nickname"

    static var nickname: String? {
        get {
            let v = UserDefaults.standard.string(forKey: nicknameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? nil : v
        }
        set { UserDefaults.standard.set(newValue, forKey: nicknameKey) }
    }
}
