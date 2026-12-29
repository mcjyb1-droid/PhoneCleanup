import Foundation

/// IMAP 응답을 이루는 값
indirect enum IMAPValue {
    case atom(String)
    case text(Data)
    case list([IMAPValue])

    var string: String {
        switch self {
        case .atom(let s): return s
        case .text(let d): return MailText.string(d)
        case .list: return ""
        }
    }
    var data: Data? { if case .text(let d) = self { return d }; return nil }
    var items: [IMAPValue]? { if case .list(let l) = self { return l }; return nil }
}

/// 받은 바이트를 쌓아 두고 응답 한 개씩 꺼낸다. {n} 리터럴도 처리한다.
struct IMAPBuffer {
    private(set) var bytes: [UInt8] = []
    private var start = 0

    mutating func append(_ d: Data) {
        if start > 1 << 20 { bytes.removeFirst(start); start = 0 }
        bytes.append(contentsOf: d)
    }

    /// 완성된 응답이 있으면 값 목록으로 돌려준다.
    mutating func next() -> [UInt8]? {
        var i = start
        while true {
            guard let eol = findCRLF(from: i) else { return nil }
            if let n = literalLength(lineStart: i, eol: eol) {
                i = eol + 2 + n
                if i > bytes.count { return nil }
                continue
            }
            let out = Array(bytes[start..<eol])
            start = eol + 2
            if start == bytes.count { bytes.removeAll(keepingCapacity: true); start = 0 }
            return out
        }
    }

    private func findCRLF(from: Int) -> Int? {
        var i = from
        while i + 1 < bytes.count {
            if bytes[i] == 13 && bytes[i + 1] == 10 { return i }
            i += 1
        }
        return nil
    }

    private func literalLength(lineStart: Int, eol: Int) -> Int? {
        guard eol > lineStart, bytes[eol - 1] == 0x7D else { return nil }
        var i = eol - 2, digits: [UInt8] = []
        while i >= lineStart, bytes[i] >= 48, bytes[i] <= 57 { digits.insert(bytes[i], at: 0); i -= 1 }
        guard i >= lineStart, bytes[i] == 0x7B, !digits.isEmpty else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }
}

enum IMAPParser {
    static func parse(_ b: [UInt8]) -> [IMAPValue] {
        var i = 0
        return parseList(b, &i, nested: false)
    }

    private static func parseList(_ b: [UInt8], _ i: inout Int, nested: Bool) -> [IMAPValue] {
        var out: [IMAPValue] = []
        while i < b.count {
            switch b[i] {
            case 0x20, 13, 10: i += 1
            case 0x28: i += 1; out.append(.list(parseList(b, &i, nested: true)))
            case 0x29:
                i += 1
                if nested { return out }
            case 0x22:
                i += 1
                var s: [UInt8] = []
                while i < b.count, b[i] != 0x22 {
                    if b[i] == 0x5C, i + 1 < b.count { i += 1 }
                    s.append(b[i]); i += 1
                }
                i += 1
                out.append(.text(Data(s)))
            case 0x7B:
                var j = i + 1, n = 0
                while j < b.count, b[j] >= 48, b[j] <= 57 { n = n * 10 + Int(b[j] - 48); j += 1 }
                if j + 2 < b.count + 1, j < b.count, b[j] == 0x7D, j + 2 < b.count, b[j + 1] == 13 {
                    let s = j + 3, e = min(b.count, s + n)
                    out.append(.text(Data(b[min(s, e)..<e])))
                    i = e
                } else { fallthrough }
            default:
                // BODY[HEADER.FIELDS (FROM)] 처럼 대괄호 안의 공백·괄호는 이름의 일부
                let s = i
                var depth = 0
                while i < b.count {
                    let c = b[i]
                    if c == 0x5B { depth += 1 }
                    if c == 0x5D, depth > 0 { depth -= 1 }
                    if depth == 0, c == 0x20 || c == 0x28 || c == 0x29 || c == 13 { break }
                    i += 1
                }
                if i == s { i += 1 }
                out.append(.atom(String(decoding: b[s..<i], as: UTF8.self)))
            }
        }
        return out
    }

    /// "* 12 FETCH (UID 5 ...)" → [이름: 값]
    static func fetchAttributes(_ v: [IMAPValue]) -> [String: IMAPValue]? {
        guard v.count >= 4, v[0].string == "*", v[2].string.uppercased() == "FETCH", let l = v[3].items else { return nil }
        var out: [String: IMAPValue] = [:]
        var k = 0
        while k + 1 < l.count {
            var name = l[k].string.uppercased()
            if name.hasPrefix("BODY[") { name = "BODY" }
            out[name] = l[k + 1]
            k += 2
        }
        return out
    }
}
