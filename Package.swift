// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LocalFlow",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LocalFlow", targets: ["LocalFlow"]),
        .executable(name: "localflow-selftest", targets: ["localflow-selftest"]),
    ],
    dependencies: [
        // Speech recognition: Whisper compiled to Core ML, runs on the Neural Engine.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "0.12.0"),
        // Local LLM runtime for Apple Silicon (MLX). Used for the optional polish stage.
        .package(url: "https://github.com/ml-explore/mlx-swift-examples.git", exact: "2.21.2"),
        // Pinned to the MLX version that mlx-swift-examples 2.21.2 was written against.
        .package(url: "https://github.com/ml-explore/mlx-swift.git", exact: "0.21.2"),
        // Hub client used for model downloads (same version both libraries above resolve to).
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "0.1.24"),
    ],
    targets: [
        // Pure Foundation logic (rules engine, prompts, validation). Builds and tests on any platform.
        .target(name: "LocalFlowCore"),
        .executableTarget(
            name: "LocalFlow",
            dependencies: [
                "LocalFlowCore",
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "MLXLLM", package: "mlx-swift-examples"),
                .product(name: "MLXLMCommon", package: "mlx-swift-examples"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "Transformers", package: "swift-transformers"),
            ]
        ),
        .executableTarget(name: "localflow-selftest", dependencies: ["LocalFlowCore"]),
    ]
)
