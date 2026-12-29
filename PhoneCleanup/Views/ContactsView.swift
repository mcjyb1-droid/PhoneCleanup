import Contacts
import SwiftUI

struct ContactsView: View {
    @EnvironmentObject var store: ContactStore
    @State private var confirm = false

    private let titles: [ContactMatch: (String, String)] = [
        .sure: ("이름과 번호가 같음", "같은 사람으로 보고 미리 선택해 두었습니다."),
        .samePhone: ("번호는 같고 이름이 다름", "가족이나 사무실 전화를 함께 쓰는 경우일 수 있으니 확인 후 골라 주세요."),
        .sameName: ("이름만 같음", "동명이인일 수 있으니 확인 후 골라 주세요.")
    ]

    var body: some View {
        List {
            if store.denied {
                Section {
                    Text("연락처에 접근할 수 없습니다. 설정에서 연락처 권한을 허용해 주세요.")
                    Button("설정 열기") { openSettings() }
                }
            }
            Section {
                Button(store.scanned ? "다시 검사" : "연락처 검사") { Task { await store.scan() } }.disabled(store.busy)
            } footer: {
                if store.scanned { Text("연락처 \(store.total)개 중 겹치는 묶음 \(store.groups.count)개를 찾았습니다.") }
            }
            ForEach(ContactMatch.allCases, id: \.self) { m in
                let groups = store.groups.filter { $0.match == m }
                if !groups.isEmpty {
                    Section {
                        ForEach(groups) { g in row(g) }
                    } header: { Text("\(titles[m]!.0) \(groups.count)묶음") } footer: { Text(titles[m]!.1) }
                }
            }
            if !store.backups.isEmpty {
                Section {
                    ForEach(store.backups, id: \.self) { url in
                        ShareLink(item: url) { Label(url.deletingPathExtension().lastPathComponent, systemImage: "square.and.arrow.up") }
                    }
                    .onDelete { set in
                        set.forEach { try? FileManager.default.removeItem(at: store.backups[$0]) }
                        store.loadBackups()
                    }
                } header: { Text("연락처 백업") } footer: {
                    Text("파일 앱의 '나의 iPhone → 폰 정리 → 연락처 백업'에도 있습니다. 파일을 열면 연락처로 다시 가져올 수 있습니다. 연락처 사진과 메모는 백업에 포함되지 않습니다.")
                }
            }
        }
        .navigationTitle("중복 연락처")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !store.groups.isEmpty {
                ActionBar(title: "\(store.selected.count)묶음 병합", detail: "병합 전에 전체 연락처를 자동 백업합니다.", color: Theme.accent,
                          enabled: !store.selected.isEmpty && !store.busy) { confirm = true }
            }
        }
        .confirmationDialog("선택한 연락처를 병합할까요?", isPresented: $confirm, titleVisibility: .visible) {
            Button("\(store.selected.count)묶음 병합") { Task { await store.mergeSelected() } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("번호, 메일, 주소 등은 모두 합쳐집니다. 다만 연락처 '메모'는 아이폰이 앱에 공개하지 않아 합칠 수 없으며, 지워지는 쪽의 메모는 사라집니다.")
        }
        .overlay { if store.busy { WorkingOverlay(text: "처리 중") } }
        .notice($store.message)
    }

    private func row(_ g: ContactGroup) -> some View {
        let on = store.selected.contains(g.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if on { store.selected.remove(g.id) } else { store.selected.insert(g.id) }
            } label: {
                HStack {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Theme.accent : .secondary)
                    Text(on ? "병합함" : "병합 안 함").font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            ForEach(g.memberIDs, id: \.self) { id in
                if let c = store.contacts[id] { member(c, in: g) }
            }
        }
        .padding(.vertical, 4)
    }

    private func member(_ c: CNContact, in g: ContactGroup) -> some View {
        let main = c.identifier == g.primaryID
        let name = ContactStore.name(c)
        let detail = (c.phoneNumbers.map { $0.value.stringValue } + c.emailAddresses.map { $0.value as String }
                      + (c.organizationName.isEmpty ? [] : [c.organizationName])).joined(separator: ", ")
        return Button { store.setPrimary(c.identifier, in: g) } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.isEmpty ? "(이름 없음)" : name).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Text(main ? "남길 연락처" : "이걸로 남기기").font(.caption).foregroundStyle(main ? Theme.accent : .secondary)
            }
            .padding(10)
            .background(main ? Theme.accent.opacity(0.12) : Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.borderless)
    }
}
