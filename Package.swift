// swift-tools-version: 6.0
import PackageDescription

let latinFlags: [CXXSetting] = [
    .headerSearchPath("shim"),
    .headerSearchPath("upstream"),
    .headerSearchPath("upstream/src"),
    .headerSearchPath("upstream/src/sentencepiece/builtin_pb"),
    .headerSearchPath("upstream/src/third_party"),
    .headerSearchPath("upstream/src/third_party/protobuf-lite"),
    .headerSearchPath("upstream/src/third_party/esaxx"),
    .headerSearchPath("upstream/src/third_party/darts_clone"),
    .headerSearchPath("upstream/src/third_party/absl"),
    .define("HAVE_PTHREAD"),
    .define("NDEBUG"),
    .unsafeFlags(["-O3", "-Wno-vla-cxx-extension", "-Wno-unused-parameter", "-Wno-deprecated-declarations", "-fexceptions"]),
]

let package = Package(
    name: "QuietKeys",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "QuietKeys", targets: ["QuietKeys"]),
        .library(name: "QuietKeysKeyboard", targets: ["QuietKeysKeyboard"]),
        .library(name: "KeyCoreLib", targets: ["KeyCore"]),
    ],
    targets: [
        // FUTO Keyboard's native engine (AOSP LatinIME dictionary + gesture decoder,
        // llama.cpp transformer LM, whisper.cpp), behind a small C API.
        .target(
            name: "LatinIME",
            path: "Sources/LatinIME",
            exclude: ["shim"],
            sources: ["upstream/src", "api"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("shim"), .headerSearchPath("upstream/src"),
                .headerSearchPath("upstream/src/third_party"),
                .define("HAVE_PTHREAD"), .define("NDEBUG"),
                .define("GGML_USE_ACCELERATE", .when(platforms: [.iOS, .macOS])),
                .unsafeFlags(["-O3"]),
            ],
            cxxSettings: latinFlags,
            linkerSettings: [.linkedFramework("Accelerate", .when(platforms: [.iOS, .macOS]))]
        ),
        // Platform-neutral keyboard logic (layouts, input state, suggestion glue). Tested on Linux in Dev/.
        .target(name: "KeyCore", dependencies: ["LatinIME"]),
        .target(name: "QuietKeys", dependencies: ["KeyCore"]),
        .target(name: "QuietKeysKeyboard", dependencies: ["KeyCore"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
