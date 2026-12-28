import CoreLocation
import Foundation
import UIKit

/// GPS 위치·나침반 방향 + 보정 + 목표 컨트롤 접근 판정 + 경로 기록
///
/// - 정확도: `kCLLocationAccuracyBestForNavigation` + 나침반(heading)
/// - 보정: 간단한 칼만 필터 — 새 위치의 오차(horizontalAccuracy)가 클수록 덜 믿고, 시간이 지날수록 새 값을 더 믿음
/// - 접근: 목표 컨트롤의 `approach_radius_m`(기본 15m) 안에 들어오면 진동 1회 + `isWithinApproach = true`(AR 버튼 활성)
/// - 경로: 기록 중이면 2초 또는 3m마다 `[경도, 위도, 고도]` 한 점을 `onTrackPoint`로 넘김
@MainActor
final class LocationTracker: NSObject, ObservableObject {
    /// 이 값 이상이면 정확도 나쁨 경고 (m)
    static let poorAccuracyThreshold: Double = 12
    /// 경로 기록 간격
    static let trackInterval: TimeInterval = 2
    static let trackDistance: CLLocationDistance = 3

    /// GPS 원본 위치
    @Published private(set) var rawLocation: CLLocation?
    /// 보정된 위치 (거리·방위 계산에 씀)
    @Published private(set) var smoothedLocation: CLLocation?
    /// 진북 기준 기기 방향(도). 나침반이 없으면 nil
    @Published private(set) var heading: CLLocationDirection?
    @Published private(set) var authorization: CLAuthorizationStatus
    /// 보정 위치 → 목표 컨트롤 거리(m)
    @Published private(set) var distanceToTarget: Double?
    /// 보정 위치 → 목표 컨트롤 방위(도, 진북 0 · 시계방향)
    @Published private(set) var bearingToTarget: Double?
    /// 목표 컨트롤 접근 반경 안인지
    @Published private(set) var isWithinApproach = false

    /// 목표 컨트롤. 바뀌면 접근 상태를 새로 판정
    var target: OTControl? {
        didSet {
            guard target?.id != oldValue?.id else { return }
            isWithinApproach = false
            updateTargetMetrics(haptic: true)
        }
    }

    /// 경로 기록 여부 (기록 시작 시 true)
    var isRecording = false {
        didSet { if !isRecording { lastTrackLocation = nil } }
    }
    /// 경로 한 점 [경도, 위도, 고도]
    var onTrackPoint: (([Double]) -> Void)?

    private let manager = CLLocationManager()
    private var kalman = PositionKalman()
    private var lastTrackLocation: CLLocation?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.headingFilter = 2
        manager.activityType = .fitness
    }

    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    /// GPS 원본 오차(m)
    var accuracy: Double? { rawLocation.map { $0.horizontalAccuracy } }

    var isAccuracyPoor: Bool { (accuracy ?? .infinity) >= Self.poorAccuracyThreshold }

    func start() {
        if authorization == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
    }

    // MARK: - 내부 처리

    fileprivate func handle(_ location: CLLocation) {
        rawLocation = location
        let smoothed = kalman.update(with: location)
        smoothedLocation = smoothed
        updateTargetMetrics(haptic: true)
        recordTrackIfNeeded(smoothed)
    }

    private func updateTargetMetrics(haptic: Bool) {
        guard let target, let loc = smoothedLocation else {
            distanceToTarget = nil
            bearingToTarget = nil
            return
        }
        let d = loc.distance(from: target.location)
        distanceToTarget = d
        bearingToTarget = Self.bearing(from: loc.coordinate, to: target.coordinate)

        // 경계에서 깜빡이지 않도록 나갈 때는 3m 여유를 둠
        if !isWithinApproach && d <= target.approachRadiusM {
            isWithinApproach = true
            if haptic { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        } else if isWithinApproach && d > target.approachRadiusM + 3 {
            isWithinApproach = false
        }
    }

    private func recordTrackIfNeeded(_ loc: CLLocation) {
        guard isRecording else { return }
        if let last = lastTrackLocation,
           loc.timestamp.timeIntervalSince(last.timestamp) < Self.trackInterval,
           loc.distance(from: last) < Self.trackDistance {
            return
        }
        lastTrackLocation = loc
        onTrackPoint?([loc.coordinate.longitude, loc.coordinate.latitude, loc.altitude])
    }

    /// 두 좌표 사이 방위각 (도, 진북 0 · 시계방향)
    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }
}

extension LocationTracker: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // 오차가 음수(무효)인 값은 버림
        let valid = locations.filter { $0.horizontalAccuracy >= 0 }
        guard !valid.isEmpty else { return }
        Task { @MainActor in valid.forEach(self.handle) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        // 진북(trueHeading)은 위치가 있어야 나옴. 없으면 자북 값을 씀
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor in self.heading = value }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 일시적인 위치 실패는 무시하고 다음 값을 기다림
    }
}

/// 간단한 칼만 필터 (동·북 방향 m 좌표에서 위치만 추정)
///
/// - 측정 잡음 R = GPS 오차²
/// - 과정 잡음 = 경과 시간 × 이동 속도² (걷기·달리기 기준 최소 1.5 m/s)
private struct PositionKalman {
    private var origin: CLLocationCoordinate2D?
    private var east = 0.0
    private var north = 0.0
    private var altitude = 0.0
    private var variance = 0.0
    private var lastTime: Date?

    private static let metersPerDegLat = 111_320.0

    mutating func update(with loc: CLLocation) -> CLLocation {
        let measurementVariance = pow(max(loc.horizontalAccuracy, 1), 2)
        guard let origin, let lastTime else {
            reset(to: loc, variance: measurementVariance)
            return loc
        }
        let (e, n) = toLocal(loc.coordinate, origin: origin)
        // 1km 넘게 튀면(기준점에서 멀어지면) 평면 근사가 틀어지므로 새로 시작
        if hypot(e, n) > 1000 {
            reset(to: loc, variance: measurementVariance)
            return loc
        }
        let dt = max(loc.timestamp.timeIntervalSince(lastTime), 0)
        let speed = max(loc.speed, 1.5)
        variance += dt * speed * speed

        let gain = variance / (variance + measurementVariance)
        east += gain * (e - east)
        north += gain * (n - north)
        if loc.verticalAccuracy >= 0 { altitude += gain * (loc.altitude - altitude) }
        variance *= (1 - gain)
        self.lastTime = loc.timestamp

        return CLLocation(
            coordinate: toCoordinate(east, north, origin: origin),
            altitude: altitude,
            horizontalAccuracy: sqrt(variance),
            verticalAccuracy: loc.verticalAccuracy,
            course: loc.course,
            speed: loc.speed,
            timestamp: loc.timestamp
        )
    }

    private mutating func reset(to loc: CLLocation, variance: Double) {
        origin = loc.coordinate
        east = 0
        north = 0
        altitude = loc.altitude
        self.variance = variance
        lastTime = loc.timestamp
    }

    private func toLocal(_ c: CLLocationCoordinate2D, origin: CLLocationCoordinate2D) -> (Double, Double) {
        let mLon = Self.metersPerDegLat * cos(origin.latitude * .pi / 180)
        return ((c.longitude - origin.longitude) * mLon, (c.latitude - origin.latitude) * Self.metersPerDegLat)
    }

    private func toCoordinate(_ e: Double, _ n: Double, origin: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let mLon = Self.metersPerDegLat * cos(origin.latitude * .pi / 180)
        return CLLocationCoordinate2D(latitude: origin.latitude + n / Self.metersPerDegLat, longitude: origin.longitude + e / mLon)
    }
}
