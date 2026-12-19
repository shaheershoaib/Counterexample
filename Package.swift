// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Counterexample",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Counterexample", targets: ["Counterexample"])],
    dependencies: [.package(url:"https://github.com/FluidInference/FluidAudio.git",exact:"0.18.7",traits:["Diarizer"])],
    targets: [
        .target(name: "Engine",dependencies:[.product(name:"FluidAudio",package:"FluidAudio")]),
        .executableTarget(name: "Counterexample", dependencies: ["Engine"]),
        .testTarget(name: "EngineTests", dependencies: ["Engine","Counterexample"])
    ],
    swiftLanguageModes: [.v5]
)
