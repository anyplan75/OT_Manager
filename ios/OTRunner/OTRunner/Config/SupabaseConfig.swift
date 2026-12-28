import Foundation
import Supabase

/// Supabase 접속 정보
///
/// 실제 주소·키는 코드에 쓰지 않습니다. 아래 순서로 찾습니다 (웹 관제 앱과 같은 순서).
/// 1. 앱 안 [DB 설정] 화면에서 입력한 값 (기기 UserDefaults `[OT_Manager]_supabase_config`)
/// 2. `Config/Secrets.xcconfig` → Info.plist 의 `SUPABASE_URL` / `SUPABASE_ANON_KEY`
/// 3. 아래 상수 (항상 빈 플레이스홀더로 둠)
enum SupabaseConfig {
    /// ⚠️ 플레이스홀더 — 실제 값을 여기에 적어 커밋하지 마세요.
    static let SUPABASE_URL = ""
    /// ⚠️ 플레이스홀더 — 실제 값을 여기에 적어 커밋하지 마세요.
    static let SUPABASE_ANON_KEY = ""

    /// 기기 저장용 키 이름 (프로젝트 말머리 규칙)
    static let storageKey = "[OT_Manager]_supabase_config"

    struct Credentials: Codable, Equatable {
        var url: String
        var anonKey: String

        var isValid: Bool {
            guard let u = URL(string: url), u.scheme?.hasPrefix("http") == true, u.host != nil else { return false }
            return !anonKey.isEmpty
        }

        var normalized: Credentials {
            Credentials(url: SupabaseConfig.normalizeURL(url), anonKey: anonKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// 지금 쓸 접속 정보 (없으면 nil)
    static func current() -> Credentials? {
        if let saved = savedOnDevice(), saved.isValid { return saved.normalized }
        let fromPlist = Credentials(url: plistValue("SUPABASE_URL"), anonKey: plistValue("SUPABASE_ANON_KEY"))
        if fromPlist.isValid { return fromPlist.normalized }
        let fromCode = Credentials(url: SUPABASE_URL, anonKey: SUPABASE_ANON_KEY)
        return fromCode.isValid ? fromCode.normalized : nil
    }

    /// Project URL 은 `https://xxxx.supabase.co` 까지만 써야 함.
    /// REST 주소(`.../rest/v1/`)를 넣으면 라이브러리가 `/rest/v1` 을 한 번 더 붙여
    /// 「Invalid path specified in request URL」이 나므로 경로를 떼어 냄.
    static func normalizeURL(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: s), c.host != nil else { return s }
        c.path = ""
        c.query = nil
        c.fragment = nil
        return c.string ?? s
    }

    static var isConfigured: Bool { current() != nil }

    /// [DB 설정] 화면에서 입력한 값
    static func savedOnDevice() -> Credentials? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    static func saveToDevice(_ credentials: Credentials) {
        let trimmed = credentials.normalized
        if let data = try? JSONEncoder().encode(trimmed) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    static func clearDevice() {
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    /// Info.plist 값 읽기. xcconfig 가 연결되지 않아 "$(...)" 그대로 남은 경우는 빈 값으로 봄
    private static func plistValue(_ key: String) -> String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.hasPrefix("$(") ? "" : raw
    }
}

/// 앱 전체에서 하나만 쓰는 SupabaseClient
///
/// 접속 정보가 바뀌면(설정 화면 저장) 다음 요청 때 새 클라이언트를 만듭니다.
final class SupabaseManager {
    static let shared = SupabaseManager()

    private let lock = NSLock()
    private var cachedCredentials: SupabaseConfig.Credentials?
    private var cachedClient: SupabaseClient?

    private init() {}

    /// 접속 정보가 없으면 nil
    var client: SupabaseClient? {
        lock.lock()
        defer { lock.unlock() }
        guard let creds = SupabaseConfig.current(), let url = URL(string: creds.url) else {
            cachedCredentials = nil
            cachedClient = nil
            return nil
        }
        if creds != cachedCredentials || cachedClient == nil {
            cachedClient = SupabaseClient(supabaseURL: url, supabaseKey: creds.anonKey)
            cachedCredentials = creds
        }
        return cachedClient
    }

    func requireClient() throws -> SupabaseClient {
        guard let c = client else { throw OTRunnerError.notConfigured }
        return c
    }
}

/// 앱 공통 오류 (사용자에게 보여 줄 한국어 문구 포함)
enum OTRunnerError: LocalizedError {
    case notConfigured
    case noVersion(courseName: String)
    case notSavedOffline
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "DB 설정(Supabase 주소·anon key)이 없습니다. 오른쪽 위 톱니바퀴에서 입력하세요."
        case .noVersion(let name):
            return "‘\(name)’ 코스에 연결된 지도 버전을 찾지 못했습니다."
        case .notSavedOffline:
            return "이 코스는 아직 기기에 저장되지 않았습니다."
        case .server(let message):
            return message
        }
    }
}
