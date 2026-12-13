import Foundation
import LatinIME

/// Speech-to-text with FUTO's fine-tuned whisper model (whisper.cpp). Use from one queue.
public final class Whisper: @unchecked Sendable {
    let raw: OpaquePointer
    public init?(path: String) {
        guard let w = lime_whisper_open(path) else { return nil }
        raw = w
    }
    deinit { lime_whisper_close(raw) }

    /// Safe to call from any thread: stops a running transcription.
    public func cancel() { lime_whisper_cancel(raw) }

    /// samples: 16 kHz mono floats. Returns nil on failure or cancel.
    public func transcribe(_ samples: [Float], language: String = "en", prompt: String = "") -> String? {
        var out = [CChar](repeating: 0, count: 8192)
        let n = lime_whisper_transcribe(raw, samples, Int32(samples.count), language, prompt, &out, Int32(out.count))
        guard n >= 0 else { return nil }
        return String(cString: out)
    }
}
