// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Samesame",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "blue", targets: ["Samesame"])], // the module keeps the first name; the command is `blue`
    targets: [
        .executableTarget(name: "Samesame"),
        .testTarget(name: "SamesameTests", dependencies: ["Samesame"]),
    ]
)
