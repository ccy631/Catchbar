import AppKit
import CoreGraphics
import ImageIO
import SwiftUI

/// Lightweight floating preview panel using `ImageIO` capped decoding (never loads unbounded raw bitmaps).
/// Supports Space / Esc to close and Left / Right arrow keys to browse captured screenshots.
@MainActor
public final class ScreenshotPreviewController: NSObject, NSWindowDelegate {
    private var panel: PreviewPanel?
    private var loadTask: Task<Void, Never>?
    private var keyMonitorToken: Any?
    private var currentItems: [ScreenshotItem] = []
    private var currentIndex: Int = 0

    private let previewState = PreviewUIState()

    public var onCopy: (@MainActor (ScreenshotItem) -> Void)?
    public var onRevealInFinder: (@MainActor (ScreenshotItem) -> Void)?
    public var onMoveToTrash: (@MainActor (ScreenshotItem) -> Void)?

    public func show(item: ScreenshotItem, within items: [ScreenshotItem]) {
        currentItems = items.isEmpty ? [item] : items
        currentIndex = currentItems.firstIndex(where: { $0.id == item.id }) ?? 0

        if panel == nil {
            createPanel()
        }

        loadCurrentItem()
        installKeyMonitorIfNeeded()

        guard let panel else { return }
        positionPanelCentered(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        loadTask?.cancel()
        loadTask = nil
        removeKeyMonitor()
        previewState.image = nil
        previewState.item = nil
        panel?.orderOut(nil)
    }

    public func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func createPanel() {
        let initialRect = NSRect(x: 0, y: 0, width: 760, height: 520)
        let newPanel = PreviewPanel(contentRect: initialRect)
        newPanel.delegate = self

        let rootView = ScreenshotPreviewView(
            state: previewState,
            onCopy: { [weak self] in
                guard let self, let item = self.previewState.item else { return }
                self.onCopy?(item)
            },
            onReveal: { [weak self] in
                guard let self, let item = self.previewState.item else { return }
                self.onRevealInFinder?(item)
                self.close()
            },
            onTrash: { [weak self] in
                guard let self, let item = self.previewState.item else { return }
                self.onMoveToTrash?(item)
                self.removeCurrentAndAdvance()
            },
            onPrevious: { [weak self] in self?.step(by: -1) },
            onNext: { [weak self] in self?.step(by: 1) },
            onClose: { [weak self] in self?.close() }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: initialRect.size)
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting
        panel = newPanel
    }

    private func positionPanelCentered(_ panel: NSPanel) {
        guard let screen = NotchGeometry.primaryScreen() else { return }
        let visible = screen.visibleFrame
        let width = min(820, visible.width * 0.72)
        let height = min(560, visible.height * 0.72)
        let frame = NSRect(
            x: round(visible.midX - width / 2),
            y: round(visible.midY - height / 2),
            width: round(width),
            height: round(height)
        )
        panel.setFrame(frame, display: true)
    }

    private func step(by delta: Int) {
        guard !currentItems.isEmpty else {
            close()
            return
        }
        let nextIndex = currentIndex + delta
        guard currentItems.indices.contains(nextIndex) else { return }
        currentIndex = nextIndex
        loadCurrentItem()
    }

    private func removeCurrentAndAdvance() {
        guard currentItems.indices.contains(currentIndex) else {
            close()
            return
        }
        currentItems.remove(at: currentIndex)
        if currentItems.isEmpty {
            close()
            return
        }
        currentIndex = min(currentIndex, currentItems.count - 1)
        loadCurrentItem()
    }

    private func loadCurrentItem() {
        guard currentItems.indices.contains(currentIndex) else {
            close()
            return
        }
        let item = currentItems[currentIndex]
        previewState.item = item
        previewState.hasPrevious = currentIndex > 0
        previewState.hasNext = currentIndex < currentItems.count - 1
        previewState.isLoading = true

        loadTask?.cancel()
        let url = item.url
        loadTask = Task { @MainActor [weak self] in
            // Decode capped at 1600px on background thread via ImageIO (never loads raw unbounded bitmap).
            let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary),
                      CGImageSourceGetCount(source) > 0 else {
                    return nil
                }
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
            }.value

            guard let self, !Task.isCancelled else { return }
            self.previewState.image = decoded
            self.previewState.isLoading = false
        }
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitorToken == nil else { return }
        keyMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isVisible == true else { return event }
            switch event.keyCode {
            case 49, 53: // Space or Escape
                self.close()
                return nil
            case 123: // Left Arrow
                self.step(by: -1)
                return nil
            case 124: // Right Arrow
                self.step(by: 1)
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let token = keyMonitorToken {
            NSEvent.removeMonitor(token)
            keyMonitorToken = nil
        }
    }
}

@MainActor
private final class PreviewPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
    }

    override var canBecomeKey: Bool { true }
}

@Observable
@MainActor
private final class PreviewUIState {
    var item: ScreenshotItem?
    var image: CGImage?
    var isLoading = false
    var hasPrevious = false
    var hasNext = false
}

private struct ScreenshotPreviewView: View {
    let state: PreviewUIState
    let onCopy: () -> Void
    let onReveal: () -> Void
    let onTrash: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.item?.fileName ?? "")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let res = state.item?.resolutionText {
                        Text(res)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    previewButton(systemName: "chevron.left", help: "上一张", disabled: !state.hasPrevious, action: onPrevious)
                    previewButton(systemName: "chevron.right", help: "下一张", disabled: !state.hasNext, action: onNext)
                    Divider()
                        .frame(height: 16)
                        .overlay(Color.white.opacity(0.18))
                    previewButton(systemName: "doc.on.doc", help: "复制图片", action: onCopy)
                    previewButton(systemName: "folder", help: "在 Finder 中显示", action: onReveal)
                    previewButton(systemName: "trash", help: "移到废纸篓", isDestructive: true, action: onTrash)
                    previewButton(systemName: "xmark", help: "关闭 (Space / Esc)", action: onClose)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.04))

            Divider().overlay(Color.white.opacity(0.08))

            // Preview body
            ZStack {
                if let cgImage = state.image {
                    Image(decorative: cgImage, scale: 2.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(16)
                } else if state.isLoading {
                    ProgressView()
                        .controlSize(.regular)
                        .colorScheme(.dark)
                } else {
                    Text("无法预览图片")
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.07, green: 0.07, blue: 0.08).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func previewButton(
        systemName: String,
        help: String,
        disabled: Bool = false,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isDestructive ? Color.red.opacity(0.9) : Color.white.opacity(disabled ? 0.25 : 0.85))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}
