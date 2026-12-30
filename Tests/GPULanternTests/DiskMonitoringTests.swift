import Foundation
import Testing
@testable import GPULantern

@MainActor
@Test func syntheticDemoDisksExposeCurrentUserOwnershipAndSettingToggle() throws {
    let suite = "com.jqbuilds.GPULantern.disks.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = NVBeaconStore(userDefaults: defaults, isOfflineDemo: true)
    SyntheticDemoCluster.populate(store: store, width: 372, gpuCount: 4, appearance: .dark, material: .liquidGlass)
    let snapshot = try #require(store.serverStates.first?.snapshot)
    #expect(snapshot.disks.count == 2)

    let mine = try #require(snapshot.disks.first { $0.mountPoint == "/data/trainer" })
    let system = try #require(snapshot.disks.first { $0.mountPoint == "/" })
    #expect(store.isCurrentUserDisk(mine, on: "synth-alpha"))
    #expect(!store.isCurrentUserDisk(system, on: "synth-alpha"))
    #expect(mine.usagePercent == 70)
    #expect(mine.capacitySummary.contains("TiB"))
    #expect(mine.availableSummary == "1.1 TiB")
    #expect(mine.usedSummary == "2.5 TiB")
    #expect(DiskReading.capacityText(kibibytes: 1_048_576) == "1.0 GiB")
    #expect(DiskReading.capacityText(kibibytes: 1_073_741_824) == "1.0 TiB")
    #expect(DiskReading.capacityText(kibibytes: 524_288) == "512.0 MiB")
    #expect(DiskReading.capacityText(kibibytes: 1024) == "1.0 MiB")
    #expect(DiskReading.capacityText(kibibytes: 0) == "0 MiB")

    // A disk containing the SSH user's home directory is marked even if its
    // mount point directory itself is root-owned.
    let rootOwnedHomeDisk = DiskReading(
        device: "/dev/sdc1",
        fileSystemType: "ext4",
        mountPoint: "/home",
        totalKiB: 1000,
        usedKiB: 250,
        availableKiB: 750,
        owner: "root",
        ownerUID: 0,
        containsHomeDirectory: true
    )
    #expect(store.isCurrentUserDisk(rootOwnedHomeDisk, on: "synth-alpha"))

    var edited = store.settings
    edited.highlightsMyDisks = false
    store.applySettings(edited)
    #expect(!store.isCurrentUserDisk(mine, on: "synth-alpha"))
    #expect(!store.isCurrentUserDisk(rootOwnedHomeDisk, on: "synth-alpha"))
}

@Test @MainActor func otherDisksExpansionPersistsPerServerAndClearsWhenServerRemoved() throws {
    let suite = "com.jqbuilds.GPULantern.disks.expand.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let servers = [
        ServerConfig(id: "one", name: "One", sshTarget: "one.example.invalid", isEnabled: false),
        ServerConfig(id: "two", name: "Two", sshTarget: "two.example.invalid", isEnabled: false),
    ]
    let settings = AppSettings(servers: servers).normalized()
    defaults.set(try JSONEncoder().encode(settings), forKey: NVBeaconStore.settingsDefaultsKey)
    let store = NVBeaconStore(userDefaults: defaults)
    #expect(!store.isOtherDisksExpanded(for: "one"))
    #expect(!store.isOtherDisksExpanded(for: "two"))

    store.setOtherDisksExpanded(true, for: "one")
    #expect(store.isOtherDisksExpanded(for: "one"))
    #expect(!store.isOtherDisksExpanded(for: "two"))
    let relaunched = NVBeaconStore(userDefaults: defaults)
    #expect(relaunched.isOtherDisksExpanded(for: "one"))
    #expect(!relaunched.isOtherDisksExpanded(for: "two"))

    var edited = relaunched.settings
    edited.servers.removeAll { $0.id == "one" }
    relaunched.applySettings(edited)
    #expect(defaults.stringArray(forKey: NVBeaconStore.expandedOtherDisksDefaultsKey) == [])
    #expect(!relaunched.isOtherDisksExpanded(for: "one"))
}

@Test func diskSettingsDefaultOnAndParticipateInPollingConfiguration() throws {
    let legacy = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(legacy.collectsHostDisk)
    #expect(legacy.highlightsMyDisks)
    #expect(legacy.hostMetricsOptions == HostMetricsOptions())

    let original = AppSettings(servers: [ServerConfig(id: "one", sshTarget: "one.example.invalid")]).normalized()
    var noDisk = original
    noDisk.collectsHostDisk = false
    #expect(PollingConfiguration(original) != PollingConfiguration(noDisk.normalized()))
    #expect(noDisk.hostMetricsOptions.disk == false)

    var noHighlight = original
    noHighlight.highlightsMyDisks = false
    #expect(PollingConfiguration(original) != PollingConfiguration(noHighlight.normalized()))
}
