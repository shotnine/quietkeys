# Notice of modification

QuietKeys is a modified version of FUTO Keyboard (https://github.com/futo-org/android-keyboard),
used under the FUTO Source First License 1.1 (see third_party_notices/FUTO-LICENSE.md).

Changes made to FUTO's software:
- Only the native engine (native/jni/src, plus the JNI glue for the language model) is used,
  vendored under Sources/LatinIME/upstream. It is built for iOS instead of Android.
- A stand-in for <jni.h> (Sources/LatinIME/shim) and a C API (Sources/LatinIME/api) replace the
  Android Java layer. The iOS keyboard, app and settings are new code written for QuietKeys.
- The bundled dictionaries and the transformer model are FUTO's, unchanged.

QuietKeys is free and non-commercial. FUTO Keyboard is a paid product: please support FUTO
at https://keyboard.futo.org/ if you use it.
