import UIKit

/// How the bar looks at one moment: clear over the cover or solid, with dark or light content.
@MainActor
struct CoverBarLook {
    var isSolid: Bool
    /// Whether the content over the cover is dark. The solid bar uses the screen's own label color.
    var contentIsDark: Bool
    var solidColor: UIColor
    var titleFont: UIFont?
    var traits: UITraitCollection

    // On the solid bar use this screen's own label color: left dynamic, iOS 26 can turn it white on a
    // white bar while it still draws the bar in dark style.
    var textColor: UIColor {
        isSolid ? .label.resolvedColor(with: traits) : (contentIsDark ? .black : .white)
    }

    var appearance: UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = isSolid ? solidColor : .clear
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
        // style even when the app's own bar is `.black`; past the cover the app's style comes back.
        let wantsLightStatusBar = !look.isSolid && !look.contentIsDark
        let targetBarStyle: UIBarStyle =
            look.isSolid ? (savedBarStyle ?? .default) : (look.contentIsDark ? .default : .black)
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
