import SwiftUI
import KeyCore

/// What the keyboard asked the app to do (via quietkeys:// links).
enum Route: String, Identifiable {
    case barcode, nfc, dictate, settings
    var id: String { rawValue }

    init?(url: URL) {
        guard url.scheme == Shared.urlScheme else { return nil }
        let path = ([url.host] + url.pathComponents).compactMap { $0 }.filter { $0 != "/" }.joined(separator: "/")
        switch path {
        case "scan/barcode", "barcode": self = .barcode
        case "scan/nfc", "nfc": self = .nfc
        case "dictate": self = .dictate
        case "settings": self = .settings
        default: return nil
        }
    }
}

final class Router: ObservableObject {
    @Published var sheet: Route?
    /// True when the current task was started from the keyboard (so we hand the result back).
    @Published var fromKeyboard = false
}

@main
struct QuietKeysApp: App {
    @StateObject private var router = Router()
    init() { Shared.registerDefaults() }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(router)
                .onOpenURL { url in
                    guard let r = Route(url: url) else { return }
                    router.fromKeyboard = true
                    router.sheet = r == .settings ? nil : r
                }
        }
    }
}
