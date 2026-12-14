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
    @AppStorage(Shared.Key.autoReturn, store: Shared.defaults) private var autoReturn = true
    @AppStorage(Shared.Key.scanInKeyboard, store: Shared.defaults) private var scanInKeyboard = true
    @AppStorage(Shared.Key.returnDiagnostic, store: Shared.defaults) private var returnDiagnostic = ""
    @AppStorage(Shared.Key.keyboardCameraDiagnostic, store: Shared.defaults) private var cameraDiagnostic = ""
    @AppStorage(Shared.Key.keyboardCameraBlocked, store: Shared.defaults) private var cameraBlocked = false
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
                    Toggle("Go back to the app automatically", isOn: $autoReturn)
                    Toggle("Scan barcodes inside the keyboard", isOn: $scanInKeyboard)
                    if !returnDiagnostic.isEmpty {
                        Text("Last return: \(returnDiagnostic)").font(.footnote).foregroundStyle(.secondary)
                    }
                    if !cameraDiagnostic.isEmpty {
                        Text("Keyboard camera: \(cameraDiagnostic)").font(.footnote).foregroundStyle(.secondary)
                    }
                    if cameraBlocked {
                        Button("Try the keyboard camera again") { cameraBlocked = false; cameraDiagnostic = "" }
                    }
                    Picker("NFC tags give", selection: $nfcReads) {
                        Text("Text on the tag, else its ID").tag("auto")
                        Text("Tag ID (serial number)").tag("id")
                    }
                    Text("The keyboard has the same buttons at the left of its top bar. Barcodes are scanned inside the keyboard when iOS allows it (allow the camera here first). NFC and dictation open this app, which then switches back to the app you were typing in. If it can't, swipe right along the bottom edge: the keyboard types the result as soon as it reappears.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Gestures") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("**Hold a key** to type the small character in its corner; slide along the popup for accents (é, ñ, ß…) or symbols.")
                        Text("**Drag the space bar** left or right to move the cursor.")
                        Text("**Hold the space bar** to turn the keyboard into a trackpad: move in any direction. **Tap with a second finger** to start selecting, move to extend, tap again to finish. The selection shows in the bar with Copy, Cut and Delete.")
                        Text("**Drag sideways from ⇧ shift or ⌫ backspace** to select text: keep going to select more, go back to select less. Let go and the selection waits in the bar with Copy, Cut and Delete; **drag again** from shift or backspace to keep growing it.")
                        Text("**Shortcuts, like Ctrl on a computer:** slide from the space bar **straight up to the top row**. The keys turn into a command map, each showing its command; slide to one and let go: **Z** undo · **Y** redo · **X** cut · **C** copy · **V** paste · **A** select all · **S** select word · **H** line start · **E** line end · **Q** start of text · **P** end of text · **⌫** delete word. Letting go before the top does nothing.")
                        Text("Keyboards can't use the app's own selection or undo, so QuietKeys keeps its own: undo covers what you typed with QuietKeys, and selections are shown in the bar rather than highlighted in the text.")
                            .foregroundStyle(.secondary)
                    }.font(.subheadline)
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
    var returnFailed = false
    var onAgain: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
            Text(text).font(.title3.monospaced()).multilineTextAlignment(.center).textSelection(.enabled).padding(.horizontal)
            if fromKeyboard {
                if returnFailed || !Shared.defaults.bool(forKey: Shared.Key.autoReturn) {
                    VStack(spacing: 6) {
                        Image(systemName: "hand.draw").font(.title2)
                        Text("**Swipe right along the bottom edge** of the screen (or tap ◀ at the top-left) to go back. QuietKeys will type this in.")
                    }
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal)
                } else {
                    Text("Going back…").foregroundStyle(.secondary)
                }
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
