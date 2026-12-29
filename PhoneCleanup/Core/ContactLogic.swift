import Foundation

struct ContactInfo {
    var id: String
    var name: String
    var phones: [String]
    var emails: [String]
    var richness: Int     // 채워진 항목 수
}

enum ContactMatch: Int, CaseIterable {
    case sure        // 이름과 번호(또는 메일)가 모두 같음
    case samePhone   // 번호는 같은데 이름이 다름
    case sameName    // 이름만 같음 (동명이인일 수 있음)
}

struct ContactGroup: Identifiable {
    var id: String { memberIDs.joined(separator: "|") }
    var match: ContactMatch
    var memberIDs: [String]
    var primaryID: String
}

enum ContactLogic {
    static func normalizePhone(_ s: String) -> String {
        var d = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        let plus = d.trimmingCharacters(in: .whitespaces).hasPrefix("+")
        d = d.filter { $0.isASCII && $0.isNumber }
        if plus && d.hasPrefix("82") { d = String(d.dropFirst(2)); if !d.hasPrefix("0") { d = "0" + d } }
        else if d.hasPrefix("0082") { d = String(d.dropFirst(4)); if !d.hasPrefix("0") { d = "0" + d } }
        else if plus { d = "+" + d }
        return d
    }

    static func normalizeName(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace }.lowercased()
    }

    static func groups(_ c: [ContactInfo]) -> [ContactGroup] {
        let names = c.map { normalizeName($0.name) }
        let phones = c.map { Set($0.phones.map(normalizePhone).filter { $0.count >= 7 }) }
        let mails = c.map { Set($0.emails.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }) }
        var used = [Bool](repeating: false, count: c.count)
        var out: [ContactGroup] = []

        func add(_ match: ContactMatch, buckets: [[Int]]) {
            // 겹치는 묶음을 하나로 합침
            var parent = Array(c.indices)
            func find(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
            for b in buckets {
                let live = b.filter { !used[$0] }
                for k in live.dropFirst() { parent[find(k)] = find(live[0]) }
            }
            var sets: [Int: [Int]] = [:]
            for i in c.indices where !used[i] { sets[find(i), default: []].append(i) }
            for g in sets.values.filter({ $0.count > 1 }).sorted(by: { c[$0[0]].name < c[$1[0]].name }) {
                g.forEach { used[$0] = true }
                let best = g.max { (c[$0].richness, -$0) < (c[$1].richness, -$1) }!
                out.append(ContactGroup(match: match, memberIDs: g.map { c[$0].id }, primaryID: c[best].id))
            }
        }

        func buckets(_ keys: (Int) -> [String]) -> [[Int]] {
            var m: [String: [Int]] = [:]
            for i in c.indices { for k in Set(keys(i)) { m[k, default: []].append(i) } }
            return m.values.filter { $0.count > 1 }
        }

        add(.sure, buckets: buckets { i in
            names[i].isEmpty ? [] : phones[i].map { names[i] + "|p" + $0 } + mails[i].map { names[i] + "|m" + $0 }
        })
        add(.samePhone, buckets: buckets { i in Array(phones[i]) })
        add(.sameName, buckets: buckets { i in names[i].isEmpty ? [] : [names[i]] })
        return out
    }
}
