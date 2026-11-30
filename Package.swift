// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ascension",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Ascension", targets: ["Ascension"]),
        .executable(name: "ascension-mcp", targets: ["AscensionMCP"]),
        .executable(name: "AscensionWidget", targets: ["AscensionWidget"]),
    ],
    targets: [
        // Pure logic: data model, SQLite store, timer engine, metrics. No UI.
        .target(
            name: "AscensionCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // The menu bar app.
        .executableTarget(
            name: "Ascension",
            dependencies: ["AscensionCore", "AscensionWidgetUI"],
            swiftSettings: [.defaultIsolation(MainActor.self)],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        // Read-only MCP server over stdio, so Claude can query sessions, metrics, goals and (if allowed) the journal.
        .executableTarget(
            name: "AscensionMCP",
            dependencies: ["AscensionCore"]
        ),
        // The insights snapshot and its look, shared by the app (which writes it) and the widget (which reads it).
        .target(name: "AscensionWidgetUI"),
        // The desktop widget extension. scripts/build-app.sh wraps it as Contents/PlugIns/AscensionWidget.appex.
        .executableTarget(
            name: "AscensionWidget",
            dependencies: ["AscensionWidgetUI"],
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-application_extension", "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                                          "-Xlinker", "-u", "-Xlinker", "_main"])]
        ),
        .testTarget(
            name: "AscensionCoreTests",
            dependencies: ["AscensionCore"]
        ),
    ]
)
