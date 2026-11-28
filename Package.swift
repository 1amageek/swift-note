// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "swift-note",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "SwiftNote", targets: ["SwiftNote"]),
        .library(name: "NoteCore", targets: ["NoteCore"]),
        .library(name: "NoteFlow", targets: ["NoteFlow"]),
        .library(name: "NoteInk", targets: ["NoteInk"]),
    ],
    targets: [
        .target(
            name: "NoteCore",
            exclude: ["SPEC.md"]
        ),
        .target(
            name: "NoteFlow",
            dependencies: ["NoteCore"],
            exclude: ["SPEC.md"]
        ),
        .target(
            name: "NoteInk",
            dependencies: ["NoteCore"],
            exclude: ["SPEC.md", "DESIGN.md"]
        ),
        .target(
            name: "SwiftNote",
            dependencies: ["NoteCore", "NoteFlow", "NoteInk"]
        ),
        .testTarget(
            name: "NoteCoreTests",
            // NoteFlow's and NoteInk's window-hosted tests run here, under the same exclusion as
            // every test that synthesizes window events.
            dependencies: ["NoteCore", "NoteFlow", "NoteInk"]
        ),
        .testTarget(
            name: "NoteFlowTests",
            dependencies: ["NoteFlow", "NoteCore"]
        ),
        .testTarget(
            name: "NoteInkTests",
            dependencies: ["NoteInk", "NoteCore"]
        ),
    ]
)
