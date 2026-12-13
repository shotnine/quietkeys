// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Dev",
    dependencies: [.package(path: "..")],
    targets: [.executableTarget(name: "LimeTest", dependencies: [.product(name: "KeyCoreLib", package: "QuietKeys")])],
    swiftLanguageModes: [.v5]
)
