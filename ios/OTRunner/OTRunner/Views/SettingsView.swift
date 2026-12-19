import SwiftUI

/// [DB 설정] — Supabase Project URL·anon key 입력 (웹 관제 앱의 DB 설정 창과 같은 역할)
///
/// 입력값은 이 기기의 UserDefaults 에만 저장되고 코드·깃허브에는 들어가지 않습니다.
struct SettingsView: View {
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var anonKey = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://xxxx.supabase.co", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("anon key", text: $anonKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Supabase 접속 정보")
                } footer: {
                    Text("service_role 키는 넣지 마세요. 공개용 anon key 만 씁니다.")
                }

                Section {
                    Button("기기 저장값 지우기", role: .destructive) {
                        SupabaseConfig.clearDevice()
                        url = ""
                        anonKey = ""
                        onSaved()
                    }
                }
            }
            .navigationTitle("DB 설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        SupabaseConfig.saveToDevice(.init(url: url, anonKey: anonKey))
                        onSaved()
                        dismiss()
                    }
                    .disabled(!SupabaseConfig.Credentials(url: url, anonKey: anonKey).isValid)
                }
            }
            .onAppear {
                if let saved = SupabaseConfig.savedOnDevice() {
                    url = saved.url
                    anonKey = saved.anonKey
                }
            }
        }
    }
}
