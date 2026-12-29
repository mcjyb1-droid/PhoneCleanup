import SwiftUI

struct MailAccount: Codable, Identifiable, Hashable {
    var provider: String
    var address: String
    var id: String { provider + ":" + address }
    var kind: MailProvider { MailProvider(rawValue: provider) ?? .gmail }
}

struct MailResult {
    var groups: [MailGroup] = []
    var selected: Set<String> = []
    var spamCount = 0
    var scannedCount = 0
    var selectedItems: [MailItem] { groups.filter { selected.contains($0.id) }.flatMap(\.items) }
}

@MainActor
final class MailStore: ObservableObject {
    @Published var accounts: [MailAccount] = []
    @Published var results: [String: MailResult] = [:]
    @Published var busy: String?
    @Published var status = ""
    @Published var message: String?
    /// 0이면 전체
    @AppStorage("mailLimit") var limit = 2000

    init() {
        if let d = UserDefaults.standard.data(forKey: "mailAccounts"),
           let a = try? JSONDecoder().decode([MailAccount].self, from: d) { accounts = a }
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: "mailAccounts")
    }

    private func connect(_ a: MailAccount, password: String) async throws -> IMAPClient {
        let c = IMAPClient(transport: NWTransport(host: a.kind.host))
        do { try await c.connect(user: a.kind.loginName(a.address), password: password) } catch {
            await c.disconnect()
            throw error
        }
        return c
    }

    /// 접속을 확인한 뒤에만 저장한다. 성공하면 nil, 실패하면 안내 문구.
    func add(provider: MailProvider, address: String, password: String) async -> String? {
        var full = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !full.contains("@") { full += provider == .gmail ? "@gmail.com" : "@naver.com" }
        let a = MailAccount(provider: provider.rawValue, address: full)
        do {
            let c = try await connect(a, password: password)
            await c.disconnect()
            guard Keychain.save(password, for: a.id) else { return "비밀번호를 아이폰에 저장하지 못했습니다." }
            if !accounts.contains(a) { accounts.append(a) }
            persist()
            return nil
        } catch { return error.localizedDescription }
    }

    func remove(_ a: MailAccount) {
        Keychain.delete(a.id)
        accounts.removeAll { $0 == a }
        results[a.id] = nil
        persist()
    }

    func scan(_ a: MailAccount) async {
        guard busy == nil else { return }
        busy = a.id
        status = "접속 중"
        defer { busy = nil }
        do {
            let c = try await connect(a, password: Keychain.read(a.id) ?? "")
            do {
                var r = MailResult()
                let folders = try await c.folders()
                if let spam = IMAPClient.spam(folders) {
                    try await c.select(spam.rawName)
                    r.spamCount = try await c.search("ALL").count
                }
                try await c.select("INBOX")
                var uids = try await c.search("ALL")
                if limit > 0 { uids = Array(uids.suffix(limit)) }
                var promo = Set<UInt32>()
                if a.kind == .gmail {
                    promo = Set((try? await c.search("X-GM-RAW \"category:promotions\"")) ?? [])
                }
                let total = uids.count
                status = "메일 읽는 중 0/\(total)"
                let items = try await c.scan(uids: uids, promotions: promo) { n in
                    Task { @MainActor [weak self] in self?.status = "메일 읽는 중 \(n)/\(total)" }
                }
                r.scannedCount = total
                r.groups = MailLogic.group(items)
                r.selected = Set(r.groups.filter { $0.kind == .ad }.map(\.id))
                results[a.id] = r
            } catch {
                await c.disconnect()
                throw error
            }
            await c.disconnect()
        } catch { message = error.localizedDescription }
    }

    func trashSelected(_ a: MailAccount) async {
        guard let r = results[a.id], !r.selectedItems.isEmpty else { return }
        let uids = r.selectedItems.map(\.uid)
        guard await move(a, title: "휴지통으로 옮기는 중", { c, _ in
            try await c.select("INBOX")
            return uids
        }) != nil else { return }
        results[a.id]?.groups.removeAll { r.selected.contains($0.id) }
        results[a.id]?.selected = []
        message = "\(uids.count)통을 휴지통으로 옮겼습니다. 잘못 옮긴 메일은 \(a.kind.title)의 휴지통에서 복원할 수 있습니다."
    }

    func trashSpam(_ a: MailAccount) async {
        guard let n = await move(a, title: "스팸함 비우는 중", { c, folders in
            guard let spam = IMAPClient.spam(folders) else { return [] }
            try await c.select(spam.rawName)
            return try await c.search("ALL")
        }) else { return }
        results[a.id]?.spamCount = 0
        message = "스팸 \(n)통을 휴지통으로 옮겼습니다."
    }

    private func move(_ a: MailAccount, title: String,
                      _ pick: (IMAPClient, [MailFolder]) async throws -> [UInt32]) async -> Int? {
        guard busy == nil else { return nil }
        busy = a.id
        status = title
        defer { busy = nil }
        do {
            let c = try await connect(a, password: Keychain.read(a.id) ?? "")
            do {
                let folders = try await c.folders()
                guard let trash = IMAPClient.trash(folders) else { throw MailError.noTrash }
                let uids = try await pick(c, folders)
                let n = try await c.moveToTrash(uids, trash: trash) { n in
                    Task { @MainActor [weak self] in self?.status = "\(title) \(n)/\(uids.count)" }
                }
                await c.disconnect()
                return n
            } catch {
                await c.disconnect()
                throw error
            }
        } catch {
            // 일부만 옮겨졌을 수 있으므로 다시 검사하게 한다.
            results[a.id] = nil
            message = error.localizedDescription + "\n목록이 바뀌었을 수 있으니 다시 검사해 주세요."
            return nil
        }
    }
}
