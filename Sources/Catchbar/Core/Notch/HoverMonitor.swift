import AppKit
import Foundation

/// Presentation state of the Notch Dynamic Island.
public enum IslandDisplayState: String, Sendable, Equatable {
    case collapsed
    case peeking
    case expanded
}

/// Event-driven pointer hover monitor with zero Timer polling.
/// Combines a lightweight global/local `mouseMoved` event monitor and `NSTrackingArea`
/// with anti-accidental open dwell (120-150ms), close debounce (250ms), and drag/menu lock.
@MainActor
public final class HoverMonitor {
    public var geometry: NotchGeometry
    public var stateProvider: @MainActor () -> IslandDisplayState
    public var activeIslandScreenRectProvider: @MainActor () -> CGRect
    public var openDelayMsProvider: @MainActor () -> Double
    public var closeDelayMsProvider: @MainActor () -> Double

    public var onRequestExpand: (@MainActor () -> Void)?
    public var onRequestCollapse: (@MainActor () -> Void)?
    public var onHoverIntentChanged: (@MainActor (Bool) -> Void)?

    /// Locks the expanded island while dragging a screenshot out to another app.
    public var isDragging: Bool = false {
        didSet {
            if isDragging {
                cancelPendingCollapse()
            } else if oldValue {
                evaluatePointerPosition(NSEvent.mouseLocation)
            }
        }
    }

    /// Locks the expanded island while a right-click context menu is active.
    public var isContextMenuOpen: Bool = false {
        didSet {
            if isContextMenuOpen {
                cancelPendingCollapse()
            } else if oldValue {
                evaluatePointerPosition(NSEvent.mouseLocation)
            }
        }
    }

    private var globalMonitorToken: Any?
    private var localMonitorToken: Any?
    private var openDelayTask: Task<Void, Never>?
    private var closeDelayTask: Task<Void, Never>?
    private var isStarted = false
    private var hoverIntent = false

    public init(
        geometry: NotchGeometry,
        stateProvider: @escaping @MainActor () -> IslandDisplayState,
        activeIslandScreenRectProvider: @escaping @MainActor () -> CGRect,
        openDelayMsProvider: @escaping @MainActor () -> Double,
        closeDelayMsProvider: @escaping @MainActor () -> Double
    ) {
        self.geometry = geometry
        self.stateProvider = stateProvider
        self.activeIslandScreenRectProvider = activeIslandScreenRectProvider
        self.openDelayMsProvider = openDelayMsProvider
        self.closeDelayMsProvider = closeDelayMsProvider
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        // Event-driven only: consumes ~0% CPU when mouse is idle.
        globalMonitorToken = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluatePointerPosition(NSEvent.mouseLocation)
            }
        }

        localMonitorToken = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged]
        ) { [weak self] event in
            self?.evaluatePointerPosition(NSEvent.mouseLocation)
            return event
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        cancelPendingOpen()
        cancelPendingCollapse()

        if let token = globalMonitorToken {
            NSEvent.removeMonitor(token)
            globalMonitorToken = nil
        }
        if let token = localMonitorToken {
            NSEvent.removeMonitor(token)
            localMonitorToken = nil
        }
    }

    /// Called by `NSTrackingArea` when the pointer exits the active panel view.
    public func handlePanelMouseExited() {
        evaluatePointerPosition(NSEvent.mouseLocation)
    }

    /// Re-evaluates pointer hit state whenever mouse moves or geometry/lock changes.
    public func evaluatePointerPosition(_ screenPoint: CGPoint) {
        let state = stateProvider()

        switch state {
        case .collapsed:
            cancelPendingCollapse()
            if geometry.collapsedTriggerRect.contains(screenPoint) {
                scheduleExpandIfNeeded()
            } else {
                cancelPendingOpen()
            }

        case .peeking:
            cancelPendingCollapse()
            let peekHitRect = activeIslandScreenRectProvider().insetBy(dx: -8, dy: -8)
            if peekHitRect.contains(screenPoint) || geometry.collapsedTriggerRect.contains(screenPoint) {
                // Smoothly promote peek state into full expanded state when pointer enters.
                cancelPendingOpen()
                onRequestExpand?()
            }

        case .expanded:
            cancelPendingOpen()
            if isDragging || isContextMenuOpen {
                cancelPendingCollapse()
                return
            }

            // Slight outer tolerance prevents jitter along the edge of the island.
            let expandedHitRect = activeIslandScreenRectProvider().insetBy(dx: -10, dy: -10)
            let inside = expandedHitRect.contains(screenPoint) || geometry.collapsedTriggerRect.contains(screenPoint)
            if inside {
                cancelPendingCollapse()
            } else {
                scheduleCollapseIfNeeded()
            }
        }
    }

    private func setHoverIntent(_ value: Bool) {
        guard hoverIntent != value else { return }
        hoverIntent = value
        onHoverIntentChanged?(value)
    }

    private func scheduleExpandIfNeeded() {
        guard openDelayTask == nil else { return }
        let delayMs = openDelayMsProvider()
        openDelayTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(delayMs))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.openDelayTask = nil
            self.setHoverIntent(false)
            guard self.stateProvider() == .collapsed else { return }
            if self.geometry.collapsedTriggerRect.contains(NSEvent.mouseLocation) {
                self.onRequestExpand?()
            }
        }
        setHoverIntent(true)
    }

    private func scheduleCollapseIfNeeded() {
        guard closeDelayTask == nil else { return }
        let delayMs = closeDelayMsProvider()
        closeDelayTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(delayMs))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.closeDelayTask = nil
            guard self.stateProvider() == .expanded, !self.isDragging, !self.isContextMenuOpen else { return }
            let hitRect = self.activeIslandScreenRectProvider().insetBy(dx: -10, dy: -10)
            let location = NSEvent.mouseLocation
            if !hitRect.contains(location) && !self.geometry.collapsedTriggerRect.contains(location) {
                self.onRequestCollapse?()
            }
        }
    }

    public func cancelPendingOpen() {
        openDelayTask?.cancel()
        openDelayTask = nil
        setHoverIntent(false)
    }

    public func cancelPendingCollapse() {
        closeDelayTask?.cancel()
        closeDelayTask = nil
    }
}
