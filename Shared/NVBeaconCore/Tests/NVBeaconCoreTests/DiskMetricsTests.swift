import Foundation
import Testing
@testable import NVBeaconCore

@Test func diskSectionParsesMountedFilesystemsFiltersPseudoTypesAndReadsOwnership() {
    let output = """
    __NVBEACON_DISK_SECTION__
    /dev/nvme0n1p1\text4\t960000000\t412000000\t548000000\troot\t0\t0\t/
    /dev/nvme1n1\txfs\t3800000000\t2660000000\t1140000000\ttrainer\t1001\t1\t/data/trainer
    tmpfs\ttmpfs\t1000\t0\t1000\troot\t0\t0\t/run
    devtmpfs\tdevtmpfs\t1000\t0\t1000\troot\t0\t0\t/dev
    /dev/sdb1\text4\t100\t50\t50\troot\t0\t0\t/mnt/with space
    /dev/bad\text4\tnotanumber\t1\t1\troot\t0\t0\t/bad
    /dev/dup\text4\t100\t20\t80\troot\t0\t0\t/
    """
    let disks = MetricsParser.parseDisks(output)
    #expect(disks.count == 3)
    #expect(disks[0].mountPoint == "/")
    #expect(disks[0].device == "/dev/nvme0n1p1")
    #expect(disks[0].fileSystemType == "ext4")
    #expect(disks[0].usagePercent == 43)
    #expect(disks[0].owner == "root")
    #expect(disks[0].ownerUID == 0)
    #expect(!disks[0].containsHomeDirectory)

    let trainer = disks.first { $0.mountPoint == "/data/trainer" }
    #expect(trainer?.owner == "trainer")
    #expect(trainer?.ownerUID == 1001)
    #expect(trainer?.containsHomeDirectory == true)
    #expect(trainer?.usagePercent == 70)

    let spaced = disks.first { $0.mountPoint == "/mnt/with space" }
    #expect(spaced?.usagePercent == 50)
    #expect(MetricsParser.parseDisks("").isEmpty)
    #expect(MetricsParser.parseDisks("__NVBEACON_DISK_SECTION__\nmalformed").isEmpty)
}

@Test func hostSummaryIncludesDiskSectionOnceForDefaultScriptAndAppendsItForCustomScripts() {
    let diskOnly = HostMetricsOptions(cpu: false, memory: false, network: false, disk: true)
    let defaultSummary = RemoteMetricCommands.summary(
        summaryCommand: "printf '0, Fixture GPU, GPU-fixture, 20, 100, 1000, 40\\n'",
        hostMetrics: diskOnly
    )
    #expect(defaultSummary.contains("NVBEACON_COLLECT_DISK=1"))
    #expect(defaultSummary.components(separatedBy: RemoteMetricCommands.diskSectionSeparator).count == 2)
    #expect(defaultSummary.contains("df -PTk"))

    let customSummary = RemoteMetricCommands.summary(
        summaryCommand: "printf '0, Fixture GPU, GPU-fixture, 20, 100, 1000, 40\\n'",
        hostMetrics: diskOnly,
        hostCommand: "echo custom-host-script"
    )
    #expect(customSummary.contains(RemoteMetricCommands.diskSectionSeparator))
    #expect(customSummary.contains("df -PTk"))
    #expect(!customSummary.contains("NVBEACON_COLLECT_DISK=1"))

    let disabledSummary = RemoteMetricCommands.summary(
        summaryCommand: "printf '0, Fixture GPU, GPU-fixture, 20, 100, 1000, 40\\n'",
        hostMetrics: .none
    )
    #expect(!disabledSummary.contains(RemoteMetricCommands.diskSectionSeparator))
    #expect(!disabledSummary.contains("df -PTk"))
}

@Test(.requiresPOSIXShell) func diskSampleCommandRunsAgainstStubDfAndStatAndParsesOwnership() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nvbeacon-disk-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    let df = root.appendingPathComponent("df")
    try """
    #!/bin/sh
    cat <<'OUT'
    Filesystem Type 1K-blocks Used Available Capacity Mounted on
    /dev/nvme0n1p1 ext4 1000 400 600 40% /
    /dev/nvme1n1 xfs 2000 1500 500 75% /data/trainer
    tmpfs tmpfs 100 0 100 0% /run
    OUT
    """.write(to: df, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: df.path)

    let stat = root.appendingPathComponent("stat")
    try """
    #!/bin/sh
    case "$2:$3" in
      %U:/data/trainer) echo trainer ;;
      %u:/data/trainer) echo 1001 ;;
      %U:*) echo root ;;
      %u:*) echo 0 ;;
    esac
    """.write(to: stat, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stat.path)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", RemoteMetricCommands.diskSampleCommand]
    process.environment = ["PATH": root.path + ":/usr/bin:/bin", "HOME": "/data/trainer/work"]
    let stdout = Pipe()
    process.standardOutput = stdout
    process.standardError = Pipe()
    try process.run()
    let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)

    let disks = MetricsParser.parseDisks("__NVBEACON_DISK_SECTION__\n" + output)
    #expect(disks.count == 2)
    #expect(disks.map(\.mountPoint) == ["/", "/data/trainer"])
    #expect(disks[0].owner == "root")
    #expect(disks[0].ownerUID == 0)
    #expect(!disks[0].containsHomeDirectory)
    #expect(disks[1].owner == "trainer")
    #expect(disks[1].ownerUID == 1001)
    #expect(disks[1].containsHomeDirectory)
    #expect(disks[1].usagePercent == 75)
}

@Test func snapshotPreservesDisksAcrossProcessMetadataUpdates() {
    let disk = DiskReading(
        device: "/dev/nvme1n1",
        fileSystemType: "xfs",
        mountPoint: "/data/trainer",
        totalKiB: 1000,
        usedKiB: 700,
        availableKiB: 300,
        owner: "trainer",
        ownerUID: 1001,
        containsHomeDirectory: true
    )
    let snapshot = GPUSnapshot(takenAt: Date(), gpus: [], disks: [disk])
    let merged = snapshot.mergingResolvedProcessMetadata(from: nil)
    #expect(merged.disks == [disk])
    let updated = snapshot.applyingResolvedProcessMetadata([])
    #expect(updated.disks == [disk])
}
