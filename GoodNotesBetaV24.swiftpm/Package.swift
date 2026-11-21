// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "GoodNotesBetaV24",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "GoodNotesBetaV24",
            targets: ["AppModule"],
            bundleIdentifier: "de.mertastudios.goodnotes.betav24",
            displayVersion: "24",
            bundleVersion: "24",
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
