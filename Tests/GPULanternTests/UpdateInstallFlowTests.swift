import AppKit
import Foundation
import Testing
@testable import GPULantern

private func makeMockHTTPResponse(_ code: Int, url: URL) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
}

private func makeTestRelease(version: String = "1.2.0") -> GPULanternReleaseInfo {
    let stem = "GPULantern-\(version)-macOS-arm64"
    let base = "https://github.com/JQBuilds/GPULantern/releases/download/v\(version)"
    return GPULanternReleaseInfo(
        tagName: "v\(version)",
        version: GPULanternSemanticVersion(version)!,
        title: "GPU Lantern \(version)",
        htmlURL: URL(string: "https://github.com/JQBuilds/GPULantern/releases/tag/v\(version)")!,
        dmgAssetURL: URL(string: "\(base)/\(stem).dmg"),
        dmgAssetName: "\(stem).dmg",
        zipAssetURL: URL(string: "\(base)/\(stem).zip"),
        zipAssetName: "\(stem).zip",
        checksumsURL: URL(string: "\(base)/SHA256SUMS.txt"),
        publishedAt: nil
    )
}

@MainActor
private final class MockUpdateInstaller: GPULanternUpdateInstalling {
    enum Outcome {
        case success(URL)
        case failure(Error)
    }

    var outcome: Outcome
    weak var updater: AppUpdater?
    var observedStates: [AppUpdaterState] = []
    var observedPhases: [GPULanternUpdatePhase] = []
    var installedURL: URL?

    init(outcome: Outcome) {
        self.outcome = outcome
    }

    func downloadAndStage(
        release: GPULanternReleaseInfo,
        progress: @escaping @MainActor (Double?) -> Void,
        phase: @escaping @MainActor (GPULanternUpdatePhase) -> Void
    ) async throws -> URL {
        phase(.downloading)
        progress(0.25)
        observedStates.append(updater?.state ?? .idle)
        progress(0.75)
        observedStates.append(updater?.state ?? .idle)
        switch outcome {
        case .failure(let error):
            throw error
        case .success(let url):
            phase(.verifying)
            observedPhases.append(.verifying)
            observedStates.append(updater?.state ?? .idle)
            phase(.extracting)
            observedPhases.append(.extracting)
            return url
        }
    }

    func install(stagedAppURL: URL) throws {
        installedURL = stagedAppURL
    }
}

@Test func checksumManifestParsesVerifiesAndRejectsTampering() throws {
    let data = Data("GPU Lantern update payload".utf8)
    let hash = GPULanternChecksumManifest.sha256Hex(of: data)
    #expect(hash.count == 64)
    #expect(hash.allSatisfy { $0.isHexDigit })

    let manifestText = """
    # comment
    \(hash)  GPULantern-1.2.0-macOS-arm64.zip
    \(hash) *GPULantern-1.2.0-macOS-arm64.dmg
    """
    let manifest = GPULanternChecksumManifest(text: manifestText)
    #expect(manifest?.checksum(for: "GPULantern-1.2.0-macOS-arm64.zip") == hash)
    #expect(manifest?.checksum(for: "GPULantern-1.2.0-macOS-arm64.dmg") == hash)
    #expect(GPULanternChecksumManifest(text: "not a manifest") == nil)

    let verified = try GPULanternChecksumManifest.verify(
        data: data,
        assetName: "GPULantern-1.2.0-macOS-arm64.zip",
        checksumsText: manifestText
    )
    #expect(verified == hash)

    let tampered = Data("GPU Lantern update payloaX".utf8)
    do {
        _ = try GPULanternChecksumManifest.verify(
            data: tampered,
            assetName: "GPULantern-1.2.0-macOS-arm64.zip",
            checksumsText: manifestText
        )
        Issue.record("Expected checksum mismatch")
    } catch let error as GPULanternUpdateError {
        guard case .checksumMismatch = error else {
            Issue.record("Unexpected error: \(error)")
            return
        }
        #expect(error.failureKind == .checksum)
    }

    do {
        _ = try GPULanternChecksumManifest.verify(
            data: data,
            assetName: "missing.zip",
            checksumsText: manifestText
        )
        Issue.record("Expected missing checksum entry")
    } catch let error as GPULanternUpdateError {
        #expect(error == .missingChecksumEntry("missing.zip"))
    }
}

@MainActor
@Test func appUpdaterDownloadInstallFlowReportsStatesAndTerminates() async {
    let suite = "com.jqbuilds.GPULantern.updateflow.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let release = makeTestRelease()
    let releaseJSON = """
    {
      "tag_name": "v1.2.0",
      "name": "GPU Lantern 1.2.0",
      "draft": false,
      "prerelease": false,
      "html_url": "https://github.com/JQBuilds/GPULantern/releases/tag/v1.2.0",
      "assets": [
        {"name": "GPULantern-1.2.0-macOS-arm64.dmg", "browser_download_url": "https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/GPULantern-1.2.0-macOS-arm64.dmg"},
        {"name": "GPULantern-1.2.0-macOS-arm64.zip", "browser_download_url": "https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/GPULantern-1.2.0-macOS-arm64.zip"},
        {"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/SHA256SUMS.txt"}
      ]
    }
    """
    let stagedURL = URL(fileURLWithPath: "/tmp/GPULantern-update-test/GPULantern.app")
    let installer = MockUpdateInstaller(outcome: .success(stagedURL))
    var terminateCount = 0
    let updater = AppUpdater(
        currentVersionString: "1.0.0",
        userDefaults: defaults,
        fetcher: { request in (Data(releaseJSON.utf8), makeMockHTTPResponse(200, url: request.url!)) },
        installer: installer,
        terminateApplication: { terminateCount += 1 }
    )
    installer.updater = updater

    let checked = await updater.performCheckForUpdates()
    #expect(checked == .updateAvailable(release))
    #expect(updater.availableUpdate == release)
    #expect(updater.canDownloadAndInstall)
    #expect(updater.shouldPromptForUpdate(release))
    updater.markUpdatePromptPresented(for: release)
    #expect(!updater.shouldPromptForUpdate(release))

    let result = await updater.performDownloadAndInstall(release)
    #expect(result == .installing(release))
    #expect(updater.lastFailure == nil)
    #expect(installer.installedURL == stagedURL)
    #expect(installer.observedPhases == [.verifying, .extracting])
    #expect(installer.observedStates.contains(.downloading(release, progress: 0.25)))
    #expect(installer.observedStates.contains(.downloading(release, progress: 0.75)))
    #expect(installer.observedStates.contains(.verifying(release)))
    #expect(terminateCount == 1)
    #expect(updater.state == .installing(release))
    #expect(updater.isUpdateInProgress)
}

@MainActor
@Test func appUpdaterDownloadFailurePublishesRecoverableFailureWithoutTerminating() async {
    let suite = "com.jqbuilds.GPULantern.updatefail.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let release = makeTestRelease()
    let installer = MockUpdateInstaller(outcome: .failure(
        GPULanternUpdateError.checksumMismatch(
            expected: String(repeating: "a", count: 64),
            actual: String(repeating: "b", count: 64)
        )
    ))
    var terminateCount = 0
    let releaseJSON = """
    {"tag_name":"v1.2.0","name":"GPU Lantern 1.2.0","draft":false,"prerelease":false,"html_url":"https://github.com/JQBuilds/GPULantern/releases/tag/v1.2.0","assets":[{"name":"GPULantern-1.2.0-macOS-arm64.dmg","browser_download_url":"https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/GPULantern-1.2.0-macOS-arm64.dmg"},{"name":"GPULantern-1.2.0-macOS-arm64.zip","browser_download_url":"https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/GPULantern-1.2.0-macOS-arm64.zip"},{"name":"SHA256SUMS.txt","browser_download_url":"https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/SHA256SUMS.txt"}]}
    """
    let checkUpdater = AppUpdater(
        currentVersionString: "1.0.0",
        userDefaults: defaults,
        fetcher: { request in (Data(releaseJSON.utf8), makeMockHTTPResponse(200, url: request.url!)) },
        installer: installer,
        terminateApplication: { terminateCount += 1 }
    )
    installer.updater = checkUpdater
    _ = await checkUpdater.performCheckForUpdates()
    let result = await checkUpdater.performDownloadAndInstall(release)
    guard case .updateFailed(let failure) = result else {
        Issue.record("Expected updateFailed, got \(result)")
        return
    }
    #expect(failure.kind == .checksum)
    #expect(checkUpdater.lastFailure == failure)
    #expect(terminateCount == 0)
    #expect(installer.installedURL == nil)
    #expect(!checkUpdater.isUpdateInProgress)
    #expect(checkUpdater.availableUpdate == release)
    for language in [AppInterfaceLanguage.english, .korean, .simplifiedChinese] {
        #expect(!failure.title(in: language).isEmpty)
        #expect(failure.message(in: language).contains(failure.detail))
    }
}

@MainActor
@Test func updateInstallerVerifiesChecksumExtractsAndValidatesAdHocSignedApp() async throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("GPULanternInstallerTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? fileManager.removeItem(at: root) }
    let appURL = root.appendingPathComponent("Source/GPULantern.app", isDirectory: true)
    let executableDirectory = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
    try fileManager.createDirectory(at: executableDirectory, withIntermediateDirectories: true)

    let bundleID = "com.jqbuilds.GPULantern.test"
    let version = "1.2.0"
    let info: [String: Any] = [
        "CFBundleDevelopmentRegion": "en",
        "CFBundleDisplayName": "GPU Lantern",
        "CFBundleExecutable": "GPULantern",
        "CFBundleIdentifier": bundleID,
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "GPULantern",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": "2",
        "LSMinimumSystemVersion": "14.0",
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
    try fileManager.copyItem(at: URL(fileURLWithPath: "/bin/ls"), to: executableDirectory.appendingPathComponent("GPULantern"))

    try runTestProcess("/usr/bin/codesign", ["--force", "--sign", "-", appURL.path])
    let zipURL = root.appendingPathComponent("GPULantern-\(version)-macOS-arm64.zip")
    try runTestProcess("/usr/bin/ditto", ["-c", "-k", "--keepParent", appURL.path, zipURL.path])
    let zipData = try Data(contentsOf: zipURL)
    let hash = GPULanternChecksumManifest.sha256Hex(of: zipData)
    let checksumsText = "\(hash)  GPULantern-\(version)-macOS-arm64.zip\n"
    let checksumsData = Data(checksumsText.utf8)
    let release = makeTestRelease(version: version)
    let workRoot = root.appendingPathComponent("work", isDirectory: true)
    try fileManager.createDirectory(at: workRoot, withIntermediateDirectories: true)

    let installer = GPULanternUpdateInstaller(
        expectedBundleIdentifier: bundleID,
        destinationBundleURL: root.appendingPathComponent("Installed/GPULantern.app"),
        temporaryRoot: workRoot,
        downloader: { request, progress in
            guard let url = request.url else {
                return (Data(), makeMockHTTPResponse(400, url: URL(string: "https://github.com")!))
            }
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return (checksumsData, makeMockHTTPResponse(200, url: url))
            }
            progress(0.5)
            return (zipData, makeMockHTTPResponse(200, url: url))
        }
    )

    var phases: [GPULanternUpdatePhase] = []
    var progressValues: [Double?] = []
    let staged = try await installer.downloadAndStage(
        release: release,
        progress: { progressValues.append($0) },
        phase: { phases.append($0) }
    )
    #expect(staged.lastPathComponent == "GPULantern.app")
    #expect(fileManager.fileExists(atPath: staged.appendingPathComponent("Contents/Info.plist").path))
    let stagedBundle = Bundle(url: staged)
    #expect(stagedBundle?.bundleIdentifier == bundleID)
    #expect(stagedBundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version)
    #expect(phases == [.downloading, .verifying, .extracting])
    #expect(progressValues.contains(0.5))
    #expect(progressValues.last == 1.0)

    // A bundle whose version does not match the release must be rejected.
    let wrongVersionRelease = GPULanternReleaseInfo(
        tagName: "v1.3.0",
        version: GPULanternSemanticVersion("1.3.0")!,
        title: "GPU Lantern 1.3.0",
        htmlURL: URL(string: "https://github.com/JQBuilds/GPULantern/releases/tag/v1.3.0")!,
        dmgAssetURL: nil,
        dmgAssetName: nil,
        zipAssetURL: release.zipAssetURL,
        zipAssetName: release.zipAssetName,
        checksumsURL: release.checksumsURL,
        publishedAt: nil
    )
    do {
        _ = try await installer.downloadAndStage(release: wrongVersionRelease, progress: { _ in }, phase: { _ in })
        Issue.record("Expected version mismatch")
    } catch let error as GPULanternUpdateError {
        guard case .wrongVersion = error else {
            Issue.record("Unexpected error: \(error)")
            return
        }
        #expect(error.failureKind == .validation)
    }

    // Unpackaged / non-.app destination must fail before launching any helper.
    let unpackagedInstaller = GPULanternUpdateInstaller(
        expectedBundleIdentifier: bundleID,
        destinationBundleURL: root.appendingPathComponent("Installed/GPULantern"),
        temporaryRoot: workRoot
    )
    do {
        try unpackagedInstaller.install(stagedAppURL: staged)
        Issue.record("Expected destination error")
    } catch let error as GPULanternUpdateError {
        guard case .destinationNotWritable = error else {
            Issue.record("Unexpected error: \(error)")
            return
        }
        #expect(error.failureKind == .permission)
    }

    // Tampered bytes must be rejected before extraction.
    let tamperedInstaller = GPULanternUpdateInstaller(
        expectedBundleIdentifier: bundleID,
        destinationBundleURL: root.appendingPathComponent("Installed/GPULantern.app"),
        temporaryRoot: workRoot,
        downloader: { request, _ in
            guard let url = request.url else {
                return (Data(), makeMockHTTPResponse(400, url: URL(string: "https://github.com")!))
            }
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return (checksumsData, makeMockHTTPResponse(200, url: url))
            }
            var tampered = zipData
            tampered.append(0x00)
            return (tampered, makeMockHTTPResponse(200, url: url))
        }
    )
    do {
        _ = try await tamperedInstaller.downloadAndStage(release: release, progress: { _ in }, phase: { _ in })
        Issue.record("Expected checksum mismatch")
    } catch let error as GPULanternUpdateError {
        guard case .checksumMismatch = error else {
            Issue.record("Unexpected error: \(error)")
            return
        }
    }
}

@MainActor
@Test func updateInstallerHelperReplacesOldAppAndCleansBackup() async throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("GPULanternInstallHelperTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? fileManager.removeItem(at: root) }
    let destinationDirectory = root.appendingPathComponent("Installed", isDirectory: true)
    try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
    let destinationApp = destinationDirectory.appendingPathComponent("GPULantern.app", isDirectory: true)
    try fileManager.createDirectory(at: destinationApp, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: destinationApp.appendingPathComponent("marker.txt"))

    let stagedApp = root.appendingPathComponent("Staged/GPULantern.app", isDirectory: true)
    try fileManager.createDirectory(at: stagedApp, withIntermediateDirectories: true)
    try Data("new".utf8).write(to: stagedApp.appendingPathComponent("marker.txt"))
    let workRoot = root.appendingPathComponent("work", isDirectory: true)
    try fileManager.createDirectory(at: workRoot, withIntermediateDirectories: true)

    let installer = GPULanternUpdateInstaller(
        expectedBundleIdentifier: "com.jqbuilds.GPULantern.test",
        destinationBundleURL: destinationApp,
        temporaryRoot: workRoot,
        processIdentifier: 999_999,
        relaunchCommand: "/usr/bin/true"
    )
    try installer.install(stagedAppURL: stagedApp)

    var installed = false
    for _ in 0..<80 {
        if let data = try? Data(contentsOf: destinationApp.appendingPathComponent("marker.txt")), data == Data("new".utf8) {
            installed = true
            break
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(installed)
    var siblings: [String] = []
    for _ in 0..<40 {
        siblings = (try? fileManager.contentsOfDirectory(atPath: destinationDirectory.path)) ?? []
        if siblings == ["GPULantern.app"] { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(siblings == ["GPULantern.app"])
}

@MainActor
@Test func panelShellAppliesStableScrimToGlassSurfaces() {
    let light = GPULanternPanelShellView(
        content: NSView(),
        material: .liquidGlass,
        reduceTransparency: false,
        appearance: NSAppearance(named: .aqua)
    )
    let dark = GPULanternPanelShellView(
        content: NSView(),
        material: .liquidGlass,
        reduceTransparency: false,
        appearance: NSAppearance(named: .darkAqua)
    )
    let frosted = GPULanternPanelShellView(
        content: NSView(),
        material: .frostedGlass,
        reduceTransparency: false,
        appearance: NSAppearance(named: .darkAqua)
    )
    let opaque = GPULanternPanelShellView(
        content: NSView(),
        material: .liquidGlass,
        reduceTransparency: true,
        appearance: NSAppearance(named: .darkAqua)
    )
    #expect(light.surfaceScrimAlpha > 0.35)
    #expect(dark.surfaceScrimAlpha > 0.25)
    #expect(frosted.surfaceScrimAlpha > 0.15)
    #expect(opaque.surfaceScrimAlpha == 0)
    #expect(GPULanternPanelShellView.surfaceScrimAlpha(for: .liquidGlass, isDark: false) > GPULanternPanelShellView.surfaceScrimAlpha(for: .frostedGlass, isDark: false))
}

private func runTestProcess(_ executable: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let errorPipe = Pipe()
    process.standardOutput = FileHandle.nullDevice
    process.standardError = errorPipe
    try process.run()
    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        let message = String(data: errorData, encoding: .utf8) ?? ""
        throw NSError(domain: "UpdateInstallFlowTests", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: message])
    }
}
