import Dispatch
import Foundation
import ImageIO

/// Events emitted by `ScreenshotWatcher`.
public enum ScreenshotWatchEvent: Sendable, Equatable {
    /// Initial snapshot of recent screenshots already present in the directory when watching starts.
    case initialSnapshot([ScreenshotItem])
    /// A brand-new screenshot finished writing and passed ImageIO completeness verification.
    case added(ScreenshotItem)
    /// A previously tracked screenshot file was removed/moved out of the watched directory.
    case removed(URL)
}

/// Zero-polling, event-driven directory watcher backed by `DispatchSource.makeFileSystemObjectSource`.
/// Handles macOS atomic screenshot writes (hidden temp file -> rename) and verifies file write
/// completion via ImageIO header status before emitting `.added`.
public final class ScreenshotWatcher: Sendable {
    private let core: WatcherCore

    public init(directory: URL, initialLimit: Int = 15) {
        self.core = WatcherCore(directory: directory, initialLimit: initialLimit)
    }

    /// Starts observing the directory and returns an `AsyncStream` of watch events.
    public func events() -> AsyncStream<ScreenshotWatchEvent> {
        core.startStream()
    }

    /// Stops watching, cancels the `DispatchSource`, closes the directory descriptor, and finishes the stream.
    public func stop() {
        core.stop()
    }

    deinit {
        core.stop()
    }
}

/// Internal queue-confined state machine. Every mutable property is accessed strictly on `queue`.
private final class WatcherCore: @unchecked Sendable {
    private let directory: URL
    private let initialLimit: Int
    private let queue = DispatchQueue(label: "com.catchbar.screenshot-watcher", qos: .utility)

    private var source: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1
    private var knownFiles: Set<String> = []
    private var pendingVerifications: Set<String> = []
    private var pendingRescanWorkItem: DispatchWorkItem?
    private var continuation: AsyncStream<ScreenshotWatchEvent>.Continuation?
    private var isStopped = false

    init(directory: URL, initialLimit: Int) {
        self.directory = directory.standardizedFileURL
        self.initialLimit = max(1, initialLimit)
    }

    func startStream() -> AsyncStream<ScreenshotWatchEvent> {
        AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.stop()
            }

            self.queue.async { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                self.stopLocked()
                self.isStopped = false
                self.continuation = continuation
                self.performInitialScanLocked()
                self.openDirectorySourceLocked()
            }
        }
    }

    func stop() {
        // Capture `self` strongly here so `stopLocked()` always executes to cancel the
        // `DispatchSource` and close `fileDescriptor` even when triggered from `ScreenshotWatcher.deinit`.
        queue.async {
            self.stopLocked()
        }
    }

    private func stopLocked() {
        isStopped = true
        pendingRescanWorkItem?.cancel()
        pendingRescanWorkItem = nil
        pendingVerifications.removeAll()

        if let existingSource = source {
            existingSource.cancel()
            source = nil
        } else if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }

        continuation?.finish()
        continuation = nil
    }

    private func performInitialScanLocked() {
        let urls = listSupportedImageURLsLocked()
        knownFiles = Set(urls.map { $0.standardizedFileURL.path })

        let items = urls
            .compactMap { ScreenshotItem.make(from: $0) }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(initialLimit)

        continuation?.yield(.initialSnapshot(Array(items)))
    }

    private func openDirectorySourceLocked() {
        guard !isStopped else { return }

        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let eventMask: DispatchSource.FileSystemEvent = [
            .write,
            .extend,
            .rename,
            .attrib,
            .link,
            .delete,
            .revoke
        ]

        let fsSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: eventMask,
            queue: queue
        )

        fsSource.setEventHandler { [weak self] in
            guard let self, !self.isStopped, let activeSource = self.source else { return }
            let flags = activeSource.data
            if flags.contains(.delete) || flags.contains(.revoke) || flags.contains(.rename) {
                self.handleDirectoryReplacedLocked()
            } else {
                self.scheduleCoalescedDiffLocked()
            }
        }

        fsSource.setCancelHandler { [weak self] in
            // Close the exact descriptor associated with this DispatchSource.
            close(fd)
            if let self, self.fileDescriptor == fd {
                self.fileDescriptor = -1
            }
        }

        source = fsSource
        fsSource.resume()
    }

    /// Re-attaches if the watched directory itself was renamed/recreated.
    private func handleDirectoryReplacedLocked() {
        if let existing = source {
            existing.cancel()
            source = nil
        }
        queue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
            guard let self, !self.isStopped else { return }
            self.openDirectorySourceLocked()
            self.diffDirectoryLocked()
        }
    }

    /// Coalesces bursts of filesystem events (e.g. macOS creating temp file + writing + renaming).
    private func scheduleCoalescedDiffLocked() {
        pendingRescanWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            self.diffDirectoryLocked()
        }
        pendingRescanWorkItem = work
        queue.asyncAfter(deadline: .now() + .milliseconds(50), execute: work)
    }

    private func diffDirectoryLocked() {
        let currentURLs = listSupportedImageURLsLocked()
        let currentPaths = Set(currentURLs.map { $0.standardizedFileURL.path })

        // Detect deleted or trashed files.
        let removedPaths = knownFiles.subtracting(currentPaths)
        for path in removedPaths {
            knownFiles.remove(path)
            pendingVerifications.remove(path)
            continuation?.yield(.removed(URL(fileURLWithPath: path)))
        }

        // Detect newly appeared candidate screenshot files.
        let addedPaths = currentPaths.subtracting(knownFiles)
        for path in addedPaths where !pendingVerifications.contains(path) {
            pendingVerifications.insert(path)
            verifyCandidateLocked(
                url: URL(fileURLWithPath: path),
                previousSize: nil,
                attempt: 0
            )
        }
    }

    /// Event-triggered bounded stability + ImageIO completeness check (never a polling loop).
    /// Ensures half-written files are never read or emitted.
    private func verifyCandidateLocked(url: URL, previousSize: Int64?, attempt: Int) {
        guard !isStopped else { return }
        let path = url.standardizedFileURL.path

        guard FileManager.default.fileExists(atPath: path) else {
            pendingVerifications.remove(path)
            return
        }

        let currentSize = readFileSize(at: url)

        // Require non-zero size that has stabilized across consecutive checks AND complete ImageIO header.
        if let size = currentSize,
           size > 0,
           previousSize == size,
           let item = ScreenshotItem.make(from: url) {
            pendingVerifications.remove(path)
            knownFiles.insert(path)
            continuation?.yield(.added(item))
            return
        }

        let maxAttempts = 12
        guard attempt < maxAttempts else {
            // Final attempt: if valid ImageIO image even if size changed earlier, accept it; otherwise drop.
            pendingVerifications.remove(path)
            if let item = ScreenshotItem.make(from: url) {
                knownFiles.insert(path)
                continuation?.yield(.added(item))
            }
            return
        }

        // Fast short backoff for newly detected files (~55ms -> ~150ms) so screenshots appear almost instantly
        // while guaranteeing write completion for multi-megabyte Retina captures.
        let delayMs = attempt < 4 ? 55 : 120
        queue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) { [weak self] in
            guard let self, !self.isStopped else { return }
            self.verifyCandidateLocked(url: url, previousSize: currentSize, attempt: attempt + 1)
        }
    }

    private func readFileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }

    private func listSupportedImageURLsLocked() -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else {
            return []
        }

        return entries.filter { ScreenshotItem.isSupportedImageURL($0) }
    }
}
