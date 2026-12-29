import UIKit

/// How the bar looks at one moment: clear over the cover or solid, with dark or light content.
@MainActor
struct CoverBarLook {
    var isSolid: Bool
    /// Whether the content over the cover is dark. The solid bar uses the screen's own label color, or its
    /// opposite over a bar color that would hide it.
    var contentIsDark: Bool
    var solidColor: UIColor
    var titleFont: UIFont?
    var traits: UITraitCollection

    // On the solid bar use this screen's own label color: left dynamic, iOS 26 can turn it white on a
    // white bar while it still draws the bar in dark style.
    var textColor: UIColor {
        guard isSolid else { return contentIsDark ? .black : .white }
        guard solidColorHidesLabel else { return .label.resolvedColor(with: traits) }
        return traits.userInterfaceStyle == .dark ? .black : .white
    }

    /// The clock is light with white content, over the cover or on a dark bar color in light mode. iOS 26
    /// can still keep it black on that color.
    var needsLightStatusBar: Bool {
        isSolid ? solidColorHidesLabel && traits.userInterfaceStyle != .dark : !contentIsDark
    }

    private var solidColorHidesLabel: Bool {
        guard let bar = solidColor.luminance(with: traits), let label = UIColor.label.luminance(with: traits)
        else { return false }
        return (max(bar, label) + 0.05) / (min(bar, label) + 0.05) < 4.5  // WCAG AA for text
    }

    var appearance: UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        // Resolved like the text, or a bar in dark style could draw the other variant of the color under it.
        appearance.backgroundColor = isSolid ? solidColor.resolvedColor(with: traits) : .clear
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: textColor]
        // Left out when not set, so iOS keeps its own font.
        if let titleFont { appearance.titleTextAttributes[.font] = titleFont.grownLikeABarTitle(for: traits) }
        return appearance
    }
}

/// Colors the navigation bar that all the screens share, and gives it back as it was.
@MainActor
final class SharedBarStyle {
    private var savedTintColor: UIColor?
    private var savedBarStyle: UIBarStyle?

    /// Whether the status-bar clock should be light (white content over the cover). Drives both the
    /// shared bar's barStyle and the controller's `preferredStatusBarStyle`, so the clock is right
    /// whether the host's navigation controller reads barStyle or forwards the style to its top controller.
    private(set) var prefersLightStatusBar = false

    func save(_ navigationController: UINavigationController?) {
        savedTintColor = navigationController?.navigationBar.tintColor
        savedBarStyle = navigationController?.navigationBar.barStyle
    }

    func restore(_ navigationController: UINavigationController?) {
        navigationController?.navigationBar.tintColor = savedTintColor
        if let savedBarStyle { navigationController?.navigationBar.barStyle = savedBarStyle }
        navigationController?.setNeedsStatusBarAppearanceUpdate()
    }

    func apply(_ look: CoverBarLook, to navigationController: UINavigationController?) {
        navigationController?.navigationBar.tintColor = look.textColor
        // White content over the cover needs a light status bar so the clock matches it. Driving the
        // shared bar's barStyle makes a stock UINavigationController report `.lightContent`; the same
        // intent drives `preferredStatusBarStyle` so a navigation controller that forwards the style to
        // its top controller (ignoring barStyle) gets a light clock too. Dark content needs the default
        // style even when the app's own bar is `.black`; past the cover the app's style comes back,
        // unless the bar color needs white content.
        let wantsLightStatusBar = look.needsLightStatusBar
        let targetBarStyle: UIBarStyle =
            wantsLightStatusBar ? .black : (look.isSolid ? (savedBarStyle ?? .default) : .default)
        let needsStatusBarUpdate =
            navigationController?.navigationBar.barStyle != targetBarStyle || prefersLightStatusBar != wantsLightStatusBar
        navigationController?.navigationBar.barStyle = targetBarStyle
        prefersLightStatusBar = wantsLightStatusBar
        if needsStatusBarUpdate { navigationController?.setNeedsStatusBarAppearanceUpdate() }
    }
}

extension UIFont {
    /// The font iOS gives a bar title at the default text size.
    static let standardBarTitle = UIFont.systemFont(ofSize: 17, weight: .semibold)

    /// iOS grows its own bar title from 17 to 21 points with the text size, but leaves a custom font as it is.
    func grownLikeABarTitle(for traits: UITraitCollection) -> UIFont {
        let standard = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits).pointSize
        return withSize(pointSize * min(max(standard, 17), 21) / 17)
    }
}

extension UIColor {
    /// WCAG relative luminance of this color as `traits` show it, or `nil` for a pattern, which has none.
    fileprivate func luminance(with traits: UITraitCollection) -> CGFloat? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        guard resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        return CoverBarShade.luminance(CoverBarShade.Cell(x: Double(red), y: Double(green), z: Double(blue)))
    }

    /// This color as it looks over the system background, with nothing showing through.
    var opaque: UIColor {
        UIColor { traits in
            let color = self.resolvedColor(with: traits)
            guard color.cgColor.alpha < 1 else { return color }
            let over = CIColor(color: color)
            let under = CIColor(color: UIColor.systemBackground.resolvedColor(with: traits))
            func mix(_ channel: KeyPath<CIColor, CGFloat>) -> CGFloat {
                over[keyPath: channel] * over.alpha + under[keyPath: channel] * (1 - over.alpha)
            }
            return UIColor(red: mix(\.red), green: mix(\.green), blue: mix(\.blue), alpha: 1)
        }
    }
}
