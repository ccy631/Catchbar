import AppKit
import Foundation

/// Immutable screen-space geometry describing the physical notch (or fallback capsule)
/// and derived Dynamic Island rects in AppKit global screen coordinates.
public struct NotchGeometry: Sendable, Equatable {
    public let screenFrame: CGRect
    public let notchRect: CGRect
    public let hasPhysicalNotch: Bool
    public let menuBarHeight: CGFloat

    /// Fallback thin dark capsule dimensions for displays without a physical notch.
    public static let fallbackCapsuleSize = CGSize(width: 148, height: 10)

    /// Peak dimensions used for the hosting panel so SwiftUI animations never resize the NSWindow.
    public static let expandedSize = CGSize(width: 640, height: 176)
    public static let peekWingWidth: CGFloat = 76
    public static let hostHorizontalShadowPadding: CGFloat = 28
    public static let hostBottomShadowPadding: CGFloat = 28

    public init(
        screenFrame: CGRect,
        notchRect: CGRect,
        hasPhysicalNotch: Bool,
        menuBarHeight: CGFloat
    ) {
        self.screenFrame = screenFrame
        self.notchRect = notchRect
        self.hasPhysicalNotch = hasPhysicalNotch
        self.menuBarHeight = menuBarHeight
    }

    /// Computes geometry from an `NSScreen` using `auxiliaryTopLeftArea` and `auxiliaryTopRightArea`.
    @MainActor
    public static func from(screen: NSScreen) -> NotchGeometry {
        compute(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryTopLeft: screen.auxiliaryTopLeftArea,
            auxiliaryTopRight: screen.auxiliaryTopRightArea
        )
    }

    /// Pure geometry calculator for unit testing and screen-parameter recalculation.
    public static func compute(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        safeAreaTop: CGFloat,
        auxiliaryTopLeft: CGRect?,
        auxiliaryTopRight: CGRect?
    ) -> NotchGeometry {
        let inferredMenuBar = max(24, screenFrame.maxY - visibleFrame.maxY)

        if let left = auxiliaryTopLeft,
           let right = auxiliaryTopRight,
           !left.isEmpty,
           !right.isEmpty,
           right.minX > left.maxX {
            let notchWidth = right.minX - left.maxX
            let notchHeight = max(safeAreaTop, max(left.height, right.height))
            let notchRect = CGRect(
                x: left.maxX,
                y: screenFrame.maxY - notchHeight,
                width: notchWidth,
                height: notchHeight
            )
            return NotchGeometry(
                screenFrame: screenFrame,
                notchRect: notchRect,
                hasPhysicalNotch: true,
                menuBarHeight: max(notchHeight, inferredMenuBar)
            )
        }

        let capsuleWidth = min(fallbackCapsuleSize.width, max(100, screenFrame.width * 0.25))
        let capsuleHeight = fallbackCapsuleSize.height
        let capsuleRect = CGRect(
            x: screenFrame.midX - capsuleWidth / 2,
            y: screenFrame.maxY - capsuleHeight,
            width: capsuleWidth,
            height: capsuleHeight
        )
        return NotchGeometry(
            screenFrame: screenFrame,
            notchRect: capsuleRect,
            hasPhysicalNotch: false,
            menuBarHeight: inferredMenuBar
        )
    }

    /// Selects the primary display (`NSScreen.screens.first`) where the primary menu bar lives.
    @MainActor
    public static func primaryScreen() -> NSScreen? {
        NSScreen.screens.first ?? NSScreen.main
    }

    /// Screen-space hover trigger zone for the collapsed notch / fallback capsule.
    public var collapsedTriggerRect: CGRect {
        let horizontalPad: CGFloat = hasPhysicalNotch ? 8 : 14
        let verticalBottomPad: CGFloat = hasPhysicalNotch ? 4 : 8
        let height = notchRect.height + verticalBottomPad
        return CGRect(
            x: notchRect.minX - horizontalPad,
            y: screenFrame.maxY - height,
            width: notchRect.width + horizontalPad * 2,
            height: height
        )
    }

    /// Visual width and height of the island in collapsed state.
    public var collapsedVisualSize: CGSize {
        if hasPhysicalNotch {
            return CGSize(width: notchRect.width, height: notchRect.height)
        }
        return CGSize(width: notchRect.width, height: notchRect.height)
    }

    /// Actual visual width for the expanded state, clamped safely to screen width.
    public var expandedVisualSize: CGSize {
        let maxAllowedWidth = max(320, screenFrame.width - 48)
        let width = min(Self.expandedSize.width, maxAllowedWidth)
        let extraNotchHeight = hasPhysicalNotch ? max(0, notchRect.height - 32) : 0
        return CGSize(width: width, height: Self.expandedSize.height + extraNotchHeight)
    }

    /// Actual visual width for the peek state (new screenshot notification).
    /// Expands horizontally beside the physical notch without dropping down.
    public var peekVisualSize: CGSize {
        if hasPhysicalNotch {
            let width = min(notchRect.width + Self.peekWingWidth * 2, screenFrame.width - 48)
            return CGSize(width: width, height: notchRect.height)
        }
        return CGSize(width: min(240, screenFrame.width - 48), height: 30)
    }

    /// Fixed NSPanel hosting frame anchored flush against the top edge of the screen.
    public var hostWindowFrame: CGRect {
        let maxVisual = expandedVisualSize
        let hostWidth = maxVisual.width + Self.hostHorizontalShadowPadding * 2
        let hostHeight = maxVisual.height + Self.hostBottomShadowPadding
        let centerX = notchRect.midX
        let clampedX = min(
            max(screenFrame.minX, centerX - hostWidth / 2),
            screenFrame.maxX - hostWidth
        )
        return CGRect(
            x: round(clampedX),
            y: round(screenFrame.maxY - hostHeight),
            width: round(hostWidth),
            height: round(hostHeight)
        )
    }

    /// Returns the screen-space rect occupied by the island for a given visual size.
    public func islandScreenRect(for size: CGSize) -> CGRect {
        let centerX = notchRect.midX
        return CGRect(
            x: centerX - size.width / 2,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    /// Top inset reserved inside expanded/peek content so content clears the physical notch.
    public var contentTopInset: CGFloat {
        hasPhysicalNotch ? max(notchRect.height, 30) : 14
    }
}
