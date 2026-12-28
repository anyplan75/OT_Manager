import ARKit
import AudioToolbox
import Combine
import RealityKit
import SwiftUI
import UIKit

/// AR 컨트롤 찾기 화면
///
/// - ARKit 월드 트래킹(`gravityAndHeading`: -Z = 진북, +X = 동쪽)에 오리엔티어링 깃발(주황/흰 삼각기둥 + 번호)을 띄움
/// - 깃발 위치 = 지금 카메라 위치 + (보정 GPS → 컨트롤) 방위·거리. 40m보다 멀면 40m 지점에 크게 표시
/// - 태그 반경(`tag_radius_m`) 안에서 깃발이나 [태그] 버튼을 누르면 진동·효과음 후 다음 컨트롤로
/// - GPS 오차가 12m 이상이면 경고
/// - [테스트: 2m 강제 근접]을 켜면 깃발을 눈앞 2m에 두고 태그할 수 있음(기록에 forced 로 남음)
/// - ARKit 을 못 쓰는 기기(시뮬레이터 등)에서는 가상 화면으로 같은 깃발을 보여 줌
struct ARControlView: View {
    let control: OTControl
    let index: Int
    let total: Int
    @ObservedObject var tracker: LocationTracker
    var initialForceNear = false
    /// 디버그 점검용: 태그 가능해지면 자동으로 태그
    var autoTagForSmoke = false
    let onTag: (_ control: OTControl, _ forced: Bool, _ distance: Double?) -> Void
    let onClose: () -> Void

    @State private var forceNear = false
    @State private var tagPulse = 0
    @State private var isTagging = false

    /// 강제 근접이면 2m 로 봄
    private var distance: Double? { forceNear ? 2 : tracker.distanceToTarget }
    private var canTag: Bool {
        guard !isTagging, let d = distance else { return false }
        return forceNear || d <= control.tagRadiusM
    }
    /// 화면 위쪽 기준 컨트롤 방향(도). 나침반이 없으면 nil
    private var relativeBearing: Double? {
        if forceNear { return 0 }
        guard let b = tracker.bearingToTarget, let h = tracker.heading else { return nil }
        return b - h
    }

    var body: some View {
        ZStack {
            ARFlagView(
                control: control,
                distance: distance,
                bearing: tracker.bearingToTarget,
                heading: tracker.heading,
                forceNear: forceNear,
                tagPulse: tagPulse,
                onTapFlag: tag
            )
            .ignoresSafeArea()

            VStack(spacing: 12) {
                header
                if tracker.isAccuracyPoor && !forceNear { accuracyWarning }
                Spacer()
                infoCard
                controls
            }
            .padding()
        }
        .background(Color.black)
        .onAppear { forceNear = initialForceNear }
        .onChange(of: control.id) { _, _ in isTagging = false }
        .task(id: "\(control.id)-\(autoTagForSmoke)") {
            #if DEBUG
            guard autoTagForSmoke else { return }
            try? await Task.sleep(for: .seconds(2.5))
            tag()
            #endif
        }
    }

    // MARK: 화면 조각

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("컨트롤 \(index + 1)/\(total)").font(.caption).foregroundStyle(.secondary)
                Text(control.code).font(.title.bold())
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill").font(.title)
            }
            .accessibilityLabel("AR 닫기")
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var accuracyWarning: some View {
        Label("GPS 정확도가 낮습니다(±\(Int(tracker.accuracy ?? 0))m). 하늘이 트인 곳에서 잠시 기다려 주세요.",
              systemImage: "exclamationmark.triangle.fill")
            .font(.footnote.bold())
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.black)
    }

    private var infoCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().fill(.black.opacity(0.35)).frame(width: 64, height: 64)
                if let r = relativeBearing {
                    Image(systemName: "location.north.fill")
                        .font(.system(size: 30))
                        .rotationEffect(.degrees(r))
                        .foregroundStyle(canTag ? .green : .orange)
                } else {
                    Image(systemName: "location.slash").font(.title2)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(distanceText).font(.system(size: 34, weight: .bold).monospacedDigit())
                Text("정확도 ±\(tracker.accuracy.map { String(Int($0.rounded())) } ?? "—")m · 태그 반경 \(Int(control.tagRadiusM))m")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(canTag ? "깃발을 눌러 태그하세요" : "깃발 쪽으로 이동하세요")
                    .font(.footnote.bold())
                    .foregroundStyle(canTag ? .green : .primary)
            }
            Spacer()
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Toggle("[테스트: 2m 강제 근접]", isOn: $forceNear)
                .font(.footnote)
                .tint(.orange)
            Button(action: tag) {
                Label("태그", systemImage: "hand.tap.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(!canTag)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var distanceText: String {
        guard let d = distance else { return "— m" }
        return d >= 1000 ? String(format: "%.2f km", d / 1000) : String(format: "%.1f m", d)
    }

    // MARK: 동작

    private func tag() {
        guard canTag else { return }
        isTagging = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AudioServicesPlaySystemSound(1057)
        tagPulse += 1
        let forced = forceNear
        let d = distance
        // 깃발이 커졌다 작아지는 효과를 잠깐 보여 준 뒤 다음 컨트롤로
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            onTag(control, forced, d)
        }
    }
}

// MARK: - RealityKit 화면

private struct ARFlagView: UIViewRepresentable {
    let control: OTControl
    let distance: Double?
    let bearing: Double?
    let heading: Double?
    let forceNear: Bool
    let tagPulse: Int
    let onTapFlag: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let supported = ARWorldTrackingConfiguration.isSupported
        let view = ARView(frame: .zero, cameraMode: supported ? .ar : .nonAR, automaticallyConfigureSession: false)
        if supported {
            let config = ARWorldTrackingConfiguration()
            config.worldAlignment = .gravityAndHeading
            view.session.run(config)
        } else {
            // 가상 화면: 원점에서 -Z(화면 안쪽)를 보는 카메라
            view.environment.background = .color(UIColor(red: 0.10, green: 0.14, blue: 0.12, alpha: 1))
            let cameraAnchor = AnchorEntity(world: .zero)
            cameraAnchor.addChild(PerspectiveCamera())
            view.scene.addAnchor(cameraAnchor)
        }
        context.coordinator.attach(to: view, isAR: supported)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        context.coordinator.update(with: self)
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.detach()
        view.session.pause()
    }

    // MARK: Coordinator

    final class Coordinator: NSObject {
        private weak var view: ARView?
        private var isAR = false
        private var state: ARFlagView?
        private var updateSubscription: Cancellable?

        private let anchor = AnchorEntity(world: .zero)
        private let flag = Entity()
        private let prism: ModelEntity
        private let pole: ModelEntity
        private let labelPivot = Entity()
        private var label: ModelEntity?

        private var currentControlId: String?
        private var lastPulse = 0
        private var pulseStartedAt: TimeInterval?
        private var clock: TimeInterval = 0
        private var placed = false

        /// 깃발 한 변 길이(m)
        private static let prismSize: Float = 0.32
        /// 이보다 먼 컨트롤은 이 거리에 그림(m)
        private static let maxDisplayDistance: Double = 40

        override init() {
            let mesh = (try? Self.makePrismMesh(size: Self.prismSize)) ?? .generateBox(size: Self.prismSize)
            prism = ModelEntity(mesh: mesh, materials: [
                UnlitMaterial(color: .white),
                UnlitMaterial(color: UIColor(red: 1.0, green: 0.42, blue: 0.0, alpha: 1)),
            ])
            prism.generateCollisionShapes(recursive: false)
            pole = ModelEntity(mesh: .generateBox(size: [0.025, 1.0, 0.025]), materials: [UnlitMaterial(color: .lightGray)])
            pole.position = [0, -0.5, 0]
            pole.generateCollisionShapes(recursive: false)
            super.init()
            flag.addChild(pole)
            flag.addChild(prism)
            flag.addChild(labelPivot)
            labelPivot.position = [0, Self.prismSize + 0.12, 0]
            flag.isEnabled = false
            anchor.addChild(flag)
        }

        func attach(to view: ARView, isAR: Bool) {
            self.view = view
            self.isAR = isAR
            view.scene.addAnchor(anchor)
            updateSubscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
                self?.tick(dt: event.deltaTime)
            }
        }

        func detach() {
            updateSubscription?.cancel()
            updateSubscription = nil
        }

        func update(with state: ARFlagView) {
            self.state = state
            if state.control.id != currentControlId {
                currentControlId = state.control.id
                rebuildLabel(state.control.code)
                placed = false
            }
            if state.tagPulse != lastPulse {
                lastPulse = state.tagPulse
                pulseStartedAt = clock
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view, let state else { return }
            let point = gesture.location(in: view)
            guard let hit = view.entity(at: point) else { return }
            if hit == prism || hit == pole || hit.parent == labelPivot {
                state.onTapFlag()
            }
        }

        // MARK: 매 프레임

        private func tick(dt: TimeInterval) {
            clock += dt
            prism.orientation = simd_quatf(angle: Float(dt) * 1.2, axis: [0, 1, 0]) * prism.orientation
            guard let view, let state else { return }

            let camera = view.cameraTransform
            let camPos = camera.translation
            var target: SIMD3<Float>
            var displayDistance: Double

            if state.forceNear {
                // 카메라가 보는 방향(수평)으로 2m 앞
                let forward = -SIMD3<Float>(camera.matrix.columns.2.x, 0, camera.matrix.columns.2.z)
                let dir = simd_length(forward) > 0.001 ? simd_normalize(forward) : SIMD3<Float>(0, 0, -1)
                target = camPos + dir * 2
                displayDistance = 2
            } else if let d = state.distance, let b = state.bearing {
                displayDistance = min(d, Self.maxDisplayDistance)
                // AR(gravityAndHeading)은 월드 축이 이미 진북 기준. 가상 화면은 기기 방향만큼 돌려 줌
                let angle = (isAR ? b : b - (state.heading ?? 0)) * .pi / 180
                let east = Float(sin(angle) * displayDistance)
                let north = Float(cos(angle) * displayDistance)
                target = camPos + SIMD3<Float>(east, 0, -north)
            } else {
                flag.isEnabled = false
                return
            }
            // 눈높이보다 약 0.6m 아래 (깃대 아래 끝이 대략 땅에 닿게)
            target.y = camPos.y - 0.6

            flag.isEnabled = true
            if !placed {
                flag.position = target
                placed = true
            } else {
                let t = Float(min(1, dt * 3))
                flag.position = simd_mix(flag.position, target, SIMD3<Float>(repeating: t))
            }

            // 멀수록 크게 (6m 넘으면 거리에 비례)
            var scale = Float(max(1, displayDistance / 6))
            if let start = pulseStartedAt {
                let p = (clock - start) / 0.45
                if p >= 1 { pulseStartedAt = nil } else { scale *= Float(1 + 0.6 * sin(p * .pi)) }
            }
            flag.scale = SIMD3<Float>(repeating: scale)

            // 번호는 항상 카메라 쪽을 보게
            let labelWorld = labelPivot.position(relativeTo: nil)
            let toCam = camPos - labelWorld
            labelPivot.orientation = simd_quatf(angle: atan2(toCam.x, toCam.z), axis: [0, 1, 0])
        }

        private func rebuildLabel(_ text: String) {
            label?.removeFromParent()
            let mesh = MeshResource.generateText(
                text,
                extrusionDepth: 0.01,
                font: .boldSystemFont(ofSize: 0.14),
                containerFrame: .zero,
                alignment: .center,
                lineBreakMode: .byClipping
            )
            let model = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .white)])
            let bounds = mesh.bounds
            model.position = [-bounds.center.x, -bounds.center.y, 0]
            labelPivot.addChild(model)
            label = model
        }

        /// 오리엔티어링 컨트롤 깃발: 삼각기둥, 옆면마다 대각선으로 흰색(위)·주황(아래) 반씩
        /// 뒷면도 보이도록 삼각형을 앞·뒤 두 방향으로 모두 넣음 (재질 0 = 흰색, 1 = 주황)
        private static func makePrismMesh(size s: Float) throws -> MeshResource {
            let r = s / sqrt(3)
            let corners: [SIMD2<Float>] = (0..<3).map { i in
                let a = Float(i) * 2 * .pi / 3 + .pi / 2
                return [r * cos(a), r * sin(a)]
            }
            var positions: [SIMD3<Float>] = []
            var indices: [UInt32] = []
            var faceMaterials: [UInt32] = []

            func addTriangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, material: UInt32) {
                for (p, q, w) in [(a, b, c), (a, c, b)] {
                    let base = UInt32(positions.count)
                    positions += [p, q, w]
                    indices += [base, base + 1, base + 2]
                    faceMaterials.append(material)
                }
            }

            for i in 0..<3 {
                // 바깥에서 봤을 때 c1 이 왼쪽, c0 이 오른쪽 모서리
                let left = corners[(i + 1) % 3], right = corners[i]
                let bl = SIMD3<Float>(left.x, 0, left.y), br = SIMD3<Float>(right.x, 0, right.y)
                let tl = SIMD3<Float>(left.x, s, left.y), tr = SIMD3<Float>(right.x, s, right.y)
                addTriangle(tl, bl, tr, material: 0)
                addTriangle(bl, br, tr, material: 1)
            }
            let top = corners.map { SIMD3<Float>($0.x, s, $0.y) }
            let bottom = corners.map { SIMD3<Float>($0.x, 0, $0.y) }
            addTriangle(top[0], top[1], top[2], material: 0)
            addTriangle(bottom[0], bottom[1], bottom[2], material: 1)

            var descriptor = MeshDescriptor(name: "ot-control-prism")
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.primitives = .triangles(indices)
            descriptor.materials = .perFace(faceMaterials)
            return try MeshResource.generate(from: [descriptor])
        }
    }
}
