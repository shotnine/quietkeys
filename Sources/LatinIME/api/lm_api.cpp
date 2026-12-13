// QuietKeys: C API over FUTO Keyboard's transformer language model glue (vendored as-is
// in upstream/jni, compiled here so its static functions are reachable).
#include "LatinIME.h"
#include <cmath>
using std::isnan;  // Android's libc exposes isnan globally; glibc/Darwin C++ do not.
#include "../upstream/jni/org_futo_inputmethod_latin_xlm_LanguageModel.cpp"

struct LimeLayout { latinime::ProximityInfo *info; };

namespace {
struct Owned {  // frees the shim objects the glue allocates for its outputs
    std::vector<_jobject *> objs;
    ~Owned() { for (auto o : objs) delete o; }
};
}

extern "C" void *lime_lm_open(const char *modelPath) {
    static bool once = [] { llama_backend_init(true); llama_log_set(latinime::llama_log_callback, nullptr); return true; }();
    (void)once;
    JNIEnv env;
    _jstring path(modelPath);
    return reinterpret_cast<void *>(latinime::xlm_LanguageModel_open(&env, nullptr, &path));
}

extern "C" void lime_lm_close(void *lm) {
    JNIEnv env;
    latinime::xlm_LanguageModel_close(&env, nullptr, reinterpret_cast<jlong>(lm));
}

extern "C" int lime_lm_suggest(void *lm, LimeLayout *layout, const char *context, const char *partialWord,
                               int inputMode, const int32_t *xs, const int32_t *ys, int inputSize,
                               float autocorrectThreshold, const char *const *banned, int bannedCount,
                               char *outWords /* maxOut * LIME_MAX_WORD*4 bytes */, float *outProbs, char *outMode, int maxOut) {
    if (!lm) return 0;
    JNIEnv env;
    _jstring ctx(context), partial(partialWord ? partialWord : "");
    _jarrayT<jint> ax(xs, inputSize), ay(ys, inputSize);
    _jobjectArray bannedArr;
    Owned owned;
    for (int i = 0; i < bannedCount; ++i) { auto s = new _jstring(banned[i]); owned.objs.push_back(s); bannedArr.v.push_back(s); }
    // The glue writes NUM_RESULTS words plus a trailing mode string.
    _jobjectArray outPreds; outPreds.v.resize(NUM_RESULTS + 1);
    _jarrayT<jfloat> outP(NUM_RESULTS);
    latinime::xlm_LanguageModel_getSuggestions(&env, nullptr, reinterpret_cast<jlong>(lm),
        reinterpret_cast<jlong>(layout ? layout->info : nullptr), &ctx, partialWord ? &partial : nullptr,
        inputMode, &ax, &ay, autocorrectThreshold, &bannedArr, &outPreds, &outP);
    int n = 0;
    for (int i = 0; i < NUM_RESULTS && i < maxOut; ++i) {
        auto s = static_cast<_jstring *>(outPreds.v[i]);
        if (!s) continue;
        owned.objs.push_back(s);
        snprintf(outWords + n * LIME_MAX_WORD * 4, LIME_MAX_WORD * 4, "%s", s->s.c_str());
        outProbs[n] = outP.v[i];
        ++n;
    }
    if (auto m = static_cast<_jstring *>(outPreds.v[NUM_RESULTS])) {
        owned.objs.push_back(m);
        if (outMode) snprintf(outMode, 16, "%s", m->s.c_str());
    }
    return n;
}

extern "C" void lime_lm_rescore(void *lm, const char *context, const char *const *words, const int32_t *scores,
                                int count, int32_t *outScores) {
    if (!lm || count <= 0) return;
    JNIEnv env;
    _jstring ctx(context);
    Owned owned;
    _jobjectArray w;
    for (int i = 0; i < count; ++i) { auto s = new _jstring(words[i]); owned.objs.push_back(s); w.v.push_back(s); }
    _jarrayT<jint> in(scores, count), out(count);
    latinime::xlm_LanguageModel_rescoreSuggestions(&env, nullptr, reinterpret_cast<jlong>(lm), &ctx, &w, &in, &out);
    memcpy(outScores, out.v.data(), count * sizeof(int32_t));
}
