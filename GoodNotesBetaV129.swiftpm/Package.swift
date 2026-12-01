// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "GoodNotesBetaV129",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "GoodNotesBetaV129",
            targets: ["AppModule"],
            bundleIdentifier: "de.mertastudios.goodnotes.betav29",
            displayVersion: "129",
            bundleVersion: "129",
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
