import Foundation

/// Where lines go when a film is wider than the screen: whole in the black bar or whole in the picture, never across the edge
/// between them. All sizes share one unit.
public enum SubtitlePlacement {
    /// How tall the black bar under (and over) a picture is once it is fitted to the screen; 0 when there is none or the
    /// picture's shape isn't known yet.
    public static func bar(pictureWidth: Double, pictureHeight: Double, screenWidth: Double, screenHeight: Double) -> Double {
        guard pictureWidth > 0, pictureHeight > 0, screenWidth > 0, screenHeight > 0 else { return 0 }
        let shown = pictureHeight * min(screenWidth / pictureWidth, screenHeight / pictureHeight)
        let bar = (screenHeight - shown) / 2
        // A thousandth is rounding, not a bar.
        return bar > screenHeight / 1000 ? bar : 0
    }

    /// How far from the screen's edge a block of lines stands.
    /// - `standard`: the usual distance. `raise`: what the viewer's setting or the controls add to it. `atLeast`: clear of the
    ///   playback controls.
    /// - `block`: how tall these lines are. `reserve`: how tall two lines are, so that one line and two choose the same side.
    public static func inset(standard: Double, raise: Double = 0, atLeast: Double = 0, block: Double, reserve: Double,
                             bar: Double, screenHeight: Double) -> Double {
        let wish = max(standard + raise, atLeast)
        guard bar > 0 else { return wish }
        let edge = screenHeight / 54, gap = screenHeight / 108
        let tallest = max(block, reserve)
        if wish <= standard, edge + tallest + gap <= bar { return min(standard, bar - gap - block) }
        if wish + tallest + gap <= bar { return wish }
        return max(wish, bar + (screenHeight - 2 * bar) / 20)
    }
}
