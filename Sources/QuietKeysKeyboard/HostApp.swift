import UIKit

/// Best-effort identification of the app the keyboard is typing into, so the QuietKeys app can
/// switch back to it after a scan. iOS has no public API for this; these are private keys that
/// some iOS versions still answer. Every lookup is guarded so a missing key can't crash.
enum HostApp {
    struct Info { var bundleID: String?; var pid: Int32?; var how: String }

    static func detect(from vc: UIInputViewController) -> Info {
        var candidates: [(String, NSObject?)] = [("parent", vc.parent), ("self", vc), ("context", vc.extensionContext)]
        if let p = vc.parent?.parent { candidates.append(("grandparent", p)) }
        var pid: Int32?
        for (name, obj) in candidates {
            guard let obj else { continue }
            for key in ["_hostBundleID", "_hostApplicationBundleIdentifier", "hostBundleID"] {
                if let s = safeValue(obj, key) as? String, isBundleID(s) {
                    return Info(bundleID: s, pid: pidValue(candidates), how: "\(name).\(key)")
                }
            }
        }
        pid = pidValue(candidates)
        return Info(bundleID: nil, pid: pid, how: pid != nil ? "pid only" : "none")
    }

    private static func pidValue(_ candidates: [(String, NSObject?)]) -> Int32? {
        for (_, obj) in candidates {
            guard let obj else { continue }
            if let n = safeValue(obj, "_hostPID") as? NSNumber, n.int32Value > 0 { return n.int32Value }
        }
        return nil
    }

    private static func isBundleID(_ s: String) -> Bool {
        !s.isEmpty && s != "<null>" && s.contains(".") && !s.hasPrefix("com.shotnine.quietkeys")
    }

    /// value(forKey:) only when the object really has that getter (KVC on an unknown key throws).
    private static func safeValue(_ obj: NSObject, _ key: String) -> Any? {
        guard obj.responds(to: NSSelectorFromString(key)) else { return nil }
        return obj.value(forKey: key)
    }
}
