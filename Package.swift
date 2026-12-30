// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChessReview",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ChessReview", resources: [.copy("Resources")]),
        .testTarget(name: "ChessReviewTests", dependencies: ["ChessReview"])
    ]
)
