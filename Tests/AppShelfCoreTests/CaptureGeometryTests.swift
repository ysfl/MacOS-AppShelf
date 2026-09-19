import Foundation
import Testing

@testable import AppShelfCore

/// Coordinate spaces, cropping math, and selection dragging.
///
/// A screenshot tool has one class of bug that users always see: the crop is somewhere
/// other than the selection. Every conversion in here is checked in both directions, with
/// the second display placed where a wrong sign or a missing offset shows up.
struct CaptureGeometryTests {
    private let primaryHeight: CGFloat = 1169

    private var retina: CaptureDisplayGeometry {
        CaptureDisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                               scale: 2, isMain: true)
    }

    /// A second panel to the right and one above, so both axes are exercised.
    private var threePanels: [CaptureDisplayGeometry] {
        [retina,
         CaptureDisplayGeometry(id: 2, frame: CGRect(x: 1800, y: 0, width: 2560, height: 1440), scale: 2),
         CaptureDisplayGeometry(id: 3, frame: CGRect(x: 0, y: 1169, width: 1512, height: 982), scale: 2)]
    }

    @Test("窗口列表的左上原点坐标换算成 AppKit 左下原点")
    func spaceFlipMatchesMenuBarMath() throws {
        // Measured on a 1800x1169 panel: a menu-bar window reads Y=0, H=39 in the window
        // list, which is AppKit y=1130 — the strip at the top of the screen.
        let menuBar = CGRect(x: 1047, y: 0, width: 56, height: 39)
        #expect(CaptureSpace.flip(menuBar, primaryHeight: primaryHeight)
                == CGRect(x: 1047, y: 1130, width: 56, height: 39))
        // The conversion is its own inverse, so a rect can travel either way once.
        #expect(CaptureSpace.flip(CaptureSpace.flip(menuBar, primaryHeight: primaryHeight),
                                  primaryHeight: primaryHeight) == menuBar)
        #expect(CaptureSpace.flip(point: CGPoint(x: 10, y: 0), primaryHeight: primaryHeight)
                == CGPoint(x: 10, y: 1169))
    }

    @Test("跨屏选区换算到各自面板局部坐标时保留偏移")
    func panelRectKeepsMultiDisplayOffset() throws {
        let selection = CGRect(x: 2000, y: 100, width: 300, height: 200)
        let second = threePanels[1].captureFrame(primaryHeight: primaryHeight)
        let local = CaptureGeometry.panelRect(selection, in: threePanels[1], primaryHeight: primaryHeight)
        #expect(local.origin == CGPoint(x: selection.minX - second.minX, y: selection.minY - second.minY))
        #expect(local.size == CGSize(width: 300, height: 200))

        let back = CaptureGeometry.captureRect(local, of: threePanels[1], primaryHeight: primaryHeight)
        #expect(back.origin == selection.origin)
    }

    @Test("上面那块屏的选区不会翻到主屏下方")
    func panelAboveFlipsConsistently() throws {
        let above = threePanels[2]
        let captureFrame = above.captureFrame(primaryHeight: primaryHeight)
        // AppKit puts it at y=1169 (above the main panel); capture space must put it at the
        // negative y a top-left origin implies.
        #expect(captureFrame.maxY == 0)

        let selection = CGRect(x: 10, y: -50, width: 100, height: 40)
        let local = CaptureGeometry.panelRect(selection, in: above, primaryHeight: primaryHeight)
        #expect(local.origin == CGPoint(x: 10, y: -50 - captureFrame.minY))
        #expect(CaptureGeometry.captureRect(local, of: above,
                                           primaryHeight: primaryHeight).origin == selection.origin)
    }

    @Test("Retina 选区按倍率换算成像素，而不是按点数")
    func retinaSelectionCropsAtScale() throws {
        let local = CGRect(x: 5, y: 5, width: 10, height: 10)
        #expect(CaptureGeometry.pixelRect(local, scale: 2) == CGRect(x: 10, y: 10, width: 20, height: 20))
        #expect(CaptureGeometry.pixelRect(local, scale: 1) == local)
    }

    @Test("超出面板的选区被裁到图像边界内")
    func cropIsClampedToImageEdges() throws {
        let hanging = CGRect(x: 1790, y: 1160, width: 40, height: 40)
        let crop = CaptureGeometry.cropRect(panelSelection: hanging, in: retina)
        #expect(crop.maxX <= retina.pixelSize.width)
        #expect(crop.maxY <= retina.pixelSize.height)
        #expect(crop.width >= 1 && crop.height >= 1)
    }

    @Test("向左上角拖动产生正尺寸选区")
    func dragUpwardsProducesPositiveRect() throws {
        #expect(CaptureGeometry.normalized(CGRect(x: 100, y: 100, width: -30, height: -40))
                == CGRect(x: 70, y: 60, width: 30, height: 40))
    }

    @Test("角点优先于边，面板外不再命中")
    func handleHitPrefersCornerOverEdge() throws {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(CaptureHandle.hit(CGPoint(x: -2, y: -2), in: rect) == .topLeft)
        #expect(CaptureHandle.hit(CGPoint(x: 50, y: -3), in: rect) == .top)
        #expect(CaptureHandle.hit(CGPoint(x: 50, y: 50), in: rect) == .body)
        #expect(CaptureHandle.hit(CGPoint(x: 500, y: 500), in: rect) == nil)
    }

    @Test("拖过对边时选区翻转而不是变成负数")
    func resizeFlipsWhenDraggedPastOppositeEdge() throws {
        let rect = CGRect(x: 100, y: 100, width: 50, height: 50)
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        // Grabbing the left edge and pulling 80pt right crosses the right edge at x=150.
        let flipped = CaptureResize.resize(rect, by: CGSize(width: 80, height: 0),
                                           handle: .left, bounds: bounds)
        #expect(flipped == CGRect(x: 150, y: 100, width: 30, height: 50))
    }

    @Test("移动选区不会跑出所有屏幕的并集")
    func moveStaysOnScreen() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let moved = CaptureResize.move(CGRect(x: 1700, y: 100, width: 90, height: 60),
                                       by: CGSize(width: 500, height: 0), bounds: bounds)
        #expect(moved.maxX == 1800)
        #expect(moved.width == 90)
    }

    @Test("两个屏幕接缝上的指针仍然归属某一块屏")
    func displayCoveringSeamStillResolves() throws {
        let seam = CGPoint(x: 1800, y: 500)
        let owner = CaptureGeometry.display(covering: seam, in: threePanels, primaryHeight: primaryHeight)
        #expect(owner?.id == 1 || owner?.id == 2)
        #expect(CaptureGeometry.display(covering: CGPoint(x: 90_000, y: 90_000), in: threePanels,
                                        primaryHeight: primaryHeight) == nil)
    }

    @Test("重叠窗口里高亮更小的那一个")
    func tightestWindowBeatsTheBiggerOneUnderneath() throws {
        let big = CaptureWindowGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
        let small = CaptureWindowGeometry(id: 2, frame: CGRect(x: 500, y: 300, width: 400, height: 300))
        let point = CGPoint(x: 600, y: 400)
        #expect(CaptureGeometry.tightestWindow(at: point, candidates: [big, small]) == small)
        #expect(CaptureGeometry.tightestWindow(at: CGPoint(x: 100, y: 100), candidates: [big, small]) == big)
        #expect(CaptureGeometry.tightestWindow(at: point, candidates: []) == nil)
    }

    @Test("选区比屏幕大时退化为整块边界")
    func clampFallsBackToBounds() throws {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(CaptureGeometry.clamp(CGRect(x: -10, y: -10, width: 500, height: 500), to: bounds) == bounds)
    }
}
