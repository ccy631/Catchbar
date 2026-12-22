import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Immutable, `Sendable` metadata representing a captured screenshot file on disk.
public struct ScreenshotItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let url: URL
    public let fileName: String
    public let createdAt: Date
    public let fileSize: Int64
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "tiff", "tif"
    ]

    public init(
        url: URL,
        fileName: String,
        createdAt: Date,
        fileSize: Int64,
        pixelWidth: Int?,
        pixelHeight: Int?
    ) {
        let standardized = url.standardizedFileURL
        self.id = standardized.path
        self.url = standardized
        self.fileName = fileName
        self.createdAt = createdAt
        self.fileSize = fileSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// Checks whether a URL is a visible, supported screenshot image file (PNG/JPG/HEIC/TIFF).
    public static func isSupportedImageURL(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard !name.isEmpty,
              !name.hasPrefix("."),
              !name.hasSuffix(".tmp"),
              !name.hasSuffix(".part"),
              !name.hasSuffix("~") else {
            return false
        }

        let ext = url.pathExtension.lowercased()
        if supportedExtensions.contains(ext) {
            return true
        }

        if let type = UTType(filenameExtension: ext) {
            return type.conforms(to: .png)
                || type.conforms(to: .jpeg)
                || type.conforms(to: .heic)
                || type.conforms(to: .tiff)
        }
        return false
    }

    /// Reads lightweight file metadata and ImageIO header dimensions without decoding pixels.
    public static func make(from url: URL) -> ScreenshotItem? {
        let standardized = url.standardizedFileURL
        guard isSupportedImageURL(standardized) else { return nil }

        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isHiddenKey,
            .creationDateKey,
            .contentModificationDateKey,
            .fileSizeKey
        ]

        guard let values = try? standardized.resourceValues(forKeys: keys),
              values.isRegularFile == true,
              values.isHidden != true else {
            return nil
        }

        let fileSize = Int64(values.fileSize ?? 0)
        guard fileSize > 0 else { return nil }

        // Read header-only dimensions via ImageIO (never decodes the full bitmap).
        let dimensions = readImageDimensions(at: standardized)
        guard dimensions != nil else { return nil }

        let timestamp = values.creationDate ?? values.contentModificationDate ?? Date()
        return ScreenshotItem(
            url: standardized,
            fileName: standardized.lastPathComponent,
            createdAt: timestamp,
            fileSize: fileSize,
            pixelWidth: dimensions?.width,
            pixelHeight: dimensions?.height
        )
    }

    /// Reads image pixel dimensions using `CGImageSourceCopyPropertiesAtIndex` without decoding pixels.
    public static func readImageDimensions(at url: URL) -> (width: Int, height: Int)? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options as CFDictionary) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0,
              height > 0 else {
            return nil
        }
        return (width, height)
    }

    /// Formatted aspect ratio clamped for clean card presentation.
    public var aspectRatio: CGFloat {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else {
            return 16.0 / 10.0
        }
        let ratio = CGFloat(w) / CGFloat(h)
        return min(max(ratio, 0.75), 2.0)
    }

    /// Human-readable resolution badge (e.g. "2880 × 1800").
    public var resolutionText: String? {
        guard let w = pixelWidth, let h = pixelHeight else { return nil }
        return "\(w) × \(h)"
    }
}
