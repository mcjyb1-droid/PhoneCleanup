import Contacts
import SwiftUI

@MainActor
final class ContactStore: ObservableObject {
    @Published var groups: [ContactGroup] = []
    @Published var selected: Set<String> = []
    @Published var contacts: [String: CNContact] = [:]
    @Published var total = 0
    @Published var busy = false
    @Published var scanned = false
    @Published var denied = false
    @Published var message: String?
    @Published var backups: [URL] = []

    init() { loadBackups() }

    nonisolated static var backupDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("연락처 백업")
    }

    func loadBackups() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.backupDir, includingPropertiesForKeys: nil)) ?? []
        backups = files.filter { $0.pathExtension == "vcf" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func scan() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await reload()
    }

    private func reload() async {
        let store = CNContactStore()
        let ok = (try? await store.requestAccess(for: .contacts)) ?? false
        denied = !ok
        guard ok else { return }
        do {
            let (list, found) = try await Task.detached(priority: .userInitiated) { () -> ([CNContact], [ContactGroup]) in
                var list: [CNContact] = []
                try CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: Self.listKeys)) { c, _ in list.append(c) }
                let infos = list.map { c in
                    ContactInfo(id: c.identifier, name: Self.name(c), phones: c.phoneNumbers.map { $0.value.stringValue },
                                emails: c.emailAddresses.map { $0.value as String },
                                richness: c.phoneNumbers.count + c.emailAddresses.count + (c.organizationName.isEmpty ? 0 : 1)
                                    + (c.jobTitle.isEmpty ? 0 : 1) + (c.imageDataAvailable ? 2 : 0))
                }
                return (list, ContactLogic.groups(infos))
            }.value
            contacts = Dictionary(list.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
            total = list.count
            groups = found
            selected = Set(found.filter { $0.match == .sure }.map(\.id))
            scanned = true
        } catch { message = "연락처를 읽지 못했습니다.\n(\(error.localizedDescription))" }
    }

    func setPrimary(_ id: String, in group: ContactGroup) {
        if let i = groups.firstIndex(where: { $0.id == group.id }) { groups[i].primaryID = id }
    }

    func mergeSelected() async {
        let targets = groups.filter { selected.contains($0.id) }
        guard !targets.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            // 백업에 실패하면 병합하지 않는다.
            _ = try await Task.detached { try Self.backup() }.value
            loadBackups()
        } catch {
            message = "백업 파일을 만들지 못해 병합하지 않았습니다.\n(\(error.localizedDescription))"
            return
        }
        let (done, failed) = await Task.detached(priority: .userInitiated) { () -> (Int, Int) in
            var done = 0, failed = 0
            for g in targets { do { try Self.merge(g); done += 1 } catch { failed += 1 } }
            return (done, failed)
        }.value
        await reload()
        message = "\(done)묶음을 병합했습니다. 병합 전 연락처는 '연락처 백업'에 저장했습니다."
            + (failed > 0 ? "\n\(failed)묶음은 수정할 수 없는 계정의 연락처라 그대로 두었습니다." : "")
    }

    // MARK: 연락처 처리

    nonisolated static func name(_ c: CNContact) -> String {
        let full = (c.familyName + c.middleName + c.givenName).trimmingCharacters(in: .whitespaces)
        return full.isEmpty ? (c.nickname.isEmpty ? c.organizationName : c.nickname) : full
    }

    nonisolated static var listKeys: [CNKeyDescriptor] {
        [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactMiddleNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
         CNContactJobTitleKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactImageDataAvailableKey] as [CNKeyDescriptor]
    }

    nonisolated static var fullKeys: [CNKeyDescriptor] {
        listKeys + ([CNContactNamePrefixKey, CNContactNameSuffixKey, CNContactPhoneticGivenNameKey, CNContactPhoneticFamilyNameKey,
                     CNContactDepartmentNameKey, CNContactPostalAddressesKey, CNContactUrlAddressesKey, CNContactBirthdayKey,
                     CNContactNonGregorianBirthdayKey, CNContactDatesKey, CNContactRelationsKey, CNContactSocialProfilesKey,
                     CNContactInstantMessageAddressesKey, CNContactImageDataKey] as [CNKeyDescriptor])
    }

    nonisolated static func backup() throws -> URL {
        var all: [CNContact] = []
        let request = CNContactFetchRequest(keysToFetch: [CNContactVCardSerialization.descriptorForRequiredKeys()])
        try CNContactStore().enumerateContacts(with: request) { c, _ in all.append(c) }
        let data = try CNContactVCardSerialization.data(with: all)
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmmss"
        let url = backupDir.appendingPathComponent("연락처 \(f.string(from: Date())).vcf")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 남길 연락처에 빠진 정보를 채우고 나머지를 지운다. 한 번에 저장하므로 중간에 멈춰 정보가 사라지지 않는다.
    nonisolated static func merge(_ g: ContactGroup) throws {
        let store = CNContactStore()
        let all = try g.memberIDs.map { try store.unifiedContact(withIdentifier: $0, keysToFetch: fullKeys) }
        guard let base = all.first(where: { $0.identifier == g.primaryID }),
              let main = base.mutableCopy() as? CNMutableContact else { throw CocoaError(.fileNoSuchFile) }
        let others = all.filter { $0.identifier != g.primaryID }

        func add<T: NSCopying & NSSecureCoding>(_ old: [CNLabeledValue<T>], _ new: [CNLabeledValue<T>], key: (T) -> String) -> [CNLabeledValue<T>] {
            var out = old, seen = Set(old.map { key($0.value) })
            for v in new where seen.insert(key(v.value)).inserted { out.append(CNLabeledValue(label: v.label, value: v.value)) }
            return out
        }
        for o in others {
            main.phoneNumbers = add(main.phoneNumbers, o.phoneNumbers) { ContactLogic.normalizePhone($0.stringValue) }
            main.emailAddresses = add(main.emailAddresses, o.emailAddresses) { ($0 as String).lowercased() }
            main.postalAddresses = add(main.postalAddresses, o.postalAddresses) {
                [$0.country, $0.state, $0.city, $0.street, $0.postalCode].joined(separator: "|")
            }
            main.urlAddresses = add(main.urlAddresses, o.urlAddresses) { $0 as String }
            main.dates = add(main.dates, o.dates) { "\($0.year)-\($0.month)-\($0.day)" }
            main.contactRelations = add(main.contactRelations, o.contactRelations) { $0.name }
            main.socialProfiles = add(main.socialProfiles, o.socialProfiles) { $0.service + "|" + $0.username + "|" + $0.urlString }
            main.instantMessageAddresses = add(main.instantMessageAddresses, o.instantMessageAddresses) { $0.service + "|" + $0.username }
            if main.familyName.isEmpty && main.givenName.isEmpty { main.familyName = o.familyName; main.givenName = o.givenName; main.middleName = o.middleName }
            if main.namePrefix.isEmpty { main.namePrefix = o.namePrefix }
            if main.nameSuffix.isEmpty { main.nameSuffix = o.nameSuffix }
            if main.nickname.isEmpty { main.nickname = o.nickname }
            if main.phoneticFamilyName.isEmpty { main.phoneticFamilyName = o.phoneticFamilyName }
            if main.phoneticGivenName.isEmpty { main.phoneticGivenName = o.phoneticGivenName }
            if main.organizationName.isEmpty { main.organizationName = o.organizationName }
            if main.departmentName.isEmpty { main.departmentName = o.departmentName }
            if main.jobTitle.isEmpty { main.jobTitle = o.jobTitle }
            if main.birthday == nil { main.birthday = o.birthday }
            if main.nonGregorianBirthday == nil { main.nonGregorianBirthday = o.nonGregorianBirthday }
            if main.imageData == nil { main.imageData = o.imageData }
        }
        let request = CNSaveRequest()
        request.update(main)
        for o in others { if let m = o.mutableCopy() as? CNMutableContact { request.delete(m) } }
        try store.execute(request)
    }
}
