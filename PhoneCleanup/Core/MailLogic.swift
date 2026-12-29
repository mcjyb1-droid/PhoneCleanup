import Foundation

enum MailKind: String {
    case ad          // 광고 표시가 있거나 Gmail이 프로모션으로 분류
    case newsletter  // 수신거부 링크가 있는 단체 메일
    case keep        // 정리 대상 아님
}

struct MailItem: Identifiable, Hashable {
    var uid: UInt32
    var senderName: String
    var senderAddress: String
    var subject: String
    var date: Date?
    var size: Int
    var kind: MailKind
    var id: UInt32 { uid }
}

struct MailGroup: Identifiable {
    var id: String { "\(kind.rawValue)|\(address)" }
    var name: String
    var address: String
    var kind: MailKind
    var items: [MailItem]
    var size: Int { items.reduce(0) { $0 + $1.size } }
}

enum MailLogic {
    /// 광고 메일이라도 이런 말이 있으면 자동 선택하지 않는다.
    static let importantWords = [
        "영수증", "결제", "인증", "예약", "주문", "배송", "발송", "청구", "명세서", "고지서", "납부", "입금", "출금",
        "계약", "비밀번호", "보안", "로그인", "본인확인", "티켓", "탑승", "항공권", "환불", "취소", "만료", "약관", "개인정보",
        "공문", "회의", "receipt", "invoice", "payment", "order", "shipping", "shipped", "delivery", "verification",
        "security", "password", "reservation", "booking", "itinerary", "ticket", "statement", "refund"
    ]
    static let protectedDomains = [".go.kr", ".ac.kr", ".hs.kr", ".ms.kr", ".es.kr", ".kg.kr", ".sc.kr", "korea.kr", ".mil.kr", ".gov", ".edu"]

    static func isProtected(_ address: String) -> Bool {
        let domain = address.split(separator: "@").last.map { "." + $0.lowercased() } ?? ""
        return protectedDomains.contains { domain.hasSuffix($0.hasPrefix(".") ? $0 : "." + $0) }
    }

    static func hasImportantWord(_ subject: String) -> Bool {
        let s = subject.lowercased()
        return importantWords.contains { s.contains($0) }
    }

    static func hasAdLabel(_ subject: String) -> Bool {
        let s = subject.replacingOccurrences(of: " ", with: "").lowercased()
        return ["(광고)", "[광고]", "(광고", "<광고>", "(ad)", "[ad]", "(성인광고)"].contains { s.contains($0) }
    }

    static func classify(address: String, subject: String, headers: [String: String],
                         isPromotion: Bool, isFlagged: Bool) -> MailKind {
        if isFlagged || isProtected(address) { return .keep }
        let ad = hasAdLabel(subject)
        if ad { return .ad }
        let important = hasImportantWord(subject)
        if isPromotion { return important ? .newsletter : .ad }
        let bulk = headers["list-unsubscribe"] != nil
            || ["bulk", "junk", "list"].contains((headers["precedence"] ?? "").lowercased())
        if bulk { return important ? .keep : .newsletter }
        return .keep
    }

    static func group(_ items: [MailItem]) -> [MailGroup] {
        var map: [String: MailGroup] = [:]
        for m in items where m.kind != .keep {
            let key = "\(m.kind.rawValue)|\(m.senderAddress)"
            map[key, default: MailGroup(name: m.senderName, address: m.senderAddress, kind: m.kind, items: [])].items.append(m)
        }
        return map.values.sorted { ($0.items.count, $1.address) > ($1.items.count, $0.address) }
    }

    /// 1,2,3,7 → "1:3,7" (한 줄이 너무 길지 않게 나눔)
    static func uidSets(_ uids: [UInt32], perSet: Int = 200) -> [String] {
        let s = Array(Set(uids)).sorted()
        return stride(from: 0, to: s.count, by: perSet).map { start in
            let part = s[start..<min(start + perSet, s.count)]
            var out: [String] = []
            var a = part.first!, b = a
            for u in part.dropFirst() {
                if u == b + 1 { b = u } else { out.append(a == b ? "\(a)" : "\(a):\(b)"); a = u; b = u }
            }
            out.append(a == b ? "\(a)" : "\(a):\(b)")
            return out.joined(separator: ",")
        }
    }
}
