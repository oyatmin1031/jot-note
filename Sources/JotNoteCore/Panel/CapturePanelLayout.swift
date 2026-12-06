import CoreGraphics

/// Pure geometry helper for sizing, centering, and clamping the Capture Panel across displays.
public enum CapturePanelLayout {
    public static let defaultSize = CGSize(width: 560, height: 420)
    public static let minimumSize = CGSize(width: 360, height: 260)

    public static func resolveFrame(
        savedFrame: CGRect?,
        activeScreenFrame: CGRect,
        visibleScreenFrames: [CGRect]
    ) -> CGRect {
        let screens = visibleScreenFrames.isEmpty ? [activeScreenFrame] : visibleScreenFrames

        guard let savedFrame, !savedFrame.isEmpty else {
            return centeredDefaultFrame(in: activeScreenFrame)
        }

        let targetScreen = bestScreen(for: savedFrame, activeScreenFrame: activeScreenFrame, screens: screens)
        return clamp(frame: savedFrame, to: targetScreen)
    }

    private static func centeredDefaultFrame(in screenFrame: CGRect) -> CGRect {
        let width = min(defaultSize.width, screenFrame.width)
        let height = min(defaultSize.height, screenFrame.height)
        let x = screenFrame.minX + (screenFrame.width - width) / 2
        let y = screenFrame.minY + (screenFrame.height - height) / 2
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    private static func bestScreen(
        for frame: CGRect,
        activeScreenFrame: CGRect,
        screens: [CGRect]
    ) -> CGRect {
        var best: (screen: CGRect, area: CGFloat)?
        for screen in screens {
            let intersection = frame.intersection(screen)
            guard !intersection.isNull, !intersection.isEmpty else { continue }
            let area = intersection.width * intersection.height
            if best == nil || area > best!.area {
                best = (screen, area)
            }
        }
        return best?.screen ?? activeScreenFrame
    }

    private static func clamp(frame: CGRect, to screenFrame: CGRect) -> CGRect {
        let width = min(max(frame.width, minimumSize.width), screenFrame.width)
        let height = min(max(frame.height, minimumSize.height), screenFrame.height)

        let maxX = max(screenFrame.minX, screenFrame.maxX - width)
        let maxY = max(screenFrame.minY, screenFrame.maxY - height)
        let x = min(max(frame.minX, screenFrame.minX), maxX)
        let y = min(max(frame.minY, screenFrame.minY), maxY)

        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }
}
