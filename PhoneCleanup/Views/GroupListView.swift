import Photos
import SwiftUI

/// 중복 사진·비슷한 사진 목록
struct GroupListView: View {
    enum Kind { case duplicate, similar }
    let kind: Kind
    @EnvironmentObject var photos: PhotoStore
    @State private var preview: PreviewTarget?

    struct PreviewTarget: Identifiable {
        var groupID: String
        var assetID: String
        var id: String { groupID + assetID }
    }

    private var groups: [PhotoGroup] { kind == .duplicate ? photos.duplicates : photos.similar }
    private var removable: [PHAsset] { groups.flatMap(\.removable) }
    private var size: Int64 { groups.reduce(0) { $0 + $1.removableSize } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text(kind == .duplicate
                     ? "같은 사진의 사본입니다. 화질이 가장 좋은 한 장을 남기고 나머지를 선택해 두었습니다."
                     : "비슷한 순간에 찍은 사진입니다. 선명도, 얼굴, 눈 감음을 살펴 베스트 한 장을 골랐습니다. 사진을 누르면 남길지 지울지 바꿀 수 있습니다.")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(groups) { g in section(g) }
            }
            .padding()
        }
        .background(Theme.page)
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView(photos.scanned ? "정리할 사진이 없습니다" : "아직 검사하지 않았습니다", systemImage: "photo.on.rectangle",
                                       description: Text(photos.scanned ? "" : "첫 화면에서 '사진 검사 시작'을 눌러 주세요."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !groups.isEmpty {
                ActionBar(title: "\(removable.count)장 삭제 (\(sizeText(size)))", detail: "삭제한 사진은 '최근 삭제된 항목'에서 복구할 수 있습니다.",
                          enabled: !removable.isEmpty) { Task { await photos.delete(removable) } }
            }
        }
        .navigationTitle(kind == .duplicate ? "중복 사진" : "비슷한 사진")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("선택") {
                    Button("추천대로 선택") { update { g in g.keep = Set(g.assets.filter { $0.isFavorite }.map(\.localIdentifier) + [g.bestID]) } }
                    Button("모두 선택 해제") { update { g in g.keep = Set(g.assets.map(\.localIdentifier)) } }
                }
                .disabled(groups.isEmpty)
            }
        }
        .sheet(item: $preview) { p in
            if let g = groups.first(where: { $0.id == p.groupID }) {
                PreviewView(assets: g.assets, start: p.assetID, isRemoved: { id in isRemoved(g.id, id) },
                            canRemove: g.keep.count > 1, toggle: { id in toggle(g.id, id) })
            }
        }
    }

    private func section(_ g: PhotoGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(g.assets.first?.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "날짜 없음").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(g.assets.count)장").font(.subheadline).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(g.assets, id: \.localIdentifier) { a in cell(g, a) }
                }
            }
        }
    }

    private func cell(_ g: PhotoGroup, _ a: PHAsset) -> some View {
        let id = a.localIdentifier
        let remove = !g.keep.contains(id)
        return VStack(alignment: .leading, spacing: 4) {
            Button { toggle(g.id, id) } label: {
                AssetImage(asset: a, side: 420)
                    .frame(width: 136, height: 176)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(remove ? Theme.remove : (id == g.bestID ? Theme.accent : .clear), lineWidth: 3))
                    .overlay(alignment: .topTrailing) { CheckMark(on: remove).padding(6) }
                    .overlay(alignment: .topLeading) {
                        if id == g.bestID {
                            Text(kind == .duplicate ? "원본" : "베스트").font(.caption.bold()).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Theme.accent, in: Capsule()).padding(6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottomTrailing) {
                Button { preview = PreviewTarget(groupID: g.id, assetID: id) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.bold()).foregroundStyle(.white)
                        .frame(width: 36, height: 36).background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain).padding(4).accessibilityLabel("크게 보기")
            }
            HStack(spacing: 4) {
                Text(sizeText(g.sizes[id] ?? 0))
                if a.isFavorite { Image(systemName: "heart.fill").accessibilityLabel("즐겨찾기") }
                if let n = g.notes[id] { Text(n).foregroundStyle(Theme.remove) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityLabel(remove ? "삭제할 사진" : "남길 사진")
    }

    private func isRemoved(_ group: String, _ id: String) -> Bool {
        guard let g = groups.first(where: { $0.id == group }) else { return false }
        return !g.keep.contains(id)
    }

    /// 묶음마다 최소 한 장은 남긴다.
    private func toggle(_ group: String, _ id: String) {
        update { g in
            guard g.id == group else { return }
            if g.keep.contains(id) {
                if g.keep.count > 1 { g.keep.remove(id) } else { photos.message = "묶음마다 한 장은 남겨야 합니다. 다른 사진을 먼저 남김으로 바꿔 주세요." }
            } else { g.keep.insert(id) }
        }
    }

    private func update(_ change: (inout PhotoGroup) -> Void) {
        if kind == .duplicate {
            for i in photos.duplicates.indices { change(&photos.duplicates[i]) }
        } else {
            for i in photos.similar.indices { change(&photos.similar[i]) }
        }
    }
}

/// 크게 넘겨 보며 비교
struct PreviewView: View {
    let assets: [PHAsset]
    @State var current: String
    let isRemoved: (String) -> Bool
    let canRemove: Bool
    let toggle: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(assets: [PHAsset], start: String, isRemoved: @escaping (String) -> Bool, canRemove: Bool, toggle: @escaping (String) -> Void) {
        self.assets = assets
        _current = State(initialValue: start)
        self.isRemoved = isRemoved
        self.canRemove = canRemove
        self.toggle = toggle
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $current) {
                ForEach(assets, id: \.localIdentifier) { a in
                    AssetImage(asset: a, side: 1600, fill: false).tag(a.localIdentifier)
                }
            }
            .tabViewStyle(.page)
            .background(Color.black)
            .safeAreaInset(edge: .bottom) {
                let removed = isRemoved(current)
                ActionBar(title: removed ? "남기기로 바꾸기" : "삭제로 바꾸기", detail: removed ? "지금: 삭제 예정" : (canRemove ? "지금: 남김" : "지금: 남김 (묶음마다 한 장은 남겨야 합니다)"),
                          color: removed ? Theme.accent : Theme.remove, enabled: removed || canRemove) { toggle(current) }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } } }
        }
    }
}
