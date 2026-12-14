import Foundation

/// Settings and hand-offs shared by the app and the keyboard through the App Group.
public enum Shared {
    public static let appGroup = "group.com.shotnine.quietkeys"
    public static let urlScheme = "quietkeys"

    public static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }
    public static var container: URL? {
        #if canImport(Darwin)
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        #else
        nil
        #endif
    }

    public enum Key {
        public static let layout = "layout"
        public static let autocorrect = "autocorrect"
        public static let autoCapitalize = "autoCapitalize"
        public static let doubleSpacePeriod = "doubleSpacePeriod"
        public static let useLanguageModel = "useLanguageModel"
        public static let swipeTyping = "swipeTyping"
        public static let haptics = "haptics"
        public static let keySound = "keySound"
        public static let blockOffensive = "blockOffensive"
        public static let scanPressesReturn = "scanPressesReturn"
        public static let pendingInsert = "pendingInsert"
        public static let pendingInsertDate = "pendingInsertDate"
        public static let pendingInsertReturn = "pendingInsertReturn"
        public static let clipboard = "clipboardHistory"
        public static let autoReturn = "autoReturn"
        public static let scanInKeyboard = "scanInKeyboard"
        public static let returnDiagnostic = "returnDiagnostic"
        /// What happened the last time the keyboard tried its own camera.
        public static let keyboardCameraDiagnostic = "keyboardCameraDiagnostic"
        /// Set after the keyboard camera failed for a reason that won't change (iOS blocks it):
        /// the scan button then opens the app at once. Cleared by "Try again" in Settings.
        public static let keyboardCameraBlocked = "keyboardCameraBlocked"
    }

    public static func registerDefaults() {
        defaults.register(defaults: [
            Key.layout: "qwerty", Key.autocorrect: true, Key.autoCapitalize: true, Key.doubleSpacePeriod: true,
            Key.useLanguageModel: true, Key.swipeTyping: true, Key.haptics: true, Key.keySound: false,
            Key.blockOffensive: true, Key.scanPressesReturn: false, Key.autoReturn: true, Key.scanInKeyboard: true,
        ])
    }

    /// Text produced in the app (scan, dictation) for the keyboard to type when it next appears.
    public static func postInsert(_ text: String, pressReturn: Bool) {
        let d = defaults
        d.set(text, forKey: Key.pendingInsert)
        d.set(Date().timeIntervalSince1970, forKey: Key.pendingInsertDate)
        d.set(pressReturn, forKey: Key.pendingInsertReturn)
        d.synchronize()
    }

    /// Takes the pending text if it is fresh (10 minutes), clearing it.
    public static func takeInsert() -> (text: String, pressReturn: Bool)? {
        let d = defaults
        guard let t = d.string(forKey: Key.pendingInsert), !t.isEmpty else { return nil }
        let at = d.double(forKey: Key.pendingInsertDate)
        let ret = d.bool(forKey: Key.pendingInsertReturn)
        d.removeObject(forKey: Key.pendingInsert)
        d.synchronize()
        guard Date().timeIntervalSince1970 - at < 600 else { return nil }
        return (t, ret)
    }
}
