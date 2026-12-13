import SwiftUI
import KeyCore

struct HomeView: View {
    @EnvironmentObject var router: Router
    @AppStorage(Shared.Key.layout, store: Shared.defaults) private var layout = "qwerty"
    @AppStorage(Shared.Key.autocorrect, store: Shared.defaults) private var autocorrect = true
    @AppStorage(Shared.Key.autoCapitalize, store: Shared.defaults) private var autoCapitalize = true
    @AppStorage(Shared.Key.doubleSpacePeriod, store: Shared.defaults) private var doubleSpace = true
    @AppStorage(Shared.Key.useLanguageModel, store: Shared.defaults) private var useLM = true
    @AppStorage(Shared.Key.swipeTyping, store: Shared.defaults) private var swipe = true
    @AppStorage(Shared.Key.haptics, store: Shared.defaults) private var haptics = true
    @AppStorage(Shared.Key.blockOffensive, store: Shared.defaults) private var blockOffensive = true
    @AppStorage(Shared.Key.scanPressesReturn, store: Shared.defaults) private var scanReturn = false
    @AppStorage("nfcReads", store: Shared.defaults) private var nfcReads = "auto"
    @State private var test = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Set up QuietKeys").font(.headline)
                        Text("1. Open Settings › General › Keyboard › Keyboards › Add New Keyboard… and pick QuietKeys.")
                        Text("2. Tap QuietKeys in that list and turn on **Allow Full Access**. It's needed to share settings, learned words, scans and dictation between the keyboard and this app. Nothing leaves your phone: QuietKeys has no network code.")
                        Text("3. In any text field, hold 🌐 and choose QuietKeys.")
                    }
                    .font(.subheadline)
                    Button("Open Settings") {
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    }
                    TextField("Try it here", text: $test, axis: .vertical)
                }

                Section("Scan and dictate") {
                    Button { router.fromKeyboard = false; router.sheet = .barcode } label: { Label("Scan a barcode or QR code", systemImage: "barcode.viewfinder") }
                    Button { router.fromKeyboard = false; router.sheet = .nfc } label: { Label("Scan an NFC tag", systemImage: "wave.3.right") }
                    Button { router.fromKeyboard = false; router.sheet = .dictate } label: { Label("Dictate", systemImage: "mic") }
                    Toggle("Press Return after a scan", isOn: $scanReturn)
                    Picker("NFC tags give", selection: $nfcReads) {
                        Text("Text on the tag, else its ID").tag("auto")
                        Text("Tag ID (serial number)").tag("id")
                    }
                    Text("The keyboard's toolbar has the same buttons. iOS doesn't let keyboards use the camera, microphone or NFC, so they open this app. After the scan, go back with the ◀ at the top-left of the screen: the keyboard types the result as soon as it reappears.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Typing") {
                    Picker("Layout", selection: $layout) {
                        ForEach(KeyboardLayout.all, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Autocorrect", isOn: $autocorrect)
                    Toggle("Auto-capitalization", isOn: $autoCapitalize)
                    Toggle("“.” shortcut (double space)", isOn: $doubleSpace)
                    Toggle("Swipe typing", isOn: $swipe)
                    Toggle("Transformer predictions (English)", isOn: $useLM)
                    Toggle("Block offensive words", isOn: $blockOffensive)
                    Toggle("Haptic feedback", isOn: $haptics)
                }

                Section("About") {
                    Text("QuietKeys is a free, unofficial iOS port of FUTO Keyboard's typing engine: the AOSP-based dictionary and swipe decoder, FUTO's transformer language model, and FUTO's whisper voice model. Everything runs on your phone.")
                        .font(.footnote)
                    Text("Modified from FUTO Keyboard, © FUTO Holdings, Inc., under the FUTO Source First License 1.1. Not affiliated with or endorsed by FUTO.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Link("Support FUTO: pay for FUTO Keyboard", destination: URL(string: "https://keyboard.futo.org/")!)
                    Link("Source code and licenses", destination: URL(string: "https://github.com/shotnine/quietkeys")!)
                }
            }
            .navigationTitle("QuietKeys")
            .sheet(item: $router.sheet) { route in
                switch route {
                case .barcode: BarcodeScanView()
                case .nfc: NFCScanView()
                case .dictate: DictationView()
                case .settings: EmptyView()
                }
            }
        }
    }
}

/// Shown after a scan or dictation that came from the keyboard.
struct HandBackView: View {
    let text: String
    let fromKeyboard: Bool
    var onAgain: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
            Text(text).font(.title3.monospaced()).multilineTextAlignment(.center).textSelection(.enabled).padding(.horizontal)
            if fromKeyboard {
                Text("Go back to your app with ◀ at the top-left of the screen. QuietKeys will type this in.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal)
            }
            HStack {
                Button("Copy") { UIPasteboard.general.string = text }.buttonStyle(.bordered)
                Button("Again", action: onAgain).buttonStyle(.bordered)
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }
}
