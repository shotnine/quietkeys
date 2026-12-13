# QuietKeys

A private, offline keyboard for iPhone, ported from [FUTO Keyboard](https://github.com/futo-org/android-keyboard)'s typing engine.

- **Autocorrect and suggestions** from FUTO's dictionaries: English, French, German, Spanish, Italian, Portuguese, Russian. Layouts: QWERTY, AZERTY, QWERTZ.
- **Swipe typing** (AOSP gesture decoder).
- **Next-word prediction and context-aware correction** (English) from FUTO's on-device transformer model (llama.cpp).
- **Voice typing** with FUTO's fine-tuned whisper model, on the phone.
- **Barcode / QR and NFC scanning** from the keyboard: tap the scanner in the toolbar, scan, and the result is typed into the field you were in (optionally followed by Return).
- Emoji, clipboard history, space-bar cursor dragging, long-press accents, double-space period, auto-capitalization.

Nothing leaves the phone: there is no network code.

## Install

AltStore / SideStore source: `https://raw.githubusercontent.com/shotnine/quietkeys/main/altstore/source.json`
(also in the combined shotnine source: `https://raw.githubusercontent.com/shotnine/altstore/main/source.json`).

Each [release](https://github.com/shotnine/quietkeys/releases) has two IPAs:
- `QuietKeys-<ver>-no-nfc.ipa`: everything except NFC. Use this with a free Apple ID (the AltStore source uses it).
- `QuietKeys-<ver>.ipa`: adds NFC tag reading. Apple only lets paid developer accounts sign NFC.

Then: **Settings › General › Keyboard › Keyboards › Add New Keyboard › QuietKeys**, tap it and turn on **Allow Full Access**. Full Access lets the keyboard and the app share settings, scans and dictation through their App Group.

## How scanning and dictation work

iOS doesn't let keyboards use the camera, microphone or NFC. So the toolbar buttons open the QuietKeys app, which scans or listens and saves the result to the shared App Group. Go back with the **◀** at the top-left of the screen, and the keyboard types the result as soon as it reappears (results expire after 10 minutes).

## Building

Needs [xtool](https://github.com/xtool-org/xtool) and Swift 6. `./build.sh` writes both IPAs to `xtool/`. Engine tests run on Linux: `cd Dev && swift run -c release LimeTest`.

- `Sources/LatinIME/upstream`: FUTO Keyboard's native engine, unchanged (AOSP LatinIME, ggml/llama.cpp/whisper.cpp, sentencepiece).
- `Sources/LatinIME/shim`, `Sources/LatinIME/api`: a stand-in for `<jni.h>` and a C API, which replace the Android Java layer.
- `Sources/KeyCore`: layouts, the input engine (composing, autocorrect, swipe, predictions), Swift wrappers.
- `Sources/QuietKeysKeyboard`: the keyboard extension. `Sources/QuietKeys`: the app (setup, settings, scanners, dictation).

## License

QuietKeys is a modified version of FUTO Keyboard, © FUTO Holdings, Inc., and is distributed under the
[FUTO Source First License 1.1](LICENSE.md): free, for non-commercial use only. See [MODIFIED.md](MODIFIED.md) for what changed,
and `third_party_notices/` for FUTO's notices (including the AOSP Apache-2.0 notice).
QuietKeys is not made by, endorsed by or connected with FUTO. FUTO Keyboard is a paid product:
**please support FUTO at [keyboard.futo.org](https://keyboard.futo.org/)**.
