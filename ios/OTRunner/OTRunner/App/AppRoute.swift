import UIKit

/// 코스 목록에서 넘어가는 화면
enum AppRoute: Hashable {
    /// 코스 지도 (연습·실전 주행)
    case map(OTCourse)
    /// 현장 답사 (지형지물·등고선 수정 핀)
    case survey(OTCourse)
    /// 코스 순위
    case leaderboard(OTCourse)
    /// 경로 복기
    case replay(courseId: String, sessionId: String)
}

/// 기기별 역할
///
/// - iPad = 지도·코스 제작, 현장 답사 (`builder`) — 코스 목록·지도에 [현장 답사]를 앞에 보여 줌
/// - iPhone = 선수, 연습 주행 (`runner`) — 답사는 길게 누르기 메뉴에만 둠
enum DeviceRole {
    case builder
    case runner

    static var current: DeviceRole {
        UIDevice.current.userInterfaceIdiom == .pad ? .builder : .runner
    }
}
