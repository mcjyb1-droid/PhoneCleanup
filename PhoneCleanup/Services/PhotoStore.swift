import Photos
import SwiftUI

@MainActor
final class PhotoStore: ObservableObject {
    enum Access { case unknown, denied, limited, full }

    @Published var access: Access = .unknown
    @Published var scanning = false
    @Published var scanned = false
    @Published var stage = ""
    @Published var progress = 0.0
    @Published var duplicates: [PhotoGroup] = []
    @Published var similar: [PhotoGroup] = []
    @Published var live: [PHAsset] = []
    @Published var screenshots: [PHAsset] = []
    @Published var videos: [PHAsset] = []
    @Published var sizes: [String: Int64] = [:]
    @Published var skipped = 0
    @Published var message: String?
    @Published var working = false
    @Published var workText = ""

    @AppStorage("sensitivity") var sensitivity: Sensitivity = .normal
    @AppStorage("gapSeconds") var gapSeconds = 60.0

    private var task: Task<Void, Never>?

    init() { updateAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    private func updateAccess(_ s: PHAuthorizationStatus) {
        switch s {
        case .authorized: access = .full
        case .limited: access = .limited
        case .denied, .restricted: access = .denied
        default: access = .unknown
        }
    }

    func start() {
        guard !scanning else { return }
        scanning = true
        stage = "사진 접근 확인 중"
        progress = 0
        task = Task {
            updateAccess(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
            guard access == .full || access == .limited else { scanning = false; return }
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false; scanning = false }
            loadLists()
            let level = sensitivity, gap = gapSeconds
            let job = Task.detached(priority: .userInitiated) {
                PhotoScanner.scan(sensitivity: level, gap: gap) { text, value in
                    Task { @MainActor [weak self] in
                        guard let self, value >= self.progress else { return }
                        self.stage = text
                        self.progress = value
                    }
                }
            }
            let r = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            duplicates = r.duplicates
            similar = r.similar
            skipped = r.skipped
            scanned = true
        }
    }

    func cancel() { task?.cancel() }

    private func loadLists() {
        func fetch(_ type: PHAssetMediaType, _ subtype: PHAssetMediaSubtype?) -> [PHAsset] {
            let o = PHFetchOptions()
            if let subtype { o.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", subtype.rawValue) }
            o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            var out: [PHAsset] = []
            PHAsset.fetchAssets(with: type, options: o).enumerateObjects { a, _, _ in out.append(a) }
            return out
        }
        live = fetch(.image, .photoLive).filter { $0.playbackStyle == .livePhoto }
        screenshots = fetch(.image, .photoScreenshot)
        videos = fetch(.video, nil).sorted { $0.duration * Double($0.pixelWidth * $0.pixelHeight) > $1.duration * Double($1.pixelWidth * $1.pixelHeight) }
    }

    /// 목록 화면에서 필요한 파일 크기를 뒤에서 계산
    func measure(_ assets: [PHAsset], videoOnly: Bool) async -> [String: Int64] {
        await Task.detached(priority: .utility) {
            var out: [String: Int64] = [:]
            for a in assets { out[a.localIdentifier] = videoOnly ? LivePhotoConverter.videoSize(a) : PhotoScanner.fileSize(a) }
            return out
        }.value
    }

    func delete(_ assets: [PHAsset]) async {
        guard !assets.isEmpty, !working else { return }
        working = true
        workText = "삭제하는 중"
        defer { working = false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            forget(Set(assets.map(\.localIdentifier)))
            message = "\(assets.count)개를 '최근 삭제된 항목'으로 옮겼습니다. 저장 공간은 사진 앱에서 '최근 삭제된 항목'을 비우면 바로 늘어납니다."
        } catch { report(error) }
    }

    func convert(_ assets: [PHAsset]) async {
        guard !assets.isEmpty, !working else { return }
        working = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer { working = false; UIApplication.shared.isIdleTimerDisabled = false }
        var done: [String] = [], attempted = 0
        do {
            // 임시 공간을 적게 쓰도록 100장씩 나눠 처리
            for start in stride(from: 0, to: assets.count, by: 100) {
                let part = Array(assets[start..<min(start + 100, assets.count)])
                workText = "변환 중 \(start)/\(assets.count)"
                let ids = try await LivePhotoConverter.convert(part) { n in
                    Task { @MainActor [weak self] in self?.workText = "변환 중 \(start + n)/\(assets.count)" }
                }
                attempted += part.count
                done += ids
                live.removeAll { ids.contains($0.localIdentifier) }
            }
            forget(Set(done))
            let missed = attempted - done.count
            message = "\(done.count)장을 정지사진으로 바꿨습니다." + (missed > 0 ? " \(missed)장은 읽지 못해 그대로 두었습니다." : "")
                + " 원본은 '최근 삭제된 항목'에 있습니다."
        } catch {
            forget(Set(done))
            report(error)
        }
    }

    private func forget(_ ids: Set<String>) {
        func clean(_ groups: [PhotoGroup]) -> [PhotoGroup] {
            groups.compactMap { g in
                var g = g
                g.assets.removeAll { ids.contains($0.localIdentifier) }
                g.keep.subtract(ids)
                if g.keep.isEmpty, let first = g.assets.first { g.keep = [first.localIdentifier]; g.bestID = first.localIdentifier }
                return g.assets.count > 1 ? g : nil
            }
        }
        duplicates = clean(duplicates)
        similar = clean(similar)
        live.removeAll { ids.contains($0.localIdentifier) }
        screenshots.removeAll { ids.contains($0.localIdentifier) }
        videos.removeAll { ids.contains($0.localIdentifier) }
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        if (error as? PHPhotosError)?.code == .userCancelled { message = "취소했습니다. 사진은 그대로입니다."; return }
        message = "처리하지 못했습니다. 사진은 그대로입니다.\n(\(error.localizedDescription))"
    }
}
