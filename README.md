# QuietKeys

A private, offline keyboard for iPhone, ported from [FUTO Keyboard](https://github.com/futo-org/android-keyboard)'s typing engine.

- **Autocorrect and suggestions** from FUTO's dictionaries: English, French, German, Spanish, Italian, Portuguese, Russian. Layouts: QWERTY, AZERTY, QWERTZ.
- **Swipe typing** (AOSP gesture decoder).
- **Next-word prediction and context-aware correction** (English) from FUTO's on-device transformer model (llama.cpp).
- **Voice typing** with FUTO's fine-tuned whisper model, on the phone.
- **Barcode / QR and NFC scanning** from the keyboard: tap the barcode or NFC button, always at the left of the suggestion bar, scan, and the result is typed into the field you were in (optionally followed by Return).
- Hold a key for the character in its corner (digits on the top row, symbols below) or slide to accents.
- Space bar: drag to move the cursor; hold for a trackpad (2D, with a second-finger tap to select).
- Drag sideways from shift or backspace to select text (further extends, back shrinks; drag again to keep extending).
- Space-bar shortcuts: slide from space straight up to the top row to open the command map (each key shows its command), then slide to **Z** undo, **Y** redo, **X** cut, **C** copy, **V** paste, **A** select all, **S** select word, **H**/**E** line start/end, **Q**/**P** start/end of text, **⌫** delete word.
- Emoji, clipboard history, double-space period, auto-capitalization.

Keyboards can't set the app's selection or use its undo, so QuietKeys keeps its own: selections show in the suggestion bar (with Copy, Cut, Delete), and undo/redo cover what was typed with QuietKeys.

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
