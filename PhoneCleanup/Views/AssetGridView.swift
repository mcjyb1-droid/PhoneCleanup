import Photos
import SwiftUI

/// Live Photo·화면 갈무리·동영상 목록
struct AssetGridView: View {
    enum Kind { case live, screenshots, videos }
    let kind: Kind
    @EnvironmentObject var photos: PhotoStore
    @State private var selected: Set<String> = []
    @State private var sizes: [String: Int64] = [:]
    @State private var confirm = false

    private var assets: [PHAsset] {
        switch kind {
        case .live: return photos.live
        case .screenshots: return photos.screenshots
        case .videos: return photos.videos
        }
    }
    private var chosen: [PHAsset] { assets.filter { selected.contains($0.localIdentifier) } }
    private var size: Int64 { chosen.reduce(0) { $0 + (sizes[$1.localIdentifier] ?? 0) } }
    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 4)]

    var body: some View {
        ScrollView {
            if kind == .live && !assets.isEmpty {
                Text("움직임과 소리를 없애고 사진만 남깁니다. 촬영 날짜, 위치, 즐겨찾기, 앨범은 그대로 유지됩니다.")
                    .font(.subheadline).foregroundStyle(.secondary).padding()
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(assets, id: \.localIdentifier) { a in cell(a) }
            }
            .padding(4)
        }
        .overlay {
            if assets.isEmpty {
                ContentUnavailableView(photos.scanned ? "항목이 없습니다" : "아직 검사하지 않았습니다", systemImage: "photo",
                                       description: Text(photos.scanned ? "" : "첫 화면에서 '사진 검사 시작'을 눌러 주세요."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !assets.isEmpty {
                ActionBar(title: kind == .live ? "\(chosen.count)장 정지사진으로 바꾸기" : "\(chosen.count)개 삭제",
                          detail: selected.isEmpty ? "정리할 항목을 눌러 선택하세요." : "줄어드는 용량 약 \(sizeText(size))",
                          color: kind == .live ? Theme.accent : Theme.remove, enabled: !chosen.isEmpty) {
                    if kind == .live { confirm = true } else { Task { await photos.delete(chosen) } }
                }
            }
        }
        .confirmationDialog("움직임과 소리가 사라집니다", isPresented: $confirm, titleVisibility: .visible) {
            Button("\(chosen.count)장 바꾸기") { Task { await photos.convert(chosen) } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("원본 Live Photo는 '최근 삭제된 항목'에 남아 복구할 수 있습니다. 100장마다 한 번씩 아이폰이 삭제 확인을 묻습니다.")
        }
        .navigationTitle(kind == .live ? "Live Photo" : (kind == .screenshots ? "화면 갈무리" : "큰 동영상"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selected.count == assets.count ? "선택 해제" : "모두 선택") {
                    selected = selected.count == assets.count ? [] : Set(assets.map(\.localIdentifier))
                }
                .disabled(assets.isEmpty)
            }
        }
        .task(id: assets.count) { sizes = await photos.measure(assets, videoOnly: kind == .live) }
    }

    private func cell(_ a: PHAsset) -> some View {
        let id = a.localIdentifier, on = selected.contains(id)
        return Button {
            if on { selected.remove(id) } else { selected.insert(id) }
        } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { AssetImage(asset: a, side: 330) }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .topTrailing) { CheckMark(on: on, color: kind == .live ? Theme.accent : Theme.remove).padding(5) }
                .overlay(alignment: .bottomLeading) {
                    Text(label(a)).font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.5), in: Capsule()).padding(4)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "선택됨" : "선택 안 됨")
    }

    private func label(_ a: PHAsset) -> String {
        let s = sizes[a.localIdentifier].map(sizeText) ?? "…"
        guard kind == .videos else { return s }
        let t = Int(a.duration)
        return String(format: "%d:%02d", t / 60, t % 60) + "  " + s
    }
}
