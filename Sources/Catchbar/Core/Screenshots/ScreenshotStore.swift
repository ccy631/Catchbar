import AppKit
import CoreGraphics
import Foundation
import Observation

/// Central `@MainActor` store managing recent screenshots, downsampled thumbnail loading,
/// new-screenshot auto-peek coordination, and file/clipboard actions.
@Observable
@MainActor
public final class ScreenshotStore {
    public private(set) var items: [ScreenshotItem] = []
    public private(set) var thumbnails: [String: CGImage] = [:]
    public private(set) var peekingItem: ScreenshotItem?
    public private(set) var copiedItemID: String?
    public private(set) var lastActionError: String?

    public let settings: AppSettings
    public let thumbnailGenerator: ThumbnailGenerator

    /// Callback triggered when a new screenshot should briefly peek the Dynamic Island.
    public var onRequestPeek: (@MainActor () -> Void)?
    /// Callback triggered when the auto-peek duration ends and should collapse (if still peeking).
    public var onRequestEndPeek: (@MainActor () -> Void)?
    /// Callback triggered when the user requests previewing a screenshot.
    public var onRequestPreview: (@MainActor (ScreenshotItem) -> Void)?

    private var watcher: ScreenshotWatcher?
    private var watcherTask: Task<Void, Never>?
    private var peekDismissTask: Task<Void, Never>?
    private var copiedFeedbackTask: Task<Void, Never>?
    private var thumbnailLoadTasks: [String: Task<Void, Never>] = [:]

    public static let cardThumbnailMaxPixelSize = 360
    public static let peekThumbnailMaxPixelSize = 180

    public init(
        settings: AppSettings,
        thumbnailGenerator: ThumbnailGenerator = ThumbnailGenerator()
    ) {
        self.settings = settings
        self.thumbnailGenerator = thumbnailGenerator
    }

    /// Starts observing the effective screenshot directory unless watching is paused.
    public func startWatching() {
        stopWatching()
        guard !settings.isWatchingPaused else { return }

        let directory = settings.effectiveWatchDirectory
        let limit = settings.maxDisplayCount
        let newWatcher = ScreenshotWatcher(directory: directory, initialLimit: limit)
        self.watcher = newWatcher

        let stream = newWatcher.events()
        watcherTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { break }
                self.handleWatchEvent(event)
            }
        }
    }

    public func stopWatching() {
        watcherTask?.cancel()
        watcherTask = nil
        watcher?.stop()
        watcher = nil
    }

    public func handleWatchingPausedChanged(_ paused: Bool) {
        if paused {
            stopWatching()
        } else {
            startWatching()
        }
    }

    public func handleWatchDirectoryChanged(_ directory: URL) {
        clearPanelList()
        if !settings.isWatchingPaused {
            startWatching()
        }
    }

    public func handleMaxDisplayCountChanged(_ newLimit: Int) {
        trimItemsToLimit(newLimit)
    }

    // MARK: - Thumbnail Management

    public func thumbnail(for item: ScreenshotItem) -> CGImage? {
        thumbnails[item.id]
    }

    public func requestThumbnailIfNeeded(
        for item: ScreenshotItem,
        maxPixelSize: Int = ScreenshotStore.cardThumbnailMaxPixelSize
    ) {
        guard thumbnails[item.id] == nil, thumbnailLoadTasks[item.id] == nil else {
            return
        }

        let itemID = item.id
        let itemURL = item.url
        let generator = thumbnailGenerator

        thumbnailLoadTasks[itemID] = Task { @MainActor [weak self] in
            let image = await generator.thumbnail(for: itemURL, maxPixelSize: maxPixelSize)
            guard let self, !Task.isCancelled else { return }
            self.thumbnailLoadTasks.removeValue(forKey: itemID)
            if let image, self.items.contains(where: { $0.id == itemID }) {
                self.thumbnails[itemID] = image
            }
        }
    }

    /// Releases invisible thumbnail references when the Dynamic Island collapses to keep idle RAM low.
    public func handleIslandCollapsed() {
        peekDismissTask?.cancel()
        peekDismissTask = nil
        peekingItem = nil

        // Cancel in-flight UI thumbnail requests for collapsed view.
        for task in thumbnailLoadTasks.values {
            task.cancel()
        }
        thumbnailLoadTasks.removeAll()

        // Keep at most the 3 newest items warm for instant re-open, prune everything else.
        let retainedIDs = Set(items.prefix(3).map(\.id))
        thumbnails = thumbnails.filter { retainedIDs.contains($0.key) }

        let generator = thumbnailGenerator
        Task {
            await generator.prune(retainingPaths: retainedIDs)
        }
    }

    /// Cancels auto-peek dismissal when the user moves the cursor into the peeking island to expand it.
    public func cancelPeekDismissTimer() {
        peekDismissTask?.cancel()
        peekDismissTask = nil
    }

    // MARK: - User Actions

    /// Copies both the file reference URL and image data to `NSPasteboard.general`.
    public func copyToClipboard(_ item: ScreenshotItem) {
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            removeItemFromList(url: item.url)
            return
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(item.url.absoluteString, forType: .fileURL)

        // Write raw PNG/TIFF image data directly from disk inside an autoreleasepool
        // so transient image buffers are released immediately instead of lingering in RAM.
        autoreleasepool {
            if let rawData = try? Data(contentsOf: item.url, options: .mappedIfSafe) {
                let ext = item.url.pathExtension.lowercased()
                if ext == "png" {
                    pasteboardItem.setData(rawData, forType: .png)
                } else if ext == "tiff" || ext == "tif" {
                    pasteboardItem.setData(rawData, forType: .tiff)
                } else if let image = NSImage(data: rawData), let tiff = image.tiffRepresentation {
                    pasteboardItem.setData(tiff, forType: .tiff)
                }
            }
        }

        pasteboard.writeObjects([pasteboardItem])

        copiedItemID = item.id
        copiedFeedbackTask?.cancel()
        copiedFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, !Task.isCancelled else { return }
            if self.copiedItemID == item.id {
                self.copiedItemID = nil
            }
        }
    }

    public func preview(_ item: ScreenshotItem) {
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            removeItemFromList(url: item.url)
            return
        }
        onRequestPreview?(item)
    }

    public func revealInFinder(_ item: ScreenshotItem) {
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            removeItemFromList(url: item.url)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    public func moveToTrash(_ item: ScreenshotItem) {
        do {
            try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            removeItemFromList(url: item.url)
        } catch {
            lastActionError = "移到废纸篓失败：\(error.localizedDescription)"
        }
    }

    /// Trashes the original after a successful external drop. Delayed so the receiving app can finish reading the file.
    public func trashAfterSuccessfulDrag(_ item: ScreenshotItem) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self else { return }
            if FileManager.default.fileExists(atPath: item.url.path) {
                self.moveToTrash(item)
            } else {
                self.removeItemFromList(url: item.url)
            }
        }
    }

    /// Clears only the Dynamic Island display list; original screenshot files on disk are untouched.
    public func clearPanelList() {
        for task in thumbnailLoadTasks.values {
            task.cancel()
        }
        thumbnailLoadTasks.removeAll()
        items.removeAll()
        thumbnails.removeAll()
        peekingItem = nil
        copiedItemID = nil

        let generator = thumbnailGenerator
        Task {
            await generator.clearAll()
        }
    }

    // MARK: - Private Event Handling

    private func handleWatchEvent(_ event: ScreenshotWatchEvent) {
        switch event {
        case .initialSnapshot(let initialItems):
            let capped = Array(initialItems.prefix(settings.maxDisplayCount))
            items = capped

        case .added(let newItem):
            items.removeAll { $0.id == newItem.id }
            items.insert(newItem, at: 0)
            trimItemsToLimit(settings.maxDisplayCount)

            if settings.autoPeekOnNewScreenshot {
                triggerAutoPeek(for: newItem)
            }

        case .removed(let removedURL):
            removeItemFromList(url: removedURL)
        }
    }

    private func triggerAutoPeek(for item: ScreenshotItem) {
        peekingItem = item
        requestThumbnailIfNeeded(for: item, maxPixelSize: Self.cardThumbnailMaxPixelSize)
        onRequestPeek?()

        peekDismissTask?.cancel()
        peekDismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(2.1))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.peekDismissTask = nil
            self.onRequestEndPeek?()
        }
    }

    private func removeItemFromList(url: URL) {
        let key = url.standardizedFileURL.path
        items.removeAll { $0.id == key }
        thumbnails.removeValue(forKey: key)
        thumbnailLoadTasks[key]?.cancel()
        thumbnailLoadTasks.removeValue(forKey: key)
        if peekingItem?.id == key {
            peekingItem = nil
        }

        let generator = thumbnailGenerator
        Task {
            await generator.evict(for: url)
        }
    }

    private func trimItemsToLimit(_ limit: Int) {
        guard items.count > limit else { return }
        let removed = items.suffix(from: limit)
        items = Array(items.prefix(limit))

        let generator = thumbnailGenerator
        for item in removed {
            thumbnails.removeValue(forKey: item.id)
            thumbnailLoadTasks[item.id]?.cancel()
            thumbnailLoadTasks.removeValue(forKey: item.id)
            let url = item.url
            Task {
                await generator.evict(for: url)
            }
        }
    }
}
