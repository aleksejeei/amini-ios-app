// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Amini",
    platforms: [
        .iOS(.v16),
    ],
    products: [
        .library(
            name: "Amini",
            targets: ["Amini"]
        ),
    ],
    targets: [
        .target(
            name: "Amini",
            path: "AminiIOS",
            exclude: [
                "Resources/Assets.xcassets",
                "Resources/Info.plist",
            ]
        ),
    ]
)
