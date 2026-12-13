// QuietKeys glue: C API over the vendored LatinIME engine (replaces FUTO's JNI layer).
#include "LatinIME.h"
#include <jni.h>
#include <cmath>
#include <cstring>
#include <memory>
#include <vector>
#include "defines.h"
#include "dictionary/property/ngram_context.h"
#include "dictionary/property/unigram_property.h"
#include "dictionary/structure/dictionary_structure_with_buffer_policy_factory.h"
#include "dictionary/header/header_read_write_utils.h"
#include "suggest/core/dictionary/dictionary.h"
#include "suggest/core/layout/proximity_info.h"
#include "suggest/core/result/suggestion_results.h"
#include "suggest/core/session/dic_traverse_session.h"
#include "suggest/core/suggest_options.h"

using namespace latinime;

struct LimeDict { Dictionary *dict; };
struct LimeLayout { ProximityInfo *info; };
struct LimeSession { DicTraverseSession *session; };

static JNIEnv gEnv;

extern "C" LimeDict *lime_dict_open(const char *path, int64_t offset, int64_t size) {
    auto policy = DictionaryStructureWithBufferPolicyFactory::newPolicyForExistingDictFile(
        path, (int)offset, (int)size, false);
    if (!policy) return nullptr;
    return new LimeDict{new Dictionary(&gEnv, std::move(policy))};
}

extern "C" LimeDict *lime_dict_create_empty(const char *locale) {
    std::vector<int> localeCps;
    HeaderReadWriteUtils::insertCharactersIntoVector(locale, &localeCps);
    DictionaryHeaderStructurePolicy::AttributeMap attrs;
    auto put = [&](const char *k, const char *v) {
        std::vector<int> kk, vv;
        HeaderReadWriteUtils::insertCharactersIntoVector(k, &kk);
        HeaderReadWriteUtils::insertCharactersIntoVector(v, &vv);
        attrs[kk] = vv;
    };
    put("dictionary", "userhistory");
    put("USES_FORGETTING_CURVE", "1");
    put("HAS_HISTORICAL_INFO", "1");
    auto policy = DictionaryStructureWithBufferPolicyFactory::newPolicyForOnMemoryDict(
        403 /* FormatUtils::VERSION_403 */, localeCps, &attrs);
    if (!policy) return nullptr;
    return new LimeDict{new Dictionary(&gEnv, std::move(policy))};
}

extern "C" void lime_dict_close(LimeDict *d) { if (d) { delete d->dict; delete d; } }

extern "C" int lime_dict_probability(LimeDict *d, const int32_t *word, int len) {
    if (!d) return NOT_A_PROBABILITY;
    return d->dict->getProbability(CodePointArrayView(word, len));
}

extern "C" bool lime_dict_add_word(LimeDict *d, const int32_t *word, int len, int probability, bool bos) {
    if (!d || len <= 0 || len > MAX_WORD_LENGTH) return false;
    std::vector<int> cps(word, word + len);
    const UnigramProperty prop(bos, false /*notAWord*/, false /*possiblyOffensive*/, probability,
                               HistoricalInfo(NOT_A_TIMESTAMP, 0, 1));
    return d->dict->addUnigramEntry(CodePointArrayView(cps), &prop);
}

extern "C" bool lime_dict_remove_word(LimeDict *d, const int32_t *word, int len) {
    if (!d) return false;
    return d->dict->removeUnigramEntry(CodePointArrayView(word, len));
}

extern "C" bool lime_dict_flush(LimeDict *d, const char *path) {
    if (!d) return false;
    return d->dict->flushWithGC(path);
}

// Nearest-key grid: for every cell of a 32x16 grid, the keys whose edge lies within
// 1.2 common key widths of the cell centre (same parameters as AOSP's keyboard).
extern "C" LimeLayout *lime_layout_create(int width, int height, int commonW, int commonH, int keyCount,
                                          const int32_t *xs, const int32_t *ys, const int32_t *ws,
                                          const int32_t *hs, const int32_t *codes) {
    const int gridW = 32, gridH = 16, cells = gridW * gridH;
    const int cellW = (width + gridW - 1) / gridW, cellH = (height + gridH - 1) / gridH;
    const float threshold = commonW * 1.2f;
    auto prox = new _jarrayT<jint>((size_t)cells * MAX_PROXIMITY_CHARS_SIZE);
    std::fill(prox->v.begin(), prox->v.end(), NOT_A_CODE_POINT);
    for (int c = 0; c < cells; ++c) {
        const int cx = (c % gridW) * cellW + cellW / 2, cy = (c / gridW) * cellH + cellH / 2;
        int n = 0;
        for (int k = 0; k < keyCount && n < MAX_PROXIMITY_CHARS_SIZE; ++k) {
            if (codes[k] < ' ') continue;
            const float dx = std::max({(float)xs[k] - cx, 0.f, (float)cx - (xs[k] + ws[k])});
            const float dy = std::max({(float)ys[k] - cy, 0.f, (float)cy - (ys[k] + hs[k])});
            if (std::sqrt(dx * dx + dy * dy) < threshold) prox->v[c * MAX_PROXIMITY_CHARS_SIZE + n++] = codes[k];
        }
    }
    std::vector<int> kx, ky, kw, kh, kc;
    for (int k = 0; k < keyCount; ++k) {
        if (codes[k] < ' ') continue;
        kx.push_back(xs[k]); ky.push_back(ys[k]); kw.push_back(ws[k]); kh.push_back(hs[k]); kc.push_back(codes[k]);
    }
    const int n = (int)kc.size();
    _jarrayT<jint> ax(kx.data(), n), ay(ky.data(), n), aw(kw.data(), n), ah(kh.data(), n), ac(kc.data(), n);
    auto info = new ProximityInfo(&gEnv, width, height, gridW, gridH, commonW, commonH, prox, n,
                                  &ax, &ay, &aw, &ah, &ac, nullptr, nullptr, nullptr);
    delete prox;
    return new LimeLayout{info};
}

extern "C" void lime_layout_free(LimeLayout *l) { if (l) { delete l->info; delete l; } }

extern "C" LimeSession *lime_session_create(const char *locale, int64_t dictSize) {
    _jstring loc(locale);
    auto s = (DicTraverseSession *)DicTraverseSession::getSessionInstance(&gEnv, &loc, dictSize);
    return new LimeSession{s};
}

extern "C" void lime_session_free(LimeSession *s) {
    if (s) { DicTraverseSession::releaseSessionInstance(s->session); delete s; }
}

extern "C" void lime_suggest(LimeDict *d, LimeLayout *l, LimeSession *s,
                             const int32_t *xs, const int32_t *ys, const int32_t *times, const int32_t *ptrs,
                             const int32_t *codes, int inputSize, bool gesture, bool blockOffensive,
                             const LimeContext *ctx, LimeResults *out) {
    memset(out, 0, sizeof(*out));
    if (!d || !s) return;
    // Indices mirror SuggestOptions' (private) constants: IS_GESTURE 0, USE_FULL_EDIT_DISTANCE 1,
    // BLOCK_OFFENSIVE_WORDS 2, SPACE_AWARE_GESTURE_ENABLED 3, WEIGHT_FOR_LOCALE_IN_THOUSANDS 4.
    int options[8] = {};
    options[0] = gesture;
    options[2] = blockOffensive;
    options[3] = 1;
    options[4] = 1000;
    SuggestOptions opts(options, sizeof(options) / sizeof(options[0]));

    int prev[MAX_PREV_WORD_COUNT_FOR_N_GRAM][MAX_WORD_LENGTH] = {};
    int prevLen[MAX_PREV_WORD_COUNT_FOR_N_GRAM] = {};
    bool prevBos[MAX_PREV_WORD_COUNT_FOR_N_GRAM] = {};
    size_t prevCount = 0;
    if (ctx) {
        prevCount = std::min(ctx->prevCount, MAX_PREV_WORD_COUNT_FOR_N_GRAM);
        for (size_t i = 0; i < prevCount; ++i) {
            prevLen[i] = std::min((int)ctx->prevLengths[i], MAX_WORD_LENGTH);
            memcpy(prev[i], ctx->prevWords[i], prevLen[i] * sizeof(int));
            prevBos[i] = ctx->prevIsBeginningOfSentence[i];
        }
    }
    const NgramContext ngram(prev, prevLen, prevBos, prevCount);
    SuggestionResults results(MAX_RESULTS);
    if (gesture || inputSize > 0) {
        std::vector<int> x(xs, xs + inputSize), y(ys, ys + inputSize), t(times, times + inputSize),
            p(ptrs, ptrs + inputSize), c(std::max(inputSize, MAX_WORD_LENGTH), NOT_A_CODE_POINT);
        // Like FUTO's Java side: typed input carries its code points (padded with NOT_A_CODE),
        // gestures carry none.
        if (!gesture) for (int i = 0; i < inputSize && i < MAX_WORD_LENGTH; ++i) c[i] = codes[i];
        if (!l) return;
        d->dict->getSuggestions(l->info, s->session, x.data(), y.data(), t.data(), p.data(), c.data(),
                                inputSize, &ngram, &opts, -1.0f, &results);
    } else {
        d->dict->getPredictions(&ngram, &results);
    }
    _jarrayT<jint> cnt(1), cps(MAX_RESULTS * MAX_WORD_LENGTH), sc(MAX_RESULTS), sp(MAX_RESULTS), ty(MAX_RESULTS), ac(1);
    _jarrayT<jfloat> w(1);
    w.v[0] = -1.0f;
    results.outputSuggestions(&gEnv, &cnt, &cps, &sc, &sp, &ty, &ac, &w);
    out->count = cnt.v[0];
    memcpy(out->codePoints, cps.v.data(), sizeof(out->codePoints));
    memcpy(out->scores, sc.v.data(), sizeof(out->scores));
    memcpy(out->spaceIndices, sp.v.data(), sizeof(out->spaceIndices));
    memcpy(out->types, ty.v.data(), sizeof(out->types));
    out->autoCommitConfidence = ac.v[0];
    out->weightLangVsSpatial = w.v[0];
}
