# Notice of modification

QuietKeys is a modified version of FUTO Keyboard (https://github.com/futo-org/android-keyboard),
used under the FUTO Source First License 1.1 (see third_party_notices/FUTO-LICENSE.md).

Changes made to FUTO's software:
- Only the native engine (native/jni/src, plus the JNI glue for the language model) is used,
  vendored under Sources/LatinIME/upstream, unchanged except as listed below. It is built for iOS instead of Android.
- A stand-in for <jni.h> (Sources/LatinIME/shim) and a C API (Sources/LatinIME/api) replace the
  Android Java layer. The iOS keyboard, app and settings are new code written for QuietKeys.
- ggml/LanguageModel.h and LanguageModel.cpp: the transformer's context size can be set at build time
  (QuietKeys uses 384 tokens instead of 2048, and caps the batch size to it) to fit the iOS keyboard memory limit.
- ggml/LanguageModel.*, jni/org_futo_inputmethod_latin_xlm_LanguageModel.cpp: token embedding rows are
  dequantized on demand and cached (LlamaAdapter::embeddingRow) instead of copying the whole table as floats.
- The bundled dictionaries and the transformer model are FUTO's, unchanged.

QuietKeys is free and non-commercial. FUTO Keyboard is a paid product: please support FUTO
at https://keyboard.futo.org/ if you use it.
