// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NNDeckKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "NNDeckKit", targets: ["NNDeckKit"]),
        .library(name: "NNDeckAgentCore", targets: ["NNDeckAgentCore"]),
    ],
    targets: [
        // Dùng chung cho iPhone và Mac: mô hình dữ liệu, giao thức, mã hoá, client.
        .target(name: "NNDeckKit"),
        // Chỉ chạy trên macOS: máy chủ WebSocket, lưu cấu hình, thực thi action.
        .target(name: "NNDeckAgentCore", dependencies: ["NNDeckKit"]),
        .testTarget(name: "NNDeckKitTests", dependencies: ["NNDeckKit"]),
        .testTarget(name: "AgentCoreTests", dependencies: ["NNDeckKit", "NNDeckAgentCore"]),
    ]
)
