import SwiftUI

@main
struct PhoneCleanupApp: App {
    @StateObject private var photos = PhotoStore()
    @StateObject private var mail = MailStore()
    @StateObject private var contacts = ContactStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(photos)
                .environmentObject(mail)
                .environmentObject(contacts)
                .tint(Theme.accent)
        }
    }
}
