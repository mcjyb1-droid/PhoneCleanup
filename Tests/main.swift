import Foundation
#if canImport(Glibc)
import Glibc
#endif
var fails = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "  ok " : "FAIL ", name); if !ok { fails += 1 } }

// 사진
func img(_ seed: Int, noise: Int = 0) -> Data {
    var g = SystemRandomNumberGenerator()
    return Data((0..<1024).map { i in
        let x = Double(i % 32), y = Double(i / 32), s = Double(seed)
        let v = 128 + 60 * sin(x / (3 + s) + s) + 50 * cos(y / (4 + s * 0.7) + s * 2)
        return UInt8(max(0, min(255, Int(v) + (noise > 0 ? Int.random(in: -noise...noise, using: &g) : 0))))
    })
}
func sig(_ d: Data) -> PhotoSignature { PhotoSignature(hash: PhotoLogic.dHash(gray: Array(d), side: 32), gray: d, modified: 0) }
func ph(_ id: String, _ t: Double, _ w: Int = 4000, _ h: Int = 3000, fav: Bool = false) -> PhotoInfo { PhotoInfo(id: id, date: t, width: w, height: h, isFavorite: fav, isEdited: false) }
let items = [ph("a", 0), ph("b", 5), ph("c", 9, 2000, 1500), ph("d", 100), ph("e", 200, 3000, 4000)]
let sigs: [PhotoSignature?] = [sig(img(1)), sig(img(2)), sig(img(1, noise: 2)), nil, sig(img(1))]
check(PhotoLogic.duplicateCandidates(items, sigs) == [[0, 2]], "중복 후보: 해상도 다른 사본만 묶고 가로세로 비율이 다르면 제외")
check(PhotoLogic.isCopy(items[0], items[2], sizeA: 9, sizeB: 3), "해상도가 다른 사본")
check(!PhotoLogic.isCopy(items[0], items[1], sizeA: 9, sizeB: 8), "연속 촬영은 사본이 아님")
check(!PhotoLogic.isCopy(items[0], items[1], sizeA: 0, sizeB: 0), "용량을 모르면 사본으로 보지 않음")
check(PhotoLogic.bestCopy([0, 2], items, [5, 9]) == 0, "해상도 높은 것 남김")
check(PhotoLogic.bestCopy([0, 1], [ph("a", 0), ph("b", 1, 100, 75, fav: true)], [5, 1]) == 1, "즐겨찾기 우선")
let pos = [0.0, 0.1, 0.2, 2.0, 2.05, 9]
check(PhotoLogic.similarClusters(dates: [0, 2, 4, 6, 8, 500], gap: 60, threshold: 0.3) { abs(pos[$0] - pos[$1]) } == [[0, 1, 2], [3, 4]], "유사 묶음")
check(PhotoLogic.similarClusters(dates: Array(0..<10).map(Double.init), gap: 60, threshold: 0.3) { abs(Double($0 - $1)) * 0.2 }.allSatisfy { $0.count <= 3 }, "조금씩 달라지는 사진이 끝없이 이어지지 않음")
var q1 = PhotoQuality(sharpness: 30, faceCount: 2, faceQuality: 0.6, closedEyes: 1), q2 = q1; q2.closedEyes = 0; q2.sharpness = 26
let sc = PhotoLogic.scores([q1, q2], favorite: [false, false]); check(sc[1] > sc[0], "눈 뜬 사진 우선")
let big = (0..<20000).map { ph("\($0)", Double($0)) }
let bigS: [PhotoSignature?] = (0..<20000).map { _ in PhotoSignature(hash: .random(in: 0 ... .max), gray: Data(), modified: 0) }
let t0 = Date(); _ = PhotoLogic.duplicateCandidates(big, bigS); print("     2만 장 비교:", Date().timeIntervalSince(t0), "초")

// 메일 문자
check(MailText.decodeHeader("=?UTF-8?B?KOq0keqzoCkg7Jew66eQ?= =?UTF-8?B?IO2KueqwgA==?=") == "(광고) 연말 특가", "UTF-8 제목")
check(MailText.decodeHeader("=?euc-kr?B?vsiz58fPvLy/5A==?=") == "안녕하세요", "EUC-KR 제목: " + MailText.decodeHeader("=?euc-kr?B?vsiz58fPvLy/5A==?="))
check(MailText.decodeHeader("=?utf-8?Q?A=20b_=EA=B0=80?=") == "A b 가", "Q 인코딩")
check(MailText.decodeMailbox("&1zTJwNG1-") == "휴지통", "폴더 이름 " + MailText.decodeMailbox("&1zTJwNG1-"))
check(MailText.parseAddress("\"=?UTF-8?B?7Ie87ZWR?=\" <Ad@Shop.com>") == ("쇼핑", "ad@shop.com"), "보낸사람")
func k(_ a: String, _ s: String, _ h: [String: String] = [:], promo: Bool = false, flag: Bool = false) -> MailKind { MailLogic.classify(address: a, subject: s, headers: h, isPromotion: promo, isFlagged: flag) }
let un = ["list-unsubscribe": "<x>"]
check(k("a@s.com", "( 광고 ) 특가") == .ad, "광고 표시"); check(k("a@test.go.kr", "(광고)", un) == .keep, "공공기관 보호")
check(k("a@s.com", "주문하신 상품 배송", un) == .keep, "배송 안내 보호"); check(k("a@s.com", "주간 소식", un) == .newsletter, "뉴스레터")
check(k("a@s.com", "결제 영수증", promo: true) == .newsletter, "프로모션함의 영수증은 자동선택 안 함"); check(k("a@s.com", "sale", promo: true, flag: true) == .keep, "별표 보호")
check(k("friend@s.com", "안부") == .keep, "일반 메일")
check(MailLogic.uidSets([3, 1, 2, 7]) == ["1:3,7"] && IMAPClient.count("1:3,7") == 4, "UID 묶기")

// 연락처
func ct(_ i: String, _ n: String, _ p: [String], _ m: [String] = [], _ r: Int = 1) -> ContactInfo { ContactInfo(id: i, name: n, phones: p, emails: m, richness: r) }
check(ContactLogic.normalizePhone("+82 10-1234-5678") == "01012345678" && ContactLogic.normalizePhone("+82 (0)10-1234-5678") == "01012345678", "+82 변환")
let g = ContactLogic.groups([ct("1", "김철수", ["010-1111-2222"]), ct("2", "김 철수", ["+82 10 1111 2222"], [], 5), ct("3", "김철수", ["010-9999-0000"]), ct("4", "이영희", ["041-830-0000"]), ct("5", "교육지원청", ["0418300000"]), ct("6", "박민수", ["1"]), ct("7", "박민수", ["2"]), ct("8", "", []), ct("9", "", [])])
check(g.count == 3 && g[0].match == .sure && g[0].memberIDs == ["1", "2"] && g[0].primaryID == "2", "이름+번호 같음")
check(g.last!.match == .sameName && g.last!.memberIDs == ["6", "7"], "이름만 같음")
check(g[1].match == .samePhone && Set(g[1].memberIDs) == ["4", "5"], "번호만 같음")

// 가짜 메일 서버
final class Sock: ByteTransport {
    var fd: Int32 = -1; let port: UInt16
    init(_ p: UInt16) { port = p }
    func open() async throws {
        fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if r != 0 { throw MailError.network("connect") }
    }
    func send(_ d: Data) async throws { _ = d.withUnsafeBytes { write(fd, $0.baseAddress!, d.count) } }
    func receive() async throws -> Data {
        var b = [UInt8](repeating: 0, count: 37)   // 일부러 잘게 받아 조각 처리 확인
        let n = read(fd, &b, 37); if n <= 0 { throw MailError.network("closed") }
        return Data(b[0..<n])
    }
    func close() { _ = Glibc.close(fd) }
}
for (port, label) in [(UInt16(9931), "MOVE 지원"), (9932, "UIDPLUS"), (9933, "구형 서버"), (9934, "구형 서버+기존 삭제표시")] {
    let c = IMAPClient(transport: Sock(port))
    do {
        try await c.connect(user: "me", password: "abcd efgh \"q")
        let f = try await c.folders()
        check(IMAPClient.trash(f)?.name == "휴지통" && IMAPClient.spam(f)?.name == "스팸메일함", "\(label): 폴더")
        try await c.select("INBOX")
        let u = try await c.search("ALL")
        let m = try await c.scan(uids: u, promotions: [4], progress: { _ in })
        check(m.map(\.kind) == [.ad, .keep, .newsletter, .ad] && m[0].subject == "(광고) 연말 특가" && m[0].date != nil && m[0].size == 1234, "\(label): 읽기 \(m.map(\.kind))")
        let n = try await c.moveToTrash([1, 4], trash: IMAPClient.trash(f)!, progress: { _ in })
        let left = try await c.search("ALL")
        check(n == 2 && left == (port == 9934 ? [1, 2, 3, 4] : [2, 3]), "\(label): 휴지통 이동, 남은 메일 \(left)")
        await c.disconnect()
    } catch { check(false, "\(label): \(error)") }
}
do { try await IMAPClient(transport: Sock(9931)).connect(user: "me", password: "bad"); check(false, "로그인 실패") } catch MailError.login { check(true, "로그인 실패 안내") } catch { check(false, "로그인 실패 \(error)") }
print(fails == 0 ? "모두 통과" : "실패 \(fails)"); exit(fails == 0 ? 0 : 1)
