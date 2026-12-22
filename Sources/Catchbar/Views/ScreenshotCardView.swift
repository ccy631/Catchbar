import AppKit
import CoreGraphics
import SwiftUI

/// Interactive screenshot thumbnail card inside the Dynamic Island.
/// Uses an AppKit `NSDraggingSource` bridge so dragging to WeChat, Slack, Notion, browsers,
/// and Finder works reliably with both file URL and lazy image data while locking the island open.
public struct ScreenshotCardView: View {
    public let item: ScreenshotItem
    public let thumbnail: CGImage?
    public let isCopied: Bool
    public let isHovering: Bool
    public let onHoverChanged: (Bool) -> Void
    public let onAppearRequestThumbnail: () -> Void
    public let onCopy: () -> Void
    public let onPreview: () -> Void
    public let onRevealInFinder: () -> Void
    public let onMoveToTrash: () -> Void
    public let onDragStateChanged: (Bool) -> Void
    public let onDragSucceeded: () -> Void
    public let onContextMenuStateChanged: (Bool) -> Void

    public static let cardHeight: CGFloat = 92

    @MainActor
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    public init(
        item: ScreenshotItem,
        thumbnail: CGImage?,
        isCopied: Bool,
        isHovering: Bool,
        onHoverChanged: @escaping (Bool) -> Void,
        onAppearRequestThumbnail: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onPreview: @escaping () -> Void,
        onRevealInFinder: @escaping () -> Void,
        onMoveToTrash: @escaping () -> Void,
        onDragStateChanged: @escaping (Bool) -> Void,
        onDragSucceeded: @escaping () -> Void,
        onContextMenuStateChanged: @escaping (Bool) -> Void
    ) {
        self.item = item
        self.thumbnail = thumbnail
        self.isCopied = isCopied
        self.isHovering = isHovering
        self.onHoverChanged = onHoverChanged
        self.onAppearRequestThumbnail = onAppearRequestThumbnail
        self.onCopy = onCopy
        self.onPreview = onPreview
        self.onRevealInFinder = onRevealInFinder
        self.onMoveToTrash = onMoveToTrash
        self.onDragStateChanged = onDragStateChanged
        self.onDragSucceeded = onDragSucceeded
        self.onContextMenuStateChanged = onContextMenuStateChanged
    }

    private var cardWidth: CGFloat {
        round(Self.cardHeight * item.aspectRatio)
    }

    private var relativeTimeText: String {
        if Date().timeIntervalSince(item.createdAt) < 60 {
            return "刚刚"
        }
        return Self.relativeFormatter.localizedString(for: item.createdAt, relativeTo: Date())
    }

    public var body: some View {
        ZStack {
            // Thumbnail visual layer
            Group {
                if let cgImage = thumbnail {
                    Image(decorative: cgImage, scale: 2.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .overlay {
                            Image(systemName: "photo")
                                .font(.system(size: 18))
                                .foregroundStyle(Color.white.opacity(0.35))
                        }
                }
            }
            .frame(width: cardWidth, height: Self.cardHeight)
            .clipped()

            // Persistent subtle bottom gradient & relative timestamp
            VStack {
                Spacer()
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 24)

                    Text(relativeTimeText)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, 6)
                        .padding(.bottom, 4)
                }
            }
            .allowsHitTesting(false)

            // Native AppKit drag-and-drop, right-click menu, and flicker-free hover tracking surface.
            // Leaves a hit-test cutout over the top-right hover action buttons so SwiftUI buttons always fire cleanly.
            DraggableScreenshotSurface(
                fileURL: item.url,
                dragPreviewImage: thumbnail,
                isActionBarVisible: isHovering,
                onHoverChanged: onHoverChanged,
                onClick: onPreview,
                onCopy: onCopy,
                onRevealInFinder: onRevealInFinder,
                onMoveToTrash: onMoveToTrash,
                onDragStateChanged: onDragStateChanged,
                onDragSucceeded: onDragSucceeded,
                onContextMenuStateChanged: onContextMenuStateChanged
            )

            // Top-left copied badge & top-right circular quick action buttons
            if isHovering || isCopied {
                VStack {
                    HStack(alignment: .top) {
                        if isCopied {
                            Label("已复制", systemImage: "checkmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.88), in: Capsule())
                                .padding(6)
                                .allowsHitTesting(false)
                        }

                        Spacer()

                        if isHovering {
                            HStack(spacing: 4) {
                                cardCircleButton(
                                    systemName: isCopied ? "checkmark" : "doc.on.doc",
                                    tint: isCopied ? .green : .white,
                                    help: "复制图片",
                                    action: onCopy
                                )
                                cardCircleButton(
                                    systemName: "trash",
                                    tint: Color(red: 1.0, green: 0.42, blue: 0.42),
                                    help: "移到废纸篓",
                                    action: onMoveToTrash
                                )
                            }
                            .padding(5)
                        }
                    }

                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .frame(width: cardWidth, height: Self.cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isHovering ? Color.white.opacity(0.40) : Color.white.opacity(0.14),
                    lineWidth: isHovering ? 1.0 : 0.6
                )
        )
        .scaleEffect(isHovering ? 1.02 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovering)
        .onAppear {
            onAppearRequestThumbnail()
        }
    }

    private func cardCircleButton(
        systemName: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - AppKit NSDraggingSource + Context Menu Bridge

private struct DraggableScreenshotSurface: NSViewRepresentable {
    let fileURL: URL
    let dragPreviewImage: CGImage?
    let isActionBarVisible: Bool
    let onHoverChanged: (Bool) -> Void
    let onClick: () -> Void
    let onCopy: () -> Void
    let onRevealInFinder: () -> Void
    let onMoveToTrash: () -> Void
    let onDragStateChanged: (Bool) -> Void
    let onDragSucceeded: () -> Void
    let onContextMenuStateChanged: (Bool) -> Void

    func makeNSView(context: Context) -> DraggableScreenshotNSView {
        let view = DraggableScreenshotNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: DraggableScreenshotNSView, context: Context) {
        nsView.fileURL = fileURL
        nsView.dragPreviewImage = dragPreviewImage
        nsView.isActionBarVisible = isActionBarVisible
        nsView.onHoverChanged = onHoverChanged
        nsView.onClick = onClick
        nsView.onCopy = onCopy
        nsView.onRevealInFinder = onRevealInFinder
        nsView.onMoveToTrash = onMoveToTrash
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onDragSucceeded = onDragSucceeded
        nsView.onContextMenuStateChanged = onContextMenuStateChanged
    }
}

/// Lazy pasteboard provider that supplies raw image data ONLY if the drop target requests it,
/// avoiding unnecessary disk reads and full-image allocations during normal file-URL drops.
private final class LazyImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        autoreleasepool {
            guard let rawData = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return }
            switch type {
            case .png:
                if fileURL.pathExtension.lowercased() == "png" {
                    item.setData(rawData, forType: .png)
                } else if let image = NSImage(data: rawData),
                          let tiff = image.tiffRepresentation,
                          let rep = NSBitmapImageRep(data: tiff),
                          let png = rep.representation(using: .png, properties: [:]) {
                    item.setData(png, forType: .png)
                }
            case .tiff:
                if let image = NSImage(data: rawData), let tiff = image.tiffRepresentation {
                    item.setData(tiff, forType: .tiff)
                }
            default:
                break
            }
        }
    }
}

@MainActor
private final class DraggableScreenshotNSView: NSView, NSDraggingSource, NSMenuDelegate {
    var fileURL: URL?
    var dragPreviewImage: CGImage?
    var isActionBarVisible: Bool = false
    var onHoverChanged: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onCopy: (() -> Void)?
    var onRevealInFinder: (() -> Void)?
    var onMoveToTrash: (() -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragSucceeded: (() -> Void)?
    var onContextMenuStateChanged: ((Bool) -> Void)?

    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false
    private var activeProvider: LazyImagePasteboardProvider?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }

        // Pass clicks over the top-right hover action buttons through to SwiftUI buttons.
        if isActionBarVisible {
            let buttonsRect = NSRect(
                x: bounds.maxX - 5 - 48 - 2,
                y: bounds.maxY - 5 - 22 - 2,
                width: 52,
                height: 26
            )
            if buttonsRect.contains(local) {
                return nil
            }
        }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag,
              let start = mouseDownLocation,
              let fileURL else {
            return
        }

        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= 4.0 else { return }

        didStartDrag = true

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(fileURL.absoluteString, forType: .fileURL)

        let provider = LazyImagePasteboardProvider(fileURL: fileURL)
        activeProvider = provider
        pasteboardItem.setDataProvider(provider, forTypes: [.png, .tiff])

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let previewNSImage: NSImage
        if let cgImage = dragPreviewImage {
            previewNSImage = NSImage(cgImage: cgImage, size: bounds.size)
        } else {
            previewNSImage = NSWorkspace.shared.icon(forFile: fileURL.path)
        }
        draggingItem.setDraggingFrame(bounds, contents: previewNSImage)

        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didStartDrag, mouseDownLocation != nil {
            let location = convert(event.locationInWindow, from: nil)
            if bounds.contains(location) {
                onClick?()
            }
        }
        mouseDownLocation = nil
        didStartDrag = false
    }

    // MARK: - NSDraggingSource

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .move, .link]
        case .withinApplication:
            return .copy
        @unknown default:
            return .copy
        }
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        onDragStateChanged?(true)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        activeProvider = nil
        if !operation.isEmpty {
            onDragSucceeded?()
        }
        onDragStateChanged?(false)
    }

    // MARK: - Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.delegate = self

        let copyItem = NSMenuItem(title: "复制图片", action: #selector(handleCopy), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let previewItem = NSMenuItem(title: "快速预览", action: #selector(handlePreview), keyEquivalent: "")
        previewItem.target = self
        menu.addItem(previewItem)

        let finderItem = NSMenuItem(title: "在 Finder 中显示", action: #selector(handleReveal), keyEquivalent: "")
        finderItem.target = self
        menu.addItem(finderItem)

        menu.addItem(.separator())

        let trashItem = NSMenuItem(title: "移到废纸篓", action: #selector(handleTrash), keyEquivalent: "")
        trashItem.target = self
        menu.addItem(trashItem)

        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        onContextMenuStateChanged?(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        onContextMenuStateChanged?(false)
    }

    @objc private func handleCopy() { onCopy?() }
    @objc private func handlePreview() { onClick?() }
    @objc private func handleReveal() { onRevealInFinder?() }
    @objc private func handleTrash() { onMoveToTrash?() }
}
