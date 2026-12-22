import CoreLocation
import SwiftUI

/// 현장 답사 화면 — 오프라인 지도 + GPS 위에 지형지물·등고선 수정 핀을 찍어 저장하고 서버로 보냄
///
/// - iPad(넓은 화면): 왼쪽 도구 막대(종류·추가 방법) + 아래 막대(상태·전송)
/// - iPhone(좁은 화면): 아래 막대에 종류·추가 버튼을 모두 넣음
/// - 핀은 찍거나 고칠 때마다 `Documents/survey_edits/{versionId}.json`에 바로 저장
struct FieldSurveyView: View {
    let course: OTCourse

    @EnvironmentObject private var manager: OfflineCourseManager
    @State private var data: LocalCourseData?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let data {
                FieldSurveyContent(course: data.manifest.course, data: data)
            } else if let loadError {
                ContentUnavailableView("지도를 열 수 없습니다", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView("지도 불러오는 중…")
            }
        }
        .navigationTitle("현장 답사 · \(course.name)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard data == nil else { return }
        do {
            if !manager.isSavedOffline(course.id) {
                try await manager.saveOffline(course)
            }
            data = try manager.loadLocal(course.id)
        } catch {
            loadError = error.localizedDescription
        }
    }
}

/// 지도 자료를 읽은 뒤의 답사 화면 (지도 버전별 답사 관리자를 여기서 만듦)
private struct FieldSurveyContent: View {
    let course: OTCourse
    let data: LocalCourseData

    @StateObject private var survey: FieldSurveyManager
    @StateObject private var tracker = LocationTracker()
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var tool: SurveyType = .boulder
    /// 켜져 있으면 지도를 탭한 곳에 핀 추가, 꺼져 있으면 탭은 핀 고르기만
    @State private var tapToAdd = true
    @State private var selectedId: String?
    @State private var recenterToken = 0
    @State private var showList = false
    @State private var deleteTarget: SurveyEdit?

    /// 서버로 보낼 수 있는 실제 지도 버전 id (없으면 기기 저장만)
    private let serverVersionId: String?

    init(course: OTCourse, data: LocalCourseData) {
        self.course = course
        self.data = data
        serverVersionId = course.resolvedVersionId
        _survey = StateObject(wrappedValue: FieldSurveyManager(
            versionId: course.resolvedVersionId ?? "course-\(course.id)",
            mapId: course.mapId ?? course.map?.id,
            courseId: course.id
        ))
    }

    private var isWide: Bool { sizeClass == .regular }
    private var selected: SurveyEdit? { survey.edits.first { $0.id == selectedId } }
    private var canUpload: Bool { serverVersionId != nil && SupabaseConfig.isConfigured && survey.pendingCount > 0 && !survey.isUploading }

    private var overlay: MapOverlay {
        MapOverlay(surveyPins: survey.edits.map {
            .init(id: $0.id, longitude: $0.longitude, latitude: $0.latitude, type: $0.type, synced: $0.isSynced, selected: $0.id == selectedId)
        })
    }

    var body: some View {
        MapLibreMapView(
            features: data.features,
            controls: data.controls,
            droneTileUrl: data.manifest.course.droneTileUrl,
            showsUserLocation: true,
            recenterToken: recenterToken,
            overlay: overlay,
            onMapTap: handleMapTap
        )
        .ignoresSafeArea(edges: [.horizontal, .bottom])
        .overlay(alignment: .leading) {
            if isWide { toolRail.padding(.leading, 12) }
        }
        .overlay(alignment: isWide ? .topTrailing : .top) {
            if let selected {
                SurveyEditCard(
                    edit: selected,
                    onType: { survey.update(selected.id, type: $0) },
                    onMemo: { survey.update(selected.id, memo: $0) },
                    onDelete: { deleteTarget = selected },
                    onClose: { selectedId = nil }
                )
                .id(selected.id)
                .frame(maxWidth: isWide ? 360 : .infinity)
                .padding(12)
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 12) {
                    Button { showList = true } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel("답사 목록")
                    Button { recenterToken += 1 } label: { Image(systemName: "location.north.line") }
                        .accessibilityLabel("내 위치로")
                }
            }
        }
        .sheet(isPresented: $showList) {
            SurveyListSheet(edits: survey.edits) { id in
                selectedId = id
                showList = false
            } onDelete: { survey.delete($0) }
        }
        .confirmationDialog("이 답사 핀을 지울까요?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
            Button("삭제", role: .destructive) {
                if let id = deleteTarget?.id {
                    survey.delete(id)
                    if selectedId == id { selectedId = nil }
                }
                deleteTarget = nil
            }
        } message: {
            if deleteTarget?.isSynced == true {
                Text("이미 서버로 보낸 핀입니다. 기기에서만 지워지고 서버 자료는 남습니다.")
            }
        }
        .onAppear { tracker.start() }
        .onDisappear { tracker.stop() }
        .task { await runSmokeIfRequested() }
    }

    // MARK: - 도구 막대 (iPad 왼쪽)

    private var toolRail: some View {
        VStack(spacing: 6) {
            ForEach(SurveyType.allCases) { type in
                Button { tool = type } label: {
                    VStack(spacing: 3) {
                        Image(systemName: type.systemImage).font(.title3)
                        Text(type.label).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(width: 68, height: 54)
                    .background(tool == type ? Color.orange : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(tool == type ? Color.white : Color.primary)
                }
                .accessibilityLabel("\(type.label) 고르기")
            }
            Divider().frame(width: 60).padding(.vertical, 4)
            Button { tapToAdd.toggle() } label: {
                VStack(spacing: 3) {
                    Image(systemName: tapToAdd ? "hand.tap.fill" : "hand.tap").font(.title3)
                    Text(tapToAdd ? "터치 추가" : "고르기만").font(.caption2.bold())
                }
                .frame(width: 68, height: 54)
                .background(tapToAdd ? Color.blue.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            }
            Button(action: addAtGPS) {
                VStack(spacing: 3) {
                    Image(systemName: "location.fill").font(.title3)
                    Text("현재 위치").font(.caption2.bold())
                }
                .frame(width: 68, height: 54)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            }
            .disabled(tracker.smoothedLocation == nil)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 아래 막대

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if !isWide {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SurveyType.allCases) { type in
                            Button { tool = type } label: {
                                Label(type.label, systemImage: type.systemImage)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(tool == type ? Color.orange : Color.secondary.opacity(0.15), in: Capsule())
                                    .foregroundStyle(tool == type ? Color.white : Color.primary)
                            }
                        }
                    }
                }
                HStack {
                    Toggle(isOn: $tapToAdd) { Label("터치로 추가", systemImage: "hand.tap") }
                        .toggleStyle(.button)
                    Spacer()
                    Button(action: addAtGPS) { Label("현재 위치에 추가", systemImage: "location.fill") }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .disabled(tracker.smoothedLocation == nil)
                }
                .font(.subheadline)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(tool.label) · \(tapToAdd ? "지도를 탭하면 추가" : "탭하면 핀 고르기")")
                        .font(.subheadline.bold())
                    HStack(spacing: 8) {
                        Text("핀 \(survey.edits.count)개 · 미전송 \(survey.pendingCount)개")
                        if let acc = tracker.accuracy {
                            Text("GPS ±\(Int(acc.rounded()))m")
                                .foregroundStyle(tracker.isAccuracyPoor ? Color.orange : Color.secondary)
                        } else {
                            Text(tracker.isDenied ? "위치 권한 꺼짐" : "GPS 찾는 중…")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await survey.uploadPending() }
                } label: {
                    HStack(spacing: 6) {
                        if survey.isUploading { ProgressView().controlSize(.small) }
                        Label("답사 데이터 서버 전송", systemImage: "icloud.and.arrow.up")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(!canUpload)
            }

            if let message = uploadHint ?? survey.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    /// 전송 버튼이 꺼진 이유
    private var uploadHint: String? {
        if serverVersionId == nil { return "이 코스에 지도 버전이 없어 기기에만 저장됩니다." }
        if !SupabaseConfig.isConfigured { return "DB 설정이 없어 기기에만 저장됩니다. 코스 목록 톱니바퀴에서 설정하면 보낼 수 있습니다." }
        return nil
    }

    // MARK: - 동작

    private func handleMapTap(_ coordinate: CLLocationCoordinate2D, hitId: String?) {
        if let hitId {
            selectedId = hitId
        } else if tapToAdd {
            let edit = survey.add(type: tool, latitude: coordinate.latitude, longitude: coordinate.longitude, accuracyM: nil, source: .tap)
            selectedId = edit.id
        } else {
            selectedId = nil
        }
    }

    private func addAtGPS() {
        guard let loc = tracker.smoothedLocation else {
            survey.message = "GPS 위치를 아직 받지 못했습니다."
            return
        }
        let edit = survey.add(type: tool, latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                              accuracyM: tracker.accuracy, source: .gps)
        selectedId = edit.id
    }

    /// 디버그 빌드 화면 점검용: `-OTSmoke survey` — 핀이 없으면 GPS 1개 + 터치 2개를 찍고 마지막 핀을 고름
    private func runSmokeIfRequested() async {
        #if DEBUG
        guard UserDefaults.standard.string(forKey: "OTSmoke") == "survey", survey.edits.isEmpty else { return }
        for _ in 0..<20 where tracker.smoothedLocation == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        tool = .boulder
        addAtGPS()
        survey.update(selectedId ?? "", memo: "허리 높이 바위 2개")
        if let c = data.controls.first {
            let cliff = survey.add(type: .cliff, latitude: c.latitude + 0.0004, longitude: c.longitude + 0.0006, accuracyM: nil, source: .tap)
            survey.update(cliff.id, memo: "높이 약 3m")
        }
        if let c = data.controls.last {
            let note = survey.add(type: .contourNote, latitude: c.latitude + 0.0005, longitude: c.longitude - 0.0009,
                                  accuracyM: nil, source: .tap, memo: "등고선이 실제보다 5m쯤 북쪽으로 그려짐")
            selectedId = note.id
        }
        #endif
    }
}

// MARK: - 핀 편집 카드

private struct SurveyEditCard: View {
    let edit: SurveyEdit
    let onType: (SurveyType) -> Void
    let onMemo: (String) -> Void
    let onDelete: () -> Void
    let onClose: () -> Void

    @State private var memo: String

    init(edit: SurveyEdit, onType: @escaping (SurveyType) -> Void, onMemo: @escaping (String) -> Void,
         onDelete: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.edit = edit
        self.onType = onType
        self.onMemo = onMemo
        self.onDelete = onDelete
        self.onClose = onClose
        _memo = State(initialValue: edit.memo)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(edit.type.label, systemImage: edit.type.systemImage)
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                Text(edit.isSynced ? "전송됨" : "미전송")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(edit.isSynced ? Color.green.opacity(0.8) : Color.orange.opacity(0.8), in: Capsule())
                    .foregroundStyle(.white)
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("닫기")
            }
            Picker("종류", selection: Binding(get: { edit.type }, set: onType)) {
                ForEach(SurveyType.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            TextField("메모 (예: 큰 바위 2개, 등고선 5m 남쪽)", text: $memo, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .onChange(of: memo) { _, new in onMemo(new) }
            HStack {
                Text(locationText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("삭제", role: .destructive, action: onDelete)
                    .font(.caption.bold())
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 4, y: 2)
    }

    private var locationText: String {
        let how = edit.source == .gps ? "GPS" + (edit.accuracyM.map { " ±\(Int($0.rounded()))m" } ?? "") : "터치"
        return String(format: "%@ · %.6f, %.6f", how, edit.latitude, edit.longitude)
    }
}

// MARK: - 답사 목록

private struct SurveyListSheet: View {
    let edits: [SurveyEdit]
    let onSelect: (String) -> Void
    let onDelete: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if edits.isEmpty {
                    ContentUnavailableView("답사 핀이 없습니다", systemImage: "mappin.slash", description: Text("지도를 탭하거나 [현재 위치]로 추가하세요."))
                }
                ForEach(edits.sorted { $0.createdAt > $1.createdAt }) { e in
                    Button { onSelect(e.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: e.type.systemImage)
                                .foregroundStyle(.orange)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.type.label).font(.body.bold())
                                if !e.memo.isEmpty {
                                    Text(e.memo).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Spacer()
                            Image(systemName: e.isSynced ? "checkmark.icloud.fill" : "icloud.slash")
                                .foregroundStyle(e.isSynced ? Color.green : Color.orange)
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("삭제", role: .destructive) { onDelete(e.id) }
                    }
                }
            }
            .navigationTitle("답사 목록 (\(edits.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
        }
    }
}
