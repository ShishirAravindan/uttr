// swift-tools-version: 6.0
// The workbench's persistent helper: keeps one FluidAudio model loaded and
// answers JSON requests on stdin, so timings reflect a voice that is already
// loaded, as in uttr. setup.sh builds it against the same FluidAudio checkout
// as fluidaudiocli.
import PackageDescription

let package = Package(
    name: "TTSHelper",
    platforms: [.macOS(.v15)],   // Chatterbox Nano keeps its KV cache in MLState
    dependencies: [
        .package(path: "../.fluidaudio/FluidAudio"),
    ],
    targets: [
        .executableTarget(
            name: "tts-helper",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/TTSHelper"
        ),
    ],
    swiftLanguageModes: [.v5]
)
