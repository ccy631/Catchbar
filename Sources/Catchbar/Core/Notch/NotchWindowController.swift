import AppKit
import SwiftUI

/// Focusless floating panel sitting above the macOS menu bar and physical notch.
/// Never steals key or main focus from the active foreground application.
@MainActor
public final class NotchPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        // Sit above standard menu bar & status bar so the island seamlessly merges with the physical notch.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

/// Hosting view that restricts hit-testing strictly to the active island rect,
/// supports non-activating click-through, and reports `mouseExited` via `NSTrackingArea`.
@MainActor
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    var activeRectProvider: (@MainActor () -> CGRect)?
    var onMouseExited: (@MainActor () -> Void)?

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

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let activeRect = activeRectProvider?(), activeRect.contains(point) else {
            return nil
        }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Coordinates the `NotchPanel`, display hot-plug recalculation, `HoverMonitor`,
/// and interactive hit-test regions for the Notch Dynamic Island.
@MainActor
public final class NotchWindowController {
    private let panel: NotchPanel
    private let settings: AppSettings
    private let store: ScreenshotStore
    private var geometry: NotchGeometry
    private var hoverMonitor: HoverMonitor?
    private var hostingView: NotchHostingView<NotchIslandView>?

    public private(set) var displayState: IslandDisplayState = .collapsed
    public var onDisplayStateChanged: (@MainActor (IslandDisplayState) -> Void)?

    private let stateBox: IslandUIState

    public init(
        settings: AppSettings,
        store: ScreenshotStore,
        stateBox: IslandUIState,
        onOpenSettings: @escaping @MainActor () -> Void
    ) {
        self.settings = settings
        self.store = store
        self.stateBox = stateBox

        let initialGeometry: NotchGeometry
        if let screen = NotchGeometry.primaryScreen() {
            initialGeometry = NotchGeometry.from(screen: screen)
        } else {
            initialGeometry = NotchGeometry.compute(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
                safeAreaTop: 38,
                auxiliaryTopLeft: nil,
                auxiliaryTopRight: nil
            )
        }
        self.geometry = initialGeometry
        self.stateBox.geometry = initialGeometry

        self.panel = NotchPanel(contentRect: initialGeometry.hostWindowFrame)

        // Two-phase setup so closures can weakly reference `self`.
        let monitor = HoverMonitor(
            geometry: initialGeometry,
            stateProvider: { .collapsed },
            activeIslandScreenRectProvider: { .zero },
            openDelayMsProvider: { [weak settings] in
                settings?.hoverOpenDelayMs ?? 135
            },
            closeDelayMsProvider: { [weak settings] in
                settings?.hoverCloseDelayMs ?? 250
            }
        )
        self.hoverMonitor = monitor

        let rootView = NotchIslandView(
            uiState: stateBox,
            store: store,
            onDragStateChanged: { [weak monitor] isDragging in
                monitor?.isDragging = isDragging
            },
            onContextMenuStateChanged: { [weak monitor] isOpen in
                monitor?.isContextMenuOpen = isOpen
            },
            onOpenSettings: onOpenSettings
        )

        let hosting = NotchHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: initialGeometry.hostWindowFrame.size)
        hosting.autoresizingMask = [.width, .height]
        self.hostingView = hosting
        self.panel.contentView = hosting

        hosting.activeRectProvider = { [weak self] in
            self?.currentInteractiveViewRect() ?? .zero
        }
        hosting.onMouseExited = { [weak monitor] in
            monitor?.handlePanelMouseExited()
        }

        monitor.stateProvider = { [weak self] in
            self?.displayState ?? .collapsed
        }
        monitor.activeIslandScreenRectProvider = { [weak self] in
            self?.currentIslandScreenRect() ?? .zero
        }
        monitor.onRequestExpand = { [weak self] in
            self?.setDisplayState(.expanded)
        }
        monitor.onRequestCollapse = { [weak self] in
            self?.setDisplayState(.collapsed)
        }
        monitor.onHoverIntentChanged = { [weak self] intent in
            self?.stateBox.isHoverIntent = intent
        }
    }

    public func showAndStartMonitoring() {
        recalculateGeometry()
        panel.orderFrontRegardless()
        hoverMonitor?.start()
    }

    public func stop() {
        hoverMonitor?.stop()
        panel.orderOut(nil)
    }

    public func setDragging(_ isDragging: Bool) {
        hoverMonitor?.isDragging = isDragging
    }

    public func setContextMenuOpen(_ isOpen: Bool) {
        hoverMonitor?.isContextMenuOpen = isOpen
    }

    public func triggerPeekIfCollapsed() {
        guard displayState == .collapsed else { return }
        setDisplayState(.peeking)
    }

    public func endPeekIfStillPeeking() {
        guard displayState == .peeking else { return }
        setDisplayState(.collapsed)
    }

    public func setDisplayState(_ newState: IslandDisplayState) {
        guard displayState != newState else { return }
        displayState = newState
        stateBox.displayState = newState
        if newState != .collapsed {
            stateBox.isHoverIntent = false
        }
        if newState == .expanded {
            stateBox.cardsRevealed = false
            if settings.hapticFeedbackEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, self.displayState == .expanded else { return }
                self.stateBox.cardsRevealed = true
            }
        } else if newState == .collapsed {
            stateBox.hoveredItemID = nil
            stateBox.cardsRevealed = false
        }
        // Collapsed state ignores all mouse events so underlying menu bar clicks are 100% unobstructed.
        panel.ignoresMouseEvents = (newState == .collapsed)
        if newState != .collapsed {
            panel.orderFrontRegardless()
        }
        onDisplayStateChanged?(newState)
    }

    /// Recomputes notch coordinates when external monitors are plugged/unplugged or resolution changes.
    public func recalculateGeometry() {
        guard let screen = NotchGeometry.primaryScreen() else { return }
        let updated = NotchGeometry.from(screen: screen)
        geometry = updated
        stateBox.geometry = updated
        hoverMonitor?.geometry = updated
        panel.setFrame(updated.hostWindowFrame, display: true)
        panel.orderFrontRegardless()
        hoverMonitor?.evaluatePointerPosition(NSEvent.mouseLocation)
    }

    private func currentVisualSize() -> CGSize {
        switch displayState {
        case .collapsed:
            return geometry.collapsedVisualSize
        case .peeking:
            return geometry.peekVisualSize
        case .expanded:
            return geometry.expandedVisualSize
        }
    }

    private func currentIslandScreenRect() -> CGRect {
        geometry.islandScreenRect(for: currentVisualSize())
    }

    /// Interactive bounds converted into `hostingView` coordinate space (bottom-left origin in AppKit).
    private func currentInteractiveViewRect() -> CGRect {
        guard displayState != .collapsed else { return .zero }
        let screenRect = currentIslandScreenRect()
        let windowOrigin = panel.frame.origin
        return CGRect(
            x: screenRect.minX - windowOrigin.x,
            y: screenRect.minY - windowOrigin.y,
            width: screenRect.width,
            height: screenRect.height
        )
    }
}

/// Observable presentation bridge shared between `NotchWindowController` and `NotchIslandView`.
@Observable
@MainActor
public final class IslandUIState {
    public var displayState: IslandDisplayState = .collapsed
    public var hoveredItemID: String?
    public var isHoverIntent: Bool = false
    public var cardsRevealed: Bool = false
    public var geometry: NotchGeometry = NotchGeometry.compute(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
        safeAreaTop: 38,
        auxiliaryTopLeft: nil,
        auxiliaryTopRight: nil
    )

    public init() {}
}
