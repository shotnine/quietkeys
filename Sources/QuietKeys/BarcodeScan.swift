import SwiftUI
import AVFoundation
import KeyCore

/// Camera barcode / QR scanner. The first code read is handed to the keyboard.
struct BarcodeScanView: View {
    @EnvironmentObject var router: Router
    @Environment(\.dismiss) private var dismiss
    @State private var result: String?
    @State private var denied = false
    @State private var torch = false

    var body: some View {
        ZStack {
            if let result {
                HandBackView(text: result, fromKeyboard: router.fromKeyboard, returnFailed: router.returnFailed) { self.result = nil }
            } else if denied {
                VStack(spacing: 12) {
                    Text("Camera access is off").font(.headline)
                    Text("Allow camera access for QuietKeys in Settings to scan barcodes.").multilineTextAlignment(.center)
                    Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                }.padding()
            } else {
                CameraScanner(torch: torch) { code in
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    Shared.postInsert(code, pressReturn: Shared.defaults.bool(forKey: Shared.Key.scanPressesReturn))
                    result = code
                    router.finished()
                } onDenied: { denied = true }
                .ignoresSafeArea()
                VStack {
                    HStack {
                        Button("Cancel") { dismiss() }.buttonStyle(.borderedProminent).tint(.black.opacity(0.6))
                        Spacer()
                        Button { torch.toggle() } label: { Image(systemName: torch ? "flashlight.on.fill" : "flashlight.off.fill") }
                            .buttonStyle(.borderedProminent).tint(.black.opacity(0.6))
                    }.padding()
                    Spacer()
                    RoundedRectangle(cornerRadius: 16).stroke(.white, lineWidth: 3).frame(width: 260, height: 180)
                    Spacer()
                    Text("Point the camera at a barcode or QR code").padding(8).background(.black.opacity(0.6), in: Capsule())
                        .foregroundStyle(.white).padding(.bottom, 40)
                }
            }
        }
    }
}

struct CameraScanner: UIViewControllerRepresentable {
    var torch: Bool
    var onCode: (String) -> Void
    var onDenied: () -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onCode = onCode
        c.onDenied = onDenied
        return c
    }
    func updateUIViewController(_ c: ScannerController, context: Context) { c.setTorch(torch) }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onDenied: (() -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var device: AVCaptureDevice?
    private var done = false
    private let queue = DispatchQueue(label: "quietkeys.camera")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.configure() : self.onDenied?() }
            }
        default: onDenied?()
        }
    }

    private func configure() {
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { return }
        device = dev
        session.beginConfiguration()
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        if session.canAddOutput(out) {
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            let wanted: [AVMetadataObject.ObjectType] = [.qr, .ean13, .ean8, .upce, .code128, .code39, .code39Mod43, .code93,
                                                         .itf14, .interleaved2of5, .dataMatrix, .pdf417, .aztec, .codabar, .gs1DataBar,
                                                         .gs1DataBarExpanded, .gs1DataBarLimited, .microQR, .microPDF417]
            out.metadataObjectTypes = wanted.filter { out.availableMetadataObjectTypes.contains($0) }
        }
        session.commitConfiguration()
        if (try? dev.lockForConfiguration()) != nil {
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isAutoFocusRangeRestrictionSupported { dev.autoFocusRangeRestriction = .near }
            dev.unlockForConfiguration()
        }
        let p = AVCaptureVideoPreviewLayer(session: session)
        p.videoGravity = .resizeAspectFill
        p.frame = view.bounds
        view.layer.addSublayer(p)
        preview = p
        queue.async { self.session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        queue.async { self.session.stopRunning() }
    }

    func setTorch(_ on: Bool) {
        guard let d = device, d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }
        d.torchMode = on ? .on : .off
        d.unlockForConfiguration()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !done, let code = objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first, !code.isEmpty else { return }
        done = true
        queue.async { self.session.stopRunning() }
        onCode?(code)
    }
}
