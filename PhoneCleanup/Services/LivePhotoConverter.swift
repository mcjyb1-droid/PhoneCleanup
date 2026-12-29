import Photos

/// Live Photo를 일반 사진으로 바꾼다. 새 사진 저장과 원본 삭제를 한 번에 처리해,
/// 사용자가 삭제를 거절하면 새 사진도 저장되지 않는다.
enum LivePhotoConverter {
    struct Prepared {
        var asset: PHAsset
        var file: URL
        var name: String
        var type: String
        var albums: [PHAssetCollection]
    }

    static func videoSize(_ asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset)
            .filter { $0.type == .pairedVideo || $0.type == .fullSizePairedVideo }
            .reduce(0) { $0 + PhotoScanner.size(of: $1) }
    }

    /// 돌려주는 값: 변환에 성공한 원본의 식별자
    static func convert(_ assets: [PHAsset], progress: @escaping (Int) -> Void) async throws -> [String] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("still-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var ready: [Prepared] = []
        for (i, asset) in assets.enumerated() {
            try Task.checkCancellation()
            let resources = PHAssetResource.assetResources(for: asset)
            // 편집한 사진은 편집된 모습으로 저장한다.
            if let r = resources.first(where: { $0.type == .fullSizePhoto }) ?? resources.first(where: { $0.type == .photo }) {
                let original = resources.first { $0.type == .photo }?.originalFilename ?? r.originalFilename
                let ext = (r.originalFilename as NSString).pathExtension
                let name = (original as NSString).deletingPathExtension + (ext.isEmpty ? "" : "." + ext)
                let file = dir.appendingPathComponent("\(i)" + (ext.isEmpty ? "" : "." + ext))
                let o = PHAssetResourceRequestOptions()
                o.isNetworkAccessAllowed = true
                do {
                    try await PHAssetResourceManager.default().writeData(for: r, toFile: file, options: o)
                    var albums: [PHAssetCollection] = []
                    PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
                        .enumerateObjects { c, _, _ in if c.canPerform(.addContent) { albums.append(c) } }
                    ready.append(Prepared(asset: asset, file: file, name: name, type: r.uniformTypeIdentifier, albums: albums))
                } catch {
                    // 읽지 못한 사진은 건드리지 않고 건너뛴다.
                }
            }
            progress(i + 1)
        }
        guard !ready.isEmpty else { return [] }
        let list = ready
        try await PHPhotoLibrary.shared().performChanges {
            for p in list {
                let request = PHAssetCreationRequest.forAsset()
                let o = PHAssetResourceCreationOptions()
                o.originalFilename = p.name
                o.uniformTypeIdentifier = p.type
                request.addResource(with: .photo, fileURL: p.file, options: o)
                request.creationDate = p.asset.creationDate
                request.location = p.asset.location
                request.isFavorite = p.asset.isFavorite
                if let placeholder = request.placeholderForCreatedAsset {
                    for album in p.albums {
                        PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                    }
                }
            }
            PHAssetChangeRequest.deleteAssets(list.map(\.asset) as NSArray)
        }
        return list.map(\.asset.localIdentifier)
    }
}
