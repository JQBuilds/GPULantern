import AppKit
import Combine
import Foundation
import Security

/// Strict semantic version parser (`MAJOR.MINOR.PATCH[-prerelease]`).
struct GPULanternSemanticVersion: Sendable, Hashable, Comparable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? trimmed.dropFirst() : trimmed[...]
        let parts = stripped.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let core = parts.first else { return nil }
        let numbers = core.split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3,
              numbers.allSatisfy({ Self.isNumeric($0) && ($0.count == 1 || $0.first != "0") }),
              let major = Int(numbers[0]),
              let minor = Int(numbers[1]),
              let patch = Int(numbers[2])
        else { return nil }

        let prerelease = parts.count == 2
            ? parts[1].split(separator: ".", omittingEmptySubsequences: false)
            : []
        guard prerelease.allSatisfy({ part in
            !part.isEmpty
                && part.utf8.allSatisfy { Self.isDigit($0) || Self.isLetter($0) || $0 == 45 }
                && (!Self.isNumeric(part) || part.count == 1 || part.first != "0")
        }) else { return nil }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease.map(String.init)
    }

    var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? core : "\(core)-\(prerelease.joined(separator: "."))"
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        let l = (lhs.major, lhs.minor, lhs.patch)
        let r = (rhs.major, rhs.minor, rhs.patch)
        if l != r { return l < r }
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty {
            return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty
        }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            let aNum = isNumeric(a)
            let bNum = isNumeric(b)
            if aNum != bNum { return aNum }
            if aNum, a.count != b.count { return a.count < b.count }
            return a < b
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }

    private static func isNumeric(_ s: some StringProtocol) -> Bool {
        !s.isEmpty && s.utf8.allSatisfy(isDigit)
    }

    private static func isDigit(_ b: UInt8) -> Bool { (48...57).contains(b) }
    private static func isLetter(_ b: UInt8) -> Bool {
        (65...90).contains(b) || (97...122).contains(b)
    }
}

enum GPULanternUpdateURLPolicy {
    private static let allowedHosts: Set<String> = [
        "api.github.com",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    static func isAllowed(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url.absoluteURL, resolvingAgainstBaseURL: true),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.encodedHost?.lowercased()
        else { return false }
        return allowedHosts.contains(host)
    }
}

struct GPULanternUpdateRepository: Sendable, Hashable {
    static let defaultSlug = GPULanternRuntime.defaultGitHubRepository
    let owner: String
    let name: String

    var slug: String { "\(owner)/\(name)" }

    init?(_ value: String) {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              !value.contains(".."),
              parts.allSatisfy({ $0 != "." && $0.wholeMatch(of: #/[A-Za-z0-9_.-]+/#) != nil })
        else { return nil }
        self.owner = String(parts[0])
        self.name = String(parts[1])
    }

    var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(slug)/releases/latest")!
    }

    var releasesPageURL: URL {
        URL(string: "https://github.com/\(slug)/releases")!
    }
}

struct GPULanternReleaseInfo: Sendable, Equatable {
    let tagName: String
    let version: GPULanternSemanticVersion
    let title: String
    let htmlURL: URL
    let dmgAssetURL: URL?
    let dmgAssetName: String?
    let zipAssetURL: URL?
    let zipAssetName: String?
    let checksumsURL: URL?
    let publishedAt: Date?
}

enum GPULanternReleaseParseOutcome: Sendable, Equatable {
    case installable(GPULanternReleaseInfo)
    case ignoredDraftOrPrerelease
    case noInstallableBinary(tagName: String)
    case invalidVersion
    case unsafeURL
}

enum GPULanternGitHubReleaseParser {
    static func parse(_ data: Data) throws -> GPULanternReleaseParseOutcome {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard !payload.draft, !payload.prerelease else {
            return .ignoredDraftOrPrerelease
        }
        guard let version = GPULanternSemanticVersion(payload.tagName) else {
            return .invalidVersion
        }
        guard version.prerelease.isEmpty else {
            return .ignoredDraftOrPrerelease
        }
        guard let htmlURL = URL(string: payload.htmlURL),
              GPULanternUpdateURLPolicy.isAllowed(htmlURL),
              htmlURL.host?.lowercased() == "github.com"
        else {
            return .unsafeURL
        }

        let safeAssets = payload.assets.filter { $0.safeURL != nil }
        let stem = "GPULantern-\(version.description)-macOS-arm64"
        let dmg = safeAssets.first { $0.name == "\(stem).dmg" }
            ?? safeAssets.first { $0.name.hasPrefix("GPULantern-") && $0.name.hasSuffix("-macOS-arm64.dmg") }
        let zip = safeAssets.first { $0.name == "\(stem).zip" }
            ?? safeAssets.first { $0.name.hasPrefix("GPULantern-") && $0.name.hasSuffix("-macOS-arm64.zip") }
        let checksums = safeAssets.first { $0.name == "SHA256SUMS.txt" }
            ?? safeAssets.first { $0.name == "SHA256SUMS" }

        // A release without an installable macOS arm64 binary (and checksums) is not installable.
        guard checksums != nil, dmg != nil || zip != nil else {
            return .noInstallableBinary(tagName: payload.tagName)
        }

        let info = GPULanternReleaseInfo(
            tagName: payload.tagName,
            version: version,
            title: payload.name.flatMap { $0.isEmpty ? nil : String($0.prefix(160)) } ?? payload.tagName,
            htmlURL: htmlURL,
            dmgAssetURL: dmg?.safeURL,
            dmgAssetName: dmg?.name,
            zipAssetURL: zip?.safeURL,
            zipAssetName: zip?.name,
            checksumsURL: checksums?.safeURL,
            publishedAt: payload.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
        )
        return .installable(info)
    }

    private struct Payload: Decodable {
        let tagName: String
        let name: String?
        let draft: Bool
        let prerelease: Bool
        let publishedAt: String?
        let htmlURL: String
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case publishedAt = "published_at"
            case htmlURL = "html_url"
            case name, draft, prerelease, assets
        }
    }

    private struct Asset: Decodable {
        let name: String
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }

        var safeURL: URL? {
            guard !name.isEmpty, name.count <= 255,
                  !name.contains("/"), !name.contains("\\"),
                  !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  let url = URL(string: browserDownloadURL),
                  GPULanternUpdateURLPolicy.isAllowed(url)
            else { return nil }
            return url
        }
    }
}

/// Evaluates whether the running bundle is Developer ID signed.
/// Informational only: in-app updates also support ad-hoc preview builds after
/// SHA-256 checksum and bundle validation.
enum GPULanternCodeSignatureTrust: Sendable, Equatable {
    case developerIDSigned(teamID: String)
    case manualGitHubDownloadOnly(reason: String)

    var allowsAutomaticReplacement: Bool {
        if case let .developerIDSigned(teamID) = self {
            return !teamID.isEmpty
        }
        return false
    }

    static func evaluate(bundleURL: URL = Bundle.main.bundleURL) -> Self {
        guard bundleURL.pathExtension == "app" else {
            return .manualGitHubDownloadOnly(reason: "unpackaged")
        }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return .manualGitHubDownloadOnly(reason: "unreadable-signature")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil) == errSecSuccess else {
            return .manualGitHubDownloadOnly(reason: "invalid-signature")
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return .manualGitHubDownloadOnly(reason: "missing-signing-info")
        }
        let rawFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if (rawFlags & SecCodeSignatureFlags.adhoc.rawValue) != 0 {
            return .manualGitHubDownloadOnly(reason: "ad-hoc-unsigned-preview")
        }
        let teamID = (info[kSecCodeInfoTeamIdentifier as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var isDeveloperID = false
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first {
            var cn: CFString?
            if SecCertificateCopyCommonName(leaf, &cn) == errSecSuccess, let name = cn as String? {
                isDeveloperID = name.hasPrefix("Developer ID Application:")
            }
        }
        guard isDeveloperID, let teamID else {
            return .manualGitHubDownloadOnly(reason: "missing-developer-id")
        }
        return .developerIDSigned(teamID: teamID)
    }
}

enum AppUpdaterState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case noReleasesPublished
    case noInstallableBinary(tagName: String)
    case updateAvailable(GPULanternReleaseInfo)
    case downloading(GPULanternReleaseInfo, progress: Double?)
    case verifying(GPULanternReleaseInfo)
    case installing(GPULanternReleaseInfo)
    case updateFailed(GPULanternUpdateFailure)
    case failed(String)

    var isUpdateInProgress: Bool {
        switch self {
        case .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    func summary(in language: AppInterfaceLanguage) -> String {
        switch self {
        case .idle:
            return language.text("Not checked yet", "아직 확인하지 않음", "尚未检查")
        case .checking:
            return language.text("Checking GitHub Releases…", "GitHub 릴리스 확인 중…", "正在检查 GitHub Releases…")
        case .upToDate(let current):
            return language.text("Up to date (\(current))", "최신 버전입니다 (\(current))", "已是最新版本（\(current)）")
        case .noReleasesPublished:
            return language.text("No official release published yet.", "아직 공식 릴리스가 게시되지 않았습니다.", "尚未发布正式版本。")
        case .noInstallableBinary(let tag):
            return language.text(
                "Latest tag \(tag) has no installable macOS arm64 binary.",
                "최신 태그 \(tag)에 설치 가능한 macOS arm64 바이너리가 없습니다.",
                "最新版本 \(tag) 不含可安装的 macOS arm64 应用包。"
            )
        case .updateAvailable(let release):
            return language.text(
                "Update available: \(release.tagName)",
                "새 버전 있음: \(release.tagName)",
                "发现新版本：\(release.tagName)"
            )
        case .downloading(let release, let progress):
            if let progress {
                let percent = Int((progress * 100).rounded())
                return language.text(
                    "Downloading \(release.tagName)… \(percent)%",
                    "\(release.tagName) 다운로드 중… \(percent)%",
                    "正在下载 \(release.tagName)… \(percent)%"
                )
            }
            return language.text(
                "Downloading \(release.tagName)…",
                "\(release.tagName) 다운로드 중…",
                "正在下载 \(release.tagName)…"
            )
        case .verifying(let release):
            return language.text(
                "Verifying \(release.tagName)…",
                "\(release.tagName) 확인 중…",
                "正在校验 \(release.tagName)…"
            )
        case .installing(let release):
            return language.text(
                "Installing \(release.tagName)… GPU Lantern will quit and reopen.",
                "\(release.tagName) 설치 중… GPU Lantern이 종료된 뒤 다시 열립니다.",
                "正在安装 \(release.tagName)… GPU Lantern 将退出并重新打开。"
            )
        case .updateFailed(let failure):
            return failure.title(in: language) + ": " + failure.detail
        case .failed(let message):
            return message
        }
    }
}

/// In-app GitHub Releases update checker and installer for `JQBuilds/GPULantern`.
///
/// Security invariants:
/// - Only queries official HTTPS GitHub Releases endpoints (`GPULanternUpdateURLPolicy`).
/// - Handles 404 (no releases) and source-only releases (no macOS arm64 binary) cleanly.
/// - In-app updates verify SHA256SUMS.txt, validate the app bundle, and never strip
///   quarantine attributes or bypass Gatekeeper.
@MainActor
final class AppUpdater: ObservableObject {
    typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias Terminator = @MainActor () async -> Void

    @Published private(set) var state: AppUpdaterState = .idle
    @Published private(set) var canCheckForUpdates = true
    @Published private(set) var automaticallyChecksForUpdates: Bool
    @Published private(set) var automaticallyDownloadsUpdates = false
    @Published private(set) var lastUpdateCheckDate: Date?
    @Published private(set) var trustStatus: GPULanternCodeSignatureTrust
    @Published private(set) var availableUpdate: GPULanternReleaseInfo?
    @Published private(set) var lastFailure: GPULanternUpdateFailure?

    let repository: GPULanternUpdateRepository
    private let currentVersionString: String
    private let userDefaults: UserDefaults
    private let fetcher: DataFetcher
    private let installer: any GPULanternUpdateInstalling
    private var terminateApplication: Terminator
    private let autoCheckKey = "gpulantern.updates.auto_check"
    private let lastCheckKey = "gpulantern.updates.last_check"
    private let lastPromptedVersionKey = "gpulantern.updates.last_prompted_version"

    init(
        repository: GPULanternUpdateRepository = GPULanternUpdateRepository(
            (Bundle.main.object(forInfoDictionaryKey: "GPULanternGitHubRepository") as? String)
                ?? GPULanternUpdateRepository.defaultSlug
        ) ?? GPULanternUpdateRepository(GPULanternUpdateRepository.defaultSlug)!,
        currentVersionString: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0",
        trustStatus: GPULanternCodeSignatureTrust = GPULanternCodeSignatureTrust.evaluate(),
        userDefaults: UserDefaults = .standard,
        fetcher: @escaping DataFetcher = AppUpdater.defaultFetch,
        installer: (any GPULanternUpdateInstalling)? = nil,
        terminateApplication: @escaping Terminator = { NSApp.terminate(nil) }
    ) {
        self.repository = repository
        self.currentVersionString = currentVersionString
        self.trustStatus = trustStatus
        self.userDefaults = userDefaults
        self.fetcher = fetcher
        self.installer = installer ?? GPULanternUpdateInstaller()
        self.terminateApplication = terminateApplication
        self.automaticallyChecksForUpdates = userDefaults.object(forKey: autoCheckKey) as? Bool ?? false
        self.lastUpdateCheckDate = userDefaults.object(forKey: lastCheckKey) as? Date
    }

    var allowsAutomaticReplacement: Bool {
        // Packaged builds support in-app replacement after checksum and bundle validation.
        Bundle.main.bundleURL.pathExtension == "app"
    }

    var isUpdateInProgress: Bool {
        state.isUpdateInProgress
    }

    var canDownloadAndInstall: Bool {
        availableUpdate != nil && !isUpdateInProgress && canCheckForUpdates
    }

    func startIfPossible() {
        // No network check is performed in offline demo or unit test environments.
        guard !GPULanternRuntime.isIsolatedOfflineEnvironment else { return }
        if automaticallyChecksForUpdates {
            let now = Date()
            let shouldCheck = lastUpdateCheckDate.map { now.timeIntervalSince($0) >= 86_400 } ?? true
            if shouldCheck {
                checkForUpdates()
            }
        }
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        automaticallyChecksForUpdates = enabled
        userDefaults.set(enabled, forKey: autoCheckKey)
    }

    func refreshLastUpdateCheckDate() {
        lastUpdateCheckDate = userDefaults.object(forKey: lastCheckKey) as? Date
    }

    func openReleasesPage() {
        guard GPULanternUpdateURLPolicy.isAllowed(repository.releasesPageURL) else { return }
        NSWorkspace.shared.open(repository.releasesPageURL)
    }

    func openReleasePage(for release: GPULanternReleaseInfo) {
        guard GPULanternUpdateURLPolicy.isAllowed(release.htmlURL) else { return }
        NSWorkspace.shared.open(release.htmlURL)
    }

    func shouldPromptForUpdate(_ release: GPULanternReleaseInfo) -> Bool {
        userDefaults.string(forKey: lastPromptedVersionKey) != release.version.description
    }

    func markUpdatePromptPresented(for release: GPULanternReleaseInfo) {
        userDefaults.set(release.version.description, forKey: lastPromptedVersionKey)
    }

    func checkForUpdates() {
        guard !isUpdateInProgress else { return }
        Task {
            await performCheckForUpdates()
        }
    }

    func setTerminator(_ handler: @escaping Terminator) {
        terminateApplication = handler
    }

    func downloadAndInstallAvailableUpdate() {
        guard let release = availableUpdate, !isUpdateInProgress else { return }
        Task {
            await performDownloadAndInstall(release)
        }
    }

    func retryAvailableUpdate() {
        downloadAndInstallAvailableUpdate()
    }

    @discardableResult
    func performCheckForUpdates() async -> AppUpdaterState {
        guard canCheckForUpdates, !isUpdateInProgress else { return state }
        canCheckForUpdates = false
        state = .checking
        defer { canCheckForUpdates = true }

        let url = repository.latestReleaseAPIURL
        guard GPULanternUpdateURLPolicy.isAllowed(url) else {
            state = .failed("Blocked non-GitHub update URL.")
            return state
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("GPULantern/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await fetcher(request)
            let now = Date()
            lastUpdateCheckDate = now
            userDefaults.set(now, forKey: lastCheckKey)

            guard let http = response as? HTTPURLResponse else {
                state = .failed("Invalid update server response.")
                return state
            }
            if http.statusCode == 404 {
                availableUpdate = nil
                state = .noReleasesPublished
                return state
            }
            guard http.statusCode == 200 else {
                state = .failed("GitHub Releases returned HTTP \(http.statusCode).")
                return state
            }

            let outcome = try GPULanternGitHubReleaseParser.parse(data)
            switch outcome {
            case .ignoredDraftOrPrerelease:
                availableUpdate = nil
                state = .noReleasesPublished
            case .noInstallableBinary(let tagName):
                availableUpdate = nil
                state = .noInstallableBinary(tagName: tagName)
            case .invalidVersion, .unsafeURL:
                state = .failed("Ignored release with invalid metadata or untrusted URL.")
            case .installable(let release):
                if let current = GPULanternSemanticVersion(currentVersionString), release.version > current {
                    availableUpdate = release
                    lastFailure = nil
                    state = .updateAvailable(release)
                } else {
                    availableUpdate = nil
                    state = .upToDate(currentVersion: currentVersionString)
                }
            }
        } catch {
            state = .failed("Update check failed: \(error.localizedDescription)")
        }
        return state
    }

    @discardableResult
    func performDownloadAndInstall(_ release: GPULanternReleaseInfo) async -> AppUpdaterState {
        guard !isUpdateInProgress else { return state }
        lastFailure = nil
        state = .downloading(release, progress: nil)
        do {
            let stagedAppURL = try await installer.downloadAndStage(
                release: release,
                progress: { [weak self] progress in
                    self?.applyDownloadProgress(progress, for: release)
                },
                phase: { [weak self] phase in
                    self?.applyPhase(phase, for: release)
                }
            )
            state = .installing(release)
            try installer.install(stagedAppURL: stagedAppURL)
            await terminateApplication()
        } catch {
            let failure = GPULanternUpdateFailure(error: error, version: release.version.description)
            lastFailure = failure
            state = .updateFailed(failure)
        }
        return state
    }

    private func applyDownloadProgress(_ progress: Double?, for release: GPULanternReleaseInfo) {
        guard case .downloading(let current, _) = state, current.version == release.version else { return }
        state = .downloading(release, progress: progress)
    }

    private func applyPhase(_ phase: GPULanternUpdatePhase, for release: GPULanternReleaseInfo) {
        guard case .downloading(let current, _) = state, current.version == release.version else { return }
        switch phase {
        case .downloading:
            break
        case .verifying, .extracting:
            state = .verifying(release)
        }
    }

    private static func defaultFetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }
}
