import AppKit
import Quartz

@MainActor
public final class QuickLookPreviewController: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var urls: [URL] = []
    private var startIndex = 0

    public func show(item: ScreenshotItem, within items: [ScreenshotItem]) {
        let list = items.isEmpty ? [item] : items
        urls = list.map(\.url)
        startIndex = list.firstIndex(where: { $0.id == item.id }) ?? 0

        guard let panel = QLPreviewPanel.shared() else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = startIndex
        panel.makeKeyAndOrderFront(nil)
        // Re-assert after ordering front: accessory apps have no responder-chain controller.
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = startIndex
    }

    public func close() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        }
        urls = []
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        urls[index] as NSURL
    }
}
