import XCTest

@testable import TableViewControllerCoverKit

@MainActor
final class CoverImageTableViewControllerTests: XCTestCase {

    /// A controller with a real, laid-out view so the cover (which now sizes off the view's
    /// own bounds) has something to render into.
    private func makeSUT(width: CGFloat = 390, height: CGFloat = 844) -> CoverImageTableViewController {
        let sut = CoverImageTableViewController()
        sut.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        sut.view.layoutIfNeeded()
        return sut
    }

    private func makeImage(_ side: CGFloat = 1200) -> UIImage {
        solidImage(.systemPurple, side: side)
    }

    private func solidImage(_ color: UIColor, side: CGFloat = 400) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    /// The cover normally renders off the main thread. A test that asserts on the rendered image
    /// calls this to render inline instead, so the assertion can't race a wall-clock timeout
    /// (flaky on slow or contended CI runners).
    private func renderingSynchronously(_ sut: CoverImageTableViewController) {
        sut.rendersCoverSynchronously = true
    }

    func testSetCoverImage_installsTheBackgroundAndPushesContentDown() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())

        XCTAssertNotNil(sut.tableView.backgroundView)
        XCTAssertGreaterThan(sut.tableView.contentInset.top, 0)
    }

    func testSetCoverImage_rendersAtDisplaySizeNotSourceSize() {
        let sut = makeSUT()
        renderingSynchronously(sut)
        sut.setCoverImage(makeImage())

        let cover = sut.tableView.backgroundView?.subviews.first as? UIImageView
        XCTAssertLessThan(cover?.image?.size.width ?? .infinity, 1200)
    }

    /// A second setCoverImage must install the new image (the replace contract). This renders
    /// synchronously, so it does not exercise the async out-of-order race the generation counter
    /// guards — that ordering is covered by the counter's logic, not a timing-dependent test.
    func testSetCoverImage_replacingTheCoverInstallsTheNewImage() throws {
        let sut = makeSUT()
        renderingSynchronously(sut)
        sut.setCoverImage(solidImage(.black))
        sut.setCoverImage(solidImage(.white))  // replace: the new cover must be the one installed

        let cover = try XCTUnwrap((sut.tableView.backgroundView?.subviews.first as? UIImageView)?.image)
        XCTAssertGreaterThan(
            pixelBrightness(cover, atX: 0.5, y: 0.5), 128,
            "replacing the cover should leave the newest (light) image on screen, not the first (dark) one")
    }

    func testBarContentColorOverCover_followsTheLightDarkToggle() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())

        func titleColorOverCover() -> UIColor? {
            sut.tableView.contentOffset = CGPoint(x: 0, y: -400)
            sut.scrollViewDidScroll(sut.tableView)
            return sut.navigationItem.standardAppearance?.titleTextAttributes[.foregroundColor] as? UIColor
        }

        // Light (white) content over the cover by default; dark (black) when told the cover is light.
        XCTAssertEqual(titleColorOverCover(), .white)
        sut.usesLightBarContentOverCover = false
        XCTAssertEqual(titleColorOverCover(), .black)
    }

    func testBarForeground_reappliesWhenToggledWhileResting() {
        let sut = makeSUT()
        sut.viewWillAppear(false)  // on screen: the controller owns the bar
        sut.setCoverImage(makeImage())
        sut.tableView.contentOffset = CGPoint(x: 0, y: -400)
        sut.scrollViewDidScroll(sut.tableView)  // settle over the cover; no scroll happens after the toggle

        sut.usesLightBarContentOverCover = false
        XCTAssertEqual(
            sut.navigationItem.standardAppearance?.titleTextAttributes[.foregroundColor] as? UIColor, .black,
            "toggling the flag while resting should re-apply the bar foreground at once, without a scroll")
    }

    func testBarTint_isRestoredWhenConfiguredInViewDidLoad() {
        final class ConfiguredInViewDidLoad: CoverImageTableViewController {
            var cover: UIImage?
            override func viewDidLoad() {
                super.viewDidLoad()
                if let cover { setCoverImage(cover) }  // the README sets a cover here...
                usesLightBarContentOverCover = true    // ...and a bar flag here
            }
        }
        let nav = UINavigationController()
        nav.navigationBar.tintColor = .systemRed
        let sut = ConfiguredInViewDidLoad()
        sut.cover = makeImage()       // so sourceImage != nil when the flag is set in viewDidLoad
        nav.viewControllers = [sut]
        sut.loadViewIfNeeded()        // fires viewDidLoad: sets the cover and the flag
        sut.viewWillAppear(false)     // the controller takes over the bar
        sut.viewWillDisappear(false)  // and hands it back on exit

        XCTAssertEqual(
            nav.navigationBar.tintColor, .systemRed,
            "configuring a cover and bar flag in viewDidLoad must not overwrite the bar's saved tint")
    }

    func testBarSetting_changedOffScreenLeavesTheSharedBarAlone() {
        let sut = makeSUT()
        let nav = UINavigationController(rootViewController: sut)
        sut.setCoverImage(makeImage())
        sut.viewWillAppear(false)     // on screen...
        sut.viewWillDisappear(false)  // ...then covered by a pushed screen

        nav.navigationBar.tintColor = .systemRed  // the bar now belongs to the screen on top
        sut.usesLightBarContentOverCover = false  // a cover setting changes while off screen

        XCTAssertEqual(
            nav.navigationBar.tintColor, .systemRed,
            "a setting changed while off screen must not recolour the shared bar")
    }

    func testScroll_afterDisappearLeavesTheNextScreensBarAlone() {
        let sut = makeSUT()
        let nav = UINavigationController(rootViewController: sut)
        sut.setCoverImage(makeImage())
        sut.viewWillAppear(false)     // on screen...
        sut.viewWillDisappear(false)  // ...then a screen is pushed on top

        nav.navigationBar.tintColor = .systemRed  // the bar now belongs to the screen on top
        sut.tableView.contentOffset = CGPoint(x: 0, y: 600)  // a late scroll to a new fade position
        sut.scrollViewDidScroll(sut.tableView)

        XCTAssertEqual(
            nav.navigationBar.tintColor, .systemRed,
            "a scroll after the controller disappeared must not recolour the next screen's bar")
    }

    func testExpandedBarHeight_recomputesTheInsetImmediately() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())
        sut.view.layoutIfNeeded()
        let before = sut.tableView.contentInset.top

        sut.expandedBarHeight = 300  // the setter recomputes the inset now, with no layout pass

        XCTAssertNotEqual(before, sut.tableView.contentInset.top)
    }

    func testBarBackground_reappliesWhenChangedWhileResting() {
        let sut = makeSUT()
        sut.viewWillAppear(false)  // on screen: the controller owns the bar
        sut.setCoverImage(makeImage())
        sut.tableView.contentOffset = CGPoint(x: 0, y: 600)  // scrolled past the cover: the bar is opaque
        sut.scrollViewDidScroll(sut.tableView)
        let before = sut.navigationItem.standardAppearance?.backgroundColor

        sut.barBackgroundColor = .systemRed  // change while resting past the cover; no scroll after

        XCTAssertNotEqual(
            before, sut.navigationItem.standardAppearance?.backgroundColor,
            "changing the bar colour while resting should re-apply it at once, without a scroll")
    }

    func testBar_isLeftAloneWhenNoCoverIsSet() {
        let nav = UINavigationController()
        nav.navigationBar.tintColor = .systemRed
        let sut = CoverImageTableViewController()  // no setCoverImage call
        nav.viewControllers = [sut]
        sut.loadViewIfNeeded()
        sut.viewWillAppear(false)

        XCTAssertNil(
            sut.navigationItem.standardAppearance,
            "with no cover, the controller should not impose a transparent bar appearance")
        XCTAssertEqual(nav.navigationBar.tintColor, .systemRed, "and should not recolour the bar")
    }

    func testBar_stylesTheBarWhenACoverArrivesWhileOnScreen() {
        let sut = makeSUT()
        sut.viewWillAppear(false)  // on screen, no cover yet
        XCTAssertNil(sut.navigationItem.standardAppearance)

        sut.setCoverImage(makeImage())  // a cover arriving now should style the bar at once
        XCTAssertNotNil(sut.navigationItem.standardAppearance)
    }

    func testOverscroll_stretchesTheCoverWithTheSpringEffect() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())

        let cover = sut.tableView.backgroundView?.subviews.first as? UIImageView
        let restingHeight = cover?.frame.height ?? 0

        sut.tableView.contentOffset = CGPoint(x: 0, y: -sut.view.bounds.height)
        sut.scrollViewDidScroll(sut.tableView)

        // Reduce Motion (a global the simulator can carry between runs) suppresses the stretch, so
        // assert the behaviour that matches the current setting instead of assuming motion is allowed.
        if UIAccessibility.isReduceMotionEnabled {
            XCTAssertEqual(cover?.frame.height ?? 0, restingHeight, "the stretch is suppressed under Reduce Motion")
        } else {
            XCTAssertGreaterThan(cover?.frame.height ?? 0, restingHeight)
        }
    }

    func testBarAppearance_fadesInAsTheListScrollsOverTheImage() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())

        // Over the image: the bar is transparent (a clear background reads back as nil).
        sut.tableView.contentOffset = CGPoint(x: 0, y: -400)
        sut.scrollViewDidScroll(sut.tableView)
        let overImageAlpha = sut.navigationItem.standardAppearance?.backgroundColor?.cgColor.alpha ?? 0

        // Scrolled well past the image: the bar is opaque.
        sut.tableView.contentOffset = CGPoint(x: 0, y: 400)
        sut.scrollViewDidScroll(sut.tableView)
        let scrolledAlpha = sut.navigationItem.standardAppearance?.backgroundColor?.cgColor.alpha ?? 0

        XCTAssertEqual(overImageAlpha, 0, accuracy: 0.01)
        XCTAssertEqual(scrolledAlpha, 1, accuracy: 0.01)
    }

    func testBarForeground_staysOpaqueThroughTheFade() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())
        sut.tableView.contentOffset = CGPoint(x: 0, y: 25)  // mid-fade (the fade spans 50 points)
        sut.scrollViewDidScroll(sut.tableView)

        let title = sut.navigationItem.standardAppearance?.titleTextAttributes[.foregroundColor] as? UIColor
        XCTAssertEqual(
            title?.cgColor.alpha ?? 0, 1, accuracy: 0.001,
            "the title should stay opaque through the fade, switching colour rather than fading out")
    }

    func testResize_reRendersCoverAndInsetsForTheNewBounds() {
        let sut = makeSUT(width: 390, height: 844)
        renderingSynchronously(sut)
        sut.setCoverImage(makeImage())

        let cover = { sut.tableView.backgroundView?.subviews.first as? UIImageView }
        let portraitInset = sut.tableView.contentInset.top
        let portraitImageHeight = cover()?.image?.size.height

        // Simulate a rotation / resize to a shorter, wider layout.
        sut.view.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        sut.view.layoutIfNeeded()

        XCTAssertNotEqual(portraitInset, sut.tableView.contentInset.top)
        XCTAssertNotEqual(portraitImageHeight, cover()?.image?.size.height)
        // Assert on the rendered image's own size, not the view frame: an overscroll stretch inflates
        // the frame but leaves the image alone, so this pins the actual render to the new bounds.
        XCTAssertEqual(cover()?.image?.size.height ?? 0, 390 / 2 + 22, accuracy: 0.5)
    }

    func testRotation_recomputesTheInsetFromTheNewSafeArea() {
        // The resting inset is derived from the safe-area top when no explicit expandedBarHeight is
        // set. A real safe area only resolves inside a window, so the controller is hosted in one
        // and additionalSafeAreaInsets stands in for the device's top inset.
        let sut = CoverImageTableViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = sut
        window.makeKeyAndVisible()
        sut.additionalSafeAreaInsets = UIEdgeInsets(top: 91, left: 0, bottom: 0, right: 0)  // portrait
        sut.view.layoutIfNeeded()
        sut.setCoverImage(makeImage())
        let portraitSafeTop = sut.view.safeAreaInsets.top

        // Rotate to a shorter, wider layout whose safe-area top is genuinely smaller.
        window.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        sut.additionalSafeAreaInsets = UIEdgeInsets(top: 32, left: 0, bottom: 0, right: 0)  // landscape
        sut.view.layoutIfNeeded()
        let landscapeSafeTop = sut.view.safeAreaInsets.top

        // Sanity: the rotation really lowered the safe-area top, so the ratchet has something to drop.
        XCTAssertLessThan(landscapeSafeTop, portraitSafeTop)
        // The inset must track the new, smaller safe area. Without the ratchet reset it would keep the
        // taller portrait value and sit too high, over the cover.
        XCTAssertEqual(sut.tableView.contentInset.top, 390 / 2 - landscapeSafeTop, accuracy: 1)
    }

    func testExpandedBarHeight_overrideChangesTheContentInset() {
        let derived = makeSUT()
        derived.setCoverImage(makeImage())
        let derivedInset = derived.tableView.contentInset.top

        let overridden = makeSUT()
        overridden.expandedBarHeight = 200  // manual override instead of the derived value
        overridden.setCoverImage(makeImage())

        XCTAssertNotEqual(derivedInset, overridden.tableView.contentInset.top)
    }

    func testFadeProgress_transparentOverImage_opaquePastTheBar() {
        // Resting over the image: transparent.
        XCTAssertLessThan(
            CoverImageTableViewController.fadeProgress(offset: -400, barHeight: 44, statusBarHeight: 54), 0)
        // Scrolled up past the bar: opaque.
        XCTAssertEqual(
            CoverImageTableViewController.fadeProgress(offset: 400, barHeight: 44, statusBarHeight: 54),
            1, accuracy: 0.001)
    }

    func testFadeInsideNavigationController_transparentOverImageThenOpaquePastIt() {
        let sut = CoverImageTableViewController()
        let nav = UINavigationController(rootViewController: sut)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        sut.view.layoutIfNeeded()
        sut.setCoverImage(makeImage())
        sut.view.layoutIfNeeded()

        // Over the cover: the bar is transparent (a clear/nil background reads back as alpha 0).
        sut.tableView.contentOffset = CGPoint(x: 0, y: -400)
        sut.scrollViewDidScroll(sut.tableView)
        XCTAssertEqual(sut.navigationItem.standardAppearance?.backgroundColor?.cgColor.alpha ?? 0, 0, accuracy: 0.01)

        // Scrolled up past the image: the bar is opaque.
        sut.tableView.contentOffset = CGPoint(x: 0, y: 600)
        sut.scrollViewDidScroll(sut.tableView)
        XCTAssertEqual(sut.navigationItem.standardAppearance?.backgroundColor?.cgColor.alpha ?? 0, 1, accuracy: 0.01)
    }

    func testNavigationBarTintColor_isRestoredWhenTheControllerDisappears() {
        let sut = CoverImageTableViewController()
        let nav = UINavigationController(rootViewController: sut)
        sut.view.layoutIfNeeded()
        sut.setCoverImage(makeImage())

        let original = UIColor.systemRed
        nav.navigationBar.tintColor = original
        sut.viewWillAppear(false)

        // Over the cover the bar tint is forced (white), diverging from the original.
        sut.tableView.contentOffset = CGPoint(x: 0, y: -400)
        sut.scrollViewDidScroll(sut.tableView)
        XCTAssertNotEqual(nav.navigationBar.tintColor, original)

        // On the way out it must be put back so it doesn't bleed into the next controller.
        sut.viewWillDisappear(false)
        XCTAssertEqual(nav.navigationBar.tintColor, original)
    }

    func testSetCoverImage_doesNotForceTheViewToLoadEarly() {
        let sut = CoverImageTableViewController()
        sut.setCoverImage(makeImage())  // called before the view is ever accessed
        XCTAssertFalse(sut.isViewLoaded, "setCoverImage must not force the view to load")
    }

    func testSetCoverImage_installsOnceTheViewLoads() {
        let sut = CoverImageTableViewController()
        sut.setCoverImage(makeImage())  // set before load: deferred, not dropped
        sut.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        sut.view.layoutIfNeeded()  // loads and lays out, so the first layout pass installs the cover
        XCTAssertNotNil(sut.tableView.backgroundView)
    }

    func testSetCoverImage_ignoresAnEmptyImage() {
        let sut = makeSUT()
        sut.setCoverImage(UIImage())  // empty (zero-size) input: nothing should install

        XCTAssertNil(sut.tableView.backgroundView)
        XCTAssertEqual(sut.tableView.contentInset.top, 0)
    }

    func testExpandedBarHeight_neverDrivesContentInsetNegative() {
        let sut = makeSUT(width: 390, height: 400)  // deliberately short view
        sut.expandedBarHeight = 1000  // absurdly large override
        sut.setCoverImage(makeImage())

        XCTAssertGreaterThanOrEqual(sut.tableView.contentInset.top, 0)
        XCTAssertGreaterThanOrEqual(sut.tableView.verticalScrollIndicatorInsets.top, 0)
    }

    func testContentInsets_recomputeOnLayoutNotJustOnResize() {
        let sut = makeSUT()
        renderingSynchronously(sut)
        sut.setCoverImage(makeImage())
        let before = sut.tableView.contentInset.top

        // A value that affects the inset changes after the cover is installed. A layout pass (from
        // any source — e.g. the safe area resolving once in a window) must pick it up, even though
        // the cover size hasn't changed and the size-gated install short-circuits.
        sut.expandedBarHeight = 300
        sut.viewDidLayoutSubviews()

        XCTAssertNotEqual(before, sut.tableView.contentInset.top)
    }

    func testContentInset_preservesABottomInsetSetByTheSubclass() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())
        sut.tableView.contentInset.bottom = 80  // e.g. a subclass leaving room for a mini-player

        sut.viewDidLayoutSubviews()  // a layout pass recomputes the top inset

        XCTAssertEqual(sut.tableView.contentInset.bottom, 80, "the cover layout must not wipe a bottom inset")
        XCTAssertGreaterThan(sut.tableView.contentInset.top, 0)  // the top is still managed
    }

    func testCover_isHiddenFromVoiceOver() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())

        let cover = sut.tableView.backgroundView?.subviews.first as? UIImageView
        XCTAssertEqual(cover?.isAccessibilityElement, false)
    }

    func testOverscrollStretch_isSuppressedUnderReduceMotion() {
        // Overscrolling past the resting offset stretches the cover, unless Reduce Motion is on.
        let normal = CoverImageTableViewController.overscrollStretch(
            restOffset: 0, offset: -120, reduceMotion: false)
        let reduced = CoverImageTableViewController.overscrollStretch(
            restOffset: 0, offset: -120, reduceMotion: true)

        XCTAssertGreaterThan(normal, 0)
        XCTAssertEqual(reduced, 0)
    }

    /// Exercises the real, shipping async render path (the flag left off) and, unlike the other
    /// tests that leave it off, actually asserts on the rendered image once it lands — guarding a
    /// regression that breaks the hop back to the main actor or never assigns the rendered image.
    func testSetCoverImage_asyncPathAssignsTheRenderedImage() async {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())  // flag left off: real off-main render + main-actor apply
        let cover = sut.tableView.backgroundView?.subviews.first as? UIImageView

        // Poll until the off-main render assigns the image, breaking as soon as it does. The cap is
        // deliberately generous: a cold, contended CI runner's first Core Image render can take
        // several seconds, and the wait only reaches the cap if the async path is actually broken.
        for _ in 0..<600 {
            if cover?.image != nil { break }
            try? await Task.sleep(nanoseconds: 25_000_000)  // 25ms, capped at ~15s total
        }
        XCTAssertNotNil(cover?.image, "async render never assigned the cover image")
    }

    /// The vignette darkens the edges, so a corner pixel must be darker than the centre. This pins
    /// that the Core Image stage actually runs — its failure path silently returns the input image,
    /// which would otherwise pass every other assertion.
    func testVignette_darkensTheCornersRelativeToTheCentre() throws {
        let sut = makeSUT()
        renderingSynchronously(sut)
        sut.setCoverImage(makeImage())

        let cover = try XCTUnwrap((sut.tableView.backgroundView?.subviews.first as? UIImageView)?.image)
        let centre = pixelBrightness(cover, atX: 0.5, y: 0.5)
        let corner = pixelBrightness(cover, atX: 0.02, y: 0.02)
        // Require a visible gap: a uniform dim or a silent no-op (which returns the flat input image)
        // leaves corner == centre and must not pass.
        XCTAssertLessThan(
            corner, centre - 5, "vignette should darken the corner (corner \(corner) vs centre \(centre))")
    }

    /// Average brightness (0–255) of a single pixel of `image`, sampled at fractional coordinates.
    private func pixelBrightness(_ image: UIImage, atX fx: CGFloat, y fy: CGFloat) -> CGFloat {
        guard let cg = image.cgImage else { return .nan }
        let col = Int((CGFloat(cg.width) - 1) * fx)
        let row = Int((CGFloat(cg.height) - 1) * fy)
        var px: [UInt8] = [0, 0, 0, 0]
        let ctx = CGContext(
            data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: -col, y: -row, width: cg.width, height: cg.height))
        return (CGFloat(px[0]) + CGFloat(px[1]) + CGFloat(px[2])) / 3
    }

    // MARK: - Snapshot

    /// The rendered cover (resize plus vignette from a fixed gradient) must match a committed
    /// reference image, so a visual regression the numeric tests miss still fails the suite.
    func testSnapshot_renderedCoverMatchesReference() throws {
        let sut = makeSUT()
        renderingSynchronously(sut)
        sut.setCoverImage(gradientCover())

        let cover = try XCTUnwrap((sut.tableView.backgroundView?.subviews.first as? UIImageView)?.image)
        try assertSnapshot(cover, named: "rendered-cover")
    }

    /// A deterministic cover source (a code-drawn gradient, no assets or fonts) so the render is
    /// stable enough to snapshot across machines.
    private func gradientCover(_ side: CGFloat = 400) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let colors = [UIColor.systemIndigo.cgColor, UIColor.systemTeal.cgColor] as CFArray
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.cgContext.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
        }
    }

    /// Records the reference on first run, then fails if the image drifts beyond a tolerance wide
    /// enough to absorb GPU and anti-aliasing differences between machines.
    private func assertSnapshot(
        _ image: UIImage, named name: String,
        filePath: String = #filePath, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let dir = URL(fileURLWithPath: filePath).deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__")
        let reference = dir.appendingPathComponent("\(name).png")

        guard FileManager.default.fileExists(atPath: reference.path) else {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try downsampled(image, grid: 100).pngData()?.write(to: reference)
            XCTFail("Recorded a reference snapshot at \(reference.path). Commit it and re-run.", file: file, line: line)
            return
        }

        let expected = try XCTUnwrap(UIImage(contentsOfFile: reference.path))
        let (differing, total) = channelDifference(image, expected)
        let fraction = total == 0 ? 1 : Double(differing) / Double(total)
        XCTAssertLessThanOrEqual(
            fraction, 0.03, "cover snapshot drifted by \(Int(fraction * 100))%", file: file, line: line)
    }

    /// Downsamples both images to a small fixed grid and counts colour channels that differ beyond a
    /// threshold. The downsample blurs away sub-pixel noise while keeping real changes visible.
    private func channelDifference(
        _ lhs: UIImage, _ rhs: UIImage, grid: Int = 100, tolerance: Int = 16
    ) -> (Int, Int) {
        let left = normalizedPixels(lhs, grid: grid)
        let right = normalizedPixels(rhs, grid: grid)
        guard !left.isEmpty, left.count == right.count else { return (1, 1) }
        var differing = 0
        for i in left.indices where abs(Int(left[i]) - Int(right[i])) > tolerance { differing += 1 }
        return (differing, left.count)
    }

    /// A small, scale-1 copy of `image`, so the committed reference stays a few KB instead of megabytes.
    private func downsampled(_ image: UIImage, grid: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: grid, height: grid), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: grid, height: grid))
        }
    }

    private func normalizedPixels(_ image: UIImage, grid: Int) -> [UInt8] {
        guard let cg = image.cgImage else { return [] }
        var data = [UInt8](repeating: 0, count: grid * grid * 4)
        let ctx = CGContext(
            data: &data, width: grid, height: grid, bitsPerComponent: 8, bytesPerRow: grid * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .high
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: grid, height: grid))
        return data
    }
}
