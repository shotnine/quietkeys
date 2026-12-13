import UIKit
import Darwin
import KeyCore

/// Switches back to the app the keyboard was typing in. Uses private iOS API
/// (LSApplicationWorkspace), which works for sideloaded apps on many iOS versions; every call is
/// guarded and the result is recorded so Settings can show whether it works on this phone.
enum ReturnToHost {
    struct Target { var bundleID: String?; var pid: Int32?; var how: String }

    static func target(from url: URL) -> Target {
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
        var t = Target(bundleID: v("host"), pid: v("pid").flatMap { Int32($0) }, how: v("how") ?? "none")
        if t.bundleID == nil, let pid = t.pid, let b = bundleID(forPID: pid) {
            t.bundleID = b
            t.how += " → pid path"
        }
        return t
    }

    /// The bundle ID of a running process, from its executable path (when the sandbox allows it).
    static func bundleID(forPID pid: Int32) -> String? {
        // proc_pidpath isn't in the iOS SDK headers; look it up at runtime.
        typealias PidPath = @convention(c) (Int32, UnsafeMutableRawPointer, UInt32) -> Int32
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pidpath") else { return nil }  // RTLD_DEFAULT
        let pidpath = unsafeBitCast(sym, to: PidPath.self)
        var buf = [CChar](repeating: 0, count: 4096)
        guard buf.withUnsafeMutableBytes({ pidpath(pid, $0.baseAddress!, UInt32($0.count)) }) > 0 else { return nil }
        var url = URL(fileURLWithPath: String(cString: buf))
        while url.pathComponents.count > 1, url.pathExtension != "app" { url.deleteLastPathComponent() }
        guard url.pathExtension == "app" else { return nil }
        return Bundle(url: url)?.bundleIdentifier
            ?? (NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))?["CFBundleIdentifier"] as? String)
    }

    /// Returns false if the private API isn't there or there's no target.
    @discardableResult
    static func open(_ bundleID: String) -> Bool {
        guard let cls = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else { return false }
        let def = NSSelectorFromString("defaultWorkspace")
        guard cls.responds(to: def), let ws = cls.perform(def)?.takeUnretainedValue() as? NSObject else { return false }
        let sel = NSSelectorFromString("openApplicationWithBundleID:")
        guard ws.responds(to: sel) else { return false }
        _ = ws.perform(sel, with: bundleID)
        return true
    }

    static func record(_ text: String) {
        Shared.defaults.set(text + " (" + Date().formatted(date: .omitted, time: .shortened) + ")", forKey: Shared.Key.returnDiagnostic)
    }
}
