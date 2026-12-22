import CoreGraphics
import Foundation
import ImageIO

/// Thread-safe, memory-bounded thumbnail cache entry storing a downsampled `CGImage`.
private final class ThumbnailCacheEntry: NSObject {
    let image: CGImage
    let byteCost: Int

    init(image: CGImage) {
        self.image = image
        self.byteCost = max(1, image.bytesPerRow * image.height)
    }
}

/// Dedicated `actor` responsible for generating downsampled thumbnails off the main thread
/// using `ImageIO` (`CGImageSourceCreateThumbnailAtIndex`) and caching them in a
/// memory-bounded `NSCache`. Never loads full-resolution `NSImage` bitmaps.
public actor ThumbnailGenerator {
    private let cache = NSCache<NSString, ThumbnailCacheEntry>()
    private var cachedKeys: Set<String> = []
    private var inflightTasks: [String: Task<CGImage?, Never>] = [:]

    /// Default cache limits: up to 24 thumbnails or 12 MB total decoded pixel memory.
    public init(countLimit: Int = 24, totalCostLimitBytes: Int = 12 * 1024 * 1024) {
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimitBytes
    }

    /// Returns a cached downsampled `CGImage` or generates one asynchronously in the background.
    public func thumbnail(for url: URL, maxPixelSize: Int = 360) async -> CGImage? {
        let clampedPixels = max(64, min(maxPixelSize, 1024))
        let key = cacheKey(for: url, maxPixelSize: clampedPixels)

        if let entry = cache.object(forKey: key as NSString) {
            return entry.image
        }

        if let existingTask = inflightTasks[key] {
            return await existingTask.value
        }

        let targetURL = url.standardizedFileURL
        let task = Task.detached(priority: .utility) { () -> CGImage? in
            Self.decodeDownsampledCGImage(url: targetURL, maxPixelSize: clampedPixels)
        }
        inflightTasks[key] = task

        let result = await task.value
        inflightTasks.removeValue(forKey: key)

        if let image = result {
            let entry = ThumbnailCacheEntry(image: image)
            cache.setObject(entry, forKey: key as NSString, cost: entry.byteCost)
            cachedKeys.insert(key)
        }
        return result
    }

    /// Checks whether a thumbnail is currently cached (useful for tests and diagnostics).
    public func isCached(url: URL, maxPixelSize: Int = 360) -> Bool {
        let clampedPixels = max(64, min(maxPixelSize, 1024))
        let key = cacheKey(for: url, maxPixelSize: clampedPixels)
        return cache.object(forKey: key as NSString) != nil
    }

    /// Removes all cached thumbnails for a specific file URL (e.g. after deletion or trashing).
    public func evict(for url: URL) {
        let prefix = url.standardizedFileURL.path + "#"
        let keysToRemove = cachedKeys.filter { $0.hasPrefix(prefix) }
        for key in keysToRemove {
            cache.removeObject(forKey: key as NSString)
            cachedKeys.remove(key)
        }
    }

    /// Prunes cached thumbnails whose file path is not in `retainedPaths` (called when island collapses).
    public func prune(retainingPaths retainedPaths: Set<String>) {
        let keysToRemove = cachedKeys.filter { key in
            guard let hashIndex = key.firstIndex(of: "#") else { return true }
            let path = String(key[..<hashIndex])
            return !retainedPaths.contains(path)
        }
        for key in keysToRemove {
            cache.removeObject(forKey: key as NSString)
            cachedKeys.remove(key)
        }
    }

    /// Clears all cached thumbnails and cancels any pending decodes.
    public func clearAll() {
        for task in inflightTasks.values {
            task.cancel()
        }
        inflightTasks.removeAll()
        cache.removeAllObjects()
        cachedKeys.removeAll()
    }

    private func cacheKey(for url: URL, maxPixelSize: Int) -> String {
        "\(url.standardizedFileURL.path)#\(maxPixelSize)"
    }

    /// Pure `ImageIO` downsampling decoder: never decodes or caches the full-resolution image.
    private nonisolated static func decodeDownsampledCGImage(url: URL, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }
}
