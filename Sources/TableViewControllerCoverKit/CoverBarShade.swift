import UIKit

/// How the navigation bar's title, buttons and the status-bar clock are kept readable over the cover.
public enum BarContentStyle: Sendable {

    /// Sample the cover behind the bar and pick the content that reads best: dark title, buttons and
    /// clock on a light cover, whitened a little only where that's needed, or white content over the
    /// shade a dark or busy cover needs. In dark mode it always uses white content, shading a light
    /// cover. The default.
    case automatic

    /// Always use light (white) bar content, with no sampled overlay. Suits a known-dark cover.
    case light

    /// Always use a dark (black) title, with no sampled overlay. Suits a known-light cover. Avoid it in
    /// dark interface mode, where iOS can keep the buttons and the clock light.
    case dark
}

/// Pure contrast math: whether the bar content should be light or dark over the cover, and the
/// shade it needs to stay readable. Sampling and the WCAG luminance are deliberately free of
/// controller state so they can be unit-tested, and `nonisolated` so the controller can run them off
/// the main thread.
enum CoverBarShade {

    /// One point of the cover, as red, green and blue in 0...1. A plain value, so a list of them is a
    /// single block of memory.
    typealias Cell = SIMD3<Double>

    /// WCAG AA wants 4.5:1 for text and 3:1 for icons. The content decision (dark vs white) uses this.
    static let targetTextContrast: CGFloat = 4.7

    /// The black scrim for white content aims higher than `targetTextContrast`: a white title measured
    /// over the rendered scrim on device runs a little under the sampled math (the status bar's own
    /// blending, blur and compression), so the scrim is cut to clear 4.5 with margin where it counts.
    static let scrimTargetContrast: CGFloat = 6.0

    /// The white veil for dark content aims higher too: the vignette darkens the cover's edges *after*
    /// sampling, dropping black text toward 4.15:1, so the veil is cut to leave margin for that.
    static let veilTargetContrast: CGFloat = 5.2

    /// Dark content needs the cover to be light on average, not just to have a bright spot. A night
    /// scene with a lone lamp, or a mostly black photo with a bright patch, has a high brightest-cell
    /// scrim but a low mean, so it keeps white content instead of flipping to black text on a milky
    /// veil. Measured in WCAG luminance.
    static let darkContentMinMeanLuminance: CGFloat = 0.4

    /// How light a cover must be — measured as the black scrim white text would otherwise need —
    /// before dark content on a light veil beats white content on a dark scrim. Past this, shading a
    /// bright photo dark enough for white text turns the top into a heavy band; dark content keeps
    /// the photo bright instead. Matches the dark-content threshold validated against real covers.
    static let darkContentThreshold: CGFloat = 0.35

    /// The chosen bar content and the overlay that keeps it readable.
    struct Shade: Equatable {
        /// `true` to draw black title, buttons and clock over white (a veil or `glows`, on a light cover);
        /// `false` to draw white content over a black scrim (a dark or busy cover).
        var textIsDark: Bool
        /// Opacity (0...1) of that overlay — the white veil when `textIsDark` (0 with `glows`), else the black scrim.
        var opacity: CGFloat
        /// White glows, each behind one text of the bar, that replace the veil across the whole cover.
        var glows: [Glow] = []
    }

    struct Glow: Equatable {
        var frame: CGRect
        var opacity: CGFloat
    }

    /// Over a cover brighter than about 0.05, iOS 26 draws the clock black in light mode, whatever style
    /// the bar asks for. White content is only safe below that, with some margin.
    static let lightClockMaxLuminance: CGFloat = 0.04

    /// Decides light-or-dark content for the cover behind the bar and the overlay opacity it needs.
    /// A plain light photo gets dark content on a faint veil (no heavy band); a dark or busy photo
    /// gets white content on the black scrim that photo needs.
    ///
    /// `allowsDarkContent` gates the dark path. On iOS 26 the system picks the color of the bar's
    /// glass buttons and clock itself, from the photo and the list's interface style: in dark mode they
    /// can stay white over a light cover. Overriding the bar's style doesn't change that; only turning
    /// the whole list light does. So the controller passes `true` only in light interface mode — where
    /// dark content is reliable — and takes white content on the scrim in dark mode.
    nonisolated static func choose(
        for image: UIImage, coverSize: CGSize, barHeight: CGFloat, allowsDarkContent: Bool, background: UIColor? = nil
    ) -> Shade {
        choose(
            cells: barCells(of: image, coverSize: coverSize, barHeight: barHeight, background: background),
            allowsDarkContent: allowsDarkContent)
    }

    /// The decision for a bar whose buttons have their own background (iOS 26), in light mode: only the
    /// texts need help, so dark content gets a glow behind each text that needs one, and the rest of the
    /// cover keeps its colors. White content keeps an even scrim, which suits an already dark cover.
    nonisolated static func choose(
        for image: UIImage, coverSize: CGSize, barHeight: CGFloat, textFrames: [CGRect], background: UIColor? = nil
    ) -> Shade {
        let strip = barCells(of: image, coverSize: coverSize, barHeight: barHeight, background: background)
        let width = Int(coverSize.width), height = Int(barHeight)
        guard strip.count == width * height else { return Shade(textIsDark: false, opacity: 0) }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let texts = textFrames.map { $0.integral.intersection(bounds) }.filter { !$0.isEmpty }
        // No title and no clock, as in landscape: the cover alone decides the color of the buttons.
        guard !texts.isEmpty else { return choose(cells: strip, allowsDarkContent: true) }
        let cells = texts.map { text in
            (Int(text.minY) ..< Int(text.maxY)).flatMap { y in
                strip[(y * width + Int(text.minX)) ..< (y * width + Int(text.maxX))]
            }
        }
        let scrims = cells.map { cells in
            var opacity = overlay(cells, toward: 0) { whiteContrast(over: $0) >= scrimTargetContrast }
            while opacity < 1, meanLuminance(cells.map { $0 * (1 - opacity) }) > lightClockMaxLuminance {
                opacity += 0.01
            }
            return min(opacity, 1)
        }
        let veils = cells.map { overlay($0, toward: 1) { blackContrast(over: $0) >= veilTargetContrast } }
        // The color that changes the cover least overall, so one dark or bright spot can't decide alone.
        guard veils.reduce(0, +) < scrims.reduce(0, +) else {
            return Shade(textIsDark: false, opacity: scrims.max() ?? 0)
        }
        let glows = zip(texts, veils).filter { $1 > 0 }.map { Glow(frame: $0, opacity: $1) }
        return Shade(textIsDark: true, opacity: 0, glows: glows)
    }

    /// The decision on already-sampled cells, split out so it can be unit-tested without rendering.
    nonisolated static func choose(cells: [Cell], allowsDarkContent: Bool) -> Shade {
        guard !cells.isEmpty else { return Shade(textIsDark: false, opacity: 0) }
        // Prefer dark content only when it's reliable, the cover is light on average (not a dark photo
        // with a lone bright spot — the brightest cell alone must not flip a night scene to black text
        // on a haze), the photo is light enough that white text would need a heavy scrim, and the veil
        // dark text needs is genuinely lighter than that scrim.
        let decisionScrim = overlay(cells, toward: 0) { whiteContrast(over: $0) >= targetTextContrast }
        if allowsDarkContent, meanLuminance(cells) >= darkContentMinMeanLuminance, decisionScrim > darkContentThreshold {
            let whiteVeil = overlay(cells, toward: 1) { blackContrast(over: $0) >= veilTargetContrast }
            if whiteVeil < decisionScrim { return Shade(textIsDark: true, opacity: whiteVeil) }
        }
        // White content: cut the scrim to the higher render target so it holds up on device.
        return Shade(textIsDark: false, opacity: overlay(cells, toward: 0) { whiteContrast(over: $0) >= scrimTargetContrast })
    }

    /// Mean WCAG luminance of the sampled strip, used to keep dark content off a dark cover that only
    /// has a bright spot behind the bar.
    nonisolated static func meanLuminance(_ cells: [Cell]) -> CGFloat {
        guard !cells.isEmpty else { return 0 }
        return cells.reduce(CGFloat(0)) { $0 + luminance($1) } / CGFloat(cells.count)
    }

    /// Smallest overlay opacity (0...1) at which every cell, mixed `toward` the overlay color
    /// (0 = black scrim, 1 = white veil), passes `clears` on its resulting luminance. The brightest
    /// cell governs a black scrim and the darkest governs a white veil, so `allSatisfy` picks the
    /// worst case either way — a lone specular (or shadow) pixel still counts, which is why the
    /// sampling uses 1 pt cells.
    nonisolated static func overlay(_ cells: [Cell], toward tone: CGFloat, clears: (CGFloat) -> Bool) -> CGFloat {
        // One pass over the strip. More opacity only ever helps a cell (darker for a black scrim,
        // lighter for a white veil), so a shared step is raised until each cell clears; the final step
        // is the worst cell's.
        var step = 0
        // In short steps with written types, because Xcode 16 can't compile it as one line.
        func covered(_ cell: Cell) -> Cell {
            let kept: Double = 1 - Double(step) / 100
            let added: Double = Double(tone) * Double(step) / 100
            return cell * kept + added
        }
        for cell in cells {
            while step < 100, !clears(luminance(covered(cell))) {
                step += 1
            }
        }
        return CGFloat(step) / 100
    }

    /// Contrast of white (relative luminance 1) over a background of the given relative luminance.
    nonisolated static func whiteContrast(over background: CGFloat) -> CGFloat {
        1.05 / (background + 0.05)
    }

    /// Contrast of black (relative luminance 0) over a background of the given relative luminance.
    nonisolated static func blackContrast(over background: CGFloat) -> CGFloat {
        (background + 0.05) / 0.05
    }

    /// WCAG relative luminance of an sRGB color.
    nonisolated static func luminance(_ color: Cell) -> CGFloat {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.x) + 0.7152 * linear(color.y) + 0.0722 * linear(color.z)
    }

    /// Draws the strip of the cover behind the bar into a small bitmap (1 pt cells) and returns its
    /// pixels, row by row. Mirrors how the cover is shown: scaled to fill `coverSize`,
    /// centered — so the sampled brightness is what the eye sees behind the bar.
    nonisolated static func barCells(of image: UIImage, coverSize: CGSize, barHeight: CGFloat, background: UIColor? = nil) -> [Cell] {
        let w = Int(coverSize.width), h = Int(barHeight)
        guard w > 0, h > 0, image.size.width > 0, image.size.height > 0 else { return [] }
        let scale = max(coverSize.width / image.size.width, coverSize.height / image.size.height)
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let strip = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { ctx in
            // A cover with transparency shows the view's background through it; fill with that first so
            // a transparent area samples as what the eye sees, not as black.
            if let background {
                background.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            }
            image.draw(in: CGRect(
                x: (coverSize.width - drawn.width) / 2, y: (coverSize.height - drawn.height) / 2,
                width: drawn.width, height: drawn.height))
        }
        guard let cg = strip.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 0, to: data.count, by: 4).map { i in
            Cell(Double(data[i]), Double(data[i + 1]), Double(data[i + 2])) / 255
        }
    }
}

/// Soft white patches over the cover, one behind each text of the bar that needs it.
final class CoverGlowView: UIView {

    /// How far a glow stays at full strength around its text, before `blur` melts its edge away.
    private static let margin = CGSize(width: 18, height: 14)
    private static let blur: CGFloat = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// About as long as iOS takes to slide a title aside for new buttons.
    private static let slideDuration = 0.35

    private var shown: [(glow: CoverBarShade.Glow, patch: UIView)] = []

    /// When a text moves, its old glow fades out while the new one is already there: the title slides from
    /// one to the other, and would cross the bare cover in between.
    func show(_ glows: [CoverBarShade.Glow]) {
        guard glows != shown.map(\.glow) else { return }  // called on every scroll step
        // With no glow left, white text may be there already: no white patch must linger behind it.
        guard !glows.isEmpty else {
            shown = []
            return subviews.forEach { $0.removeFromSuperview() }
        }
        var leaving = shown
        shown = glows.map { glow in
            if let same = leaving.firstIndex(where: { $0.glow == glow }) { return leaving.remove(at: same) }
            return (glow, addPatch(for: glow))
        }
        for (_, patch) in leaving {
            UIView.animate(withDuration: Self.slideDuration, delay: 0, options: .curveEaseIn) {
                patch.alpha = 0
            } completion: { _ in
                patch.removeFromSuperview()
            }
        }
    }

    /// A view that draws nothing but its shadow is a blurred patch.
    private func addPatch(for glow: CoverBarShade.Glow) -> UIView {
        let patch = UIView()
        let shape = glow.frame.insetBy(dx: -Self.margin.width, dy: -Self.margin.height)
        UIView.performWithoutAnimation {
            patch.layer.shadowPath = UIBezierPath(roundedRect: shape, cornerRadius: shape.height / 2).cgPath
            patch.layer.shadowColor = UIColor.white.cgColor
            patch.layer.shadowOffset = .zero
            patch.layer.shadowRadius = Self.blur
            patch.layer.shadowOpacity = Float(glow.opacity)
            addSubview(patch)
        }
        return patch
    }
}

/// A gradient that darkens the cover behind the bar: solid over the bar area, easing (smoothstep) to
/// clear below it, so the shade never ends in a hard line. `isUserInteractionEnabled` is off so it
/// never steals touches from the list.
final class CoverScrimView: UIView {

    /// Points of easing below the bar area, over which the scrim fades out.
    static let fadeHeight: CGFloat = 150

    override class var layerClass: AnyClass { CAGradientLayer.self }
    private var gradient: CAGradientLayer { layer as! CAGradientLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows `color` at `opacity` over the top `barHeight` of the view, easing to clear across the
    /// rest. A black scrim darkens a bright cover for white content; a white veil lifts a light cover
    /// just enough for dark content. `opacity` 0 makes it fully clear.
    func apply(color: UIColor, opacity: CGFloat, barHeight: CGFloat) {
        let height = max(bounds.height, 1)
        let start = min(max(barHeight / height, 0), 1)
        let steps = stride(from: 0.0, through: 1.0, by: 0.1).map { CGFloat($0) }
        // Solid from the top down to `start`, then a smoothstep fade to clear at the bottom.
        let falloff = steps.map { t in 1 - t * t * (3 - 2 * t) }
        gradient.colors = ([falloff[0]] + falloff).map { color.withAlphaComponent(opacity * $0).cgColor }
        gradient.locations = ([0] + steps.map { start + (1 - start) * $0 }).map { NSNumber(value: Double($0)) }
    }
}
