// QuietKeys: small C API over the vendored whisper.cpp (FUTO's build of it) for voice typing.
#include "LatinIME.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <string>
#include <thread>
#include "ggml/whisper.h"

struct LimeWhisper {
    whisper_context *ctx = nullptr;
    std::atomic<bool> cancel{false};
};

extern "C" LimeWhisper *lime_whisper_open(const char *modelPath) {
    whisper_context_params p = whisper_context_default_params();
    p.use_gpu = false;
    whisper_context *ctx = whisper_init_from_file_with_params(modelPath, p);
    if (!ctx) return nullptr;
    auto w = new LimeWhisper();
    w->ctx = ctx;
    return w;
}

extern "C" void lime_whisper_close(LimeWhisper *w) {
    if (!w) return;
    whisper_free(w->ctx);
    delete w;
}

extern "C" void lime_whisper_cancel(LimeWhisper *w) { if (w) w->cancel = true; }

extern "C" int lime_whisper_transcribe(LimeWhisper *w, const float *samples16k, int count, const char *language,
                                       const char *prompt, char *out, int outSize) {
    if (!w || !out || outSize <= 0) return -1;
    out[0] = 0;
    w->cancel = false;
    whisper_full_params wp = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    wp.print_progress = false;
    wp.print_realtime = false;
    wp.print_special = false;
    wp.print_timestamps = false;
    wp.max_tokens = 256;
    unsigned hc = std::thread::hardware_concurrency();
    wp.n_threads = (int)std::clamp(hc ? hc : 4u, 2u, 6u);
    // Same audio context sizing as FUTO: shorter clips decode faster.
    wp.audio_ctx = std::max(160, std::min(1500, (int)std::ceil(count / 320.0) + 32));
    wp.temperature_inc = 0.0f;
    wp.suppress_blank = false;
    wp.no_timestamps = count < 16000 * 25;
    wp.language = (language && *language) ? language : "en";
    wp.initial_prompt = prompt;
    wp.abort_callback_user_data = w;
    wp.abort_callback = [](void *u) -> bool { return static_cast<LimeWhisper *>(u)->cancel.load(); };
    if (whisper_full(w->ctx, wp, samples16k, count) != 0) return -2;
    if (w->cancel) return -3;
    std::string text;
    const int n = whisper_full_n_segments(w->ctx);
    for (int i = 0; i < n; ++i) {
        std::string seg = whisper_full_get_segment_text(w->ctx, i);
        if (seg == " you" && i == n - 1) continue;  // a common hallucination on silence
        text += seg;
    }
    // Trim leading space.
    size_t s = text.find_first_not_of(' ');
    text = s == std::string::npos ? "" : text.substr(s);
    snprintf(out, outSize, "%s", text.c_str());
    return (int)text.size();
}
