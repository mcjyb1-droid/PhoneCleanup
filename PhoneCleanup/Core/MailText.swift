import Foundation

/// 메일 제목·보낸사람에 쓰이는 문자 변환
enum MailText {
    static func encoding(_ name: String) -> String.Encoding {
        switch name.lowercased() {
        case "utf-8", "utf8": return .utf8
        case "euc-kr", "ks_c_5601-1987", "cp949", "ms949", "ksc5601", "ks_c_5601", "uhc", "x-windows-949":
            return String.Encoding(rawValue: 0x8000_0422)
        case "iso-2022-jp": return .iso2022JP
        case "shift_jis", "shift-jis", "sjis": return .shiftJIS
        case "euc-jp": return .japaneseEUC
        case "gb2312", "gbk", "gb18030": return String.Encoding(rawValue: 0x8000_0632)
        case "us-ascii", "iso-8859-1": return .isoLatin1
        case "windows-1252": return .windowsCP1252
        default: return .utf8
        }
    }

    static func string(_ data: Data) -> String {
        String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: encoding("euc-kr"))
            ?? String(decoding: data, as: UTF8.self)
    }

    /// =?UTF-8?B?...?= 형식 풀기. 이어진 조각은 바이트를 붙인 뒤 변환해 글자 깨짐을 막는다.
    static func decodeHeader(_ s: String) -> String {
        let pattern = #"=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?="#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var out = "", pending = Data(), pendingCharset = "", pos = 0
        func flush() {
            guard !pending.isEmpty else { return }
            out += String(data: pending, encoding: encoding(pendingCharset)) ?? string(pending)
            pending = Data()
        }
        for m in matches {
            let between = ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
            var charset = ns.substring(with: m.range(at: 1)).lowercased()
            if let star = charset.firstIndex(of: "*") { charset = String(charset[..<star]) }
            let blank = between.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !(blank && pos > 0) { flush(); out += between }
            if charset != pendingCharset { flush() }
            pendingCharset = charset
            let body = ns.substring(with: m.range(at: 3))
            if ns.substring(with: m.range(at: 2)).lowercased() == "b" {
                pending.append(base64(body))
            } else {
                pending.append(quoted(body))
            }
            pos = m.range.location + m.range.length
        }
        flush()
        out += ns.substring(from: pos)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func base64(_ s: String) -> Data {
        var t = s.filter { $0 != "=" && !$0.isWhitespace }
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t, options: .ignoreUnknownCharacters) ?? Data()
    }

    static func quoted(_ s: String) -> Data {
        var out = Data()
        let b = Array(s.utf8)
        var i = 0
        while i < b.count {
            if b[i] == 0x5F { out.append(0x20); i += 1 }
            else if b[i] == 0x3D, i + 2 < b.count,
                    let v = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(v); i += 3
            } else { out.append(b[i]); i += 1 }
        }
        return out
    }

    /// IMAP 폴더 이름(변형 UTF-7) 풀기
    static func decodeMailbox(_ s: String) -> String {
        var out = "", i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let end = s[i...].firstIndex(of: "-") {
                let code = String(s[s.index(after: i)..<end])
                if code.isEmpty { out += "&" }
                else {
                    let d = base64(code.replacingOccurrences(of: ",", with: "/"))
                    out += String(data: d.count % 2 == 0 ? d : d.dropLast(), encoding: .utf16BigEndian) ?? code
                }
                i = s.index(after: end)
            } else { out.append(s[i]); i = s.index(after: i) }
        }
        return out
    }

    /// 헤더 블록 → [소문자 이름: 값]
    static func parseHeaders(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        for raw in string(data).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if raw.hasPrefix(" ") || raw.hasPrefix("\t") {
                if !key.isEmpty { result[key, default: ""] += " " + raw.trimmingCharacters(in: .whitespaces) }
            } else if let c = raw.firstIndex(of: ":") {
                key = raw[..<c].lowercased()
                let value = raw[raw.index(after: c)...].trimmingCharacters(in: .whitespaces)
                if result[key] == nil { result[key] = value } else { key = "" }
            }
        }
        return result
    }

    /// "이름 <a@b.com>" → (이름, 주소)
    static func parseAddress(_ raw: String) -> (name: String, address: String) {
        if let l = raw.lastIndex(of: "<"), let r = raw[l...].firstIndex(of: ">") {
            let addr = raw[raw.index(after: l)..<r].trimmingCharacters(in: .whitespaces).lowercased()
            let name = decodeHeader(raw[..<l].trimmingCharacters(in: CharacterSet(charactersIn: " \"\t")))
                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return (name.isEmpty ? addr : name, addr)
        }
        let a = decodeHeader(raw)
        return (a, a.lowercased())
    }
}
