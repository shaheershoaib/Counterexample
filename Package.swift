// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Counterexample",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Counterexample", targets: ["Counterexample"])],
    targets: [
        .target(name: "Engine"),
        .executableTarget(name: "Counterexample", dependencies: ["Engine"]),
        .testTarget(name: "EngineTests", dependencies: ["Engine","Counterexample"])
    ],
    swiftLanguageModes: [.v5]
)
