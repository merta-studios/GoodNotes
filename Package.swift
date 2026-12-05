// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GoodNotes",
    platforms: [.iOS("17.0")],
    products: [
        .library(
            name: "GoodNotesEngine",
            targets: ["GoodNotesEngine"]
        )
    ],
    targets: [
        .target(
            name: "GoodNotesEngine",
            path: "Engine/Sources/GoodNotesEngine"
        )
    ]
)
