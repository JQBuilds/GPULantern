import AppKit
import Foundation
import Testing
@testable import GPULantern

// MARK: - Brand Mark & Isolation

@MainActor
@Test func brandMarkProducesDeterministicTemplateImageAndUnifiedGeometry() {
    let rect = CGRect(x: 0, y: 0, width: 16, height: 16)
    let pathA = GPULanternBrandMark.path(in: rect, flipped: false)
    let pathB = GPULanternBrandMark.path(in: rect, flipped: false)
    #expect(pathA.boundingBoxOfPath == pathB.boundingBoxOfPath)
    #expect(!pathA.isEmpty)
    #expect(pathA.boundingBoxOfPath.width > 10)
    #expect(pathA.boundingBoxOfPath.height > 12)

    let image = GPULanternBrandMark.templateImage(size: 16)
    #expect(image.isTemplate)
    #expect(image.size == NSSize(width: 16, height: 16))
}

@Test func offlineIsolationNeverReadsRealSSHConfigOrLegacyNVBeaconDefaults() {
    #expect(GPULanternRuntime.isIsolatedOfflineEnvironment)
    #expect(SSHConfigLoader.loadHosts().isEmpty)
    #expect(NVBeaconStore.settingsDefaultsKey == "gpulantern.settings")
    #expect(GPULanternRuntime.productionBundleIdentifier == "com.jqbuilds.GPULantern")
    #expect(GPULanternRuntime.qaBundleIdentifier == "com.jqbuilds.GPULantern.qa")
    #expect(GPULanternRuntime.defaultGitHubRepository == "JQBuilds/GPULantern")
}

// MARK: - Semantic Versioning & GitHub Releases Update Policy

@Test func semanticVersionParsingAndOrderingWorksStrictly() {
    let v100 = GPULanternSemanticVersion("1.0.0")
    let v101 = GPULanternSemanticVersion("v1.0.1")
    let v110Beta = GPULanternSemanticVersion("v1.1.0-beta.1")
    let v110 = GPULanternSemanticVersion("1.1.0")
    #expect(v100 != nil)
    #expect(v101 != nil)
    #expect(v110Beta != nil)
    #expect(v110 != nil)
    #expect(v100! < v101!)
    #expect(v101! < v110Beta!)
    #expect(v110Beta! < v110!)
    #expect(GPULanternSemanticVersion("1.0") == nil)
    #expect(GPULanternSemanticVersion("v01.0.0") == nil)
}

@Test func releaseParserHandlesInstallableBinarySourceOnlyDraftAndUnsafeURLs() throws {
    // 1. Valid official release with arm64 DMG, ZIP, and SHA256SUMS.txt
    let validJSON = """
    {
      "tag_name": "v1.1.0",
      "name": "GPU Lantern 1.1.0",
      "draft": false,
      "prerelease": false,
      "html_url": "https://github.com/JQBuilds/GPULantern/releases/tag/v1.1.0",
      "assets": [
        {
          "name": "GPULantern-1.1.0-macOS-arm64.dmg",
          "browser_download_url": "https://github.com/JQBuilds/GPULantern/releases/download/v1.1.0/GPULantern-1.1.0-macOS-arm64.dmg"
        },
        {
          "name": "GPULantern-1.1.0-macOS-arm64.zip",
          "browser_download_url": "https://github.com/JQBuilds/GPULantern/releases/download/v1.1.0/GPULantern-1.1.0-macOS-arm64.zip"
        },
        {
          "name": "SHA256SUMS.txt",
          "browser_download_url": "https://github.com/JQBuilds/GPULantern/releases/download/v1.1.0/SHA256SUMS.txt"
        }
      ]
    }
    """
    let parsedValid = try GPULanternGitHubReleaseParser.parse(Data(validJSON.utf8))
    if case let .installable(info) = parsedValid {
        #expect(info.tagName == "v1.1.0")
        #expect(info.dmgAssetName == "GPULantern-1.1.0-macOS-arm64.dmg")
        #expect(info.zipAssetName == "GPULantern-1.1.0-macOS-arm64.zip")
        #expect(info.checksumsURL != nil)
    } else {
        Issue.record("Expected installable release, got \(parsedValid)")
    }

    // 2. Source-only release without macOS arm64 binary -> noInstallableBinary
    let sourceOnlyJSON = """
    {
      "tag_name": "v1.1.0",
      "draft": false,
      "prerelease": false,
      "html_url": "https://github.com/JQBuilds/GPULantern/releases/tag/v1.1.0",
      "assets": []
    }
    """
    #expect(try GPULanternGitHubReleaseParser.parse(Data(sourceOnlyJSON.utf8)) == .noInstallableBinary(tagName: "v1.1.0"))

    // 3. Draft / prerelease ignored
    let prereleaseJSON = """
    {
      "tag_name": "v1.2.0-rc.1",
      "draft": false,
      "prerelease": true,
      "html_url": "https://github.com/JQBuilds/GPULantern/releases/tag/v1.2.0-rc.1",
      "assets": []
    }
    """
    #expect(try GPULanternGitHubReleaseParser.parse(Data(prereleaseJSON.utf8)) == .ignoredDraftOrPrerelease)

    // 4. Non-GitHub URL rejected
    let unsafeJSON = """
    {
      "tag_name": "v1.2.0",
      "draft": false,
      "prerelease": false,
      "html_url": "https://evil.example.com/release",
      "assets": []
    }
    """
    #expect(try GPULanternGitHubReleaseParser.parse(Data(unsafeJSON.utf8)) == .unsafeURL)
}

private func makeMockHTTPResponse(_ code: Int, url: URL) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
}

@MainActor
@Test func appUpdaterHandles404NoBinaryAndNewerReleaseForInAppUpdate() async {
    let suite = "com.jqbuilds.GPULantern.updater.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    // Case 1: 404 (no releases published yet)
    let updater404 = AppUpdater(
        currentVersionString: "1.0.0",
        userDefaults: defaults,
        fetcher: { req in (Data(), makeMockHTTPResponse(404, url: req.url!)) }
    )
    #expect(!updater404.automaticallyDownloadsUpdates)
    #expect(!updater404.canDownloadAndInstall)
    let state404 = await updater404.performCheckForUpdates()
    #expect(state404 == .noReleasesPublished)

    // Case 2: Source-only release (no app binary)
    let sourceOnlyBody = Data(#"{"tag_name":"v1.1.0","draft":false,"prerelease":false,"html_url":"https://github.com/JQBuilds/GPULantern/releases/tag/v1.1.0","assets":[]}"#.utf8)
    let updaterNoBin = AppUpdater(
        currentVersionString: "1.0.0",
        userDefaults: defaults,
        fetcher: { req in (sourceOnlyBody, makeMockHTTPResponse(200, url: req.url!)) }
    )
    let stateNoBin = await updaterNoBin.performCheckForUpdates()
    #expect(stateNoBin == .noInstallableBinary(tagName: "v1.1.0"))

    // Case 3: Newer installable release -> available for in-app download and install
    let newerBody = Data(#"{"tag_name":"v1.2.0","draft":false,"prerelease":false,"html_url":"https://github.com/JQBuilds/GPULantern/releases/tag/v1.2.0","assets":[{"name":"GPULantern-1.2.0-macOS-arm64.dmg","browser_download_url":"https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/GPULantern-1.2.0-macOS-arm64.dmg"},{"name":"SHA256SUMS.txt","browser_download_url":"https://github.com/JQBuilds/GPULantern/releases/download/v1.2.0/SHA256SUMS.txt"}]}"#.utf8)
    let updaterNewer = AppUpdater(
        currentVersionString: "1.0.0",
        userDefaults: defaults,
        fetcher: { req in (newerBody, makeMockHTTPResponse(200, url: req.url!)) }
    )
    let stateNewer = await updaterNewer.performCheckForUpdates()
    if case let .updateAvailable(info) = stateNewer {
        #expect(info.tagName == "v1.2.0")
        #expect(updaterNewer.availableUpdate == info)
        #expect(updaterNewer.canDownloadAndInstall)
    } else {
        Issue.record("Expected updateAvailable, got \(stateNewer)")
    }
    #expect(!updaterNewer.automaticallyDownloadsUpdates)
}
