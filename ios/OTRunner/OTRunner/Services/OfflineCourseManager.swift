import Foundation
import Supabase

/// 코스 목록 불러오기 + 오프라인 저장·읽기
///
/// 기기 저장 위치: `Documents/courses/{코스 id}/`
/// - `course.json`   : 코스·지도·버전 정보 (OfflineCourseManifest)
/// - `features.json` : `get_version_geojson` 결과 (등고선·지형지물)
/// - `controls.json` : `get_course_controls_geojson` 결과 (컨트롤 Point)
@MainActor
final class OfflineCourseManager: ObservableObject {
    static let shared = OfflineCourseManager()

    /// 서버에서 받은 공개 코스
    @Published private(set) var remoteCourses: [OTCourse] = []
    /// 기기에 저장된 코스 (키: 코스 id)
    @Published private(set) var offlineCourses: [String: OfflineCourseManifest] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var savingIds: Set<String> = []
    @Published var lastError: String?

    private let fm = FileManager.default

    private init() {
        scanOffline()
    }

    // MARK: - 목록

    /// 화면에 보여 줄 코스: 서버 목록 + 서버에 없는(오프라인 전용) 저장 코스
    var allCourses: [OTCourse] {
        let remoteIds = Set(remoteCourses.map(\.id))
        let offlineOnly = offlineCourses.values
            .map(\.course)
            .filter { !remoteIds.contains($0.id) }
            .sorted { $0.name < $1.name }
        return remoteCourses + offlineOnly
    }

    func isSavedOffline(_ courseId: String) -> Bool { offlineCourses[courseId] != nil }

    /// 기기 저장 목록 갱신 + (접속 정보가 있으면) 서버 공개 코스 불러오기
    func refresh() async {
        scanOffline()
        guard SupabaseConfig.isConfigured else {
            remoteCourses = []
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            remoteCourses = try await fetchPublicCourses()
            lastError = nil
        } catch {
            lastError = "코스 목록을 불러오지 못했습니다: \(error.localizedDescription)"
        }
    }

    // MARK: - 서버 조회

    /// 공개 코스 + 지도·버전 조인
    ///
    /// 실제 스키마가 조금 달라도 동작하도록 후보 쿼리를 차례로 시도합니다 (웹 otDb.ts 와 같은 방식).
    /// 1. `courses` + embed `maps(*)`, `map_versions(*)` , `is_public = true`
    /// 2. embed 없이 `is_public = true` (외래키가 없거나 이름이 다를 때)
    /// 3. `is_public` 칸이 없으면 RLS 가 허용하는 전체 코스
    func fetchPublicCourses() async throws -> [OTCourse] {
        let sb = try SupabaseManager.shared.requireClient()
        let attempts: [(select: String, publicOnly: Bool)] = [
            ("*, maps(*), map_versions(*)", true),
            ("*", true),
            ("*, maps(*), map_versions(*)", false),
            ("*", false),
        ]
        var rows: [DBRow]?
        var lastError: Error?
        for a in attempts {
            do {
                let response: PostgrestResponse<Void>
                if a.publicOnly {
                    response = try await sb.from("courses").select(a.select).eq("is_public", value: true).execute()
                } else {
                    response = try await sb.from("courses").select(a.select).execute()
                }
                rows = try JSONDecoder().decode([DBRow].self, from: response.data)
                break
            } catch {
                lastError = error
            }
        }
        guard let rows else { throw lastError ?? OTRunnerError.server("courses 조회 실패") }

        var courses = rows.compactMap(OTCourse.init(row:))
        try await fillMissingJoins(&courses, sb: sb)
        return courses.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// embed 로 못 받은 지도·버전을 따로 조회해 채움
    private func fillMissingJoins(_ courses: inout [OTCourse], sb: SupabaseClient) async throws {
        let mapIds = Array(Set(courses.filter { $0.map == nil }.compactMap(\.mapId)))
        if !mapIds.isEmpty, let data = try? await sb.from("maps").select("*").in("id", values: mapIds).execute().data,
           let rows = try? JSONDecoder().decode([DBRow].self, from: data) {
            let maps = Dictionary(rows.compactMap(OTMap.init(row:)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in courses.indices where courses[i].map == nil {
                if let id = courses[i].mapId { courses[i].map = maps[id] }
            }
        }

        // 버전: map_version_id 가 있으면 그 행, 없으면 같은 지도의 최신(created_at) 버전
        let needVersion = courses.indices.filter { courses[$0].version == nil }
        guard !needVersion.isEmpty else { return }
        let versionIds = Array(Set(needVersion.compactMap { courses[$0].mapVersionId }))
        let versionMapIds = Array(Set(needVersion.filter { courses[$0].mapVersionId == nil }.compactMap { courses[$0].mapId }))

        var byId: [String: OTMapVersion] = [:]
        var latestByMap: [String: OTMapVersion] = [:]
        if !versionIds.isEmpty, let data = try? await sb.from("map_versions").select("*").in("id", values: versionIds).execute().data,
           let rows = try? JSONDecoder().decode([DBRow].self, from: data) {
            for v in rows.compactMap(OTMapVersion.init(row:)) { byId[v.id] = v }
        }
        if !versionMapIds.isEmpty, let data = try? await sb.from("map_versions").select("*").in("map_id", values: versionMapIds).execute().data,
           let rows = try? JSONDecoder().decode([DBRow].self, from: data) {
            for v in rows.compactMap(OTMapVersion.init(row:)) {
                guard let mid = v.mapId else { continue }
                // ISO 날짜 문자열은 글자 순서 비교로 최신을 고를 수 있음
                if let cur = latestByMap[mid], (cur.createdAt ?? "") >= (v.createdAt ?? "") { continue }
                latestByMap[mid] = v
            }
        }
        for i in needVersion {
            if let vid = courses[i].mapVersionId { courses[i].version = byId[vid] }
            else if let mid = courses[i].mapId { courses[i].version = latestByMap[mid] }
        }
    }

    // MARK: - 오프라인 저장

    /// 코스를 기기에 저장 (course.json, features.json, controls.json)
    func saveOffline(_ course: OTCourse) async throws {
        guard !savingIds.contains(course.id) else { return }
        savingIds.insert(course.id)
        defer { savingIds.remove(course.id) }

        let sb = try SupabaseManager.shared.requireClient()
        guard let versionId = course.resolvedVersionId else { throw OTRunnerError.noVersion(courseName: course.name) }

        let vResponse: PostgrestResponse<Void>
        do {
            vResponse = try await sb.rpc("get_version_geojson", params: ["p_version_id": versionId]).execute()
        } catch {
            throw OTRunnerError.server("get_version_geojson 실패: \(error.localizedDescription)")
        }
        // 버전 피처에는 컨트롤을 넣지 않음 (코스 쪽에서 관리)
        var features = GeoJSONFeatureCollection.fromRPC(vResponse.data).normalizedKinds()
        features.features.removeAll { $0.kind == "control" }

        let cResponse: PostgrestResponse<Void>
        do {
            cResponse = try await sb.rpc("get_course_controls_geojson", params: ["p_course_id": course.id]).execute()
        } catch {
            throw OTRunnerError.server("get_course_controls_geojson 실패: \(error.localizedDescription)")
        }
        // 컨트롤 RPC 결과는 kind 가 없어도 컨트롤로 취급
        var controls = GeoJSONFeatureCollection.fromRPC(cResponse.data)
        controls.features = controls.features.map { f in
            var f = f
            f.properties["kind"] = .string("control")
            return f
        }

        let manifest = OfflineCourseManifest(course: course, savedAt: Date())
        let dir = try courseDirectory(course.id, create: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: dir.appendingPathComponent("course.json"), options: .atomic)
        try features.encoded().write(to: dir.appendingPathComponent("features.json"), options: .atomic)
        try controls.encoded().write(to: dir.appendingPathComponent("controls.json"), options: .atomic)

        offlineCourses[course.id] = manifest
    }

    func deleteOffline(_ courseId: String) {
        if let dir = try? courseDirectory(courseId, create: false) {
            try? fm.removeItem(at: dir)
        }
        offlineCourses[courseId] = nil
    }

    // MARK: - 기기 저장 읽기

    /// Documents/courses 아래 폴더를 훑어 저장된 코스 목록을 만듦
    func scanOffline() {
        guard let root = try? coursesRoot(create: false),
              let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            offlineCourses = [:]
            return
        }
        var found: [String: OfflineCourseManifest] = [:]
        for dir in dirs {
            let file = dir.appendingPathComponent("course.json")
            guard fm.fileExists(atPath: dir.appendingPathComponent("features.json").path),
                  fm.fileExists(atPath: dir.appendingPathComponent("controls.json").path),
                  let manifest = try? Self.decodeManifest(from: file) else { continue }
            found[manifest.course.id] = manifest
        }
        offlineCourses = found
    }

    /// 지도 화면용: 기기에 저장된 코스 자료 읽기
    func loadLocal(_ courseId: String) throws -> LocalCourseData {
        guard let dir = try? courseDirectory(courseId, create: false),
              fm.fileExists(atPath: dir.appendingPathComponent("course.json").path) else {
            throw OTRunnerError.notSavedOffline
        }
        let manifest = try Self.decodeManifest(from: dir.appendingPathComponent("course.json"))
        let decoder = JSONDecoder()
        let features = try decoder.decode(GeoJSONFeatureCollection.self, from: Data(contentsOf: dir.appendingPathComponent("features.json")))
        let controlsFC = try decoder.decode(GeoJSONFeatureCollection.self, from: Data(contentsOf: dir.appendingPathComponent("controls.json")))
        return LocalCourseData(manifest: manifest, features: features, controls: OTControl.list(from: controlsFC))
    }

    // MARK: - 경로

    private static func decodeManifest(from url: URL) throws -> OfflineCourseManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OfflineCourseManifest.self, from: Data(contentsOf: url))
    }

    private func coursesRoot(create: Bool) throws -> URL {
        let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = docs.appendingPathComponent("courses", isDirectory: true)
        if create { try fm.createDirectory(at: root, withIntermediateDirectories: true) }
        return root
    }

    /// 코스 id 를 폴더 이름으로 쓸 때 경로 문자(/, ..)가 끼지 않게 정리
    private func courseDirectory(_ courseId: String, create: Bool) throws -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safe = String(courseId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let dir = try coursesRoot(create: create).appendingPathComponent(safe, isDirectory: true)
        if create { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }
}
