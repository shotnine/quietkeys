// QuietKeys C API over FUTO Keyboard's native LatinIME engine.
#pragma once
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif

enum { LIME_MAX_RESULTS = 40, LIME_MAX_WORD = 48, LIME_MAX_PREV = 3 };

typedef struct LimeDict LimeDict;
typedef struct LimeLayout LimeLayout;
typedef struct LimeSession LimeSession;

/// Opens a binary .dict file (read-only, mmapped). Returns NULL on failure.
LimeDict *lime_dict_open(const char *path, int64_t offset, int64_t size);
/// Creates an empty, updatable in-memory dictionary (user words / learned history).
LimeDict *lime_dict_create_empty(const char *locale);
void lime_dict_close(LimeDict *d);
int lime_dict_probability(LimeDict *d, const int32_t *word, int len);
bool lime_dict_add_word(LimeDict *d, const int32_t *word, int len, int probability, bool isBeginningOfSentence);
bool lime_dict_remove_word(LimeDict *d, const int32_t *word, int len);
bool lime_dict_flush(LimeDict *d, const char *path);

/// Key geometry in pixels. Codes < 32 (special keys) are ignored by the engine.
LimeLayout *lime_layout_create(int width, int height, int commonKeyWidth, int commonKeyHeight,
                               int keyCount, const int32_t *xs, const int32_t *ys,
                               const int32_t *ws, const int32_t *hs, const int32_t *codes);
void lime_layout_free(LimeLayout *l);

LimeSession *lime_session_create(const char *locale, int64_t dictSize);
void lime_session_free(LimeSession *s);

typedef struct {
    int32_t prevWords[LIME_MAX_PREV][LIME_MAX_WORD]; ///< most recent first
    int32_t prevLengths[LIME_MAX_PREV];
    bool prevIsBeginningOfSentence[LIME_MAX_PREV];
    int prevCount;
} LimeContext;

typedef struct {
    int count;
    int32_t codePoints[LIME_MAX_RESULTS * LIME_MAX_WORD];
    int32_t scores[LIME_MAX_RESULTS];
    int32_t spaceIndices[LIME_MAX_RESULTS];
    int32_t types[LIME_MAX_RESULTS];
    int32_t autoCommitConfidence;
    float weightLangVsSpatial;
} LimeResults;

/// Typed or gesture input -> suggestions. inputSize 0 and !gesture -> next-word predictions.
void lime_suggest(LimeDict *d, LimeLayout *l, LimeSession *s,
                  const int32_t *xs, const int32_t *ys, const int32_t *times, const int32_t *pointerIds,
                  const int32_t *codes, int inputSize, bool gesture, bool blockOffensive,
                  const LimeContext *ctx, LimeResults *out);

#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
extern "C" {
#endif
/// FUTO's transformer LM (.gguf with embedded tokenizer/metadata). NULL on failure.
void *lime_lm_open(const char *modelPath);
void lime_lm_close(void *lm);
/// inputMode: 0 = typing / next-word prediction (empty partialWord), 1 = swipe.
/// Returns up to maxOut words; outMode receives "autocorrect"/"uncertain"/"clueless" (16 bytes).
int lime_lm_suggest(void *lm, LimeLayout *layout, const char *context, const char *partialWord,
                    int inputMode, const int32_t *xs, const int32_t *ys, int inputSize,
                    float autocorrectThreshold, const char *const *banned, int bannedCount,
                    char *outWords /* maxOut * LIME_MAX_WORD*4 bytes */, float *outProbs, char *outMode, int maxOut);
void lime_lm_rescore(void *lm, const char *context, const char *const *words, const int32_t *scores,
                     int count, int32_t *outScores);
#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
extern "C" {
#endif
typedef struct LimeWhisper LimeWhisper;
/// Whisper (ggml) speech-to-text. Audio is 16 kHz mono float in [-1, 1].
LimeWhisper *lime_whisper_open(const char *modelPath);
void lime_whisper_close(LimeWhisper *w);
void lime_whisper_cancel(LimeWhisper *w);
/// Writes UTF-8 text to out. Returns its length, or < 0 on error/cancel.
int lime_whisper_transcribe(LimeWhisper *w, const float *samples16k, int count, const char *language,
                            const char *prompt, char *out, int outSize);
#ifdef __cplusplus
}
#endif
