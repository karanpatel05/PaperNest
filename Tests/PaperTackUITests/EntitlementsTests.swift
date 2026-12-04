import Foundation
import Testing

/// What the apps are signed with. A missing entitlement fails nothing locally:
/// the build signs, the tests pass, and the feature breaks only in a signed,
/// sandboxed or iCloud build. On 2026-11-14 the CloudKit, container and push
/// keys left both iCloud files unnoticed (`1e7fdda`, "included as found"),
/// so iCloud builds would have had no CloudKit. This reads the files the way
/// `PrivacyManifestTests` reads the manifest.
@Suite struct EntitlementsTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()      // PaperTackUITests
        .deletingLastPathComponent()      // Tests
        .deletingLastPathComponent()      // repository root

    /// Every sandbox entitlement the Mac app has, and what needs it. Anything
    /// else is refused below: no camera (the Mac never captures), no
    /// app-scoped bookmark key (a sandboxed app keeps a picked folder with a
    /// security-scoped bookmark without it, checked on macOS 26.6.2 on
    /// 2026-12-04), no Downloads folder, no Hardened Runtime exceptions.
    private static let macSandbox: [String: String] = [
        "com.apple.security.app-sandbox": "App Sandbox",
        "com.apple.security.files.user-selected.read-write": "import, export, Automatic Backup's folder",
        "com.apple.security.network.client": "the web browser and Import → Web Page…",
        "com.apple.security.network.server": "Wi-Fi Transfer",
        "com.apple.security.print": "Print",
        "com.apple.security.device.audio-input": "Record Audio",
    ]

    @Test(arguments: ["Apps/Mac/PaperTack.entitlements", "Apps/Mac/PaperTack.iCloud.entitlements"])
    func theMacAppHasExactlyTheSandboxEntitlementsItsFeaturesNeed(_ file: String) throws {
        let entitlements = try Self.plist(file)
        for (key, use) in Self.macSandbox {
            #expect(entitlements[key] as? Bool == true, "\(file) needs \(key) for \(use)")
        }
        let extra = entitlements.keys.filter { $0.hasPrefix("com.apple.security.") && Self.macSandbox[$0] == nil }
        #expect(extra.isEmpty, "\(file) has entitlements no feature needs: \(extra.sorted())")
    }

    @Test func theMacsDefaultFileHasNoICloud() throws {
        let entitlements = try Self.plist("Apps/Mac/PaperTack.entitlements")
        #expect(entitlements.keys.filter { $0.hasPrefix("com.apple.developer.") }.isEmpty)
    }

    @Test(arguments: [("Apps/Mac/PaperTack.iCloud.entitlements", "com.apple.developer.aps-environment"),
                      ("Apps/iOS/PaperTack.iCloud.entitlements", "aps-environment")])
    func iCloudBuildsCarryCloudKitTheirContainerAndPushes(_ file: String, pushKey: String) throws {
        let entitlements = try Self.plist(file)
        #expect(entitlements["com.apple.developer.icloud-services"] as? [String] == ["CloudKit"], "\(file)")
        #expect(entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] == ["$(PAPERTACK_ICLOUD_CONTAINER)"], "\(file)")
        #expect(entitlements[pushKey] as? String == "$(PAPERTACK_APS_ENVIRONMENT)", "\(file)")
    }

    /// A build is signed with the sandbox file, with iCloud off, until
    /// `Config/Signing.local.xcconfig` says otherwise; the Mac target keeps
    /// Hardened Runtime on.
    @Test func theCheckedInConfigurationSignsTheMacWithTheSandboxFile() throws {
        let base = try String(contentsOf: Self.root.appendingPathComponent("Config/Base.xcconfig"), encoding: .utf8)
        let settings = Dictionary(base.split(separator: "\n").compactMap { line -> (String, String)? in
            guard !line.hasPrefix("//"), let equals = line.firstIndex(of: "=") else { return nil }
            return (line[..<equals].trimmingCharacters(in: .whitespaces), line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { _, last in last })
        #expect(settings["PAPERTACK_MAC_ENTITLEMENTS"] == "Apps/Mac/PaperTack.entitlements")
        #expect(settings["PAPERTACK_ICLOUD_CONTAINER"] == "")
        let project = try String(contentsOf: Self.root.appendingPathComponent("project.yml"), encoding: .utf8)
        let macTarget = try #require(project.range(of: "  PaperTack-macOS:\n    type: application"))
        let rest = project[macTarget.upperBound...]
        let targetText = rest[..<(rest.range(of: "\n  PaperTack-")?.lowerBound ?? rest.endIndex)]
        #expect(targetText.contains("ENABLE_HARDENED_RUNTIME: YES"))
        #expect(targetText.contains("CODE_SIGN_ENTITLEMENTS: $(PAPERTACK_MAC_ENTITLEMENTS)"))
    }

    /// The Mac asks for the microphone and the local network, so its
    /// Info.plist must say why, or macOS refuses (or the app is rejected).
    @Test func theMacSaysWhyItUsesTheMicrophoneAndTheLocalNetwork() throws {
        let info = try Self.plist("Apps/Mac/Info.plist")
        for key in ["NSMicrophoneUsageDescription", "NSLocalNetworkUsageDescription"] {
            #expect(!((info[key] as? String) ?? "").isEmpty, "Apps/Mac/Info.plist needs \(key)")
        }
    }

    private static func plist(_ file: String) throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent(file))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], "\(file)")
    }
}
