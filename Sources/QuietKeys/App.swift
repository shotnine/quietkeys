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
    /// Where to go back to after the task (from the keyboard's link).
    var returnTarget: ReturnToHost.Target?
    /// Set while we try to switch back; shown if it didn't work.
    @Published var returnFailed = false

    /// Called when a scan or dictation result is ready: go back to the app the user was typing in.
    func finished() {
        guard fromKeyboard, Shared.defaults.bool(forKey: Shared.Key.autoReturn) else { return }
        returnFailed = false
        guard let t = returnTarget, let b = t.bundleID else {
            ReturnToHost.record("Couldn't tell which app you were in (\(returnTarget?.how ?? "no info"))")
            returnFailed = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let ok = ReturnToHost.open(b)
            ReturnToHost.record(ok ? "Returned to \(b) via \(t.how)" : "Found \(b) via \(t.how) but couldn't open it")
            if !ok { self.returnFailed = true }
            // If we're still in front a second later, the switch didn't happen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if UIApplication.shared.applicationState == .active { self.returnFailed = true }
            }
        }
    }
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
                    router.returnTarget = ReturnToHost.target(from: url)
                    router.returnFailed = false
                    router.sheet = r == .settings ? nil : r
                }
        }
    }
}
