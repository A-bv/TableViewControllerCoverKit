import UIKit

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
