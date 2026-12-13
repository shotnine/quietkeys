import SwiftUI
import KeyCore
#if canImport(CoreNFC)
import CoreNFC
#endif

/// Reads one NFC tag: its NDEF text/URI if it has one (or always its ID, per the setting).
struct NFCScanView: View {
    @EnvironmentObject var router: Router
    @Environment(\.dismiss) private var dismiss
    @StateObject private var reader = NFCReader()

    var body: some View {
        Group {
            if let r = reader.result {
                HandBackView(text: r, fromKeyboard: router.fromKeyboard, returnFailed: router.returnFailed) { reader.start() }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "wave.3.right.circle").font(.system(size: 64)).foregroundStyle(.tint)
                    Text(reader.status).multilineTextAlignment(.center).padding(.horizontal)
                    HStack {
                        Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                        if reader.available { Button("Scan") { reader.start() }.buttonStyle(.borderedProminent) }
                    }
                }.padding()
            }
        }
        .onAppear { reader.start() }
        .onChange(of: reader.result) { _, r in if r != nil { router.finished() } }
    }
}

final class NFCReader: NSObject, ObservableObject {
    @Published var result: String?
    @Published var status = "Hold the top of your iPhone near the tag."
    var available: Bool {
        #if canImport(CoreNFC)
        return NFCTagReaderSession.readingAvailable
        #else
        return false
        #endif
    }

    #if canImport(CoreNFC)
    private var session: NFCTagReaderSession?
    #endif

    func start() {
        result = nil
        #if canImport(CoreNFC)
        guard NFCTagReaderSession.readingAvailable else {
            status = "NFC reading isn't available. It needs an iPhone 7 or later, and an install signed with NFC support (free Apple ID installs from AltStore/SideStore may not have it: use the regular QuietKeys IPA with a paid developer account)."
            return
        }
        session = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: self, queue: nil)
        session?.alertMessage = "Hold your iPhone near the tag."
        session?.begin()
        #else
        status = "NFC isn't supported here."
        #endif
    }

    fileprivate func finish(_ text: String) {
        DispatchQueue.main.async {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            Shared.postInsert(text, pressReturn: Shared.defaults.bool(forKey: Shared.Key.scanPressesReturn))
            self.result = text
        }
    }

    fileprivate func fail(_ message: String) {
        DispatchQueue.main.async { self.status = message }
    }
}

#if canImport(CoreNFC)
extension NFCReader: NFCTagReaderSessionDelegate {
    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        let code = (error as? NFCReaderError)?.code
        if code == .readerSessionInvalidationErrorUserCanceled || code == .readerSessionInvalidationErrorFirstNDEFTagRead { return }
        if result == nil { fail(error.localizedDescription) }
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first else { return }
        session.connect(to: tag) { [weak self] err in
            guard let self else { return }
            if let err { session.invalidate(errorMessage: err.localizedDescription); return }
            let (id, ndef) = Self.parts(tag)
            let wantID = Shared.defaults.string(forKey: "nfcReads") == "id"
            let finishWith: (String) -> Void = { text in
                session.alertMessage = "Read: \(text.prefix(40))"
                session.invalidate()
                self.finish(text)
            }
            guard !wantID, let ndef else { finishWith(id); return }
            ndef.queryNDEFStatus { status, _, _ in
                guard status != .notSupported else { finishWith(id); return }
                ndef.readNDEF { message, _ in
                    let text = message.flatMap(Self.text(from:))
                    finishWith(text ?? id)
                }
            }
        }
    }

    static func parts(_ tag: NFCTag) -> (String, NFCNDEFTag?) {
        func hex(_ d: Data) -> String { d.map { String(format: "%02X", $0) }.joined(separator: ":") }
        switch tag {
        case .miFare(let t): return (hex(t.identifier), t)
        case .iso7816(let t): return (hex(t.identifier), t)
        case .iso15693(let t): return (hex(t.identifier), t)
        case .feliCa(let t): return (hex(t.currentIDm), t)
        @unknown default: return ("", nil)
        }
    }

    /// The first text or URI record, else the first record decoded as UTF-8.
    static func text(from message: NFCNDEFMessage) -> String? {
        for r in message.records {
            if r.typeNameFormat == .nfcWellKnown, let t = String(data: r.type, encoding: .utf8) {
                if t == "T" {
                    let (s, _) = r.wellKnownTypeTextPayload()
                    if let s, !s.isEmpty { return s }
                }
                if t == "U", let u = r.wellKnownTypeURIPayload() { return u.absoluteString }
            }
        }
        for r in message.records {
            if let s = String(data: r.payload, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters), !s.isEmpty { return s }
        }
        return nil
    }
}
#endif
