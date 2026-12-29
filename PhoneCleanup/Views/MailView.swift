import SwiftUI

struct MailView: View {
    @EnvironmentObject var mail: MailStore
    @State private var adding: MailProvider?

    var body: some View {
        List {
            if !mail.accounts.isEmpty {
                Section("계정") {
                    ForEach(mail.accounts) { a in
                        NavigationLink { MailAccountView(account: a) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(a.address)
                                Text(a.kind.title).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { set in set.map { mail.accounts[$0] }.forEach { mail.remove($0) } }
                }
            }
            Section {
                ForEach(MailProvider.allCases) { p in
                    Button { adding = p } label: { Label("\(p.title) 연결", systemImage: "plus.circle") }
                }
            } footer: {
                Text("메일의 제목과 보낸사람만 읽고 본문은 열지 않습니다. 비밀번호는 이 아이폰에만 저장되며, 메일 서버 외에는 아무 데도 보내지 않습니다.")
            }
        }
        .navigationTitle("광고·스팸 메일")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $adding) { p in MailSetupView(provider: p) }
    }
}

struct MailSetupView: View {
    let provider: MailProvider
    @EnvironmentObject var mail: MailStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var password = ""
    @State private var error: String?
    @State private var checking = false

    private var steps: [String] {
        provider == .gmail
            ? ["Google 계정에서 '2단계 인증'을 켭니다.", "아래 단추로 '앱 비밀번호' 화면을 열고, 이름을 정해 만듭니다.", "나온 16자리를 아래에 붙여넣습니다."]
            : ["PC에서 네이버 메일 → 환경설정 → POP3/IMAP 설정 → IMAP/SMTP '사용함'으로 저장합니다.",
               "네이버ID → 보안설정에서 '2단계 인증'을 켭니다.", "같은 화면의 '애플리케이션 비밀번호 관리'에서 비밀번호를 만들어 아래에 붙여넣습니다."]
    }
    private var link: URL {
        URL(string: provider == .gmail ? "https://myaccount.google.com/apppasswords" : "https://nid.naver.com/user2/help/myInfoV2")!
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("처음 한 번 준비") {
                    ForEach(steps.indices, id: \.self) { i in Text("\(i + 1). \(steps[i])").font(.subheadline) }
                    Link(provider == .gmail ? "앱 비밀번호 만들기" : "네이버ID 보안설정 열기", destination: link)
                }
                Section {
                    TextField(provider == .gmail ? "주소 (예: id@gmail.com)" : "아이디 (예: id@naver.com)", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
                    SecureField("앱 비밀번호", text: $password)
                } footer: {
                    if let error { Text(error).foregroundStyle(Theme.remove) } else { Text("평소 쓰는 로그인 비밀번호로는 연결되지 않습니다.") }
                }
                Section {
                    Button {
                        checking = true
                        error = nil
                        Task {
                            error = await mail.add(provider: provider, address: address, password: password)
                            checking = false
                            if error == nil { dismiss() }
                        }
                    } label: {
                        HStack { Text("연결"); if checking { Spacer(); ProgressView() } }
                    }
                    .disabled(address.isEmpty || password.isEmpty || checking)
                }
            }
            .navigationTitle("\(provider.title) 연결")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } } }
        }
    }
}

struct MailAccountView: View {
    let account: MailAccount
    @EnvironmentObject var mail: MailStore
    @State private var confirmTrash = false
    @State private var confirmSpam = false

    private var result: MailResult? { mail.results[account.id] }
    private var busy: Bool { mail.busy != nil }

    var body: some View {
        List {
            Section {
                Picker("검사 범위", selection: $mail.limit) {
                    Text("최근 500통").tag(500)
                    Text("최근 2,000통").tag(2000)
                    Text("최근 10,000통").tag(10000)
                    Text("전체").tag(0)
                }
                Button(result == nil ? "받은편지함 검사" : "다시 검사") { Task { await mail.scan(account) } }.disabled(busy)
            } footer: {
                if let r = result { Text("받은편지함 \(r.scannedCount)통을 검사했습니다.") }
            }
            if let r = result {
                if r.spamCount > 0 {
                    Section("스팸함") {
                        Button("스팸 \(r.spamCount)통 휴지통으로 옮기기", role: .destructive) { confirmSpam = true }.disabled(busy)
                    }
                }
                list(.ad, "광고·프로모션", "'(광고)' 표시가 있거나 Gmail이 프로모션으로 분류한 메일입니다. 미리 선택해 두었습니다.")
                list(.newsletter, "소식지·단체 메일", "필요한 메일이 섞일 수 있어 선택하지 않았습니다. 확인 후 골라 주세요.")
                if r.groups.isEmpty { Text("정리할 메일이 없습니다.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(account.address)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let r = result, !r.groups.isEmpty {
                let items = r.selectedItems
                ActionBar(title: "\(items.count)통 휴지통으로", detail: "약 \(sizeText(Int64(items.reduce(0) { $0 + $1.size })))",
                          enabled: !items.isEmpty && !busy) { confirmTrash = true }
            }
        }
        .confirmationDialog("선택한 메일을 휴지통으로 옮길까요?", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("휴지통으로 옮기기", role: .destructive) { Task { await mail.trashSelected(account) } }
            Button("취소", role: .cancel) {}
        } message: { Text("휴지통에 있는 동안에는 되돌릴 수 있습니다. 휴지통은 일정 기간 뒤 자동으로 비워집니다.") }
        .confirmationDialog("스팸함의 메일을 모두 옮길까요?", isPresented: $confirmSpam, titleVisibility: .visible) {
            Button("모두 휴지통으로", role: .destructive) { Task { await mail.trashSpam(account) } }
            Button("취소", role: .cancel) {}
        }
        .overlay { if mail.busy == account.id { WorkingOverlay(text: mail.status) } }
        .notice($mail.message)
    }

    @ViewBuilder
    private func list(_ kind: MailKind, _ title: String, _ note: String) -> some View {
        let groups = (result?.groups ?? []).filter { $0.kind == kind }
        if !groups.isEmpty {
            Section {
                Button(allOn(groups) ? "모두 선택 해제" : "모두 선택") {
                    let ids = Set(groups.map(\.id))
                    if allOn(groups) { mail.results[account.id]?.selected.subtract(ids) } else { mail.results[account.id]?.selected.formUnion(ids) }
                }
                ForEach(groups) { g in row(g) }
            } header: { Text("\(title) \(groups.reduce(0) { $0 + $1.items.count })통") } footer: { Text(note) }
        }
    }

    private func allOn(_ g: [MailGroup]) -> Bool { g.allSatisfy { result?.selected.contains($0.id) ?? false } }

    private func row(_ g: MailGroup) -> some View {
        let on = result?.selected.contains(g.id) ?? false
        return DisclosureGroup {
            ForEach(g.items.sorted { $0.uid > $1.uid }.prefix(30)) { m in
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.subject).font(.subheadline).lineLimit(2)
                    if let d = m.date { Text(d.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if g.items.count > 30 { Text("외 \(g.items.count - 30)통").font(.footnote).foregroundStyle(.secondary) }
        } label: {
            HStack(spacing: 10) {
                Button {
                    if on { mail.results[account.id]?.selected.remove(g.id) } else { mail.results[account.id]?.selected.insert(g.id) }
                } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Theme.remove : .secondary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(on ? "선택 해제" : "선택")
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.name).lineLimit(1)
                    Text(g.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text("\(g.items.count)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
