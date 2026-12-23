import Foundation

struct SavedRemoteDevice: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var alias: String
    var target: String // 9-digit Device ID or IP:Port
    var platform: String // "macOS", "Windows", "Android"
    var isFavorite: Bool
    var lastConnectedAt: Date?

    init(
        id: UUID = UUID(),
        alias: String,
        target: String,
        platform: String = "macOS",
        isFavorite: Bool = false,
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.alias = alias
        self.target = target
        self.platform = platform
        self.isFavorite = isFavorite
        self.lastConnectedAt = lastConnectedAt
    }
}

@MainActor
final class DeviceAddressBook: ObservableObject {
    @Published private(set) var devices: [SavedRemoteDevice] = []
    private let storageURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("XuanSiDesk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("devices.json")
        load()
    }

    func addOrUpdate(alias: String, target: String, platform: String = "macOS") {
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else { return }
        if let idx = devices.firstIndex(where: { $0.target == trimmedTarget }) {
            devices[idx].alias = alias.isEmpty ? devices[idx].alias : alias
            devices[idx].lastConnectedAt = Date()
        } else {
            devices.insert(
                SavedRemoteDevice(
                    alias: alias.isEmpty ? trimmedTarget : alias,
                    target: trimmedTarget,
                    platform: platform,
                    lastConnectedAt: Date()
                ),
                at: 0
            )
        }
        save()
    }

    func toggleFavorite(id: UUID) {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[idx].isFavorite.toggle()
        devices.sort { ($0.isFavorite ? 0 : 1) < ($1.isFavorite ? 0 : 1) }
        save()
    }

    func remove(id: UUID) {
        devices.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([SavedRemoteDevice].self, from: data) else {
            return
        }
        self.devices = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}
