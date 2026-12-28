import UIKit

/// A `UITableViewController` that shows a cover image behind its list. When the list reaches the
/// navigation bar, the bar fades from transparent to a solid color; pulling down past the top
/// stretches the cover with a spring. Subclass it, call `setCoverImage(_:)`, and fill the table as
/// usual; it must live inside a `UINavigationController` for the bar fade.
open class CoverImageTableViewController: UITableViewController {

    /// The resting height reserved at the top for the navigation bar over the cover. A larger value
    /// lowers the list's top content inset by the same amount. When `nil` (the default) it follows
    /// the safe-area top.
    public var expandedBarHeight: CGFloat? {
        didSet { if isViewLoaded, installedCoverSize != .zero { configureContentInsets() } }
    }

    /// Color the navigation bar fades to when the list reaches it, also shown behind the clock during
    /// a search. Defaults to `.systemBackground`.
    public var barBackgroundColor: UIColor = .systemBackground {
        didSet { reapplyBarAppearance() }
    }

    /// How the title, buttons and the status-bar clock are kept readable over the cover. Defaults to
    /// `.automatic`, which samples the cover and uses dark content on a light photo or white content
    /// on a dark or busy one. Use `.light` or `.dark` to force the content color and skip sampling.
    public var barContentStyle: BarContentStyle = .automatic {
        didSet {
            guard barContentStyle != oldValue else { return }
            sampledBarKey = nil
            if barContentStyle != .automatic { applyShade(CoverBarShade.Shade(textIsDark: false, opacity: 0)) }
            reapplyBarAppearance()
            recomputeShadeIfNeeded()
        }
    }

    /// Font of the title in the navigation bar, over the cover and on the solid bar. Defaults to `nil`,
    /// the standard font. Give it the size you want at the default text size (the standard title is 17
    /// points): it then grows with the user's text size, as much as the standard title does.
    public var barTitleFont: UIFont? {
        didSet {
            guard barTitleFont != oldValue else { return }
            reapplyBarAppearance()
            recomputeShadeIfNeeded()  // the title takes more or less room
        }
    }

    // Clear over the cover, solid once the rows reach the bar or a search opens, never in between: iOS
    // picks the clock and button colors from what is behind the bar, and half-faded it picks wrong.
    private var isBarSolid = false

    private enum Constants {
        static let scrollIndicatorPadding: CGFloat = 20
        static let vignetteIntensity = 0.12
        // Fraction of the image diagonal at which edge-darkening begins; scales with the cover size.
        static let vignetteRadius = 0.35
        static let barFadeDuration = 0.2
        static let coverOverlap: CGFloat = 22
    }

    private let coverImageView = UIImageView()
    private let coverBackgroundView = UIView()
    private let coverScrimView = CoverScrimView()
    private let coverGlowView = CoverGlowView()
    // The bar's color again, but over the cover: iOS reads what is behind the bar, not the bar's own color.
    private let barBackdropView = UIView()

    private var sourceImage: UIImage?
    private var installedCoverSize: CGSize = .zero
    private let coverRender = LatestResult()
    private var hasPositionedContent = false
    private var maxSafeAreaTopSeen: CGFloat = 0
    private var savedBarTintColor: UIColor?
    private var savedBarStyle: UIBarStyle?
    private var isOnScreen = false
    private let focusedRowBackingView = UIView()
    private weak var focusedCell: UITableViewCell?

    // The automatic-shade state. `sampledBarKey` records what the current scrim was computed for, so
    // the sampling only re-runs when one of those values actually changes.
    private struct ShadeKey: Equatable {
        var size: CGSize
        var barHeight: CGFloat
        var allowsDarkContent: Bool
        var backdrop: UIColor
        var textFrames: [CGRect]?
    }
    private var sampledBarKey: ShadeKey?
    private let shadeSampling = LatestResult()
    private var scrimOpacity: CGFloat = 0
    private var glows: [CoverBarShade.Glow] = []
    private var titleFrame: CGRect = .zero
    private var hasMeasuredTitle = false
    private var hasAppeared = false
    private var titleObservations: [NSKeyValueObservation] = []
    // Whether the sampled cover is light enough for dark bar content over a white veil (set by the
    // automatic shade). White content over a black scrim otherwise.
    private var shadeTextIsDark = false
    // Whether the status-bar clock should be light (white content over the cover). Drives both the
    // shared bar's barStyle and `preferredStatusBarStyle`, so the clock is right whether the host's
    // navigation controller reads barStyle or forwards the style to this controller.
    private var prefersLightStatusBar = false

    /// Sets (or replaces) the cover image. The resize and vignette run off the main thread, so the
    /// cover appears a little after this returns, or after the first layout if you set it before the
    /// view loads, never synchronously (its first render can take noticeably longer than a frame).
    public func setCoverImage(_ image: UIImage) {
        // A zero-dimension image (failed decode, empty asset) would divide by zero in the display
        // resize and render blank. Reject it and keep any cover already set.
        guard image.size.width > 0, image.size.height > 0 else { return }
        sourceImage = image
        installedCoverSize = .zero
        // Force the shade to re-sample for the new image, even if it resolves to the same cover size.
        sampledBarKey = nil
        // Don't force the view to load from a data setter: if the view isn't loaded yet, the first
        // layout pass installs the cover at the right size.
        if isViewLoaded { installCoverIfNeeded() }
        // Now that a cover exists, style the bar if we're on screen (e.g. a cover that arrives after
        // the controller appeared); off screen, viewWillAppear handles it.
        reapplyBarAppearance()
    }

    open override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        installCoverIfNeeded()
        // Install is gated on cover *size*, which doesn't change when only the safe area does
        // (e.g. the status bar resolving once the view enters a window). Recompute the insets on
        // every pass so they stay correct in that case — it's cheap arithmetic.
        if installedCoverSize != .zero { configureContentInsets() }
        updateBar()  // opening or closing a search lays out again, without a scroll
        placeFocusedRowBacking()
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        focusedRowBackingView.isUserInteractionEnabled = false
        // A title often arrives with the data, after the glow was placed for the old one, and buttons
        // added later can push it aside. Neither lays out the list.
        titleObservations = [
            followTitle(\.title), followTitle(\.titleView),
            followTitle(\.leftBarButtonItem), followTitle(\.leftBarButtonItems),
            followTitle(\.rightBarButtonItem), followTitle(\.rightBarButtonItems),
        ]
    }

    private func followTitle<Value>(_ change: KeyPath<UINavigationItem, Value>) -> NSKeyValueObservation {
        navigationItem.observe(change) { [weak self] _, _ in
            Task { @MainActor in self?.recomputeShadeIfNeeded() }
        }
    }

    private func installCoverIfNeeded() {
        guard let sourceImage else { return }
        let size = coverDisplaySize
        guard size.width > 0, size.height > 0, size != installedCoverSize else { return }
        installedCoverSize = size
        // A genuine size change (e.g. a rotation to landscape) can legitimately *lower* the
        // safe-area top, so start the ratchet over for the new size instead of keeping the taller
        // value from the old one.
        maxSafeAreaTopSeen = 0

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.isAccessibilityElement = false  // decorative; VoiceOver skips the cover
        coverImageView.frame = CGRect(origin: .zero, size: size)
        if coverImageView.superview == nil { coverBackgroundView.addSubview(coverImageView) }
        // The scrim sits above the cover but below the list, so it darkens only the photo behind the
        // bar. Added after the image view so the image view stays the background's first subview.
        if coverScrimView.superview == nil { coverBackgroundView.addSubview(coverScrimView) }
        if coverGlowView.superview == nil { coverBackgroundView.addSubview(coverGlowView) }
        if barBackdropView.superview == nil { coverBackgroundView.addSubview(barBackdropView) }
        tableView.backgroundView = coverBackgroundView
        configureContentInsets()

        if !hasPositionedContent {
            tableView.contentOffset = CGPoint(x: 0, y: -tableView.adjustedContentInset.top)
            hasPositionedContent = true
        }

        renderCover(sourceImage, at: size)
    }

    /// Where the cover render and the bar sampling run. Tests replace it to run them inline, or to
    /// finish them in an order they choose.
    final var runner: LatestResult.Runner = LatestResult.offMain

    /// Resizing plus the Core Image vignette are the expensive part, so they run off the main
    /// thread. Only the newest render is applied, so a fast rotation or a replaced cover (even at the
    /// same size) can't leave a stale image on screen.
    private func renderCover(_ image: UIImage, at size: CGSize) {
        coverRender.run(on: runner) {
            Self.vignetted(Self.resizedToDisplay(image, to: size))
        } apply: { [weak self] rendered in
            self?.coverImageView.image = rendered
        }
    }

    private var coverDisplaySize: CGSize {
        CGSize(width: view.bounds.width, height: view.bounds.height / 2 + Constants.coverOverlap)
    }

    // MARK: - Automatic shade

    /// Samples the cover behind the bar (off the main thread, like the cover render) and installs the
    /// scrim that photo needs, so white title, buttons and clock stay readable. Gated so it only runs
    /// when the cover, its size or the bar height actually changes — never per scroll frame.
    private func recomputeShadeIfNeeded() {
        guard barContentStyle == .automatic, let sourceImage, installedCoverSize != .zero else { return }
        let barHeight = maxSafeAreaTopSeen
        guard barHeight > 0 else { return }
        // Dark content is only reliable in light interface mode (see `CoverBarShade.choose`), so the
        // choice — and thus the key it's cached under — depends on the current interface style.
        let allowsDarkContent = traitCollection.userInterfaceStyle != .dark
        // A transparent cover shows the table's background through it; resolve it now, on the main actor,
        // so the off-main sampling composites over what the eye sees rather than reading it as black.
        let backdrop = (tableView.backgroundColor ?? .systemBackground).resolvedColor(with: traitCollection)
        let key = ShadeKey(
            size: installedCoverSize, barHeight: barHeight, allowsDarkContent: allowsDarkContent, backdrop: backdrop,
            textFrames: Self.buttonsHaveTheirOwnBackground && allowsDarkContent ? barTextFrames() : nil)
        guard key != sampledBarKey else { return }
        sampledBarKey = key
        let coverSize = coverDisplaySize
        shadeSampling.run(on: runner) {
            if let textFrames = key.textFrames {
                return CoverBarShade.choose(
                    for: sourceImage, coverSize: coverSize, barHeight: barHeight, textFrames: textFrames,
                    background: backdrop)
            }
            return CoverBarShade.choose(
                for: sourceImage, coverSize: coverSize, barHeight: barHeight,
                allowsDarkContent: allowsDarkContent, background: backdrop)
        } apply: { [weak self] shade in
            self?.applyShade(shade)
        }
    }

    /// Whether the bar's buttons are iOS 26 glass, readable over any cover without help from a shade. An
    /// app can keep the older design, by building with an older Xcode or by asking for it.
    static let buttonsHaveTheirOwnBackground: Bool = {
        #if compiler(>=6.2)
            guard #available(iOS 26, *) else { return false }
            return Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool != true
        #else
            return false
        #endif
    }()

    /// Where the clock, the battery and the title are, in points from the top of the cover.
    private func barTextFrames() -> [CGRect] {
        var frames: [CGRect] = []
        let status = statusBarHeight, bar = navigationController?.navigationBar.bounds.height ?? 0
        // In a sheet the status bar is above the list, not over it: the safe area holds only the bar.
        if status > 0, maxSafeAreaTopSeen >= status + bar - 1, let window = view.window {
            // In a split view they are at the sides of the window, not of this column.
            let column: UIView = navigationController?.view ?? view, width = window.bounds.width
            let columnX = column.bounds.width < width ? column.convert(CGPoint.zero, to: nil).x : 0
            // iOS doesn't say where they are: both sit near a side, a little under the middle.
            let size = CGSize(width: traitCollection.userInterfaceIdiom == .pad ? 140 : 96, height: 22)
            let y = status / 2 + 2 - size.height / 2
            frames = [16, width - 16 - size.width].map { CGRect(origin: CGPoint(x: $0 - columnX, y: y), size: size) }
        }
        updateTitleFrame()
        // Scrolling adds a tiny rounding error; without the inset it could move the frame by a whole point.
        return titleFrame.isEmpty ? frames : frames + [titleFrame.insetBy(dx: 0.01, dy: 0.01).integral]
    }

    /// iOS moves or shortens a long title to make room for the buttons, so its place is read from the bar.
    private func updateTitleFrame() {
        guard let bar = navigationController?.navigationBar else { return titleFrame = .zero }
        // An open search hides the bar: keep the place the title comes back to.
        guard navigationItem.searchController?.isActive != true, !bar.isHidden else { return }
        let text = navigationItem.title ?? ""
        // Until the screen has settled, the title is still sliding in: expect it in the middle.
        if hasAppeared {
            bar.layoutIfNeeded()
            if let shown = navigationItem.titleView ?? bar.firstLabel(showing: text), shown.isDescendant(of: bar) {
                hasMeasuredTitle = true
                return titleFrame = shown.convert(shown.bounds, to: view).offsetBy(dx: 0, dy: -view.bounds.minY)
            }
        }
        // Coming back to this screen, the last known place beats a guess.
        if !hasAppeared, hasMeasuredTitle { return }
        guard navigationItem.titleView == nil, !text.isEmpty else { return titleFrame = .zero }
        let font = grownWithTextSize(barTitleFont ?? .systemFont(ofSize: 17, weight: .semibold))
        let size = (text as NSString).size(withAttributes: [.font: font])
        let width = min(size.width, max(0, view.bounds.width - 150))
        titleFrame = CGRect(
            x: (view.bounds.width - width) / 2, y: maxSafeAreaTopSeen - bar.bounds.height + 22 - size.height / 2,
            width: width, height: size.height)
    }

    /// iOS grows its own bar title from 17 to 21 points with the text size, but leaves a custom font as it is.
    private func grownWithTextSize(_ font: UIFont) -> UIFont {
        let standard = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traitCollection).pointSize
        return font.withSize(font.pointSize * min(max(standard, 17), 21) / 17)
    }

    /// Stores the chosen content color and overlay, shows it, and re-applies the bar so the title,
    /// buttons and status bar follow.
    private func applyShade(_ shade: CoverBarShade.Shade) {
        shadeTextIsDark = shade.textIsDark
        scrimOpacity = shade.opacity
        glows = shade.glows
        updateScrim()
        reapplyBarAppearance()
    }

    /// Sizes the scrim to the bar area plus its fade and paints it: a black scrim for white content,
    /// a white veil for dark content. A non-automatic style, or a cover that needs none, leaves it clear.
    private func updateScrim() {
        // Reading the bar area and the scrim's bounds touches `view`, which would force the view to
        // load. Setting `barContentStyle` (which applies a shade) before the view loads must not do
        // that — the first layout pass installs the scrim once the view is up.
        guard isViewLoaded else { return }
        // The real bar's area, not `expandedBarHeight`, which only moves the list.
        let barArea = maxSafeAreaTopSeen
        coverScrimView.frame = CGRect(
            x: 0, y: 0, width: view.bounds.width, height: barArea + CoverScrimView.fadeHeight)
        coverScrimView.apply(
            color: shadeTextIsDark ? .white : .black,
            opacity: barContentStyle == .automatic ? scrimOpacity : 0,
            barHeight: barArea)
        coverGlowView.show(barContentStyle == .automatic ? glows : [])
        barBackdropView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: barArea)
    }

    private func configureContentInsets() {
        // Ratchets upward within a given size: the safe-area top can momentarily collapse (e.g. the
        // bar hiding mid-transition) and we don't want the cover or content to jump when it does.
        // The ratchet is reset on a real size change (see installCoverIfNeeded) so a rotation to a
        // shorter safe area still takes effect.
        maxSafeAreaTopSeen = max(maxSafeAreaTopSeen, view.safeAreaInsets.top)
        let barArea = resolvedBarArea
        let halfHeight = view.bounds.height / 2
        let indicator =
            halfHeight - (barArea - statusBarHeight) + Constants.coverOverlap + Constants.scrollIndicatorPadding
        // Only the top is ours to manage; leave the other edges alone so a bottom inset a subclass
        // set (e.g. room for a mini-player or toolbar) survives every layout pass. Clamp to 0: a
        // large `expandedBarHeight` (or a very short view) can drive these negative, which would
        // pull the first rows up underneath the cover.
        tableView.contentInset.top = max(0, halfHeight - barArea)
        tableView.verticalScrollIndicatorInsets.top = max(0, indicator)
        updateScrim()
        recomputeShadeIfNeeded()
    }

    /// The resting height the bar and status bar occupy over the cover: an explicit
    /// `expandedBarHeight` plus the status bar, otherwise the tallest safe-area top seen for this size.
    private var resolvedBarArea: CGFloat {
        expandedBarHeight.map { $0 + statusBarHeight } ?? maxSafeAreaTopSeen
    }

    // Resolved from the view's own window scene only — deliberately avoids `UIApplication.shared`
    // so the library stays compilable in app-extension targets. Reads 0 before the view is in a
    // window, which is fine: the cover is laid out again once it is.
    private var statusBarHeight: CGFloat {
        view.window?.windowScene?.statusBarManager?.statusBarFrame.height ?? 0
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isOnScreen = true
        savedBarTintColor = navigationController?.navigationBar.tintColor
        savedBarStyle = navigationController?.navigationBar.barStyle
        applyBarAppearance()
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        recomputeShadeIfNeeded()
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        hasAppeared = false
        // `applyBarAppearance` mutates the *shared* navigation bar's tintColor and barStyle, so
        // restore both on the way out — otherwise the cover's color, and its light status bar,
        // bleed into whatever is shown next.
        navigationController?.navigationBar.tintColor = savedBarTintColor
        if let savedBarStyle { navigationController?.navigationBar.barStyle = savedBarStyle }
        navigationController?.setNeedsStatusBarAppearanceUpdate()
    }

    /// Light over the cover when the bar shows white content, so the status-bar clock matches it. This
    /// also covers a navigation controller that forwards the status-bar style to its top controller
    /// (via `childForStatusBarStyle`), which ignores the bar's `barStyle`. Follows the system otherwise.
    open override var preferredStatusBarStyle: UIStatusBarStyle {
        prefersLightStatusBar ? .lightContent : super.preferredStatusBarStyle
    }

    /// A light/dark interface switch changes the bar's text color, and whether dark content is safe over
    /// the cover; a new text size changes the size of the title. Both are re-applied when that happens. If
    /// you override this, call `super` or the content won't re-adapt.
    open override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        guard
            traitCollection.hasDifferentColorAppearance(comparedTo: previous)
                || traitCollection.preferredContentSizeCategory != previous?.preferredContentSizeCategory
        else { return }
        reapplyBarAppearance()
        recomputeShadeIfNeeded()
    }

    /// iOS paints the row a keyboard is on with a see-through color, so the cover would show behind its
    /// text. The list's own background goes behind that row, and only that one.
    open override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        keyboardMoved(to: context.nextFocusedItem as? UITableViewCell)
    }

    final func keyboardMoved(to cell: UITableViewCell?) {
        focusedCell = cell
        placeFocusedRowBacking()
    }

    /// Follows the row when the list changes under it, and leaves with it.
    private func placeFocusedRowBacking() {
        guard let cell = focusedCell, cell.isDescendant(of: tableView), let background = tableView.backgroundView else {
            return focusedRowBackingView.removeFromSuperview()
        }
        focusedRowBackingView.backgroundColor = (tableView.backgroundColor ?? .systemBackground).opaque
        focusedRowBackingView.frame = cell.convert(cell.bounds, to: tableView)
        focusedRowBackingView.layer.cornerRadius = cell.layer.cornerRadius
        focusedRowBackingView.layer.maskedCorners = cell.layer.maskedCorners
        if focusedRowBackingView.superview == nil {
            tableView.insertSubview(focusedRowBackingView, aboveSubview: background)
        }
    }

    /// Drives the bar fade and the cover's overscroll stretch. If you override this (or any of the
    /// other overridden lifecycle methods), call `super` or those effects stop working.
    open override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y
        updateBar()

        let restOffset = -scrollView.adjustedContentInset.top
        let stretch = Self.overscrollStretch(
            restOffset: restOffset, offset: offset, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        coverImageView.frame.size.height = coverDisplaySize.height + stretch
    }

    /// Fades the bar between clear and solid when the rows reach it or leave it. An open search counts as
    /// solid: iOS then hides the bar and picks the clock color without looking at the cover.
    private func updateBar() {
        guard sourceImage != nil else { return }  // no cover yet: nothing for the rows to pass
        // The safe area ends where the bar really ends, whatever the phone, in a sheet, or with the
        // status bar hidden; adding the bar and status bar heights misses the gap some phones leave.
        let rowsReachTheBar = tableView.contentOffset.y + view.safeAreaInsets.top >= 0
        let isSearching = navigationItem.searchController?.isActive == true
        let shouldBeSolid = rowsReachTheBar || isSearching
        guard shouldBeSolid != isBarSolid else { return }
        isBarSolid = shouldBeSolid
        // No fade while the screen opens and the list is still being placed under the cover.
        guard isOnScreen, hasPositionedContent else { return applyBarAppearance() }
        UIView.animate(
            withDuration: Constants.barFadeDuration, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.applyBarAppearance()
            self.navigationController?.navigationBar.layoutIfNeeded()
        }
    }

    /// The extra height the cover gains on overscroll. Suppressed under Reduce Motion, since the
    /// elastic spring is exactly the kind of decorative motion that setting turns off.
    static func overscrollStretch(restOffset: CGFloat, offset: CGFloat, reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 0 : max(0, restOffset - offset)
    }

    /// Re-applies the bar appearance after a configuration change, so a color or content style set
    /// while the controller is on screen and stationary takes effect at once instead of waiting for
    /// the next scroll. Gated on being on screen: off screen the shared bar is not ours to touch,
    /// and `viewWillAppear` re-applies with the current values when the controller returns.
    private func reapplyBarAppearance() {
        if isOnScreen { applyBarAppearance() }
    }

    private func applyBarAppearance() {
        // With no cover set, this isn't a cover screen: leave the shared bar exactly as it is.
        guard sourceImage != nil else { return }
        let solidColor = barBackgroundColor.opaque  // or the rows would show through the bar
        barBackdropView.backgroundColor = solidColor
        barBackdropView.alpha = isBarSolid ? 1 : 0

        // Dark content when the app forces `.dark`, or when `.automatic` sampled the cover as light
        // enough for dark content over a white veil. White content otherwise — the adaptive black
        // scrim keeps it readable. `.light` always stays white.
        let contentIsDark = barContentStyle == .dark || (barContentStyle == .automatic && shadeTextIsDark)
        let coverForeground: UIColor = contentIsDark ? .black : .white
        // On the solid bar use this screen's own label color: left dynamic, iOS 26 can turn it white on a
        // white bar while it still draws the bar in dark style.
        let textColor: UIColor = isBarSolid ? .label.resolvedColor(with: traitCollection) : coverForeground

        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = isBarSolid ? solidColor : .clear
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: textColor]
        // Left out when not set, so iOS keeps its own font.
        if let barTitleFont { appearance.titleTextAttributes[.font] = grownWithTextSize(barTitleFont) }
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        // The appearances above are this controller's own; the bar's tintColor and barStyle are the
        // shared object. Only touch them while we're the visible controller, so a late scroll after
        // viewWillDisappear can't recolor the next screen's bar.
        guard isOnScreen else { return }
        navigationController?.navigationBar.tintColor = textColor
        // White content over the cover needs a light status bar so the clock matches it. Driving the
        // shared bar's barStyle makes a stock UINavigationController report `.lightContent`; the same
        // intent drives `preferredStatusBarStyle` so a navigation controller that forwards the style to
        // its top controller (ignoring barStyle) gets a light clock too. Dark content needs the default
        // style even when the app's own bar is `.black`; past the cover the app's style comes back.
        let wantsLightStatusBar = !isBarSolid && !contentIsDark
        let targetBarStyle: UIBarStyle =
            isBarSolid ? (savedBarStyle ?? .default) : (contentIsDark ? .default : .black)
        let needsStatusBarUpdate =
            navigationController?.navigationBar.barStyle != targetBarStyle || prefersLightStatusBar != wantsLightStatusBar
        navigationController?.navigationBar.barStyle = targetBarStyle
        prefersLightStatusBar = wantsLightStatusBar
        if needsStatusBarUpdate { navigationController?.setNeedsStatusBarAppearanceUpdate() }
    }

    private nonisolated static func vignetted(_ image: UIImage) -> UIImage {
        guard let input = CIImage(image: image), let filter = CIFilter(name: "CIVignetteEffect") else { return image }
        let extent = input.extent
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
        filter.setValue(Constants.vignetteIntensity, forKey: "inputIntensity")
        filter.setValue(Constants.vignetteRadius * hypot(extent.width, extent.height), forKey: "inputRadius")
        // A fresh CIContext per render is fine here: vignetting runs only when the cover is set or
        // resized, not per frame, so caching one (and sharing it across threads) buys nothing.
        let context = CIContext()
        guard let output = filter.outputImage,
            let cg = context.createCGImage(output, from: input.extent)
        else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    private nonisolated static func resizedToDisplay(_ image: UIImage, to size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let scaled = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let origin = CGPoint(x: (size.width - scaled.width) / 2, y: (size.height - scaled.height) / 2)
            image.draw(in: CGRect(origin: origin, size: scaled))
        }
    }
}

extension UIColor {
    /// This color as it looks over the system background, with nothing showing through.
    fileprivate var opaque: UIColor {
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

extension UIView {
    fileprivate func firstLabel(showing text: String) -> UILabel? {
        if let label = self as? UILabel, label.text == text, !label.isHidden, label.alpha > 0 { return label }
        return subviews.lazy.compactMap { $0.firstLabel(showing: text) }.first
    }
}
