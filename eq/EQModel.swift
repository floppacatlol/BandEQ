import SwiftUI
import Combine
import CoreAudio
import AppKit
import ServiceManagement

struct AppTarget: Identifiable, Hashable {
    let name: String
    let prefixes: [String]
    var id: String { name }
    static let all: [AppTarget] = [
        .init(name: "Safari", prefixes: ["com.apple.Safari", "com.apple.WebKit"]),
        .init(name: "Spotify", prefixes: ["com.spotify.client"]),
        .init(name: "Music", prefixes: ["com.apple.Music"]),
        .init(name: "Chrome", prefixes: ["com.google.Chrome"]),
        .init(name: "Firefox", prefixes: ["org.mozilla.firefox"])
    ]
}

struct EQPreset: Identifiable {
    let name: String
    let preamp: Double
    let gains: [Double]
    var id: String { name }
}

nonisolated struct EQProfile: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var preamp: Double
    var bands: [EQBand]
}

enum AudioPermissionState: Equatable {
    case unknown
    case checking
    case granted
    case needsAttention(String)
}

@MainActor
final class EQModel: ObservableObject {
    static let maxProfiles = 5

    static let defaultBands: [EQBand] = [
        .init(type: .lowShelf, frequency: 80, gain: 0, q: 0.7),
        .init(type: .peak, frequency: 250, gain: 0, q: 1.0),
        .init(type: .peak, frequency: 1000, gain: 0, q: 1.0),
        .init(type: .peak, frequency: 4000, gain: 0, q: 1.0),
        .init(type: .highShelf, frequency: 10000, gain: 0, q: 0.7)
    ]

    static let presets: [EQPreset] = [
        .init(name: "Flat", preamp: 0, gains: [0, 0, 0, 0, 0]),
        .init(name: "Bass boost", preamp: -5, gains: [7, 3, 0, 0, 0]),
        .init(name: "Treble boost", preamp: -4, gains: [0, 0, 0, 3, 6]),
        .init(name: "Vocal", preamp: -3, gains: [-2, -1, 3, 4, 1]),
        .init(name: "Techno", preamp: -6, gains: [8, 1, -2, 2, 4])
    ]

    @Published var bands: [EQBand] { didSet { push(); save() } }
    @Published var preamp: Double { didSet { push(); save() } }
    @Published var targets: Set<String> { didSet { save() } }
    @Published var global: Bool { didSet { save() } }
    @Published var profiles: [EQProfile] { didSet { save() } }
    @Published var running = false
    @Published var error: String?

    @Published var launchAtLogin = false
    @Published var launchAtLoginRequiresApproval = false
    @Published var launchAtLoginError: String?
    @Published var permissionState: AudioPermissionState = .unknown
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") }
    }

    var onOpenSetup: (() -> Void)?

    var canSaveMoreProfiles: Bool { profiles.count < Self.maxProfiles }
    var dsp: EQDSP { engine.dsp }
    var sampleRate: Double { engine.sampleRate }

    private let engine = TapEngine()

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "bands"), let b = try? JSONDecoder().decode([EQBand].self, from: data) {
            bands = b
        } else { bands = Self.defaultBands }
        preamp = d.object(forKey: "preamp") as? Double ?? 0
        targets = Set(d.stringArray(forKey: "targets") ?? ["Spotify", "Safari"])
        global = d.object(forKey: "global") != nil ? d.bool(forKey: "global") : true
        if let data = d.data(forKey: "profiles"),
           let saved = try? JSONDecoder().decode([EQProfile].self, from: data) {
            profiles = Array(saved.prefix(Self.maxProfiles))
        } else {
            profiles = []
        }
        hasCompletedOnboarding = d.bool(forKey: "hasCompletedOnboarding")
        engine.onDefaultOutputChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.restart()
            }
        }
        refreshLaunchAtLoginStatus()
        push()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(bands), forKey: "bands")
        d.set(preamp, forKey: "preamp")
        d.set(Array(targets), forKey: "targets")
        d.set(global, forKey: "global")
        d.set(try? JSONEncoder().encode(profiles), forKey: "profiles")
    }

    private func push() {
        engine.dsp.update(bands: bands, preampDB: preamp, sampleRate: engine.sampleRate)
    }

    // MARK: Presets & Profiles

    func apply(_ p: EQPreset) {
        var b = bands
        for i in 0..<min(b.count, p.gains.count) { b[i].gain = p.gains[i] }
        bands = b
        preamp = p.preamp
    }

    func reset() {
        bands = Self.defaultBands
        preamp = 0
    }

    func saveProfile(named rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? nextDefaultProfileName() : trimmed
        if let idx = profiles.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            profiles[idx].name = name
            profiles[idx].preamp = preamp
            profiles[idx].bands = bands
            return
        }
        guard profiles.count < Self.maxProfiles else { return }
        profiles.append(EQProfile(name: name, preamp: preamp, bands: bands))
    }

    func apply(_ profile: EQProfile) {
        bands = profile.bands
        preamp = profile.preamp
    }

    func overwriteProfile(_ profile: EQProfile) {
        guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[idx].preamp = preamp
        profiles[idx].bands = bands
    }

    func deleteProfile(_ profile: EQProfile) {
        profiles.removeAll { $0.id == profile.id }
    }

    func isActive(_ profile: EQProfile) -> Bool {
        guard abs(preamp - profile.preamp) < 1e-6, bands.count == profile.bands.count else { return false }
        return zip(bands, profile.bands).allSatisfy { a, b in
            a.type == b.type
                && abs(a.frequency - b.frequency) < 1e-6
                && abs(a.gain - b.gain) < 1e-6
                && abs(a.q - b.q) < 1e-6
        }
    }

    private func nextDefaultProfileName() -> String {
        let existing = Set(profiles.map { $0.name.lowercased() })
        for n in 1...Self.maxProfiles {
            let candidate = "Profile \(n)"
            if !existing.contains(candidate.lowercased()) { return candidate }
        }
        return "Profile \(profiles.count + 1)"
    }

    // MARK: Launch at Login

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        launchAtLoginRequiresApproval = (status == .requiresApproval)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = "Move BandEQ to Applications, then try enabling Open at Login again."
        }
        refreshLaunchAtLoginStatus()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: Permissions

    func requestAudioPermission() {
        guard permissionState != .checking else { return }
        permissionState = .checking
        Task.detached(priority: .userInitiated) {
            let result = TapEngine.probeAudioCapturePermission()
            await MainActor.run {
                switch result {
                case .granted:
                    self.permissionState = .granted
                case .failed(let code):
                    self.permissionState = .needsAttention(
                        "Enable BandEQ under System Settings > Privacy & Security > Screen & System Audio Recording (code \(code))."
                    )
                }
            }
        }
    }

    func openAudioPrivacySettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func openSetup() {
        onOpenSetup?()
    }

    // MARK: Audio Engine

    func toggle(_ t: AppTarget) {
        if targets.contains(t.name) { targets.remove(t.name) } else { targets.insert(t.name) }
    }

    func start() {
        error = nil
        do {
            let procs = CA.audioProcesses()
            let prefixes = AppTarget.all.filter { targets.contains($0.name) }.flatMap(\.prefixes)
            let ids = procs.filter { p in
                let bid = p.bundleID.isEmpty
                    ? (NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier ?? "")
                    : p.bundleID
                return prefixes.contains { bid.hasPrefix($0) }
            }.map(\.id)
            try engine.start(processObjects: ids, global: global) { fs in
                self.engine.dsp.update(bands: self.bands, preampDB: self.preamp, sampleRate: fs)
            }
            permissionState = .granted
            running = true
        } catch {
            running = false
            self.error = error.localizedDescription
            if case TapError.tap = error {
                permissionState = .needsAttention(error.localizedDescription)
            }
        }
    }

    func stop() { engine.stop(); running = false }

    func restart() { if running { start() } }

    func response(at f: Double) -> Double {
        let fs = engine.sampleRate
        return bands.reduce(preamp) { $0 + EQDSP.magnitudeDB(EQDSP.coefficients($1, sampleRate: fs), frequency: f, sampleRate: fs) }
    }
}
