import Foundation
import Observation
import ServiceManagement

@Observable
@MainActor
public final class AppSettings {
    private enum Keys {
        static let customDirectoryPath = "catchbar.customDirectoryPath"
        static let maxDisplayCount = "catchbar.maxDisplayCount"
        static let hoverOpenDelayMs = "catchbar.hoverOpenDelayMs"
        static let autoPeekOnNewScreenshot = "catchbar.autoPeekOnNewScreenshot"
        static let isWatchingPaused = "catchbar.isWatchingPaused"
    }

    private let defaults: UserDefaults

    /// Optional user-selected watch directory path. `nil` uses system `com.apple.screencapture` location.
    public var customDirectoryPath: String? {
        didSet {
            if let path = customDirectoryPath, !path.isEmpty {
                defaults.set(path, forKey: Keys.customDirectoryPath)
            } else {
                defaults.removeObject(forKey: Keys.customDirectoryPath)
            }
            onWatchDirectoryChanged?(effectiveWatchDirectory)
        }
    }

    /// Maximum number of recent screenshots kept in the Dynamic Island strip.
    public var maxDisplayCount: Int {
        didSet {
            let clamped = min(max(maxDisplayCount, 5), 30)
            if clamped != maxDisplayCount {
                maxDisplayCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.maxDisplayCount)
            onMaxDisplayCountChanged?(clamped)
        }
    }

    /// Anti-accidental hover dwell duration in milliseconds before expanding (default 135ms).
    public var hoverOpenDelayMs: Double {
        didSet {
            let clamped = min(max(hoverOpenDelayMs, 50), 400)
            if clamped != hoverOpenDelayMs {
                hoverOpenDelayMs = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.hoverOpenDelayMs)
        }
    }

    /// Delay before collapsing after pointer leaves the expanded island.
    public let hoverCloseDelayMs: Double = 250

    /// Automatically peek the island for ~2s when a new screenshot lands.
    public var autoPeekOnNewScreenshot: Bool {
        didSet {
            defaults.set(autoPeekOnNewScreenshot, forKey: Keys.autoPeekOnNewScreenshot)
        }
    }

    /// Pause/resume screenshot directory watching.
    public var isWatchingPaused: Bool {
        didSet {
            defaults.set(isWatchingPaused, forKey: Keys.isWatchingPaused)
            onWatchingPausedChanged?(isWatchingPaused)
        }
    }

    /// Launch at login state backed by `SMAppService.mainApp`.
    public var launchAtLogin: Bool = false

    /// Non-fatal status message for launch-at-login registration failures (e.g. running unbundled CLI binary).
    public var launchAtLoginErrorMessage: String?

    public var onWatchDirectoryChanged: (@MainActor (URL) -> Void)?
    public var onMaxDisplayCountChanged: (@MainActor (Int) -> Void)?
    public var onWatchingPausedChanged: (@MainActor (Bool) -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.customDirectoryPath = defaults.string(forKey: Keys.customDirectoryPath)

        let storedMax = defaults.object(forKey: Keys.maxDisplayCount) as? Int
        self.maxDisplayCount = min(max(storedMax ?? 15, 5), 30)

        let storedDelay = defaults.object(forKey: Keys.hoverOpenDelayMs) as? Double
        self.hoverOpenDelayMs = min(max(storedDelay ?? 135, 50), 400)

        if defaults.object(forKey: Keys.autoPeekOnNewScreenshot) != nil {
            self.autoPeekOnNewScreenshot = defaults.bool(forKey: Keys.autoPeekOnNewScreenshot)
        } else {
            self.autoPeekOnNewScreenshot = true
        }

        self.isWatchingPaused = defaults.bool(forKey: Keys.isWatchingPaused)
        self.launchAtLogin = Self.currentLaunchAtLoginStatus()
    }

    /// Active watch directory: custom directory if set and valid, otherwise macOS default screenshot directory.
    public var effectiveWatchDirectory: URL {
        if let custom = customDirectoryPath, !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return url.standardizedFileURL
            }
        }
        return Self.resolveSystemScreenshotDirectory()
    }

    /// Display-friendly path with `~` abbreviation.
    public var effectiveWatchDirectoryDisplayPath: String {
        (effectiveWatchDirectory.path as NSString).abbreviatingWithTildeInPath
    }

    /// Reads `com.apple.screencapture` `location` preference, falling back to `~/Desktop`.
    public nonisolated static func resolveSystemScreenshotDirectory() -> URL {
        if let rawLocation = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !rawLocation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (rawLocation as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return url.standardizedFileURL
            }
        }

        let desktop = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)
        return desktop.standardizedFileURL
    }

    public func resetToSystemDirectory() {
        customDirectoryPath = nil
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginErrorMessage = nil
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else {
                if service.status == .enabled {
                    try service.unregister()
                }
            }
            launchAtLogin = Self.currentLaunchAtLoginStatus()
        } catch {
            launchAtLogin = Self.currentLaunchAtLoginStatus()
            launchAtLoginErrorMessage = "开机自启需要在 Catchbar.app 打包后启用：\(error.localizedDescription)"
        }
    }

    public func refreshLaunchAtLoginStatus() {
        launchAtLogin = Self.currentLaunchAtLoginStatus()
    }

    private static func currentLaunchAtLoginStatus() -> Bool {
        SMAppService.mainApp.status == .enabled
    }
}
