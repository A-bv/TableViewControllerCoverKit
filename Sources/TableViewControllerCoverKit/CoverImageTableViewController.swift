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
    /// a search. Defaults to `.systemBackground`. The title turns white or black over a color that would
    /// hide it. On iOS 26 the system picks the color of the clock, and can keep it black on a dark color.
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

    /// Whether the cover is behind the navigation bar. `false` with no cover, once the rows reach the bar,
    /// or while a search is open. It is already `true` right after the first `setCoverImage(_:)`, since
    /// the list opens at the top of the cover.
    public var isCoverBehindBar: Bool {
        sourceImage != nil && !(isBarSolid && hasPositionedContent)
    }

    /// Called when `isCoverBehindBar` changes, for example to show other bar buttons over the cover than
    /// over the solid bar. Only called while the view is in a window and laid out: a screen that opens
    /// with a cover gets one call at its first layout. Does nothing by default.
    open func coverBehindBarDidChange() {}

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
    private var isOnScreen = false
    private var lastToldCoverIsBehindBar = false
    private let sharedBar = SharedBarStyle()
    private let barTexts = BarTextFinder()
    private let keyboardRow = KeyboardRowBackground()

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
    // Whether the sampled cover is light enough for dark bar content over a white veil (set by the
    // automatic shade). White content over a black scrim otherwise.
    private var shadeTextIsDark = false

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
        tellIfCoverIsBehindBar()  // a first cover on an open screen may not lay it out again
    }

    open override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        installCoverIfNeeded()
        // Install is gated on cover *size*, which doesn't change when only the safe area does
        // (e.g. the status bar resolving once the view enters a window). Recompute the insets on
        // every pass so they stay correct in that case — it's cheap arithmetic.
        if installedCoverSize != .zero { configureContentInsets() }
        updateBar()  // opening or closing a search lays out again, without a scroll
        tellIfCoverIsBehindBar()
        keyboardRow.place(in: tableView)
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        barTexts.follow(navigationItem) { [weak self] in self?.recomputeShadeIfNeeded() }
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
            textFrames: Self.buttonsHaveTheirOwnBackground && allowsDarkContent ? barTextFrames : nil)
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

    private var barTextFrames: [CGRect] {
        barTexts.textFrames(
            in: self, barArea: maxSafeAreaTopSeen, statusBarHeight: statusBarHeight, titleFont: barTitleFont)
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
        sharedBar.save(navigationController)
        applyBarAppearance()
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        barTexts.hasScreenSettled = true
        recomputeShadeIfNeeded()
        tellIfCoverIsBehindBar()  // it may have changed while the view was out of the window
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        barTexts.hasScreenSettled = false
        // Otherwise the cover's color, and its light status bar, bleed into whatever is shown next.
        sharedBar.restore(navigationController)
    }

    /// Light over the cover when the bar shows white content, so the status-bar clock matches it. This
    /// also covers a navigation controller that forwards the status-bar style to its top controller
    /// (via `childForStatusBarStyle`), which ignores the bar's `barStyle`. Follows the system otherwise.
    open override var preferredStatusBarStyle: UIStatusBarStyle {
        sharedBar.prefersLightStatusBar ? .lightContent : super.preferredStatusBarStyle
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

    /// Keeps the row a keyboard is on readable, see `KeyboardRowBackground`.
    open override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        keyboardMoved(to: context.nextFocusedItem as? UITableViewCell)
    }

    final func keyboardMoved(to cell: UITableViewCell?) {
        keyboardRow.move(to: cell, in: tableView)
    }

    /// Drives the bar fade and the cover's overscroll stretch. If you override this (or any of the
    /// other overridden lifecycle methods), call `super` or those effects stop working.
    open override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y
        updateBar()
        tellIfCoverIsBehindBar()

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

    /// Out of a window, or before the list has its place, the scroll position and the safe area say nothing yet.
    private func tellIfCoverIsBehindBar() {
        guard hasPositionedContent, view.window != nil, isCoverBehindBar != lastToldCoverIsBehindBar else { return }
        lastToldCoverIsBehindBar = isCoverBehindBar
        coverBehindBarDidChange()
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
        let look = CoverBarLook(
            isSolid: isBarSolid, contentIsDark: contentIsDark, solidColor: solidColor, titleFont: barTitleFont,
            traits: traitCollection)
        let appearance = look.appearance
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        // The appearances above are this controller's own; the bar's tintColor and barStyle are the
        // shared object. Only touch them while we're the visible controller, so a late scroll after
        // viewWillDisappear can't recolor the next screen's bar.
        if isOnScreen { sharedBar.apply(look, to: navigationController) }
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
