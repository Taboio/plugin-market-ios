import SwiftUI

@main
struct MuseAccountsApp: App {
    @StateObject private var store = RelayStore()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
        }
    }
}
