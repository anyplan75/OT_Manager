import Foundation
import Supabase
import UIKit

// MARK: - 답사 모델

/// 현장 답사로 찍는 지형지물 종류
enum SurveyType: String, Codable, CaseIterable, Identifiable, Hashable {
    case boulder
    case cliff
    case ditch
    case outOfBounds = "out_of_bounds"
    case other
    /// 등고선이 실제 지형과 다를 때 남기는 수정 메모 핀
    case contourNote = "contour_note"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .boulder: return "바위"
        case .cliff: return "절벽"
        case .ditch: return "도랑"
        case .outOfBounds: return "금지구역"
        case .other: return "기타"
        case .contourNote: return "등고선 수정"
        }
    }

    var systemImage: String {
        switch self {
        case .boulder: return "cube.fill"
        case .cliff: return "mountain.2.fill"
        case .ditch: return "water.waves"
        case .outOfBounds: return "nosign"
        case .other: return "mappin"
        case .contourNote: return "scribble.variable"
        }
    }

    /// 서버 피처의 `symbol` 값 (웹 관제 앱·코스 지도와 같은 이름. 바위만 `rock`)
    var featureSymbol: String { self == .boulder ? "rock" : rawValue }
}

/// 답사 핀을 어떻게 찍었는지
enum SurveySource: String, Codable, Hashable {
    /// [현재 위치에 추가] — 보정 GPS 위치
    case gps
    /// 지도를 터치한 위치
    case tap
}

/// 답사 핀 하나
struct SurveyEdit: Codable, Hashable, Identifiable {
    var id: String
    var type: SurveyType
    var memo: String
    var latitude: Double
    var longitude: Double
    /// GPS 로 찍었을 때의 오차(m)
    var accuracyM: Double?
    var source: SurveySource
    var createdAt: Date
    var updatedAt: Date
    /// 서버 전송 성공 시각. nil 이면 미전송 (전송 뒤 고치면 다시 nil)
    var syncedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, type, memo, latitude, longitude, accuracyM = "accuracy_m", source
        case createdAt = "created_at", updatedAt = "updated_at", syncedAt = "synced_at"
    }

    var isSynced: Bool { syncedAt != nil }
}

/// Documents/survey_edits/{versionId}.json 내용
struct SurveyEditFile: Codable {
    var schemaVersion = 1
    var versionId: String
    var mapId: String?
    var courseId: String?
    var edits: [SurveyEdit]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", versionId = "version_id", mapId = "map_id", courseId = "course_id", edits
    }
}

/// `add_field_survey_feature` RPC 인자
private struct AddFieldSurveyParams: Encodable, Sendable {
    let p_version_id: String
    /// 기기에서 만든 핀 id — 같은 핀을 다시 보내면 서버가 덮어쓰도록(upsert) 씀
    let p_client_id: String
    let p_feature: GeoJSONFeature
}

// MARK: - 답사 관리

/// 지도 버전 하나의 현장 답사 핀 저장·수정·서버 전송
///
/// - 핀을 추가·수정·삭제할 때마다 `Documents/survey_edits/{versionId}.json`에 바로 저장 (오프라인에서도 남음)
/// - [답사 데이터 서버 전송] → 미전송 핀마다 `add_field_survey_feature` RPC
@MainActor
final class FieldSurveyManager: ObservableObject {
    let versionId: String
    let mapId: String?
    let courseId: String?

    @Published private(set) var edits: [SurveyEdit] = []
    @Published private(set) var isUploading = false
    @Published var message: String?

    var pendingCount: Int { edits.filter { !$0.isSynced }.count }

    init(versionId: String, mapId: String?, courseId: String?) {
        self.versionId = versionId
        self.mapId = mapId
        self.courseId = courseId
        edits = Self.load(versionId: versionId)?.edits ?? []
    }

    // MARK: 핀 추가·수정·삭제

    @discardableResult
    func add(type: SurveyType, latitude: Double, longitude: Double, accuracyM: Double?, source: SurveySource, memo: String = "") -> SurveyEdit {
        let now = Date()
        let edit = SurveyEdit(
            id: UUID().uuidString.lowercased(),
            type: type, memo: memo,
            latitude: latitude, longitude: longitude,
            accuracyM: accuracyM, source: source,
            createdAt: now, updatedAt: now, syncedAt: nil
        )
        edits.append(edit)
        save()
        return edit
    }

    /// 종류·메모 수정. 바뀐 것이 있으면 미전송으로 되돌림
    func update(_ id: String, type: SurveyType? = nil, memo: String? = nil) {
        guard let i = edits.firstIndex(where: { $0.id == id }) else { return }
        var e = edits[i]
        if let type { e.type = type }
        if let memo { e.memo = memo }
        guard e != edits[i] else { return }
        e.updatedAt = Date()
        e.syncedAt = nil
        edits[i] = e
        save()
    }

    func delete(_ id: String) {
        edits.removeAll { $0.id == id }
        save()
    }

    // MARK: 서버 전송

    /// 미전송 핀을 모두 `add_field_survey_feature` RPC로 보냄
    func uploadPending() async {
        guard let sb = SupabaseManager.shared.client else {
            message = OTRunnerError.notConfigured.localizedDescription
            return
        }
        let targets = edits.filter { !$0.isSynced }
        guard !targets.isEmpty else {
            message = "보낼 답사 자료가 없습니다."
            return
        }
        isUploading = true
        defer { isUploading = false }
        var ok = 0
        var lastError: String?
        for edit in targets {
            let params = AddFieldSurveyParams(p_version_id: versionId, p_client_id: edit.id, p_feature: feature(for: edit))
            do {
                try await sb.rpc("add_field_survey_feature", params: params).execute()
                markSynced(edit)
                ok += 1
            } catch {
                lastError = error.localizedDescription
            }
        }
        let failed = targets.count - ok
        message = failed == 0
            ? "\(ok)건 전송 완료"
            : "\(ok)건 전송, \(failed)건 실패 — \(lastError ?? "알 수 없는 오류")"
    }

    /// 서버로 보내는 GeoJSON 피처 (지도 버전 피처와 같은 `kind: feature` + `symbol`)
    func feature(for e: SurveyEdit) -> GeoJSONFeature {
        var props: [String: JSONValue] = [
            "kind": .string("feature"),
            "symbol": .string(e.type.featureSymbol),
            "survey_type": .string(e.type.rawValue),
            "memo": .string(e.memo),
            "source": .string(e.source.rawValue),
            "client_id": .string(e.id),
            "created_at": .string(RaceSession.isoFormatter.string(from: e.createdAt)),
            "updated_at": .string(RaceSession.isoFormatter.string(from: e.updatedAt)),
            "device_model": .string(UIDevice.current.model),
        ]
        if let a = e.accuracyM { props["accuracy_m"] = .number((a * 10).rounded() / 10) }
        if let courseId { props["course_id"] = .string(courseId) }
        return GeoJSONFeature(id: .string(e.id), geometry: .point([e.longitude, e.latitude]), properties: props)
    }

    private func markSynced(_ sent: SurveyEdit) {
        // 보내는 사이에 고쳤으면(updatedAt 이 달라졌으면) 미전송으로 둠
        guard let i = edits.firstIndex(where: { $0.id == sent.id }), edits[i].updatedAt == sent.updatedAt else { return }
        edits[i].syncedAt = Date()
        save()
    }

    // MARK: 파일

    private func save() {
        let file = SurveyEditFile(versionId: versionId, mapId: mapId, courseId: courseId, edits: edits)
        guard let url = try? Self.fileURL(versionId: versionId, create: true),
              let data = try? Self.encoder.encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(versionId: String) -> SurveyEditFile? {
        guard let url = try? fileURL(versionId: versionId, create: false),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(SurveyEditFile.self, from: data)
    }

    /// 코스 목록 배지용: (전체 핀 수, 미전송 수)
    static func counts(versionId: String) -> (total: Int, pending: Int) {
        let edits = load(versionId: versionId)?.edits ?? []
        return (edits.count, edits.filter { !$0.isSynced }.count)
    }

    private static func fileURL(versionId: String, create: Bool) throws -> URL {
        let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = docs.appendingPathComponent("survey_edits", isDirectory: true)
        if create { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        // 버전 id 를 파일 이름으로 쓸 때 경로 문자(/, ..)가 끼지 않게 정리
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safe = String(versionId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return dir.appendingPathComponent("\(safe).json")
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
