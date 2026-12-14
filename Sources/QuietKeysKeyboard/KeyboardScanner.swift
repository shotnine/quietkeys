import UIKit
import AVFoundation
import KeyCore

/// Barcode scanning inside the keyboard area, so you never leave the app you're typing in.
/// iOS may refuse the camera to keyboards; then `onUnavailable` fires and the caller opens the app.
final class KeyboardScanPanel: PanelBase, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onUnavailable: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private let queue = DispatchQueue(label: "quietkeys.kbcamera")
    private var done = false
    private var observers: [NSObjectProtocol] = []

    init(theme: KeyTheme) {
        super.init(title: "Scan a barcode", theme: theme)
        content.backgroundColor = .black
        content.clipsToBounds = true
        start()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func start() {
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else {
            fail("no camera input"); return
        }
        session.beginConfiguration()
        session.sessionPreset = .high
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        guard session.canAddOutput(out) else { session.commitConfiguration(); fail("no metadata output"); return }
        session.addOutput(out)
        out.setMetadataObjectsDelegate(self, queue: .main)
        let wanted: [AVMetadataObject.ObjectType] = [.qr, .ean13, .ean8, .upce, .code128, .code39, .code39Mod43, .code93,
                                                     .itf14, .interleaved2of5, .dataMatrix, .pdf417, .aztec, .codabar,
                                                     .gs1DataBar, .gs1DataBarExpanded, .gs1DataBarLimited, .microQR, .microPDF417]
        out.metadataObjectTypes = wanted.filter { out.availableMetadataObjectTypes.contains($0) }
        session.commitConfiguration()
        if (try? dev.lockForConfiguration()) != nil {
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isAutoFocusRangeRestrictionSupported { dev.autoFocusRangeRestriction = .near }
            dev.unlockForConfiguration()
        }
        let p = AVCaptureVideoPreviewLayer(session: session)
        p.videoGravity = .resizeAspectFill
        content.layer.addSublayer(p)
        preview = p

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] n in
            let e = n.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.fail("runtime error \(e?.localizedDescription ?? "")")
        })
        observers.append(nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] n in
            let r = (n.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue ?? -1
            let names = [1: "audio device in use", 2: "camera not available in background", 3: "camera in use by another client",
                         4: "camera not available with multiple foreground apps", 5: "system pressure"]
            self?.fail("interrupted: \(names[r] ?? "reason \(r)")")
        })
        queue.async { [weak self] in
            self?.session.startRunning()
        }
        // If no frames are flowing shortly, iOS isn't giving keyboards the camera.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !self.done else { return }
            if !self.session.isRunning || self.session.isInterrupted { self.fail("not running") }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview?.frame = content.bounds
    }

    func stop() {
        done = true
        let s = session
        queue.async { if s.isRunning { s.stopRunning() } }
    }

    private func fail(_ why: String) {
        guard !done else { return }
        stop()
        onUnavailable?(why)
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !done, let code = objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first, !code.isEmpty else { return }
        stop()
        onCode?(code)
    }
}
