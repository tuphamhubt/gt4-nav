// swift-tools-version:5.9
// Chỉ để chạy test phần tính đường (swift test). App iPhone được tạo bằng XcodeGen từ project.yml.
import PackageDescription

let package = Package(
    name: "NavCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "NavCore", path: "NavCore/Sources"),
        .testTarget(name: "NavCoreTests", dependencies: ["NavCore"], path: "NavCore/Tests"),
    ]
)
