import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Catchbar

/// Helper to create a valid PNG file of arbitrary dimensions using CoreGraphics + ImageIO.
private func writeTestPNG(to url: URL, width: Int, height: Int) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw CocoaError(.fileWriteUnknown)
    }

    context.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.85, alpha: 1.0))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    guard let cgImage = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(
              url as CFURL,
              UTType.png.identifier as CFString,
              1,
              nil
          ) else {
        throw CocoaError(.fileWriteUnknown)
    }

    CGImageDestinationAddImage(destination, cgImage, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw CocoaError(.fileWriteUnknown)
    }
}

@Suite("Screenshot Pipeline Tests")
struct ScreenshotPipelineTests {
    @Test("Filters supported screenshot extensions and ignores hidden/temp files")
    func supportedFileFiltering() {
        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/Screen Shot 2026.png")) == true)
        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/截屏.HEIC")) == true)
        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/capture.jpg")) == true)
        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/capture.tiff")) == true)

        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/.Screen Shot 2026.png")) == false)
        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/capture.png.tmp")) == false)
        #expect(ScreenshotItem.isSupportedImageURL(URL(fileURLWithPath: "/tmp/notes.txt")) == false)
    }

    @Test("ThumbnailGenerator downsamples high-res image via ImageIO and manages bounded cache")
    func thumbnailDownsamplingAndCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("catchbar-thumb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let imageURL = tempDir.appendingPathComponent("RetinaCapture.png")
        try writeTestPNG(to: imageURL, width: 1600, height: 1000)

        let generator = ThumbnailGenerator(countLimit: 10, totalCostLimitBytes: 4 * 1024 * 1024)

        // Concurrent requests coalesce cleanly and downsample to <= 200px.
        async let first = generator.thumbnail(for: imageURL, maxPixelSize: 200)
        async let second = generator.thumbnail(for: imageURL, maxPixelSize: 200)
        let (thumb1, thumb2) = await (first, second)

        let image = try #require(thumb1)
        #expect(thumb2 != nil)
        #expect(max(image.width, image.height) <= 200)
        #expect(await generator.isCached(url: imageURL, maxPixelSize: 200) == true)

        // Pruning drops non-retained paths cleanly.
        await generator.prune(retainingPaths: [])
        #expect(await generator.isCached(url: imageURL, maxPixelSize: 200) == false)
    }

    @Test("ScreenshotWatcher detects macOS hidden-temp -> atomic rename screenshot flow and removal")
    func watcherDetectsAtomicScreenshotAndRemoval() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("catchbar-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let watcher = ScreenshotWatcher(directory: tempDir, initialLimit: 10)
        let stream = watcher.events()
        var iterator = stream.makeAsyncIterator()

        // 1. Initial snapshot should be empty.
        let initial = await iterator.next()
        #expect(initial == .initialSnapshot([]))

        // 2. Simulate macOS screencapture: write hidden temp file, then atomically rename to visible PNG.
        let hiddenTempURL = tempDir.appendingPathComponent(".Screen Shot 2026-12-22.png")
        let finalURL = tempDir.appendingPathComponent("Screen Shot 2026-12-22.png")
        try writeTestPNG(to: hiddenTempURL, width: 800, height: 500)
        try await Task.sleep(for: .milliseconds(80))
        try FileManager.default.moveItem(at: hiddenTempURL, to: finalURL)

        let addedEvent = await iterator.next()
        guard case .added(let item) = addedEvent else {
            Issue.record("Expected .added event, got \(String(describing: addedEvent))")
            watcher.stop()
            return
        }
        #expect(item.fileName == "Screen Shot 2026-12-22.png")
        #expect(item.pixelWidth == 800)
        #expect(item.pixelHeight == 500)

        // 3. Delete file and confirm .removed is emitted.
        try FileManager.default.removeItem(at: finalURL)
        let removedEvent = await iterator.next()
        guard case .removed(let removedURL) = removedEvent else {
            Issue.record("Expected .removed event, got \(String(describing: removedEvent))")
            watcher.stop()
            return
        }
        #expect(removedURL.lastPathComponent == "Screen Shot 2026-12-22.png")

        watcher.stop()
    }

    @Test("ScreenshotStore clears panel list without deleting original files and prunes thumbnails on collapse")
    @MainActor
    func storeClearAndCollapseMemoryPruning() async throws {
        let suiteName = "com.catchbar.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("catchbar-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var fileURLs: [URL] = []
        for idx in 1...5 {
            let url = tempDir.appendingPathComponent("Capture-\(idx).png")
            try writeTestPNG(to: url, width: 400, height: 250)
            fileURLs.append(url)
        }

        let settings = AppSettings(defaults: defaults)
        settings.customDirectoryPath = tempDir.path
        settings.maxDisplayCount = 15

        let store = ScreenshotStore(settings: settings)
        store.startWatching()
        defer { store.stopWatching() }

        try await Task.sleep(for: .milliseconds(200))
        #expect(store.items.count == 5)

        for item in store.items {
            store.requestThumbnailIfNeeded(for: item, maxPixelSize: 160)
        }
        try await Task.sleep(for: .milliseconds(250))
        #expect(store.thumbnails.count == 5)

        // Collapsing island must prune thumbnails down to <= 3 retained hot items.
        store.handleIslandCollapsed()
        #expect(store.thumbnails.count <= 3)

        // Clearing panel list must clear memory only and leave all original files intact on disk.
        store.clearPanelList()
        #expect(store.items.isEmpty)
        #expect(store.thumbnails.isEmpty)
        for url in fileURLs {
            #expect(FileManager.default.fileExists(atPath: url.path) == true)
        }
    }

    @Test("New settings default and persist")
    @MainActor
    func newSettingsDefaultsAndPersistence() throws {
        let suite = "com.catchbar.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let s1 = AppSettings(defaults: defaults)
        #expect(s1.deleteAfterDrag == false)
        #expect(s1.hapticFeedbackEnabled == true)

        s1.deleteAfterDrag = true
        s1.hapticFeedbackEnabled = false

        let s2 = AppSettings(defaults: defaults)
        #expect(s2.deleteAfterDrag == true)
        #expect(s2.hapticFeedbackEnabled == false)
    }
}
