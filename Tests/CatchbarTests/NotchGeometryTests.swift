import CoreGraphics
import Testing
@testable import Catchbar

@Suite("NotchGeometry Tests")
struct NotchGeometryTests {
    @Test("Computes physical notch rect from auxiliary top areas")
    func physicalNotchGeometry() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let left = CGRect(x: 0, y: 944, width: 656, height: 38)
        let right = CGRect(x: 856, y: 944, width: 656, height: 38)

        let geometry = NotchGeometry.compute(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaTop: 38,
            auxiliaryTopLeft: left,
            auxiliaryTopRight: right
        )

        #expect(geometry.hasPhysicalNotch == true)
        #expect(geometry.notchRect == CGRect(x: 656, y: 944, width: 200, height: 38))
        #expect(geometry.hostWindowFrame.maxY == screenFrame.maxY)
        #expect(geometry.collapsedTriggerRect.contains(CGPoint(x: 756, y: 960)))
    }

    @Test("Falls back to centered thin dark capsule when display has no notch")
    func externalDisplayFallbackGeometry() {
        let screenFrame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visibleFrame = CGRect(x: 0, y: 0, width: 2560, height: 1415)

        let geometry = NotchGeometry.compute(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaTop: 0,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil
        )

        #expect(geometry.hasPhysicalNotch == false)
        #expect(geometry.notchRect.width == NotchGeometry.fallbackCapsuleSize.width)
        #expect(geometry.notchRect.height == NotchGeometry.fallbackCapsuleSize.height)
        #expect(geometry.notchRect.midX == screenFrame.midX)
        #expect(geometry.notchRect.maxY == screenFrame.maxY)
        #expect(geometry.hostWindowFrame.maxY == screenFrame.maxY)
    }

    @Test("Handles negative-origin external display coordinates cleanly")
    func negativeOriginMultiMonitorGeometry() {
        let externalFrame = CGRect(x: -1920, y: 120, width: 1920, height: 1080)
        let visibleFrame = CGRect(x: -1920, y: 120, width: 1920, height: 1055)

        let geometry = NotchGeometry.compute(
            screenFrame: externalFrame,
            visibleFrame: visibleFrame,
            safeAreaTop: 0,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil
        )

        #expect(geometry.hasPhysicalNotch == false)
        #expect(geometry.hostWindowFrame.minX >= externalFrame.minX)
        #expect(geometry.hostWindowFrame.maxX <= externalFrame.maxX)
        #expect(geometry.hostWindowFrame.maxY == externalFrame.maxY)
        #expect(geometry.notchRect.midX == externalFrame.midX)
    }

    @Test("Peek expands horizontally beside the physical notch")
    func horizontalPeekbesidePhysicalNotch() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let left = CGRect(x: 0, y: 944, width: 656, height: 38)
        let right = CGRect(x: 856, y: 944, width: 656, height: 38)

        let geometry = NotchGeometry.compute(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaTop: 38,
            auxiliaryTopLeft: left,
            auxiliaryTopRight: right
        )

        #expect(geometry.peekVisualSize.height == 38)
        #expect(geometry.peekVisualSize.width == 200 + NotchGeometry.peekWingWidth * 2)
    }

    @Test("Fallback peek uses compact capsule")
    func fallbackPeekUsesCompactCapsule() {
        let screenFrame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visibleFrame = CGRect(x: 0, y: 0, width: 2560, height: 1415)

        let geometry = NotchGeometry.compute(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaTop: 0,
            auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil
        )

        #expect(geometry.peekVisualSize == CGSize(width: 240, height: 30))
    }
}
