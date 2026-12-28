import SwiftUI

/// OTRunner 앱 시작점 — 첫 화면은 코스 목록
@main
struct OTRunnerApp: App {
    @StateObject private var courseManager = OfflineCourseManager.shared
    @StateObject private var raceManager = RaceSessionManager.shared

    var body: some Scene {
        WindowGroup {
            CourseListView()
                .environmentObject(courseManager)
                .environmentObject(raceManager)
        }
    }
}
