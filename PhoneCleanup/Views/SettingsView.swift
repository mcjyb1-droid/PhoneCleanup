import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var photos: PhotoStore

    var body: some View {
        Form {
            Section {
                Picker("비슷함 기준", selection: $photos.sensitivity) {
                    ForEach(Sensitivity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("촬영 간격", selection: $photos.gapSeconds) {
                    Text("10초 이내").tag(10.0)
                    Text("1분 이내").tag(60.0)
                    Text("10분 이내").tag(600.0)
                }
            } header: { Text("비슷한 사진") } footer: {
                Text("서로 다른 사진이 함께 묶이면 '엄격'으로, 비슷한 사진이 빠지면 '느슨'으로 바꾼 뒤 다시 검사하세요.")
            }
            Section("개인정보") {
                Text("사진과 연락처는 아이폰 안에서만 분석하며 외부로 보내지 않습니다. 메일은 Gmail·네이버 서버와만 직접 통신합니다.").font(.subheadline)
                Button("권한 설정 열기") { openSettings() }
            }
            Section { Text("mcjyb 20261229").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("설정")
        .navigationBarTitleDisplayMode(.inline)
    }
}
