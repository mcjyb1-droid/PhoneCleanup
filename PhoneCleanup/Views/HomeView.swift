import Photos
import SwiftUI

struct HomeView: View {
    @EnvironmentObject var photos: PhotoStore
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var contacts: ContactStore
    @State private var used: Int64 = 0
    @State private var total: Int64 = 1
    @Environment(\.scenePhase) private var phase

    private var duplicateSize: Int64 { photos.duplicates.reduce(0) { $0 + $1.removableSize } }
    private var similarSize: Int64 { photos.similar.reduce(0) { $0 + $1.removableSize } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    storage
                    scanCard
                    if photos.access == .denied {
                        permission("사진에 접근할 수 없습니다. 설정에서 사진 권한을 '모든 사진'으로 바꿔 주세요.")
                    } else if photos.access == .limited {
                        permission("일부 사진만 허용되어 있습니다. 전체를 정리하려면 '모든 사진'으로 바꿔 주세요.")
                    }
                    NavigationLink { GroupListView(kind: .duplicate) } label: {
                        row("중복 사진", icon: "square.on.square", detail: groupText(photos.duplicates, duplicateSize),
                            thumbs: photos.duplicates.prefix(3).compactMap(\.assets.first))
                    }
                    NavigationLink { GroupListView(kind: .similar) } label: {
                        row("비슷한 사진", icon: "photo.stack", detail: groupText(photos.similar, similarSize),
                            thumbs: photos.similar.prefix(3).compactMap(\.assets.first))
                    }
                    NavigationLink { AssetGridView(kind: .live) } label: {
                        row("Live Photo → 정지사진", icon: "livephoto", detail: countText(photos.live), thumbs: Array(photos.live.prefix(3)))
                    }
                    NavigationLink { AssetGridView(kind: .screenshots) } label: {
                        row("화면 갈무리", icon: "camera.viewfinder", detail: countText(photos.screenshots), thumbs: Array(photos.screenshots.prefix(3)))
                    }
                    NavigationLink { AssetGridView(kind: .videos) } label: {
                        row("큰 동영상", icon: "video", detail: countText(photos.videos), thumbs: Array(photos.videos.prefix(3)))
                    }
                    NavigationLink { MailView() } label: {
                        row("광고·스팸 메일", icon: "envelope.badge", detail: mailText, thumbs: [])
                    }
                    NavigationLink { ContactsView() } label: {
                        row("중복 연락처", icon: "person.2", detail: contactText, thumbs: [])
                    }
                }
                .buttonStyle(.plain)
                .padding()
            }
            .background(Theme.page)
            .navigationTitle("폰 정리")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape").accessibilityLabel("설정") }
                }
            }
        }
        .onAppear(perform: readStorage)
        .onChange(of: phase) { _, new in if new == .active { readStorage() } }
        .onChange(of: photos.working) { _, new in if !new { readStorage() } }
        .notice($photos.message)
        .overlay { if photos.working { WorkingOverlay(text: photos.workText) } }
    }

    private var storage: some View {
        let ratio = Double(used) / Double(max(total, 1))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(sizeText(max(0, total - used))).font(.system(size: 34, weight: .bold, design: .rounded))
                Text("남음").foregroundStyle(.secondary)
                Spacer()
                Text("전체 \(sizeText(total))").font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, max(0, ratio))).tint(ratio > 0.9 ? Theme.remove : Theme.accent)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var scanCard: some View {
        VStack(spacing: 10) {
            if photos.scanning {
                HStack {
                    Text(photos.stage)
                    Spacer()
                    Text("\(Int(photos.progress * 100))%").monospacedDigit()
                }
                .font(.subheadline)
                ProgressView(value: photos.progress)
                Text("검사하는 동안 이 화면을 켜 두세요.").font(.footnote).foregroundStyle(.secondary)
                Button("중지") { photos.cancel() }.buttonStyle(.bordered)
            } else {
                Button { photos.start() } label: {
                    Text(photos.scanned ? "사진 다시 검사" : "사진 검사 시작").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                if photos.scanned && photos.skipped > 0 {
                    Text("\(photos.skipped)장은 iCloud에만 있어 비교하지 못했습니다.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func permission(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.subheadline)
            Button("설정 열기") { openSettings() }.buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func row(_ title: String, icon: String, detail: String, thumbs: [PHAsset]) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            HStack(spacing: -14) {
                ForEach(thumbs, id: \.localIdentifier) { a in
                    AssetImage(asset: a, side: 120).frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.card, lineWidth: 2))
                }
            }
            .accessibilityHidden(true)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

    private func groupText(_ g: [PhotoGroup], _ size: Int64) -> String {
        guard photos.scanned else { return "검사 전" }
        if g.isEmpty { return "정리할 사진 없음" }
        return "\(g.reduce(0) { $0 + $1.removable.count })장, \(sizeText(size))"
    }

    private func countText(_ a: [PHAsset]) -> String {
        guard photos.scanned || !a.isEmpty else { return "검사 전" }
        return a.isEmpty ? "없음" : "\(a.count)개"
    }

    private var mailText: String {
        if mail.accounts.isEmpty { return "Gmail·네이버 계정 연결" }
        if mail.results.isEmpty { return "계정 \(mail.accounts.count)개, 검사 전" }
        return "정리 대상 \(mail.results.values.reduce(0) { $0 + $1.groups.reduce(0) { $0 + $1.items.count } })통"
    }

    private var contactText: String {
        guard contacts.scanned else { return "검사 전" }
        return contacts.groups.isEmpty ? "중복 없음" : "\(contacts.groups.count)묶음"
    }

    private func readStorage() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let t = v.volumeTotalCapacity, let free = v.volumeAvailableCapacityForImportantUsage else { return }
        total = Int64(t)
        used = Int64(t) - free
    }
}
