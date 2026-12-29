import Foundation

protocol ByteTransport: AnyObject {
    func open() async throws
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    func close()
}

enum MailError: LocalizedError {
    case login(String)
    case server(String)
    case network(String)
    case noTrash

    var errorDescription: String? {
        switch self {
        case .login(let s): return "로그인하지 못했습니다. 일반 비밀번호가 아닌 '앱 비밀번호'인지, 메일 설정에서 IMAP이 켜져 있는지 확인해 주세요.\n(\(s))"
        case .server(let s): return "메일 서버가 요청을 거절했습니다.\n(\(s))"
        case .network(let s): return "메일 서버에 연결하지 못했습니다. 인터넷 연결을 확인해 주세요.\n(\(s))"
        case .noTrash: return "휴지통 폴더를 찾지 못해 아무것도 옮기지 않았습니다."
        }
    }
}

struct MailFolder {
    var rawName: String
    var name: String
    var flags: [String]
}

enum MailProvider: String, CaseIterable, Identifiable {
    case gmail, naver
    var id: String { rawValue }
    var title: String { self == .gmail ? "Gmail" : "네이버 메일" }
    var host: String { self == .gmail ? "imap.gmail.com" : "imap.naver.com" }

    func loginName(_ address: String) -> String {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .gmail: return a.contains("@") ? a : a + "@gmail.com"
        case .naver: return a.components(separatedBy: "@").first ?? a
        }
    }
}

/// 메일을 휴지통으로 옮기는 데 필요한 만큼만 구현한 IMAP 클라이언트
final class IMAPClient {
    private let transport: ByteTransport
    private var buffer = IMAPBuffer()
    private var counter = 0
    private var capabilities: Set<String> = []

    init(transport: ByteTransport) { self.transport = transport }

    // MARK: 기본 송수신

    private func nextResponse() async throws -> [UInt8] {
        while true {
            if let r = buffer.next() { return r }
            buffer.append(try await transport.receive())
        }
    }

    @discardableResult
    private func command(_ text: String) async throws -> [[IMAPValue]] {
        counter += 1
        let tag = "a\(counter)"
        try await transport.send(Data("\(tag) \(text)\r\n".utf8))
        var lines: [[IMAPValue]] = []
        while true {
            let raw = try await nextResponse()
            let v = IMAPParser.parse(raw)
            if v.first?.string == tag {
                let status = v.count > 1 ? v[1].string.uppercased() : ""
                if status == "OK" { return lines }
                throw MailError.server(String(decoding: raw.dropFirst(tag.count + 1), as: UTF8.self))
            }
            lines.append(v)
        }
    }

    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: 접속

    func connect(user: String, password: String) async throws {
        try await transport.open()
        _ = try await nextResponse()   // 서버 인사
        let clean = password.filter { !$0.isWhitespace }
        guard clean.allSatisfy(\.isASCII), user.allSatisfy(\.isASCII) else { throw MailError.login("영문·숫자만 입력해 주세요") }
        do {
            try await command("LOGIN \(Self.quote(user)) \(Self.quote(clean))")
        } catch MailError.server(let s) {
            throw MailError.login(s)
        }
        for v in try await command("CAPABILITY") where v.count > 1 && v[1].string.uppercased() == "CAPABILITY" {
            capabilities.formUnion(v.dropFirst(2).map { $0.string.uppercased() })
        }
    }

    func disconnect() async {
        _ = try? await command("LOGOUT")
        transport.close()
    }

    // MARK: 폴더

    func folders() async throws -> [MailFolder] {
        try await command("LIST \"\" \"*\"").compactMap { v in
            guard v.count >= 5, v[1].string.uppercased() == "LIST", let f = v[2].items else { return nil }
            let raw = v[4].string
            return MailFolder(rawName: raw, name: MailText.decodeMailbox(raw), flags: f.map { $0.string.lowercased() })
        }
    }

    static func trash(_ f: [MailFolder]) -> MailFolder? {
        f.first { $0.flags.contains("\\trash") }
            ?? f.first { ["휴지통", "trash", "deleted messages", "deleted items"].contains(leaf($0.name)) }
    }

    static func spam(_ f: [MailFolder]) -> MailFolder? {
        f.first { $0.flags.contains("\\junk") }
            ?? f.first { ["스팸메일함", "스팸함", "스팸메일", "스팸", "spam", "junk"].contains(leaf($0.name)) }
    }

    private static func leaf(_ name: String) -> String {
        (name.components(separatedBy: CharacterSet(charactersIn: "/.")).last ?? name).lowercased()
    }

    func select(_ folder: String) async throws { try await command("SELECT \(Self.quote(folder))") }

    // MARK: 찾기

    func search(_ query: String) async throws -> [UInt32] {
        var out: [UInt32] = []
        for v in try await command("UID SEARCH \(query)") where v.count > 1 && v[1].string.uppercased() == "SEARCH" {
            out += v.dropFirst(2).compactMap { UInt32($0.string) }
        }
        return out.sorted()
    }

    /// 현재 폴더의 최근 메일 머리글을 읽어 분류한다. 본문은 읽지 않으며 '읽음' 표시도 바꾸지 않는다.
    func scan(uids: [UInt32], promotions: Set<UInt32>, progress: (Int) -> Void) async throws -> [MailItem] {
        var out: [MailItem] = []
        var done = 0
        let fields = "FROM SUBJECT DATE LIST-UNSUBSCRIBE PRECEDENCE"
        for set in MailLogic.uidSets(uids) {
            try Task.checkCancellation()
            let lines = try await command("UID FETCH \(set) (UID FLAGS RFC822.SIZE INTERNALDATE BODY.PEEK[HEADER.FIELDS (\(fields))])")
            for line in lines {
                guard let a = IMAPParser.fetchAttributes(line), let uid = a["UID"].flatMap({ UInt32($0.string) }),
                      let body = a["BODY"]?.data else { continue }
                let h = MailText.parseHeaders(body)
                let from = MailText.parseAddress(h["from"] ?? "")
                let subject = MailText.decodeHeader(h["subject"] ?? "")
                let flagged = a["FLAGS"]?.items?.contains { $0.string.lowercased() == "\\flagged" } ?? false
                let kind = MailLogic.classify(address: from.address, subject: subject, headers: h,
                                              isPromotion: promotions.contains(uid), isFlagged: flagged)
                out.append(MailItem(uid: uid, senderName: from.name, senderAddress: from.address,
                                    subject: subject.isEmpty ? "(제목 없음)" : subject,
                                    date: a["INTERNALDATE"].flatMap { Self.dateFormatter.date(from: $0.string.trimmingCharacters(in: .whitespaces)) },
                                    size: a["RFC822.SIZE"].flatMap { Int($0.string) } ?? 0, kind: kind))
            }
            done += 200
            progress(min(done, uids.count))
        }
        return out
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return f
    }()

    // MARK: 휴지통으로 옮기기

    /// 옮긴 개수를 돌려준다. 영구 삭제는 하지 않는다.
    func moveToTrash(_ uids: [UInt32], trash: MailFolder, progress: (Int) -> Void) async throws -> Int {
        let target = Self.quote(trash.rawName)
        var moved = 0
        let canMove = capabilities.contains("MOVE")
        // MOVE가 없는 서버: 복사 → 삭제 표시 → 정리. 다른 메일까지 지워지지 않게 확인한다.
        var canExpunge = false
        if !canMove && !capabilities.contains("UIDPLUS") {
            canExpunge = try await search("DELETED").isEmpty
        }
        for set in MailLogic.uidSets(uids) {
            let count = Self.count(set)
            if canMove {
                try await command("UID MOVE \(set) \(target)")
            } else {
                try await command("UID COPY \(set) \(target)")
                try await command("UID STORE \(set) +FLAGS.SILENT (\\Deleted)")
                if capabilities.contains("UIDPLUS") { try await command("UID EXPUNGE \(set)") }
            }
            moved += count
            progress(moved)
        }
        if canExpunge { try await command("EXPUNGE") }
        return moved
    }

    static func count(_ set: String) -> Int {
        set.split(separator: ",").reduce(0) { n, p in
            let r = p.split(separator: ":").compactMap { Int($0) }
            return n + (r.count == 2 ? r[1] - r[0] + 1 : 1)
        }
    }
}
