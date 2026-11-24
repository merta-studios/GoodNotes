// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "GoodNotesBetaV66",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "GoodNotesBetaV66",
            targets: ["AppModule"],
            bundleIdentifier: "de.mertastudios.goodnotes.betav29",
            displayVersion: "66",
            bundleVersion: "66",
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.green),
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [
                .portrait, .landscapeLeft, .landscapeRight,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            additionalInfoPlistContentFilePath: "Info.plist"
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            resources: [.process("Resources/ToolIcons.xcassets")]
        )
    ]
)
