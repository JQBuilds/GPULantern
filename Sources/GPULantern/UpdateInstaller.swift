import AppKit
import CryptoKit
import Foundation
import Security

enum GPULanternUpdatePhase: Sendable, Equatable {
    case downloading
    case verifying
    case extracting
}

struct GPULanternUpdateFailure: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        case download
        case checksum
        case extraction
        case validation
        case permission
        case installation
        case unknown
    }

    let id: UUID
    let kind: Kind
    let version: String
    let detail: String

    init(id: UUID = UUID(), kind: Kind, version: String, detail: String) {
        self.id = id
        self.kind = kind
        self.version = version
        self.detail = detail
    }

    init(error: Error, version: String) {
        if let updateError = error as? GPULanternUpdateError {
            self.init(kind: updateError.failureKind, version: version, detail: updateError.detail)
        } else {
            self.init(kind: .unknown, version: version, detail: error.localizedDescription)
        }
    }

    func title(in language: AppInterfaceLanguage) -> String {
        switch kind {
        case .download:
            return language.text("Update download failed", "업데이트 다운로드 실패", "更新下载失败")
        case .checksum:
            return language.text("Update verification failed", "업데이트 확인 실패", "更新校验失败")
        case .extraction:
            return language.text("Could not prepare the update", "업데이트 준비 실패", "更新准备失败")
        case .validation:
            return language.text("Update package is invalid", "업데이트 패키지가 올바르지 않음", "更新包无效")
        case .permission:
            return language.text("Cannot write to the app location", "앱 위치에 쓸 수 없음", "无法写入应用所在位置")
        case .installation:
            return language.text("Update installation failed", "업데이트 설치 실패", "更新安装失败")
        case .unknown:
            return language.text("Update failed", "업데이트 실패", "更新失败")
        }
    }

    func message(in language: AppInterfaceLanguage) -> String {
        let suggestion: String
        switch kind {
        case .download:
            suggestion = language.text(
                "Check your network connection and try again, or download the release from GitHub.",
                "네트워크 연결을 확인한 뒤 다시 시도하거나 GitHub에서 릴리스를 다운로드하세요.",
                "请检查网络连接后重试，或前往 GitHub 下载该版本。"
            )
        case .checksum:
            suggestion = language.text(
                "The downloaded file did not match SHA256SUMS.txt and was discarded. Try again or download it manually from GitHub.",
                "다운로드한 파일이 SHA256SUMS.txt와 일치하지 않아 삭제되었습니다. 다시 시도하거나 GitHub에서 직접 다운로드하세요.",
                "下载的文件与 SHA256SUMS.txt 不一致，已丢弃。请重试或前往 GitHub 手动下载。"
            )
        case .extraction:
            suggestion = language.text(
                "The downloaded archive could not be unpacked. Try again or download it from GitHub.",
                "다운로드한 압축 파일을 풀 수 없습니다. 다시 시도하거나 GitHub에서 다운로드하세요.",
                "无法解压下载的压缩包。请重试或前往 GitHub 下载。"
            )
        case .validation:
            suggestion = language.text(
                "The update package failed bundle validation. Download the official release from GitHub.",
                "업데이트 패키지가 번들 검사를 통과하지 못했습니다. GitHub의 공식 릴리스를 다운로드하세요.",
                "更新包未通过应用包校验。请前往 GitHub 下载官方正式版本。"
            )
        case .permission:
            suggestion = language.text(
                "Move GPU Lantern to a writable folder such as Applications, or install the update manually from GitHub.",
                "GPU Lantern을 응용 프로그램처럼 쓸 수 있는 폴더로 옮기거나 GitHub에서 직접 업데이트를 설치하세요.",
                "请将 GPU Lantern 移到“应用程序”等可写目录，或前往 GitHub 手动安装更新。"
            )
        case .installation:
            suggestion = language.text(
                "The helper could not replace the app. If GPU Lantern does not reopen, download the release from GitHub.",
                "도우미가 앱을 교체하지 못했습니다. GPU Lantern이 다시 열리지 않으면 GitHub에서 릴리스를 다운로드하세요.",
                "安装辅助进程未能替换应用。如果 GPU Lantern 没有重新打开，请前往 GitHub 下载该版本。"
            )
        case .unknown:
            suggestion = language.text(
                "Try again, or download the release manually from GitHub.",
                "다시 시도하거나 GitHub에서 릴리스를 직접 다운로드하세요.",
                "请重试，或前往 GitHub 手动下载该版本。"
            )
        }
        return detail.isEmpty ? suggestion : "\(detail)\n\n\(suggestion)"
    }
}

enum GPULanternUpdateError: Error, LocalizedError, Equatable {
    case invalidURL
    case httpStatus(Int)
    case downloadFailed(String)
    case missingChecksums
    case invalidChecksums
    case missingChecksumEntry(String)
    case checksumMismatch(expected: String, actual: String)
    case missingAsset
    case extractionFailed(String)
    case appBundleMissing
    case wrongBundleIdentifier(expected: String, actual: String?)
    case wrongVersion(expected: String, actual: String?)
    case unsupportedArchitecture(String)
    case invalidCodeSignature
    case destinationNotWritable(String)
    case translocated(String)
    case installerLaunchFailed(String)

    var failureKind: GPULanternUpdateFailure.Kind {
        switch self {
        case .invalidURL, .httpStatus, .downloadFailed:
            return .download
        case .missingChecksums, .invalidChecksums, .missingChecksumEntry, .checksumMismatch:
            return .checksum
        case .missingAsset, .extractionFailed, .appBundleMissing:
            return .extraction
        case .wrongBundleIdentifier, .wrongVersion, .unsupportedArchitecture, .invalidCodeSignature:
            return .validation
        case .destinationNotWritable, .translocated:
            return .permission
        case .installerLaunchFailed:
            return .installation
        }
    }

    var detail: String {
        switch self {
        case .invalidURL:
            return "Blocked update URL outside the allowed GitHub hosts."
        case .httpStatus(let code):
            return "Update server returned HTTP \(code)."
        case .downloadFailed(let message):
            return "Download failed: \(message)"
        case .missingChecksums:
            return "The release does not provide SHA256SUMS.txt."
        case .invalidChecksums:
            return "SHA256SUMS.txt could not be parsed."
        case .missingChecksumEntry(let name):
            return "SHA256SUMS.txt has no checksum for \(name)."
        case .checksumMismatch(let expected, let actual):
            return "Checksum mismatch for the downloaded asset (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .missingAsset:
            return "The release has no macOS arm64 ZIP or DMG asset."
        case .extractionFailed(let message):
            return "Could not extract the update: \(message)"
        case .appBundleMissing:
            return "The downloaded archive does not contain a GPU Lantern app bundle."
        case .wrongBundleIdentifier(let expected, let actual):
            return "Bundle identifier mismatch (expected \(expected), got \(actual ?? "none"))."
        case .wrongVersion(let expected, let actual):
            return "Version mismatch (expected \(expected), got \(actual ?? "none"))."
        case .unsupportedArchitecture(let archs):
            return "The update does not contain an arm64 executable (\(archs))."
        case .invalidCodeSignature:
            return "The downloaded app bundle failed code signature validation."
        case .destinationNotWritable(let path):
            return "No write permission for \(path)."
        case .translocated(let path):
            return "GPU Lantern is running from a translocated location (\(path))."
        case .installerLaunchFailed(let message):
            return "Could not launch the install helper: \(message)"
        }
    }

    var errorDescription: String? { detail }
}

struct GPULanternChecksumManifest: Equatable, Sendable {
    let entries: [String: String]

    init?(text: String) {
        var parsed: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            var name = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { continue }
            parsed[name] = hash
        }
        guard !parsed.isEmpty else { return nil }
        self.entries = parsed
    }

    func checksum(for name: String) -> String? {
        entries[name]?.lowercased()
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func verify(data: Data, assetName: String, checksumsText: String) throws -> String {
        guard let manifest = GPULanternChecksumManifest(text: checksumsText) else {
            throw GPULanternUpdateError.invalidChecksums
        }
        guard let expected = manifest.checksum(for: assetName) else {
            throw GPULanternUpdateError.missingChecksumEntry(assetName)
        }
        let actual = sha256Hex(of: data)
        guard actual == expected else {
            throw GPULanternUpdateError.checksumMismatch(expected: expected, actual: actual)
        }
        return actual
    }
}

@MainActor
protocol GPULanternUpdateInstalling: AnyObject {
    func downloadAndStage(
        release: GPULanternReleaseInfo,
        progress: @escaping @MainActor (Double?) -> Void,
        phase: @escaping @MainActor (GPULanternUpdatePhase) -> Void
    ) async throws -> URL

    func install(stagedAppURL: URL) throws
}

/// Downloads a release asset from GitHub Releases, verifies it against
/// SHA256SUMS.txt, validates the app bundle, and replaces the installed app
/// after the current process exits.
///
/// Security invariants:
/// - Downloads only from allow-listed HTTPS GitHub hosts.
/// - Verifies SHA-256 against the release's SHA256SUMS.txt before extraction.
/// - Validates bundle identifier, version, arm64 executable, and code signature.
/// - Never removes quarantine attributes or bypasses Gatekeeper.
@MainActor
final class GPULanternUpdateInstaller: GPULanternUpdateInstalling {
    private let expectedBundleIdentifier: String
    private let fileManager: FileManager
    private let temporaryRoot: URL?
    private let destinationBundleURL: URL
    private let downloader: (@Sendable (URLRequest, @escaping @Sendable (Double?) -> Void) async throws -> (Data, URLResponse))?
    private let processIdentifier: Int32
    private let relaunchCommand: String

    init(
        expectedBundleIdentifier: String = Bundle.main.bundleIdentifier ?? GPULanternRuntime.productionBundleIdentifier,
        destinationBundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default,
        temporaryRoot: URL? = nil,
        downloader: (@Sendable (URLRequest, @escaping @Sendable (Double?) -> Void) async throws -> (Data, URLResponse))? = nil,
        processIdentifier: Int32 = ProcessInfo.processInfo.processIdentifier,
        relaunchCommand: String = "/usr/bin/open"
    ) {
        self.expectedBundleIdentifier = expectedBundleIdentifier
        self.destinationBundleURL = destinationBundleURL
        self.fileManager = fileManager
        self.temporaryRoot = temporaryRoot
        self.downloader = downloader
        self.processIdentifier = processIdentifier
        self.relaunchCommand = relaunchCommand
    }

    func downloadAndStage(
        release: GPULanternReleaseInfo,
        progress: @escaping @MainActor (Double?) -> Void,
        phase: @escaping @MainActor (GPULanternUpdatePhase) -> Void
    ) async throws -> URL {
        guard let checksumsURL = release.checksumsURL else {
            throw GPULanternUpdateError.missingChecksums
        }

        let asset: (name: String, url: URL, isZIP: Bool)
        if let zipURL = release.zipAssetURL, let zipName = release.zipAssetName {
            asset = (zipName, zipURL, true)
        } else if let dmgURL = release.dmgAssetURL, let dmgName = release.dmgAssetName {
            asset = (dmgName, dmgURL, false)
        } else {
            throw GPULanternUpdateError.missingAsset
        }

        phase(.downloading)
        let checksumsData = try await download(url: checksumsURL) { _ in }
        let assetData = try await download(url: asset.url) { value in
            Task { @MainActor in
                progress(value)
            }
        }
        progress(1.0)

        phase(.verifying)
        guard let checksumsText = String(data: checksumsData, encoding: .utf8) else {
            throw GPULanternUpdateError.invalidChecksums
        }
        _ = try GPULanternChecksumManifest.verify(
            data: assetData,
            assetName: asset.name,
            checksumsText: checksumsText
        )

        phase(.extracting)
        let workDirectory = makeWorkDirectory()
        do {
            let assetURL = workDirectory.appendingPathComponent(asset.name)
            try assetData.write(to: assetURL, options: .atomic)
            let extractedApp: URL
            if asset.isZIP {
                let extractDirectory = workDirectory.appendingPathComponent("extracted", isDirectory: true)
                try fileManager.createDirectory(at: extractDirectory, withIntermediateDirectories: true)
                try runProcess("/usr/bin/ditto", ["-x", "-k", assetURL.path, extractDirectory.path])
                extractedApp = try findAppBundle(in: extractDirectory)
            } else {
                extractedApp = try extractAppFromDMG(assetURL: assetURL, workDirectory: workDirectory)
            }
            try validateAppBundle(extractedApp, release: release)
            return extractedApp
        } catch {
            try? fileManager.removeItem(at: workDirectory)
            throw error
        }
    }

    func install(stagedAppURL: URL) throws {
        let destination = destinationBundleURL
        guard destination.pathExtension == "app" else {
            throw GPULanternUpdateError.destinationNotWritable(destination.path)
        }
        if destination.path.contains("/AppTranslocation/") {
            throw GPULanternUpdateError.translocated(destination.path)
        }
        let destinationDirectory = destination.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: destinationDirectory.path) else {
            throw GPULanternUpdateError.destinationNotWritable(destinationDirectory.path)
        }

        let suffix = String(UUID().uuidString.prefix(8))
        let incomingURL = destinationDirectory.appendingPathComponent(".GPULantern-update-\(suffix).app")
        let backupURL = destinationDirectory.appendingPathComponent(".GPULantern-backup-\(suffix).app")
        let helperDirectory = makeWorkDirectory()
        let scriptURL = helperDirectory.appendingPathComponent("install-update.sh")
        let logURL = helperDirectory.appendingPathComponent("install-update.log")

        do {
            try runProcess("/usr/bin/ditto", [stagedAppURL.path, incomingURL.path])
        } catch {
            try? fileManager.removeItem(at: incomingURL)
            try? fileManager.removeItem(at: helperDirectory)
            throw error
        }

        let script = """
        #!/bin/sh
        exec >>"$5" 2>&1
        pid="$1"
        dest="$2"
        incoming="$3"
        backup="$4"
        i=0
        while kill -0 "$pid" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 300 ]; then
            echo "Timed out waiting for GPU Lantern to quit"
            rm -rf "$incoming"
            exit 1
          fi
          sleep 0.1
        done
        if [ -e "$backup" ]; then rm -rf "$backup"; fi
        if [ -e "$dest" ]; then
          if ! mv "$dest" "$backup"; then
            echo "Failed to move the old app bundle"
            exit 1
          fi
        fi
        if mv "$incoming" "$dest"; then
          rm -rf "$backup"
          if \(relaunchCommand) "$dest"; then
            echo "Installed update at $dest"
          else
            echo "Installed update at $dest, but could not reopen it"
          fi
        else
          echo "Failed to move the new app bundle into place"
          if [ -e "$backup" ] && [ ! -e "$dest" ]; then
            mv "$backup" "$dest"
          fi
          exit 1
        fi
        """

        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            try? fileManager.removeItem(at: incomingURL)
            try? fileManager.removeItem(at: helperDirectory)
            throw GPULanternUpdateError.installerLaunchFailed(error.localizedDescription)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            scriptURL.path,
            String(processIdentifier),
            destination.path,
            incomingURL.path,
            backupURL.path,
            logURL.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? fileManager.removeItem(at: incomingURL)
            try? fileManager.removeItem(at: helperDirectory)
            throw GPULanternUpdateError.installerLaunchFailed(error.localizedDescription)
        }
    }

    // MARK: - Download

    private func download(
        url: URL,
        progress: @escaping @Sendable (Double?) -> Void
    ) async throws -> Data {
        guard GPULanternUpdateURLPolicy.isAllowed(url) else {
            throw GPULanternUpdateError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("GPULantern/\((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0")", forHTTPHeaderField: "User-Agent")

        if let downloader {
            let (data, response) = try await downloader(request, progress)
            guard let http = response as? HTTPURLResponse else {
                throw GPULanternUpdateError.downloadFailed("Invalid server response.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw GPULanternUpdateError.httpStatus(http.statusCode)
            }
            progress(1.0)
            return data
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let delegate = GPULanternUpdateDownloadDelegate(progress: progress)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await delegate.start(session: session, request: request)
    }

    // MARK: - Extraction & validation

    private func makeWorkDirectory() -> URL {
        let base = temporaryRoot ?? fileManager.temporaryDirectory
        let directory = base.appendingPathComponent("GPULanternUpdate-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func findAppBundle(in directory: URL) throws -> URL {
        let entries = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if let app = entries.first(where: { $0.pathExtension == "app" }) {
            return app
        }
        for entry in entries {
            let nested = (try? fileManager.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
            if let app = nested.first(where: { $0.pathExtension == "app" }) {
                return app
            }
        }
        throw GPULanternUpdateError.appBundleMissing
    }

    private func extractAppFromDMG(assetURL: URL, workDirectory: URL) throws -> URL {
        let mountPoint = workDirectory.appendingPathComponent("mounted", isDirectory: true)
        try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try runProcess("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path, assetURL.path])
        defer {
            _ = try? runProcess("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
        }
        let mountedApp = try findAppBundle(in: mountPoint)
        let stagingDirectory = workDirectory.appendingPathComponent("staged", isDirectory: true)
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let stagedApp = stagingDirectory.appendingPathComponent(mountedApp.lastPathComponent)
        try runProcess("/usr/bin/ditto", [mountedApp.path, stagedApp.path])
        return stagedApp
    }

    private func validateAppBundle(_ appURL: URL, release: GPULanternReleaseInfo) throws {
        guard appURL.pathExtension == "app", let bundle = Bundle(url: appURL) else {
            throw GPULanternUpdateError.appBundleMissing
        }
        let actualIdentifier = bundle.bundleIdentifier
        guard actualIdentifier == expectedBundleIdentifier else {
            throw GPULanternUpdateError.wrongBundleIdentifier(
                expected: expectedBundleIdentifier,
                actual: actualIdentifier
            )
        }
        let actualVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard actualVersion == release.version.description else {
            throw GPULanternUpdateError.wrongVersion(
                expected: release.version.description,
                actual: actualVersion
            )
        }
        let executableName = (bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String) ?? "GPULantern"
        let executableURL = appURL.appendingPathComponent("Contents/MacOS/\(executableName)")
        guard fileManager.isExecutableFile(atPath: executableURL.path) else {
            throw GPULanternUpdateError.appBundleMissing
        }
        let architectures = try runProcessOutput("/usr/bin/lipo", ["-archs", executableURL.path])
        let archList = architectures.split(whereSeparator: \.isWhitespace).map(String.init)
        guard archList.contains(where: { $0 == "arm64" || $0.hasPrefix("arm64e") }) else {
            throw GPULanternUpdateError.unsupportedArchitecture(architectures.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            throw GPULanternUpdateError.invalidCodeSignature
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil) == errSecSuccess else {
            throw GPULanternUpdateError.invalidCodeSignature
        }
    }

    // MARK: - Process helpers

    private func runProcess(_ executable: String, _ arguments: [String]) throws {
        _ = try runProcessOutput(executable, arguments)
    }

    private func runProcessOutput(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        do {
            try process.run()
        } catch {
            throw GPULanternUpdateError.extractionFailed(error.localizedDescription)
        }
        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: outputData, encoding: .utf8) ?? ""
        let errorOutput = String(data: errorData, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            let message = errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GPULanternUpdateError.extractionFailed(message.isEmpty ? fallback : message)
        }
        return output
    }
}

private final class GPULanternUpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let progress: @Sendable (Double?) -> Void
    private var continuation: CheckedContinuation<Data, Error>?

    init(progress: @escaping @Sendable (Double?) -> Void) {
        self.progress = progress
    }

    func start(session: URLSession, request: URLRequest) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            progress(nil)
            return
        }
        progress(min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let http = downloadTask.response as? HTTPURLResponse else {
            finish(.failure(GPULanternUpdateError.downloadFailed("Invalid server response.")))
            return
        }
        guard (200..<300).contains(http.statusCode) else {
            finish(.failure(GPULanternUpdateError.httpStatus(http.statusCode)))
            return
        }
        do {
            let data = try Data(contentsOf: location)
            finish(.success(data))
        } catch {
            finish(.failure(GPULanternUpdateError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(GPULanternUpdateError.downloadFailed(error.localizedDescription)))
        } else {
            finish(.failure(GPULanternUpdateError.downloadFailed("Download ended without data.")))
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
