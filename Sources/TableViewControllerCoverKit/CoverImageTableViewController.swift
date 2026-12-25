import UIKit

/// A `UITableViewController` that shows a cover image behind its list. As the list scrolls up, the
/// navigation bar fades from transparent to a solid colour; pulling down past the top stretches the
/// cover with a spring. Subclass it, call `setCoverImage(_:)`, and fill the table as usual; it must
/// live inside a `UINavigationController` for the bar fade.
open class CoverImageTableViewController: UITableViewController {

    /// The resting height reserved at the top for the navigation bar over the cover. A larger value
    /// lowers the list's top content inset by the same amount. When `nil` (the default) it follows
    /// the safe-area top.
    public var expandedBarHeight: CGFloat? {
        didSet { if isViewLoaded, installedCoverSize != .zero { configureContentInsets() } }
    }

    /// Colour the navigation bar fades to as the list scrolls up past the cover image. Defaults to
    /// `.systemBackground`.
    public var barBackgroundColor: UIColor = .systemBackground {
        didSet { reapplyBarAppearance() }
    }

    /// Whether the navigation bar's title and tint use light (white) content while the list rests
    /// over the cover image. Defaults to `true`, which suits a dark cover; set `false` for a light
    /// cover so the title and back button stay readable.
    public var usesLightBarContentOverCover = true {
        didSet { reapplyBarAppearance() }
    }

    private var barFadeProgress: CGFloat = -1

    private enum Constants {
        static let scrollIndicatorPadding: CGFloat = 20
        static let vignetteIntensity = 0.12
        // Fraction of the image diagonal at which edge-darkening begins; scales with the cover size.
        static let vignetteRadius = 0.35
        static let barFadeDistance: CGFloat = 50
        static let coverOverlap: CGFloat = 22
    }

    private let coverImageView = UIImageView()
    private let coverBackgroundView = UIView()

    private var sourceImage: UIImage?
    private var installedCoverSize: CGSize = .zero
    private var renderGeneration = 0
    private var hasPositionedContent = false
    private var lastAppliedBarKey: CGFloat?
    private var maxSafeAreaTopSeen: CGFloat = 0
    private var savedBarTintColor: UIColor?
    private var isOnScreen = false

    /// Sets (or replaces) the cover image. The resize and vignette run off the main thread, so the
    /// cover appears a little after this returns, or after the first layout if you set it before the
    /// view loads, never synchronously (its first render can take noticeably longer than a frame).
    public func setCoverImage(_ image: UIImage) {
        // A zero-dimension image (failed decode, empty asset) would divide by zero in the display
        // resize and render blank. Reject it and keep any cover already set.
        guard image.size.width > 0, image.size.height > 0 else { return }
        sourceImage = image
        installedCoverSize = .zero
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
        tableView.backgroundView = coverBackgroundView
        configureContentInsets()

        if !hasPositionedContent {
            hasPositionedContent = true
            tableView.contentOffset = CGPoint(x: 0, y: -tableView.adjustedContentInset.top)
        }

        renderCover(sourceImage, at: size)
    }

    /// Renders the cover synchronously instead of off the main thread. Off by default; tests flip it
    /// on so assertions don't race a wall-clock timeout (which is flaky on slow/contended CI runners).
    var rendersCoverSynchronously = false

    /// Resizing plus the Core Image vignette are the expensive part, so they run off the main
    /// thread. Each render bumps a generation counter; the apply drops any render that a newer one
    /// has superseded, so a fast rotation or a replaced cover (even at the same size) can't leave a
    /// stale image on screen when its late render finishes after the current one.
    private func renderCover(_ image: UIImage, at size: CGSize) {
        renderGeneration += 1
        let generation = renderGeneration
        let render: @Sendable () -> UIImage = { Self.vignetted(Self.resizedToDisplay(image, to: size)) }
        let apply: @MainActor (UIImage) -> Void = { [weak self] rendered in
            guard let self, self.renderGeneration == generation else { return }
            self.coverImageView.image = rendered
        }
        guard !rendersCoverSynchronously else { return apply(render()) }
        DispatchQueue.global(qos: .userInitiated).async {
            let rendered = render()
            Task { @MainActor in apply(rendered) }
        }
    }

    private var coverDisplaySize: CGSize {
        CGSize(width: view.bounds.width, height: view.bounds.height / 2 + Constants.coverOverlap)
    }

    private func configureContentInsets() {
        // Ratchets upward within a given size: the safe-area top can momentarily collapse (e.g. the
        // bar hiding mid-transition) and we don't want the cover or content to jump when it does.
        // The ratchet is reset on a real size change (see installCoverIfNeeded) so a rotation to a
        // shorter safe area still takes effect.
        maxSafeAreaTopSeen = max(maxSafeAreaTopSeen, view.safeAreaInsets.top)
        let barArea = expandedBarHeight.map { $0 + statusBarHeight } ?? maxSafeAreaTopSeen
        let halfHeight = view.bounds.height / 2
        let indicator =
            halfHeight - (barArea - statusBarHeight) + Constants.coverOverlap + Constants.scrollIndicatorPadding
        // Only the top is ours to manage; leave the other edges alone so a bottom inset a subclass
        // set (e.g. room for a mini-player or toolbar) survives every layout pass. Clamp to 0: a
        // large `expandedBarHeight` (or a very short view) can drive these negative, which would
        // pull the first rows up underneath the cover.
        tableView.contentInset.top = max(0, halfHeight - barArea)
        tableView.verticalScrollIndicatorInsets.top = max(0, indicator)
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
        lastAppliedBarKey = nil
        applyBarTransparency()
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        // `applyBarTransparency` mutates the *shared* navigation bar's tintColor, so restore it on
        // the way out — otherwise the cover's colour bleeds into whatever is shown next.
        navigationController?.navigationBar.tintColor = savedBarTintColor
    }

    /// Drives the bar fade and the cover's overscroll stretch. If you override this (or any of the
    /// other overridden lifecycle methods), call `super` or those effects stop working.
    open override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y
        let barHeight = navigationController?.navigationBar.frame.height ?? 0
        barFadeProgress = Self.fadeProgress(offset: offset, barHeight: barHeight, statusBarHeight: statusBarHeight)
        applyBarTransparency()

        let restOffset = -scrollView.adjustedContentInset.top
        let stretch = Self.overscrollStretch(
            restOffset: restOffset, offset: offset, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        coverImageView.frame.size.height = coverDisplaySize.height + stretch
    }

    static func fadeProgress(offset: CGFloat, barHeight: CGFloat, statusBarHeight: CGFloat) -> CGFloat {
        min(1, (offset + barHeight + 2 * statusBarHeight) / Constants.barFadeDistance)
    }

    /// The extra height the cover gains on overscroll. Suppressed under Reduce Motion, since the
    /// elastic spring is exactly the kind of decorative motion that setting turns off.
    static func overscrollStretch(restOffset: CGFloat, offset: CGFloat, reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 0 : max(0, restOffset - offset)
    }

    /// Re-applies the bar appearance after a configuration change, so a colour or content style set
    /// while the controller is on screen and stationary takes effect at once instead of waiting for
    /// the next scroll. Gated on being on screen: off screen the shared bar is not ours to touch,
    /// and `viewWillAppear` re-applies with the current values when the controller returns.
    private func reapplyBarAppearance() {
        lastAppliedBarKey = nil
        if isOnScreen { applyBarTransparency() }
    }

    private func applyBarTransparency() {
        // With no cover set, this isn't a cover screen: leave the shared bar exactly as it is.
        guard sourceImage != nil else { return }
        let key: CGFloat = barFadeProgress < 0 ? -1 : barFadeProgress
        guard key != lastAppliedBarKey else { return }
        lastAppliedBarKey = key

        let overImage = barFadeProgress < 0
        let coverForeground: UIColor = usesLightBarContentOverCover ? .white : .black
        // Keep the title and back button fully opaque; switch their colour at the fade's midpoint
        // instead of fading the alpha, so they stay readable the whole way up.
        let textColor: UIColor = (overImage || barFadeProgress < 0.5) ? coverForeground : .label
        let background: UIColor = overImage ? .clear : barBackgroundColor.withAlphaComponent(barFadeProgress)

        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = background
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: textColor]
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        // The appearances above are this controller's own; the bar's tintColor is the shared object.
        // Only touch it while we're the visible controller, so a late scroll after viewWillDisappear
        // can't recolour the next screen's bar.
        if isOnScreen { navigationController?.navigationBar.tintColor = textColor }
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
