import CoreLocation
import Foundation
import Supabase

// MARK: - 순위표 한 줄

struct LeaderboardEntry: Identifiable, Hashable {
    var id: String { sessionId }
    var sessionId: String
    var rank: Int
    var nickname: String
    var score: Double?
    var totalSeconds: Double?
    var finishedAt: Date?
    var punchCount: Int?
    var controlCount: Int?

    /// `get_course_leaderboard` 한 행. 칸 이름이 조금 달라도 읽도록 후보를 차례로 봄
    ///
    /// 행에 `result`(save_race_result 의 p_result) 칸이 있으면 빠진 값을 거기서 채움
    init?(row: DBRow) {
        var r = row
        if let inner = (row["result"] ?? row["p_result"])?.objectValue {
            for (k, v) in inner where r[k] == nil { r[k] = v }
        }
        guard let sid = r.pick(["session_id", "race_session_id", "id"]) else { return nil }
        sessionId = sid
        rank = r.pickDouble(["rank", "position", "place"]).map { Int($0) } ?? 0
        nickname = r.pick(["nickname", "runner_name", "display_name", "user_name", "name"]) ?? "이름 없음"
        score = r.pickDouble(["score", "total_score", "points"])
        totalSeconds = r.pickDouble(["total_seconds", "elapsed_seconds", "time_seconds", "duration_seconds"])
        finishedAt = OTDate.parse(r.pick(["finished_at", "recorded_at", "created_at"]))
        if let n = r.pickDouble(["punch_count", "tag_count", "punches_count"]) {
            punchCount = Int(n)
        } else if case .array(let punches)? = r["punches"] {
            punchCount = punches.count
        }
        controlCount = r.pickDouble(["control_count", "controls_count"]).map { Int($0) }
    }

    /// 이 기기 기록으로 만든 줄 (서버에 못 붙을 때)
    init(session s: RaceSession, score: Double?) {
        sessionId = s.id
        rank = 0
        nickname = s.nickname ?? "나"
        self.score = score
        totalSeconds = s.totalSeconds
        finishedAt = s.finishedAt
        punchCount = s.punches.count
        controlCount = s.controlCount
    }

    /// 순위가 없으면 점수 많은 순 → 태그 많은 순 → 시간 짧은 순으로 매김
    static func ranked(_ entries: [LeaderboardEntry]) -> [LeaderboardEntry] {
        if !entries.isEmpty, entries.allSatisfy({ $0.rank > 0 }) {
            return entries.sorted { $0.rank < $1.rank }
        }
        let sorted = entries.sorted { a, b in
            if (a.score ?? 0) != (b.score ?? 0) { return (a.score ?? 0) > (b.score ?? 0) }
            if (a.punchCount ?? 0) != (b.punchCount ?? 0) { return (a.punchCount ?? 0) > (b.punchCount ?? 0) }
            return (a.totalSeconds ?? .infinity) < (b.totalSeconds ?? .infinity)
        }
        return sorted.enumerated().map { i, e in
            var e = e
            e.rank = i + 1
            return e
        }
    }
}

// MARK: - 경로 복기 자료

/// 경로 복기에 쓰는 기록 (기기 세션 파일 또는 `get_session_replay` 결과)
struct ReplayData {
    struct Point: Equatable {
        var longitude: Double
        var latitude: Double
        /// 출발 후 경과 초
        var t: Double
    }

    struct Punch: Identifiable, Equatable {
        let id: Int
        var controlId: String
        var code: String
        /// 출발 후 경과 초
        var elapsed: Double
        var split: Double
        var latitude: Double?
        var longitude: Double?
        var forced: Bool
    }

    var sessionId: String
    var courseId: String?
    var title: String
    var startedAt: Date?
    var totalSeconds: Double
    var track: [Point]
    var punches: [Punch]
    var controlCount: Int?

    init(session s: RaceSession) {
        let punches = s.punches.enumerated().map { i, p in
            Punch(id: i, controlId: p.controlId, code: p.code, elapsed: p.punchedAt.timeIntervalSince(s.startedAt),
                  split: p.splitSeconds, latitude: p.latitude, longitude: p.longitude, forced: p.forced)
        }
        self.init(sessionId: s.id, courseId: s.courseId, title: s.nickname ?? "내 기록", startedAt: s.startedAt,
                  totalSeconds: s.totalSeconds, rawTrack: s.track, punches: punches, controlCount: s.controlCount)
    }

    /// 서버 응답(JSON)에서 읽기 — `save_race_result`의 p_result 형식 또는 그것을 담은 행
    init?(json: JSONValue) {
        guard var o = JSONUnwrap.object(json) else { return nil }
        for key in ["result", "p_result", "session", "replay", "data"] {
            if let inner = o[key].flatMap(JSONUnwrap.object), inner["track"] != nil || inner["punches"] != nil {
                var merged = inner
                for (k, v) in o where merged[k] == nil && k != key { merged[k] = v }
                o = merged
                break
            }
        }
        guard let sid = o.pick(["session_id", "id"]) else { return nil }
        let startedAt = OTDate.parse(o.pick(["started_at"]))

        var punches: [Punch] = []
        if case .array(let rows)? = o["punches"] {
            var cumulative = 0.0
            for (i, row) in rows.enumerated() {
                guard let p = row.objectValue else { continue }
                let split = p.pickDouble(["split_seconds", "split"]) ?? 0
                cumulative += split
                var elapsed = p.pickDouble(["elapsed_seconds", "elapsed"]) ?? cumulative
                if let at = OTDate.parse(p.pick(["punched_at"])), let startedAt {
                    elapsed = at.timeIntervalSince(startedAt)
                }
                punches.append(Punch(
                    id: i,
                    controlId: p.pick(["control_id", "id"]) ?? "control-\(i)",
                    code: p.pick(["code", "control_code"]) ?? "\(i + 1)",
                    elapsed: elapsed, split: split,
                    latitude: p.pickDouble(["latitude", "lat"]), longitude: p.pickDouble(["longitude", "lon", "lng"]),
                    forced: p.pickBool(["forced"]) ?? false
                ))
            }
        }

        self.init(
            sessionId: sid,
            courseId: o.pick(["course_id"]),
            title: o.pick(["nickname", "runner_name", "display_name"]) ?? "기록",
            startedAt: startedAt,
            totalSeconds: o.pickDouble(["total_seconds", "elapsed_seconds"]),
            rawTrack: JSONUnwrap.track(o["track"] ?? o["track_geojson"]),
            punches: punches,
            controlCount: o.pickDouble(["control_count"]).map { Int($0) }
        )
    }

    /// 경로 점에 경과 초(넷째 칸)가 없으면 총 시간을 점 개수로 고르게 나눠 붙임
    private init(sessionId: String, courseId: String?, title: String, startedAt: Date?, totalSeconds: Double?,
                 rawTrack: [[Double]], punches: [Punch], controlCount: Int?) {
        let valid = rawTrack.filter { $0.count >= 2 }
        let hasTimes = !valid.isEmpty && valid.allSatisfy { $0.count >= 4 }
        let lastPunch = punches.map(\.elapsed).max() ?? 0
        let total = max(totalSeconds ?? 0, lastPunch, hasTimes ? (valid.last?[3] ?? 0) : 0)
        let n = valid.count
        let points = valid.enumerated().map { i, p in
            Point(longitude: p[0], latitude: p[1],
                  t: hasTimes ? p[3] : (n > 1 ? total * Double(i) / Double(n - 1) : 0))
        }
        self.sessionId = sessionId
        self.courseId = courseId
        self.title = title
        self.startedAt = startedAt
        self.totalSeconds = total
        track = points.sorted { $0.t < $1.t }
        self.punches = punches.sorted { $0.elapsed < $1.elapsed }
        self.controlCount = controlCount
    }

    /// 재생 시각 t 의 위치 (앞뒤 점 사이를 시간 비율로 이음)
    func position(at t: Double) -> [Double]? {
        guard let first = track.first else { return nil }
        if t <= first.t { return [first.longitude, first.latitude] }
        guard let j = track.firstIndex(where: { $0.t >= t }) else {
            return track.last.map { [$0.longitude, $0.latitude] }
        }
        let a = track[j - 1], b = track[j]
        let f = b.t > a.t ? (t - a.t) / (b.t - a.t) : 1
        return [a.longitude + (b.longitude - a.longitude) * f, a.latitude + (b.latitude - a.latitude) * f]
    }

    /// 재생 시각 t 까지 지나온 경로
    func played(upTo t: Double) -> [[Double]] {
        var line = track.prefix { $0.t <= t }.map { [$0.longitude, $0.latitude] }
        if let p = position(at: t), line.last != p { line.append(p) }
        return line
    }
}

// MARK: - 서버 조회

enum RecordsService {
    /// `get_course_leaderboard { p_course_id }` → 순위 순서대로
    static func leaderboard(courseId: String) async throws -> [LeaderboardEntry] {
        let sb = try SupabaseManager.shared.requireClient()
        let response = try await sb.rpc("get_course_leaderboard", params: ["p_course_id": courseId]).execute()
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: response.data) else { return [] }
        let rows = JSONUnwrap.rows(value, listKeys: ["rows", "leaderboard", "entries", "data"])
        return LeaderboardEntry.ranked(rows.compactMap(LeaderboardEntry.init(row:)))
    }

    /// `get_session_replay { p_session_id }` → 경로·태그
    static func replay(sessionId: String) async throws -> ReplayData {
        let sb = try SupabaseManager.shared.requireClient()
        let response = try await sb.rpc("get_session_replay", params: ["p_session_id": sessionId]).execute()
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: response.data),
              let replay = ReplayData(json: value) else {
            throw OTRunnerError.server("get_session_replay 응답에서 경로를 읽지 못했습니다.")
        }
        return replay
    }
}

// MARK: - JSON 풀기 도우미

enum JSONUnwrap {
    /// JSON 이 문자열로 한 번 더 감싸져 있으면 풂
    static func parsed(_ v: JSONValue) -> JSONValue {
        if case .string(let s) = v, let d = s.data(using: .utf8), let inner = try? JSONDecoder().decode(JSONValue.self, from: d) {
            return inner
        }
        return v
    }

    /// 객체 하나 — 한 행 배열이나, 함수 이름 한 칸으로 감싼 행 `[{ "get_x": {...} }]`도 풂
    static func object(_ v: JSONValue) -> [String: JSONValue]? {
        let v = parsed(v)
        if case .array(let a) = v, a.count == 1 { return object(a[0]) }
        guard let o = v.objectValue else { return nil }
        if o.count == 1, let only = o.values.first, let inner = parsed(only).objectValue { return inner }
        return o
    }

    /// 행 목록 — 배열 그대로, `{ rows: [...] }` 처럼 감싼 것, 함수 이름 한 칸으로 감싼 것
    static func rows(_ v: JSONValue, listKeys: [String]) -> [DBRow] {
        let v = parsed(v)
        if case .array(let a) = v {
            if a.count == 1, let only = a[0].objectValue, only.count == 1, let inner = only.values.first {
                if case .array = parsed(inner) { return rows(inner, listKeys: listKeys) }
            }
            return a.compactMap { parsed($0).objectValue }
        }
        if let o = v.objectValue {
            for k in listKeys {
                if let inner = o[k], case .array = parsed(inner) { return rows(inner, listKeys: listKeys) }
            }
        }
        return []
    }

    /// 경로: `[[경도, 위도, 고도?, 경과초?], ...]` 또는 GeoJSON LineString
    static func track(_ v: JSONValue?) -> [[Double]] {
        guard let v = v.map(parsed) else { return [] }
        var raw: [JSONValue] = []
        if case .array(let a) = v {
            raw = a
        } else if let o = v.objectValue, case .array(let a)? = o["coordinates"] {
            raw = a
        }
        return raw.compactMap { p in
            guard case .array(let nums) = p else { return nil }
            let d = nums.compactMap(\.doubleValue)
            return d.count >= 2 ? d : nil
        }
    }
}

enum OTDate {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    /// 순위표·복기용 짧은 날짜 (기기 언어가 영어여도 한국어로: 「12월 19일 오후 2:04」)
    static func short(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "ko_KR")))
    }

    /// ISO8601 (소수 초 있어도 됨, Postgres 의 `2026-12-19 06:28:28+00` 형식도 받음)
    static func parse(_ s: String?) -> Date? {
        guard var s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: " ", with: "T")
        if s.hasSuffix("+00") { s += ":00" }
        return withFraction.date(from: s) ?? plain.date(from: s)
    }
}
