import SwiftUI
import AVFoundation
import KeyCore

/// Records speech, transcribes it on-device with FUTO's whisper model, and hands it to the keyboard.
struct DictationView: View {
    @EnvironmentObject var router: Router
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = DictationModel()

    var body: some View {
        Group {
            if let text = model.result {
                HandBackView(text: text, fromKeyboard: router.fromKeyboard, returnFailed: router.returnFailed) { model.start() }
            } else {
                VStack(spacing: 22) {
                    ZStack {
                        Circle().fill(.tint.opacity(0.15)).frame(width: 150 + CGFloat(model.level) * 120)
                            .animation(.easeOut(duration: 0.1), value: model.level)
                        Image(systemName: model.state == .transcribing ? "waveform" : "mic.fill").font(.system(size: 52)).foregroundStyle(.tint)
                    }.frame(height: 280)
                    Text(model.message).multilineTextAlignment(.center).padding(.horizontal)
                    HStack {
                        Button("Cancel") { model.cancel(); dismiss() }.buttonStyle(.bordered)
                        if model.state == .recording { Button("Done") { model.stop() }.buttonStyle(.borderedProminent) }
                        if model.state == .idle { Button("Start") { model.start() }.buttonStyle(.borderedProminent) }
                    }
                }.padding()
            }
        }
        .onAppear { model.start() }
        .onChange(of: model.result) { _, r in if r != nil { router.finished() } }
        .onDisappear { model.cancel() }
    }
}

@MainActor
final class DictationModel: ObservableObject {
    enum State { case idle, recording, transcribing }
    @Published var state = State.idle
    @Published var level: Float = 0
    @Published var message = "Listening… Stops when you pause."
    @Published var result: String?

    private let engine = AVAudioEngine()
    private var samples: [Float] = []
    private let lock = NSLock()
    private var heardSpeech = false
    private var silentFor = 0.0
    private static let workQueue = DispatchQueue(label: "quietkeys.whisper", qos: .userInitiated)
    nonisolated(unsafe) private static var whisper: Whisper?

    func start() {
        result = nil
        AVAudioApplication.requestRecordPermission { ok in
            Task { @MainActor in ok ? self.record() : self.denied() }
        }
    }

    private func denied() {
        state = .idle
        message = "Microphone access is off. Allow it for QuietKeys in Settings to dictate."
    }

    private func record() {
        guard state != .recording else { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .measurement)
            try s.setActive(true)
        } catch { message = "Couldn't start the microphone: \(error.localizedDescription)"; return }
        samples = []
        heardSpeech = false
        silentFor = 0
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else { message = "Unsupported microphone format."; return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buf, _ in
            guard let self else { return }
            let ratio = 16000 / inFormat.sampleRate
            let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio + 32)
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buf
            }
            guard let ch = out.floatChannelData?[0] else { return }
            let chunk = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
            let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
            self.lock.lock(); self.samples += chunk; let total = self.samples.count; self.lock.unlock()
            let seconds = Double(chunk.count) / 16000
            Task { @MainActor in self.onLevel(rms, seconds: seconds, total: total) }
        }
        do { try engine.start() } catch { message = "Couldn't record: \(error.localizedDescription)"; return }
        state = .recording
        message = "Listening… Stops when you pause."
        // Load the model while the user talks.
        Self.workQueue.async {
            if Self.whisper == nil, let p = Bundle.module.path(forResource: "whisper_tiny_en_acft_q8_0", ofType: "bin", inDirectory: "Resources")
                ?? Bundle.module.path(forResource: "whisper_tiny_en_acft_q8_0", ofType: "bin") {
                Self.whisper = Whisper(path: p)
            }
        }
    }

    private func onLevel(_ rms: Float, seconds: Double, total: Int) {
        guard state == .recording else { return }
        level = min(1, rms * 12)
        if rms > 0.02 { heardSpeech = true; silentFor = 0 } else if heardSpeech { silentFor += seconds }
        if heardSpeech && silentFor > 1.6 { stop() }
        if total > 16000 * 120 { stop() }   // two minutes max
    }

    func stop() {
        guard state == .recording else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .transcribing
        level = 0
        message = "Transcribing on your phone…"
        lock.lock(); let audio = samples; lock.unlock()
        let pressReturn = false
        Self.workQueue.async {
            guard let w = Self.whisper else {
                Task { @MainActor in self.state = .idle; self.message = "The voice model couldn't be loaded." }
                return
            }
            // Whisper works on windows of up to 30 s: transcribe in 28 s pieces.
            var text = ""
            var start = 0
            while start < audio.count {
                let end = min(audio.count, start + 16000 * 28)
                if let t = w.transcribe(Array(audio[start..<end]), prompt: text) { text += (text.isEmpty ? "" : " ") + t }
                start = end
            }
            let final = text.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in
                self.state = .idle
                if final.isEmpty {
                    self.message = "Didn't catch that. Tap Start to try again."
                } else {
                    Shared.postInsert(final, pressReturn: pressReturn)
                    self.result = final
                }
            }
        }
    }

    func cancel() {
        if state == .recording {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        Self.whisper?.cancel()
        state = .idle
    }
}
