// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WhatWeUpto",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "WhatWeUptoCore", targets: ["WhatWeUptoCore"]),
        .library(name: "WhatWeUptoServer", targets: ["WhatWeUptoServer"]),
        .executable(name: "whatweupto", targets: ["WhatWeUptoCLI"]),
        .executable(name: "WhatWeUptoVerify", targets: ["WhatWeUptoVerify"])
    ],
    targets: [
        .target(
            name: "WhatWeUptoCore",
            path: "Sources/WhatWeUptoCore"
        ),
        .target(
            name: "WhatWeUptoServer",
            dependencies: ["WhatWeUptoCore"],
            path: "Sources/WhatWeUptoServer"
        ),
        .executableTarget(
            name: "WhatWeUptoCLI",
            dependencies: ["WhatWeUptoCore", "WhatWeUptoServer"],
            path: "Sources/WhatWeUptoCLI"
        ),
        .executableTarget(
            name: "WhatWeUptoVerify",
            dependencies: ["WhatWeUptoCore", "WhatWeUptoServer"],
            path: "Sources/WhatWeUptoVerify"
        ),
        .testTarget(
            name: "WhatWeUptoTests",
            dependencies: ["WhatWeUptoCore", "WhatWeUptoServer"],
            path: "Tests/WhatWeUptoTests"
        )
    ]
)
