import Foundation

/// 사진 비교에 쓰는 지문(작은 흑백 축소본 + 차이 해시)
struct PhotoSignature: Codable {
    var hash: UInt64
    var gray: Data          // 32x32
    var modified: Double
}

struct PhotoInfo {
    var id: String
    var date: Double        // 촬영 시각(초)
    var width: Int
    var height: Int
    var isFavorite: Bool
    var isEdited: Bool
    var pixels: Int { width * height }
    var aspect: Double { height == 0 ? 0 : Double(width) / Double(height) }
}

struct PhotoQuality {
    var sharpness: Double = 0      // 클수록 선명
    var faceCount: Int = 0
    var faceQuality: Double = 0    // 0~1, 가장 나쁜 얼굴 기준에 가까운 평균
    var closedEyes: Int = 0        // 눈 감은 사람 수
    var smiles: Int = 0
    var brightness: Double = 0.5   // 0~1
}

enum PhotoLogic {
    static let graySide = 32

    /// size x size 흑백 배열에서 64비트 dHash 계산
    static func dHash(gray: [UInt8], side: Int) -> UInt64 {
        // 9x8 칸 평균으로 줄인 뒤 옆 칸과 비교
        var cells = [Double](repeating: 0, count: 72)
        for row in 0..<8 {
            let y0 = row * side / 8, y1 = max(y0 + 1, (row + 1) * side / 8)
            for col in 0..<9 {
                let x0 = col * side / 9, x1 = max(x0 + 1, (col + 1) * side / 9)
                var sum = 0
                for y in y0..<y1 { for x in x0..<x1 { sum += Int(gray[y * side + x]) } }
                cells[row * 9 + col] = Double(sum) / Double((y1 - y0) * (x1 - x0))
            }
        }
        var hash: UInt64 = 0
        for row in 0..<8 {
            for col in 0..<8 {
                hash <<= 1
                if cells[row * 9 + col] > cells[row * 9 + col + 1] { hash |= 1 }
            }
        }
        return hash
    }

    /// 두 흑백 배열의 평균 차이와, 크게 다른 점의 비율
    static func difference(_ a: Data, _ b: Data) -> (mean: Double, outliers: Double) {
        guard a.count == b.count, !a.isEmpty else { return (255, 1) }
        var sum = 0, out = 0
        a.withUnsafeBytes { (pa: UnsafeRawBufferPointer) in
            b.withUnsafeBytes { (pb: UnsafeRawBufferPointer) in
                for i in 0..<pa.count {
                    let d = abs(Int(pa[i]) - Int(pb[i]))
                    sum += d
                    if d > 28 { out += 1 }
                }
            }
        }
        return (Double(sum) / Double(a.count), Double(out) / Double(a.count))
    }

    static func looksIdentical(_ a: Data, _ b: Data) -> Bool {
        let d = difference(a, b)
        return d.mean <= 3.5 && d.outliers <= 0.004
    }

    /// 중복 후보 묶음. 기준 사진과 직접 같은 것만 묶어 연쇄 오류를 막는다.
    static func duplicateCandidates(_ items: [PhotoInfo], _ sigs: [PhotoSignature?]) -> [[Int]] {
        let valid = items.indices.filter { sigs[$0] != nil }
        let hashes = valid.map { sigs[$0]!.hash }
        var used = [Bool](repeating: false, count: valid.count)
        var groups: [[Int]] = []
        for i in valid.indices where !used[i] {
            if Task.isCancelled { return [] }
            var group = [valid[i]]
            let h = hashes[i]
            let a = items[valid[i]]
            for j in (i + 1)..<max(i + 1, valid.count) where !used[j] {
                if (h ^ hashes[j]).nonzeroBitCount > 4 { continue }
                let b = items[valid[j]]
                if abs(a.aspect - b.aspect) > 0.015 { continue }
                if looksIdentical(sigs[valid[i]]!.gray, sigs[valid[j]]!.gray) {
                    used[j] = true
                    group.append(valid[j])
                }
            }
            if group.count > 1 { groups.append(group) }
        }
        return groups
    }

    /// 화면이 같아 보이는 두 장이 '같은 사진의 사본'인지 판단.
    /// 연속 촬영한 거의 같은 사진은 사본이 아니라 '유사 사진'으로 넘긴다.
    static func isCopy(_ a: PhotoInfo, _ b: PhotoInfo, sizeA: Int64, sizeB: Int64) -> Bool {
        if a.width != b.width || a.height != b.height { return true }
        if abs(a.date - b.date) < 0.01 { return true }
        return sizeA > 0 && sizeA == sizeB
    }

    /// 중복 묶음에서 남길 사진: 즐겨찾기 > 편집본 > 해상도 > 용량 > 먼저 찍은 것
    static func bestCopy(_ group: [Int], _ items: [PhotoInfo], _ sizes: [Int64]) -> Int {
        var best = 0
        func key(_ k: Int) -> [Double] {
            let p = items[group[k]]
            return [p.isFavorite ? 1 : 0, p.isEdited ? 1 : 0, Double(p.pixels), Double(sizes[k]), -p.date]
        }
        for k in group.indices.dropFirst() {
            if key(best).lexicographicallyPrecedes(key(k)) { best = k }
        }
        return best
    }

    /// 시간 순으로 정렬된 사진에서 비슷한 사진 묶기.
    /// 직전 사진과 비슷하고, 묶음의 첫 사진과도 너무 멀어지지 않아야 한다.
    static func similarClusters(dates: [Double], gap: Double, threshold: Double,
                                distance: (Int, Int) -> Double?) -> [[Int]] {
        var groups: [[Int]] = []
        var current: [Int] = []
        for i in dates.indices {
            if let last = current.last, let first = current.first,
               dates[i] - dates[last] <= gap,
               let d = distance(last, i), d <= threshold,
               first == last || (distance(first, i) ?? .infinity) <= threshold * 1.35 {
                current.append(i)
            } else {
                if current.count > 1 { groups.append(current) }
                current = [i]
            }
        }
        if current.count > 1 { groups.append(current) }
        return groups
    }

    /// 묶음 안에서 각 사진의 점수(높을수록 좋음)와 이유
    static func scores(_ q: [PhotoQuality], favorite: [Bool]) -> [Double] {
        let maxSharp = max(q.map(\.sharpness).max() ?? 0, 0.0001)
        let maxFaces = q.map(\.faceCount).max() ?? 0
        return q.indices.map { i in
            let p = q[i]
            var s = 40 * p.sharpness / maxSharp
            if maxFaces > 0 {
                s += 15 * Double(p.faceCount) / Double(maxFaces)
                s += 30 * p.faceQuality
                s -= 35 * Double(p.closedEyes) / Double(maxFaces)
                s += 10 * Double(p.smiles) / Double(maxFaces)
            }
            if p.brightness < 0.15 || p.brightness > 0.9 { s -= 15 }
            if favorite[i] { s += 1000 }
            return s
        }
    }

    /// 라플라시안 분산(선명도)과 평균 밝기
    static func sharpness(gray: [UInt8], width: Int, height: Int) -> (sharp: Double, bright: Double) {
        guard width > 2, height > 2, gray.count >= width * height else { return (0, 0.5) }
        var sum = 0.0, sq = 0.0, n = 0.0, light = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let c = Int(gray[i])
                let v = Double(4 * c - Int(gray[i - 1]) - Int(gray[i + 1]) - Int(gray[i - width]) - Int(gray[i + width]))
                sum += v; sq += v * v; n += 1; light += Double(c)
            }
        }
        let mean = sum / n
        return (max(0, sq / n - mean * mean).squareRoot(), light / n / 255)
    }
}
