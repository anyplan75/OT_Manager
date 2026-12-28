import CoreLocation
import Foundation

// MARK: - 형식이 정해지지 않은 JSON 값

/// DB 행·GeoJSON properties처럼 칸 이름과 형식이 정해지지 않은 값을 담는 그릇
enum JSONValue: Codable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "알 수 없는 JSON 값") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return ["true", "t", "1", "yes"].contains(s.lowercased())
        default: return nil
        }
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
}

/// Supabase 테이블 한 행
typealias DBRow = [String: JSONValue]

extension Dictionary where Key == String, Value == JSONValue {
    /// 후보 칸 이름을 차례로 보고 처음 나오는 빈칸 아닌 값을 문자열로 (웹 otDb.ts 의 pick 과 같음)
    func pick(_ keys: [String]) -> String? {
        for k in keys {
            if let v = self[k]?.stringValue, !v.isEmpty { return v }
        }
        return nil
    }

    func pickDouble(_ keys: [String]) -> Double? {
        for k in keys {
            if let v = self[k]?.doubleValue { return v }
        }
        return nil
    }

    func pickBool(_ keys: [String]) -> Bool? {
        for k in keys {
            if let v = self[k]?.boolValue { return v }
        }
        return nil
    }
}

// MARK: - GeoJSON (Codable)

enum GeoJSONGeometry: Codable, Hashable {
    case point([Double])
    case multiPoint([[Double]])
    case lineString([[Double]])
    case multiLineString([[[Double]]])
    case polygon([[[Double]]])
    case multiPolygon([[[[Double]]]])
    /// GeometryCollection 등 앱에서 쓰지 않는 형식 (원본 그대로 보관)
    case unsupported(type: String, raw: [String: JSONValue])

    private enum CodingKeys: String, CodingKey { case type, coordinates }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "Point": self = .point(try c.decode([Double].self, forKey: .coordinates))
        case "MultiPoint": self = .multiPoint(try c.decode([[Double]].self, forKey: .coordinates))
        case "LineString": self = .lineString(try c.decode([[Double]].self, forKey: .coordinates))
        case "MultiLineString": self = .multiLineString(try c.decode([[[Double]]].self, forKey: .coordinates))
        case "Polygon": self = .polygon(try c.decode([[[Double]]].self, forKey: .coordinates))
        case "MultiPolygon": self = .multiPolygon(try c.decode([[[[Double]]]].self, forKey: .coordinates))
        default:
            let raw = try decoder.singleValueContainer().decode([String: JSONValue].self)
            self = .unsupported(type: type, raw: raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        if case .unsupported(_, let raw) = self {
            var single = encoder.singleValueContainer()
            try single.encode(raw)
            return
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(typeName, forKey: .type)
        switch self {
        case .point(let p): try c.encode(p, forKey: .coordinates)
        case .multiPoint(let p): try c.encode(p, forKey: .coordinates)
        case .lineString(let p): try c.encode(p, forKey: .coordinates)
        case .multiLineString(let p): try c.encode(p, forKey: .coordinates)
        case .polygon(let p): try c.encode(p, forKey: .coordinates)
        case .multiPolygon(let p): try c.encode(p, forKey: .coordinates)
        case .unsupported: break
        }
    }

    var typeName: String {
        switch self {
        case .point: return "Point"
        case .multiPoint: return "MultiPoint"
        case .lineString: return "LineString"
        case .multiLineString: return "MultiLineString"
        case .polygon: return "Polygon"
        case .multiPolygon: return "MultiPolygon"
        case .unsupported(let t, _): return t
        }
    }

    /// 화면 맞춤(카메라 범위 계산)에 쓰는 모든 좌표 [경도, 위도]
    var allPositions: [[Double]] {
        switch self {
        case .point(let p): return [p]
        case .multiPoint(let p), .lineString(let p): return p
        case .multiLineString(let p), .polygon(let p): return p.flatMap { $0 }
        case .multiPolygon(let p): return p.flatMap { $0.flatMap { $0 } }
        case .unsupported: return []
        }
    }
}

struct GeoJSONFeature: Codable, Hashable {
    var type: String = "Feature"
    var id: JSONValue?
    var geometry: GeoJSONGeometry?
    var properties: [String: JSONValue]

    init(id: JSONValue? = nil, geometry: GeoJSONGeometry?, properties: [String: JSONValue]) {
        self.id = id
        self.geometry = geometry
        self.properties = properties
    }

    private enum CodingKeys: String, CodingKey { case type, id, geometry, properties }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "Feature"
        id = try? c.decode(JSONValue.self, forKey: .id)
        geometry = try? c.decode(GeoJSONGeometry.self, forKey: .geometry)
        properties = (try? c.decode([String: JSONValue].self, forKey: .properties)) ?? [:]
    }

    var kind: String? { properties["kind"]?.stringValue }
}

struct GeoJSONFeatureCollection: Codable, Hashable {
    var type: String = "FeatureCollection"
    var features: [GeoJSONFeature]

    static let empty = GeoJSONFeatureCollection(features: [])

    init(features: [GeoJSONFeature]) {
        self.features = features
    }

    private enum CodingKeys: String, CodingKey { case type, features }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "FeatureCollection"
        features = (try? c.decode([GeoJSONFeature].self, forKey: .features)) ?? []
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// RPC 응답을 FeatureCollection 으로 풀어냄 (웹 otDb.ts 의 toFeatureCollection 과 같은 규칙)
    /// - JSON 문자열, `{ geojson: ... }` / `{ data: ... }` 감싸기, 한 행 배열 모두 처리
    static func fromRPC(_ data: Data) -> GeoJSONFeatureCollection {
        guard var value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return .empty }

        func parseString(_ v: JSONValue) -> JSONValue {
            if case .string(let s) = v, let d = s.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(JSONValue.self, from: d) {
                return parsed
            }
            return v
        }
        func isFC(_ v: JSONValue) -> Bool { v.objectValue?["type"]?.stringValue == "FeatureCollection" }

        value = parseString(value)
        if case .array(let rows) = value, rows.count == 1, let only = rows[0].objectValue {
            if let inner = only.values.map(parseString).first(where: isFC) { value = inner }
        }
        if let obj = value.objectValue, !isFC(value) {
            if let inner = obj["geojson"] ?? obj["data"] { value = parseString(inner) }
        }
        guard isFC(value), let d = try? JSONEncoder().encode(value),
              let fc = try? JSONDecoder().decode(GeoJSONFeatureCollection.self, from: d) else {
            return .empty
        }
        return fc
    }

    /// kind 가 없는 피처의 종류를 geometry 로 추정 (웹 geojsonIo.ts normalizeImported 와 같은 규칙)
    func normalizedKinds() -> GeoJSONFeatureCollection {
        var out = self
        out.features = features.compactMap { f in
            guard let g = f.geometry else { return nil }
            var f = f
            let p = f.properties
            let kind = p["kind"]?.stringValue
            if kind == "contour" || (g.typeName == "LineString" && p["elevation_m"] != nil) {
                f.properties["kind"] = .string("contour")
                f.properties["elevation_m"] = .number(p["elevation_m"]?.doubleValue ?? 0)
            } else if kind == "control" || (g.typeName == "Point" && p["code"] != nil) {
                f.properties["kind"] = .string("control")
            } else if kind == "feature" || p["symbol"] != nil {
                f.properties["kind"] = .string("feature")
                if p["symbol"] == nil { f.properties["symbol"] = .string(Self.guessSymbol(g.typeName)) }
            } else {
                switch g.typeName {
                case "Point", "MultiPoint":
                    f.properties["kind"] = .string("feature")
                    f.properties["symbol"] = .string("rock")
                case "Polygon", "MultiPolygon":
                    f.properties["kind"] = .string("feature")
                    f.properties["symbol"] = .string("out_of_bounds")
                case "LineString", "MultiLineString":
                    f.properties["kind"] = .string("contour")
                    f.properties["elevation_m"] = .number(0)
                default:
                    return nil
                }
            }
            return f
        }
        return out
    }

    private static func guessSymbol(_ geometryType: String) -> String {
        switch geometryType {
        case "Polygon", "MultiPolygon": return "out_of_bounds"
        case "LineString", "MultiLineString": return "ditch"
        default: return "rock"
        }
    }
}

// MARK: - DB 테이블 모델

/// `maps` 테이블
struct OTMap: Codable, Hashable {
    var id: String
    var name: String
    var region: String?

    init?(row: DBRow) {
        guard let id = row.pick(["id"]) else { return nil }
        self.id = id
        name = row.pick(["name", "title"]) ?? "이름 없는 지도"
        region = row.pick(["region", "area", "location", "place"])
    }
}

/// `map_versions` 테이블
struct OTMapVersion: Codable, Hashable {
    var id: String
    var mapId: String?
    var label: String
    var droneTileUrl: String?
    var createdAt: String?

    init?(row: DBRow) {
        guard let id = row.pick(["id"]) else { return nil }
        self.id = id
        mapId = row.pick(["map_id"])
        label = row.pick(["version_label", "label", "name", "version"]) ?? "v?"
        droneTileUrl = row.pick(["drone_tile_url"])
        createdAt = row.pick(["created_at"])
    }
}

/// 코스 종류: 연습(내 위치 보임) / 실전(내 위치 숨김)
enum CourseMode: String, Codable, Hashable {
    case practice
    case race

    init(raw: String?) {
        let v = (raw ?? "").lowercased()
        let raceWords = ["race", "competition", "contest", "event", "실전", "대회", "경기"]
        self = raceWords.contains(where: { v.contains($0) }) ? .race : .practice
    }

    var label: String { self == .race ? "실전" : "연습" }
}

/// `courses` 테이블 (+ 연결된 지도·버전)
struct OTCourse: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var mapId: String?
    var mapVersionId: String?
    var region: String?
    var mode: CourseMode
    /// 제한 시간 (분). 없으면 nil
    var timeLimitMinutes: Int?
    var isPublic: Bool?
    var map: OTMap?
    var version: OTMapVersion?

    init?(row: DBRow) {
        guard let id = row.pick(["id"]) else { return nil }
        self.id = id
        name = row.pick(["name", "title"]) ?? "이름 없는 코스"
        mapId = row.pick(["map_id"])
        mapVersionId = row.pick(["map_version_id", "version_id"])
        region = row.pick(["region", "area", "location", "place"])
        mode = CourseMode(raw: row.pick(["mode", "course_mode", "course_type", "type"]))
        if let minutes = row.pickDouble(["time_limit_min", "time_limit_minutes", "time_limit"]) {
            timeLimitMinutes = Int(minutes.rounded())
        } else if let seconds = row.pickDouble(["time_limit_sec", "time_limit_seconds"]) {
            timeLimitMinutes = Int((seconds / 60).rounded())
        }
        isPublic = row.pickBool(["is_public", "public"])
        // 조인(embed)으로 함께 온 지도·버전
        if let m = row["maps"]?.objectValue ?? row["map"]?.objectValue { map = OTMap(row: m) }
        if let v = row["map_versions"]?.objectValue ?? row["map_version"]?.objectValue { version = OTMapVersion(row: v) }
    }

    /// 코스에 지역이 없으면 지도의 지역을 씀
    var displayRegion: String? { region ?? map?.region }

    /// 피처를 불러올 지도 버전 ID
    var resolvedVersionId: String? { version?.id ?? mapVersionId }

    var droneTileUrl: String? {
        guard let u = version?.droneTileUrl?.trimmingCharacters(in: .whitespaces), !u.isEmpty else { return nil }
        return u
    }
}

/// 코스 컨트롤 (controls.json 의 Point 피처 하나)
struct OTControl: Codable, Hashable, Identifiable {
    var id: String
    var code: String
    var seqOrder: Int
    /// 접근 반경 (m, 점선 원) — 기본 15
    var approachRadiusM: Double
    /// 태그 반경 (m, 실선 원) — 기본 3
    var tagRadiusM: Double
    var score: Double
    var description: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    init?(feature: GeoJSONFeature, index: Int) {
        guard case .point(let p)? = feature.geometry, p.count >= 2 else { return nil }
        let props = feature.properties
        longitude = p[0]
        latitude = p[1]
        id = props.pick(["id"]) ?? feature.id?.stringValue ?? "control-\(index)"
        code = props.pick(["code", "control_code", "name"]) ?? "\(index + 1)"
        seqOrder = Int(props.pickDouble(["seq_order", "order", "seq"]) ?? Double(index + 1))
        approachRadiusM = props.pickDouble(["approach_radius_m"]) ?? 15
        tagRadiusM = props.pickDouble(["tag_radius_m"]) ?? 3
        score = props.pickDouble(["score"]) ?? 0
        description = props.pick(["description", "desc"]) ?? ""
    }

    /// controls.json → 순서대로 정렬된 컨트롤 목록
    static func list(from fc: GeoJSONFeatureCollection) -> [OTControl] {
        fc.features.enumerated()
            .compactMap { OTControl(feature: $1, index: $0) }
            .sorted { ($0.seqOrder, $0.code) < ($1.seqOrder, $1.code) }
    }
}

// MARK: - 오프라인 저장 형식

/// Documents/courses/{id}/course.json 내용
struct OfflineCourseManifest: Codable, Hashable {
    var schemaVersion: Int = 1
    var course: OTCourse
    var savedAt: Date
}

/// 지도 화면에 필요한 기기 저장 자료 묶음
struct LocalCourseData {
    var manifest: OfflineCourseManifest
    var features: GeoJSONFeatureCollection
    var controls: [OTControl]
}
