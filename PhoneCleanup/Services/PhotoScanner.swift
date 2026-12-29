import CoreImage
import Photos
import UIKit
import Vision

/// 화면에 보이는 사진 묶음 하나
struct PhotoGroup: Identifiable {
    var id: String
    var assets: [PHAsset]
    var sizes: [String: Int64]
    var bestID: String
    var keep: Set<String>
    var notes: [String: String] = [:]

    var removable: [PHAsset] { assets.filter { !keep.contains($0.localIdentifier) } }
    var removableSize: Int64 { removable.reduce(0) { $0 + (sizes[$1.localIdentifier] ?? 0) } }
}

struct PhotoScanResult {
    var duplicates: [PhotoGroup] = []
    var similar: [PhotoGroup] = []
    var skipped = 0
}

enum Sensitivity: String, CaseIterable, Identifiable {
    case strict, normal, loose
    var id: String { rawValue }
    var title: String { ["strict": "엄격", "normal": "보통", "loose": "느슨"][rawValue]! }
    /// Vision 지문 거리(작을수록 비슷함)
    var threshold: Double { ["strict": 0.28, "normal": 0.40, "loose": 0.52][rawValue]! }
}

enum PhotoScanner {
    // MARK: 이미지 읽기

    /// 기기 안에 있는 축소 이미지만 사용한다(iCloud에서 내려받지 않음).
    static func image(_ asset: PHAsset, side: CGFloat, sharp: Bool = false) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.isNetworkAccessAllowed = false
        o.deliveryMode = sharp ? .highQualityFormat : .fastFormat
        o.resizeMode = .fast
        var out: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: .aspectFit, options: o) { image, _ in out = image?.cgImage }
        return out
    }

    static func gray(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var px = [UInt8](repeating: 0, count: width * height)
        let ok = px.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? px : nil
    }

    static func fileSize(_ asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(0) { $0 + size(of: $1) }
    }

    static func size(of r: PHAssetResource) -> Int64 {
        let known = r.responds(to: NSSelectorFromString("fileSize")) || class_getInstanceVariable(type(of: r), "_fileSize") != nil
        guard known, let n = r.value(forKey: "fileSize") as? NSNumber else { return 0 }
        return n.int64Value
    }

    // MARK: 지문 저장(두 번째 검사부터 빨라짐)

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("signatures-v1.plist")
    }

    private static func loadCache() -> [String: PhotoSignature] {
        guard let d = try? Data(contentsOf: cacheURL) else { return [:] }
        return (try? PropertyListDecoder().decode([String: PhotoSignature].self, from: d)) ?? [:]
    }

    private static func saveCache(_ c: [String: PhotoSignature]) {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        try? e.encode(c).write(to: cacheURL, options: .atomic)
    }

    // MARK: 병렬 처리

    private static func parallel<T>(_ count: Int, _ step: (Int) -> Void, _ work: @escaping (Int) -> T?) -> [T?] {
        var out = [T?](repeating: nil, count: count)
        let lock = NSLock()
        var start = 0
        while start < count {
            if Task.isCancelled { return out }
            let n = min(64, count - start), base = start
            DispatchQueue.concurrentPerform(iterations: n) { k in
                let v = autoreleasepool { work(base + k) }
                lock.lock(); out[base + k] = v; lock.unlock()
            }
            start += n
            step(start)
        }
        return out
    }

    // MARK: 검사

    static func scan(sensitivity: Sensitivity, gap: Double, progress: @escaping (String, Double) -> Void) -> PhotoScanResult {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(fetched.count)
        fetched.enumerateObjects { a, _, _ in assets.append(a) }
        var result = PhotoScanResult()
        guard !assets.isEmpty else { return result }

        // 1. 지문 만들기
        let cache = loadCache()
        let sigs: [PhotoSignature?] = parallel(assets.count, { progress("사진 읽는 중", 0.5 * Double($0) / Double(assets.count)) }) { i in
            let a = assets[i], mod = a.modificationDate?.timeIntervalSince1970 ?? 0
            if let c = cache[a.localIdentifier], c.modified == mod { return c }
            guard let img = image(a, side: 300), let g = gray(img, width: PhotoLogic.graySide, height: PhotoLogic.graySide) else { return nil }
            return PhotoSignature(hash: PhotoLogic.dHash(gray: g, side: PhotoLogic.graySide), gray: Data(g), modified: mod)
        }
        if Task.isCancelled { return result }
        result.skipped = sigs.filter { $0 == nil }.count
        var fresh: [String: PhotoSignature] = [:]
        for i in assets.indices { if let s = sigs[i] { fresh[assets[i].localIdentifier] = s } }
        saveCache(fresh)

        let infos = assets.map {
            PhotoInfo(id: $0.localIdentifier, date: $0.creationDate?.timeIntervalSince1970 ?? 0, width: $0.pixelWidth,
                      height: $0.pixelHeight, isFavorite: $0.isFavorite, isEdited: $0.hasAdjustments)
        }

        // 2. 중복 사진: 후보를 더 큰 이미지로 다시 확인
        progress("중복 사진 비교 중", 0.52)
        var removed = Set<Int>()
        for candidate in PhotoLogic.duplicateCandidates(infos, sigs) {
            if Task.isCancelled { return result }
            autoreleasepool {
                func detail(_ i: Int) -> Data? {
                    image(assets[i], side: 400).flatMap { gray($0, width: 128, height: 128) }.map { Data($0) }
                }
                guard let base = detail(candidate[0]) else { return }
                let size0 = fileSize(assets[candidate[0]])
                var group = [candidate[0]], sizes = [size0]
                for i in candidate.dropFirst() {
                    let s = fileSize(assets[i])
                    guard PhotoLogic.isCopy(infos[candidate[0]], infos[i], sizeA: size0, sizeB: s),
                          let d = detail(i), PhotoLogic.looksIdentical(base, d) else { continue }
                    group.append(i); sizes.append(s)
                }
                guard group.count > 1 else { return }
                let best = PhotoLogic.bestCopy(group, infos, sizes)
                let bestID = infos[group[best]].id
                let keep = Set(group.filter { infos[$0].isFavorite }.map { infos[$0].id } + [bestID])
                for (k, i) in group.enumerated() where k != best { removed.insert(i) }
                result.duplicates.append(PhotoGroup(
                    id: "d" + infos[candidate[0]].id, assets: group.map { assets[$0] },
                    sizes: Dictionary(uniqueKeysWithValues: zip(group.map { infos[$0].id }, sizes)),
                    bestID: bestID, keep: keep))
            }
        }

        // 3. 유사 사진: 화면 갈무리는 내용이 다를 수 있어 제외
        let pool = assets.indices.filter { sigs[$0] != nil && !removed.contains($0) && !assets[$0].mediaSubtypes.contains(.photoScreenshot) }
        let dates = pool.map { infos[$0].date }
        let near = pool.indices.map { k in
            (k > 0 && dates[k] - dates[k - 1] <= gap) || (k + 1 < pool.count && dates[k + 1] - dates[k] <= gap)
        }
        let prints: [VNFeaturePrintObservation?] = parallel(pool.count, { progress("비슷한 사진 찾는 중", 0.55 + 0.3 * Double($0) / Double(max(1, pool.count))) }) { k in
            guard near[k], let img = image(assets[pool[k]], side: 300) else { return nil }
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([request])
            return request.results?.first
        }
        if Task.isCancelled { return result }
        let clusters = PhotoLogic.similarClusters(dates: dates, gap: gap, threshold: sensitivity.threshold) { a, b in
            guard let pa = prints[a], let pb = prints[b] else { return nil }
            var d: Float = 0
            do { try pa.computeDistance(&d, to: pb) } catch { return nil }
            return Double(d)
        }

        // 4. 묶음마다 가장 잘 나온 사진 고르기
        let groups: [PhotoGroup?] = parallel(clusters.count, { progress("베스트 사진 고르는 중", 0.85 + 0.15 * Double($0) / Double(max(1, clusters.count))) }) { c in
            let members = clusters[c].map { pool[$0] }
            let q = members.map { quality(assets[$0]) }
            let scores = PhotoLogic.scores(q, favorite: members.map { infos[$0].isFavorite })
            let best = scores.indices.max { scores[$0] < scores[$1] } ?? 0
            let bestID = infos[members[best]].id
            var notes: [String: String] = [:], sizes: [String: Int64] = [:]
            for (k, i) in members.enumerated() {
                sizes[infos[i].id] = fileSize(assets[i])
                if q[k].closedEyes > 0 { notes[infos[i].id] = "눈 감음" }
                else if q[k].sharpness < 0.6 * q[best].sharpness { notes[infos[i].id] = "흐림" }
            }
            let keep = Set(members.filter { infos[$0].isFavorite }.map { infos[$0].id } + [bestID])
            return PhotoGroup(id: "s" + infos[members[0]].id, assets: members.map { assets[$0] }, sizes: sizes,
                              bestID: bestID, keep: keep, notes: notes)
        }
        result.similar = groups.compactMap { $0 }.reversed()
        result.duplicates.reverse()
        progress("완료", 1)
        return result
    }

    private static let ciContext = CIContext()

    static func quality(_ asset: PHAsset) -> PhotoQuality {
        var q = PhotoQuality()
        guard let img = image(asset, side: 1024, sharp: true) ?? image(asset, side: 600) else { return q }
        // 해상도가 달라도 비교할 수 있게 같은 크기로 맞춘 뒤 선명도를 잰다.
        let w = 512, h = max(3, 512 * img.height / max(1, img.width))
        if let g = gray(img, width: w, height: h) {
            let s = PhotoLogic.sharpness(gray: g, width: w, height: h)
            q.sharpness = s.sharp
            q.brightness = s.bright
        }
        let faceRequest = VNDetectFaceCaptureQualityRequest()
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([faceRequest])
        let faces = (faceRequest.results ?? []).filter { $0.boundingBox.width > 0.04 }
        q.faceCount = faces.count
        if !faces.isEmpty {
            let v = faces.map { Double($0.faceCaptureQuality ?? 0) }
            q.faceQuality = (v.reduce(0, +) / Double(v.count) + (v.min() ?? 0)) / 2
            let detector = CIDetector(ofType: CIDetectorTypeFace, context: ciContext, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            let features = detector?.features(in: CIImage(cgImage: img), options: [CIDetectorEyeBlink: true, CIDetectorSmile: true]) ?? []
            for case let f as CIFaceFeature in features {
                if f.leftEyeClosed && f.rightEyeClosed { q.closedEyes += 1 }
                if f.hasSmile { q.smiles += 1 }
            }
            q.closedEyes = min(q.closedEyes, q.faceCount)
            q.smiles = min(q.smiles, q.faceCount)
        }
        return q
    }
}
