import XCTest

@testable import TableViewControllerCoverKit

@MainActor
final class CoverImageTableViewControllerTests: XCTestCase {

    /// Holds jobs instead of running them, so a test chooses the order in which they finish.
    @MainActor
    private final class HeldJobs {
        private var jobs: [LatestResult.Job] = []
        var applied: [String] = []

        var runner: LatestResult.Runner {
            { job in self.jobs.append(job) }
        }

        func finish(_ index: Int) { jobs[index]()() }

        func finishNewestFirst() {
            let held = jobs
            jobs = []
            for job in held.reversed() { job()() }
        }
    }

    /// A controller with a real, laid-out view so the cover (which now sizes off the view's
    /// own bounds) has something to render into.
    private func makeSUT(width: CGFloat = 390, height: CGFloat = 844) -> CoverImageTableViewController {
        let sut = CoverImageTableViewController()
        sut.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        sut.view.layoutIfNeeded()
        return sut
    }

    /// A controller on screen in a window, which the shade needs: without one the bar has no height, so
    /// nothing is sampled. The caller keeps the window alive.
    private func showInWindow(
        _ sut: CoverImageTableViewController, cover: UIImage, style: UIUserInterfaceStyle = .light,
        in nav: UINavigationController = UINavigationController()
    ) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.overrideUserInterfaceStyle = style
        renderingSynchronously(sut)
        sut.setCoverImage(cover)
        nav.viewControllers = [sut]
        window.rootViewController = nav
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func titleColor(_ sut: CoverImageTableViewController) -> UIColor? {
        sut.navigationItem.standardAppearance?.titleTextAttributes[.foregroundColor] as? UIColor
    }

    private func scroll(_ sut: CoverImageTableViewController, to offset: CGFloat) {
        sut.tableView.contentOffset = CGPoint(x: 0, y: offset)
        sut.scrollViewDidScroll(sut.tableView)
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
        sut.runner = { job in job()() }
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

    /// A second setCoverImage must install the new image (the replace contract). Here each
    /// render finishes before the next one starts; covers finishing out of order have their own tests.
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

    func testLatestResult_dropsAnOlderJobWhetherItFinishesLastOrFirst() {
        for order in [[1, 0], [0, 1]] {
            let jobs = HeldJobs()
            let latest = LatestResult()
            latest.run(on: jobs.runner) { "old" } apply: { jobs.applied.append($0) }
            latest.run(on: jobs.runner) { "new" } apply: { jobs.applied.append($0) }

            order.forEach(jobs.finish)
            XCTAssertEqual(jobs.applied, ["new"], "finishing order \(order)")
        }
    }

    /// The picture and the title color must both follow the newest cover when the older one's work
    /// finishes last.
    func testSetCoverImage_anOlderCoverFinishingLastIsDropped() throws {
        for (older, newer, title, isLight) in [
            (UIColor.black, UIColor.white, UIColor.black, true),
            (.white, .black, .white, false),
        ] {
            let sut = CoverImageTableViewController()
            let window = showInWindow(sut, cover: solidImage(older))
            defer { window.isHidden = true }
            let jobs = HeldJobs()
            sut.runner = jobs.runner
            sut.setCoverImage(solidImage(older))
            sut.setCoverImage(solidImage(newer))

            jobs.finishNewestFirst()

            let cover = try XCTUnwrap((sut.tableView.backgroundView?.subviews.first as? UIImageView)?.image)
            XCTAssertEqual(pixelBrightness(cover, atX: 0.5, y: 0.5) > 128, isLight)
            XCTAssertEqual(titleColor(sut), title)
        }
    }

    /// A sampling still running when a style is forced must not change the title or bring a veil back.
    func testBarContentStyle_forcedDuringASamplingKeepsTheForcedLook() throws {
        let sut = CoverImageTableViewController()
        let window = showInWindow(sut, cover: solidImage(.black), style: .dark)
        defer { window.isHidden = true }
        let jobs = HeldJobs()
        sut.runner = jobs.runner
        sut.setCoverImage(solidImage(.white))  // sampled as white content over a scrim, once it finishes
        sut.barContentStyle = .dark
        jobs.finishNewestFirst()

        let scrim = try XCTUnwrap(sut.tableView.backgroundView?.subviews.dropFirst().first?.layer as? CAGradientLayer)
        func shownScrim() -> CGFloat { (scrim.colors as? [CGColor])?.first?.alpha ?? -1 }
        XCTAssertEqual(titleColor(sut), .black)
        XCTAssertEqual(shownScrim(), 0, accuracy: 0.001)

        sut.barContentStyle = .light  // forgets the shade of the late sampling
        sut.barContentStyle = .automatic
        jobs.finishNewestFirst()
        XCTAssertGreaterThan(shownScrim(), 0.3, "the white cover is sampled again on return")
    }

    func testTitleColor_followsTheSampledCoverUnlessAStyleIsForced() {
        for (cover, automatic, forced, forcedColor) in [
            (UIColor.white, UIColor.black, BarContentStyle.light, UIColor.white),
            (.black, .white, .dark, .black),
        ] {
            let sut = CoverImageTableViewController()
            let window = showInWindow(sut, cover: solidImage(cover))
            XCTAssertEqual(titleColor(sut), automatic)

            sut.barContentStyle = forced
            XCTAssertEqual(titleColor(sut), forcedColor)
            window.isHidden = true
        }
    }

    /// Past the fade's midpoint the title uses the screen's own label color as a fixed color, since
    /// iOS 26 can resolve a dynamic one for the dark cover behind the bar.
    func testTitleColor_isTheScreensOwnLabelColorOnTheSolidBar() {
        let sut = CoverImageTableViewController()
        let window = showInWindow(sut, cover: solidImage(.black))
        scroll(sut, to: 600)

        let inDarkBar = titleColor(sut)?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertEqual(inDarkBar, UIColor.label.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))
        window.isHidden = true
    }

    func testBarTitleFont_isTheStandardOneUnlessSetAndStaysOnTheSolidBar() {
        let sut = CoverImageTableViewController()
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        func titleFont() -> UIFont? { sut.navigationItem.standardAppearance?.titleTextAttributes[.font] as? UIFont }
        let standard = titleFont()
        let custom = UIFont.italicSystemFont(ofSize: 21)

        sut.barTitleFont = custom
        XCTAssertNotEqual(standard, custom)
        XCTAssertEqual(titleFont(), custom, "over the cover, without a scroll")
        XCTAssertEqual(titleColor(sut), .white, "the font leaves the color alone")
        scroll(sut, to: 600)
        XCTAssertEqual(titleFont(), custom, "on the solid bar")
        sut.barTitleFont = nil
        XCTAssertEqual(titleFont(), standard)
    }

    /// iOS doesn't grow a custom title font by itself, so people who need large text would lose it.
    func testBarTitleFont_growsWithTheTextSizeLikeTheStandardTitle() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("changing the text size here needs iOS 17") }
        let sut = CoverImageTableViewController()
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        sut.barTitleFont = .italicSystemFont(ofSize: 34)
        for (category, size) in [
            (UIContentSizeCategory.extraSmall, 34.0), (.large, 34), (.extraLarge, 38), (.extraExtraLarge, 42),
            (.accessibilityExtraExtraExtraLarge, 42), (.large, 34),
        ] {
            window.traitOverrides.preferredContentSizeCategory = category
            window.layoutIfNeeded()
            sut.view.layoutIfNeeded()
            let font = sut.navigationItem.standardAppearance?.titleTextAttributes[.font] as? UIFont
            XCTAssertEqual(try XCTUnwrap(font?.pointSize), size, accuracy: 0.01, category.rawValue)
            XCTAssertEqual(font?.fontDescriptor.symbolicTraits.contains(.traitItalic), true, "still the app's font")
        }
    }

    /// A larger font makes the title wider, so its glow must grow with it.
    func testBarTitleFont_movesTheGlowWithTheTitle() throws {
        try XCTSkipUnless(
            CoverImageTableViewController.buttonsHaveTheirOwnBackground, "the older bar design gets no glow")
        let sut = CoverImageTableViewController()
        sut.title = "Food"
        let window = showInWindow(sut, cover: solidImage(UIColor(white: 0.42, alpha: 1)))
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        sut.beginAppearanceTransition(true, animated: false)
        sut.endAppearanceTransition()
        let glowView = try XCTUnwrap(sut.tableView.backgroundView?.subviews.compactMap { $0 as? CoverGlowView }.first)
        func glowWidth() throws -> CGFloat {
            try XCTUnwrap(glowView.layer.sublayers?.last?.shadowPath?.boundingBox.width)
        }
        let before = try glowWidth()
        let font = UIFont.systemFont(ofSize: 28, weight: .bold)
        func width(_ font: UIFont) -> CGFloat { ("Food" as NSString).size(withAttributes: [.font: font]).width }

        sut.barTitleFont = font
        let growth = width(font) - width(.systemFont(ofSize: 17, weight: .semibold))
        XCTAssertEqual(try glowWidth(), before + growth, accuracy: 3)
    }

    func testBarForeground_reappliesWhenToggledWhileResting() {
        let sut = makeSUT()
        sut.viewWillAppear(false)  // on screen: the controller owns the bar
        sut.setCoverImage(makeImage())
        sut.tableView.contentOffset = CGPoint(x: 0, y: -400)
        sut.scrollViewDidScroll(sut.tableView)  // settle over the cover; no scroll happens after the toggle

        sut.barContentStyle = .dark
        XCTAssertEqual(
            sut.navigationItem.standardAppearance?.titleTextAttributes[.foregroundColor] as? UIColor, .black,
            "changing the style while resting should re-apply the bar foreground at once, without a scroll")
    }

    func testBarTint_isRestoredWhenConfiguredInViewDidLoad() {
        final class ConfiguredInViewDidLoad: CoverImageTableViewController {
            var cover: UIImage?
            override func viewDidLoad() {
                super.viewDidLoad()
                if let cover { setCoverImage(cover) }  // the README sets a cover here...
                barContentStyle = .light               // ...and a bar style here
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
        sut.barContentStyle = .dark               // a cover setting changes while off screen

        XCTAssertEqual(
            nav.navigationBar.tintColor, .systemRed,
            "a setting changed while off screen must not recolor the shared bar")
    }

    func testScroll_afterDisappearLeavesTheNextScreensBarAlone() {
        let sut = makeSUT()
        let nav = UINavigationController(rootViewController: sut)
        sut.setCoverImage(makeImage())
        sut.viewWillAppear(false)     // on screen...
        sut.viewWillDisappear(false)  // ...then a screen is pushed on top

        nav.navigationBar.tintColor = .systemRed  // the bar now belongs to the screen on top
        sut.tableView.contentOffset = CGPoint(x: 0, y: 600)  // a late scroll that makes the bar solid
        sut.scrollViewDidScroll(sut.tableView)

        XCTAssertEqual(
            nav.navigationBar.tintColor, .systemRed,
            "a scroll after the controller disappeared must not recolor the next screen's bar")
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
            "changing the bar color while resting should re-apply it at once, without a scroll")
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
        XCTAssertEqual(nav.navigationBar.tintColor, .systemRed, "and should not recolor the bar")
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
        // assert the behavior that matches the current setting instead of assuming motion is allowed.
        if UIAccessibility.isReduceMotionEnabled {
            XCTAssertEqual(cover?.frame.height ?? 0, restingHeight, "the stretch is suppressed under Reduce Motion")
        } else {
            XCTAssertGreaterThan(cover?.frame.height ?? 0, restingHeight)
        }
    }

    func testBarAppearance_turnsSolidWhenTheListScrollsOverTheImage() {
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

    /// Half-faded, the bar leaves the clock or the title unreadable, so it must only ever be clear or
    /// solid, and turn solid exactly when the rows reach it.
    func testBar_isOnlyEverClearOrSolidAndTurnsSolidWhenTheRowsReachIt() throws {
        let sut = CoverImageTableViewController()
        sut.additionalSafeAreaInsets.top = 7  // a gap above the bar, as on phones with a Dynamic Island
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        let backdrop = try XCTUnwrap(sut.tableView.backgroundView?.subviews.last)
        let bar = try XCTUnwrap(sut.navigationController).navigationBar
        let barBottom = sut.view.safeAreaInsets.top
        XCTAssertEqual(barBottom, bar.frame.maxY + 7, accuracy: 0.5)

        let up = Array(stride(from: -barBottom - 60, through: -barBottom + 60, by: 2))
        for offset in up + up.reversed() {
            scroll(sut, to: offset)
            let isSolid = offset >= -barBottom
            XCTAssertEqual(
                sut.navigationItem.standardAppearance?.backgroundColor?.cgColor.alpha ?? 0, isSolid ? 1 : 0,
                "bar at \(offset)")
            XCTAssertEqual(backdrop.alpha, isSolid ? 1 : 0, "behind the bar at \(offset)")
            XCTAssertEqual(titleColor(sut), isSolid ? .label.resolvedColor(with: sut.traitCollection) : .white)
        }
        XCTAssertEqual(backdrop.frame.height, sut.view.safeAreaInsets.top, "it covers the whole bar area")
    }

    func testBar_isOpaqueWhenSolidEvenWithATranslucentColor() throws {
        let sut = CoverImageTableViewController()
        sut.barBackgroundColor = .systemRed.withAlphaComponent(0.3)
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        scroll(sut, to: 600)

        let backdrop = try XCTUnwrap(sut.tableView.backgroundView?.subviews.last)
        XCTAssertEqual(sut.navigationItem.standardAppearance?.backgroundColor?.cgColor.alpha, 1)
        XCTAssertEqual(backdrop.backgroundColor?.cgColor.alpha, 1)
    }

    /// A clear bar color still gives a solid bar, in the color of the system background.
    func testBar_withAClearColorTurnsTheSystemBackgroundColor() throws {
        let sut = CoverImageTableViewController()
        sut.barBackgroundColor = .clear
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        scroll(sut, to: 600)

        let color = try XCTUnwrap(sut.navigationItem.standardAppearance?.backgroundColor)
        var white: CGFloat = 0, alpha: CGFloat = 0
        color.resolvedColor(with: sut.traitCollection).getWhite(&white, alpha: &alpha)
        XCTAssertEqual(white, 1, accuracy: 0.01)
        XCTAssertEqual(alpha, 1)
    }

    /// iOS highlights a keyboard's row with a see-through color, so the list's background goes behind that
    /// row, and leaves with the highlight.
    func testKeyboardRow_hasTheListsBackgroundBehindItOnlyWhileHighlighted() throws {
        final class Rows: CoverImageTableViewController {
            override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 3 }
            override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
                UITableViewCell()
            }
        }
        let sut = Rows()
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        let table = try XCTUnwrap(sut.tableView)
        table.layoutIfNeeded()
        let cells = try (0 ..< 2).map { try XCTUnwrap(table.cellForRow(at: IndexPath(row: $0, section: 0))) }
        let before = table.subviews.count

        for cell in cells {
            sut.keyboardMoved(to: cell)
            XCTAssertEqual(table.subviews.count, before + 1)
            let cover = try XCTUnwrap(table.backgroundView)
            let backing = table.subviews[try XCTUnwrap(table.subviews.firstIndex(of: cover)) + 1]
            XCTAssertEqual(backing.frame, cell.frame)
            XCTAssertEqual(backing.backgroundColor?.resolvedColor(with: sut.traitCollection).cgColor.alpha, 1)
        }

        sut.keyboardMoved(to: nil)
        XCTAssertEqual(table.subviews.count, before)
    }

    // MARK: - Glow behind the bar's texts (iOS 26, light mode)

    private let coverSize = CGSize(width: 390, height: 300)
    private let clock = CGRect(x: 16, y: 14, width: 96, height: 22)
    private let title = CGRect(x: 150, y: 60, width: 90, height: 20)

    private func cover(_ color: UIColor, with spot: UIColor, at frame: CGRect) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: coverSize, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: coverSize))
            spot.setFill()
            context.fill(frame)
        }
    }

    private func shade(_ image: UIImage) -> CoverBarShade.Shade {
        CoverBarShade.choose(for: image, coverSize: coverSize, barHeight: 100, textFrames: [clock, title])
    }

    func testGlow_aDarkSpotAwayFromTheTextsLeavesALightCoverAsItIs() {
        let shade = shade(cover(.white, with: .black, at: CGRect(x: 300, y: 50, width: 60, height: 50)))

        XCTAssertEqual(shade, CoverBarShade.Shade(textIsDark: true, opacity: 0))
    }

    /// In landscape a screen can have no clock, and it may have no title: the cover alone then decides.
    func testGlow_withoutAnyTextTheCoverStillDecidesTheColor() {
        for (color, isDark) in [(UIColor.white, true), (.black, false)] {
            let shade = CoverBarShade.choose(
                for: solidImage(color), coverSize: coverSize, barHeight: 100, textFrames: [])
            XCTAssertEqual(shade, CoverBarShade.Shade(textIsDark: isDark, opacity: 0))
        }
    }

    func testGlow_goesOnlyBehindTheTextOverTheDarkSpotAndMakesItReadable() throws {
        let shade = shade(cover(.white, with: .black, at: CGRect(x: 220, y: 50, width: 60, height: 50)))

        XCTAssertTrue(shade.textIsDark)
        XCTAssertEqual(shade.opacity, 0, "the cover itself is not veiled")
        XCTAssertEqual(shade.glows.map(\.frame), [title])
        let opacity = try XCTUnwrap(shade.glows.first?.opacity)
        let underTheText = CoverBarShade.luminance([opacity, opacity, opacity])  // black, lifted by the glow
        XCTAssertGreaterThanOrEqual(CoverBarShade.blackContrast(over: underTheText), 4.5)
    }

    /// In light mode iOS 26 turns the clock black over a cover brighter than about 0.05, whatever the
    /// title does. So every gray must end up dark enough for a white clock, or light enough for a black one.
    func testGlow_noGrayLeavesTheClockInTheUnreadableMiddle() {
        for level in stride(from: 0.0, through: 1.0, by: 0.05) {
            let shade = shade(solidImage(UIColor(white: level, alpha: 1)))
            let glow = shade.glows.first?.opacity ?? 0
            let shown = level * (1 - shade.opacity) * (1 - glow) + glow
            let background = CoverBarShade.luminance([shown, shown, shown])
            if shade.textIsDark {
                XCTAssertGreaterThanOrEqual(CoverBarShade.blackContrast(over: background), 4.5, "gray \(level)")
            } else {
                XCTAssertLessThan(background, 0.045, "gray \(level)")
            }
        }
    }

    /// A title can arrive once the screen is open, then buttons can push it aside; the glow must follow.
    func testGlow_followsTheTitleWhereTheBarReallyPutsIt() throws {
        try XCTSkipUnless(
            CoverImageTableViewController.buttonsHaveTheirOwnBackground, "the older bar design gets no glow")
        let sut = CoverImageTableViewController()
        // Mid gray, just dark enough for every text to need a glow.
        let window = showInWindow(sut, cover: solidImage(UIColor(white: 0.42, alpha: 1)))
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        sut.beginAppearanceTransition(true, animated: false)
        sut.endAppearanceTransition()
        let glowView = try XCTUnwrap(sut.tableView.backgroundView?.subviews.compactMap { $0 as? CoverGlowView }.first)
        XCTAssertNil(glowView.layer.sublayers, "nothing to read yet")
        sut.title = "Une très longue page"
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(glowView.layer.sublayers?.count, 1)
        sut.navigationItem.rightBarButtonItems = ["pencil", "camera", "heart"].map {
            UIBarButtonItem(image: UIImage(systemName: $0), style: .plain, target: nil, action: nil)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        let bar = try XCTUnwrap(sut.navigationController?.navigationBar)
        func labels(_ view: UIView) -> [UILabel] { (view as? UILabel).map { [$0] } ?? view.subviews.flatMap(labels) }
        let label = try XCTUnwrap(labels(bar).first { $0.text == "Une très longue page" })
        let shown = label.convert(label.bounds, to: window)
        XCTAssertGreaterThan(abs(shown.midX - window.bounds.midX), 5, "the title should be off center here")
        let glow = try XCTUnwrap(glowView.layer.sublayers?.last?.shadowPath?.boundingBox)
        XCTAssertEqual(glow.midX, shown.midX, accuracy: 1.5)
        XCTAssertEqual(glow.midY, shown.midY, accuracy: 1.5)
        XCTAssertGreaterThan(glow.width, shown.width)
    }

    /// During a search iOS hides the bar and picks the clock color without looking at the cover, so the
    /// bar's color goes behind the clock until the search closes.
    func testSearch_putsTheBarColorBehindTheClockUntilItCloses() throws {
        final class Search: UISearchController {
            var isOpen = false
            override var isActive: Bool {
                get { isOpen }
                set { isOpen = newValue }
            }
        }
        let sut = CoverImageTableViewController()
        let search = Search(searchResultsController: nil)
        sut.navigationItem.searchController = search
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        let backdrop = try XCTUnwrap(sut.tableView.backgroundView?.subviews.last)
        XCTAssertEqual(backdrop.alpha, 0)
        XCTAssertEqual(sut.preferredStatusBarStyle, .lightContent)

        search.isOpen = true
        sut.viewDidLayoutSubviews()
        XCTAssertEqual(backdrop.alpha, 1)
        XCTAssertEqual(
            backdrop.backgroundColor?.resolvedColor(with: sut.traitCollection),
            sut.barBackgroundColor.resolvedColor(with: sut.traitCollection))
        XCTAssertEqual(sut.preferredStatusBarStyle, .default)

        search.isOpen = false
        sut.viewDidLayoutSubviews()
        XCTAssertEqual(backdrop.alpha, 0)
        XCTAssertEqual(sut.preferredStatusBarStyle, .lightContent)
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

    func testBarContentStyle_doesNotForceTheViewToLoadEarly() {
        let sut = CoverImageTableViewController()
        sut.barContentStyle = .dark  // set before the view is ever accessed (e.g. right after init)
        XCTAssertFalse(sut.isViewLoaded, "setting barContentStyle must not force the view to load")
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

    /// Exercises the real, shipping async render path (the runner left alone) and, unlike the other
    /// tests that leave it off, actually asserts on the rendered image once it lands — guarding a
    /// regression that breaks the hop back to the main actor or never assigns the rendered image.
    func testSetCoverImage_asyncPathAssignsTheRenderedImage() async {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())  // runner left alone: real off-main render + main-actor apply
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

    /// The vignette darkens the edges, so a corner pixel must be darker than the center. This pins
    /// that the Core Image stage actually runs — its failure path silently returns the input image,
    /// which would otherwise pass every other assertion.
    func testVignette_darkensTheCornersRelativeToTheCenter() throws {
        let sut = makeSUT()
        renderingSynchronously(sut)
        sut.setCoverImage(makeImage())

        let cover = try XCTUnwrap((sut.tableView.backgroundView?.subviews.first as? UIImageView)?.image)
        let center = pixelBrightness(cover, atX: 0.5, y: 0.5)
        let corner = pixelBrightness(cover, atX: 0.02, y: 0.02)
        // Require a visible gap: a uniform dim or a silent no-op (which returns the flat input image)
        // leaves corner == center and must not pass.
        XCTAssertLessThan(
            corner, center - 5, "vignette should darken the corner (corner \(corner) vs center \(center))")
    }

    // MARK: - Automatic shade

    /// The core decision: a light cover takes dark content, but only in light interface mode — in
    /// dark mode the glass buttons and clock would wash out, so the same cover takes white content.
    /// A dark cover always takes white content and needs no scrim.
    func testChoose_darkContentOnlyForLightCoversInLightMode() {
        let light = Array(repeating: CoverBarShade.Cell(repeating: 0.95), count: 20)
        let dark = Array(repeating: CoverBarShade.Cell(repeating: 0.03), count: 20)

        XCTAssertTrue(
            CoverBarShade.choose(cells: light, allowsDarkContent: true).textIsDark,
            "a light cover takes dark content in light mode")
        XCTAssertFalse(
            CoverBarShade.choose(cells: light, allowsDarkContent: false).textIsDark,
            "the same light cover takes white content in dark mode, where dark content washes out")
        let darkShade = CoverBarShade.choose(cells: dark, allowsDarkContent: true)
        XCTAssertFalse(darkShade.textIsDark, "a dark cover takes white content")
        XCTAssertEqual(darkShade.opacity, 0, "a dark cover needs no scrim under white content")
    }

    /// Whichever content `choose` picks, it must clear WCAG AA (4.5:1) over the cover under the
    /// overlay it returns — the whole point of the decision — across a range of cover colors.
    func testChoose_keepsChosenContentAboveAA() {
        let size = CGSize(width: 390, height: 300)
        let bar: CGFloat = 60
        for color in [UIColor.white, .lightGray, .gray, .darkGray, .black, .systemYellow, .systemTeal, .systemBlue] {
            let image = solidImage(color)
            let cells = CoverBarShade.barCells(of: image, coverSize: size, barHeight: bar)
            for allowsDarkContent in [true, false] {  // light mode, then dark mode
                let shade = CoverBarShade.choose(
                    for: image, coverSize: size, barHeight: bar, allowsDarkContent: allowsDarkContent)
                let tone: CGFloat = shade.textIsDark ? 1 : 0  // white veil for dark content, else black scrim
                let worst = cells.map { cell -> CGFloat in
                    let bg = CoverBarShade.luminance(cell * (1 - shade.opacity) + tone * shade.opacity)
                    return shade.textIsDark
                        ? CoverBarShade.blackContrast(over: bg) : CoverBarShade.whiteContrast(over: bg)
                }.min() ?? 0
                XCTAssertGreaterThanOrEqual(worst, 4.5, "\(color): the chosen content should clear 4.5:1")
            }
        }
    }

    /// `.automatic` installs a visible overlay behind the bar for a cover that needs one; a manual
    /// style clears it.
    func testAutomaticShade_installsAnOverlayThatAManualStyleClears() throws {
        let sut = CoverImageTableViewController()
        // A mid cover in dark mode: shaded under white content.
        let window = showInWindow(sut, cover: solidImage(.gray), style: .dark)
        defer { window.isHidden = true }

        let scrim = try XCTUnwrap(sut.tableView.backgroundView?.subviews.dropFirst().first?.layer as? CAGradientLayer)
        let topAlpha = (scrim.colors as? [CGColor])?.first?.alpha ?? 0
        XCTAssertGreaterThan(topAlpha, 0, "a mid cover under .automatic should install a visible overlay")

        sut.barContentStyle = .dark  // forcing a style turns the automatic overlay off
        XCTAssertEqual(
            (scrim.colors as? [CGColor])?.first?.alpha ?? 1, 0, accuracy: 0.001,
            "a manual style should clear the overlay")
    }

    /// A dark cover with a single bright spot behind the bar (a lamp, the moon) must keep white content.
    /// Its brightest cell alone sets a heavy scrim, but the strip is dark on average, so flipping to
    /// black text on a white veil would turn the night scene milky — the mean-luminance gate prevents it.
    func testChoose_darkCoverWithOneBrightSpotKeepsWhiteContent() {
        var cells = Array(repeating: CoverBarShade.Cell(repeating: 0.05), count: 400)
        cells[0] = [0.9, 0.9, 0.9]  // one bright spot among a near-black strip

        XCTAssertFalse(
            CoverBarShade.choose(cells: cells, allowsDarkContent: true).textIsDark,
            "a dark cover with one bright spot keeps white content, not black text on a veil")
    }

    /// Over a dark cover the bar shows white content, so the status-bar clock must be light. This has
    /// to hold for a stock navigation controller (which reads the bar's barStyle) and for one that
    /// forwards the status-bar style to its top controller (which ignores barStyle). A light cover
    /// takes dark content, so the clock follows the system instead.
    func testStatusBar_isLightOverADarkCoverForStockAndForwardingNavControllers() {
        final class ForwardingNav: UINavigationController {
            override var childForStatusBarStyle: UIViewController? { topViewController }
        }
        // Stock navigation controller: barStyle drives the clock, and preferredStatusBarStyle agrees.
        let stock = CoverImageTableViewController()
        let stockNav = UINavigationController()
        let stockWindow = showInWindow(stock, cover: solidImage(.black), in: stockNav)
        XCTAssertEqual(stockNav.navigationBar.barStyle, .black)
        XCTAssertEqual(stock.preferredStatusBarStyle, .lightContent)
        stockWindow.isHidden = true

        // Forwarding navigation controller: it reads the controller's preferredStatusBarStyle.
        let forwarding = ForwardingNav()
        let forwardingWindow = showInWindow(
            CoverImageTableViewController(), cover: solidImage(.black), in: forwarding)
        XCTAssertEqual(
            forwarding.childForStatusBarStyle?.preferredStatusBarStyle, .lightContent,
            "a forwarding navigation controller must see a light status bar over a dark cover")
        forwardingWindow.isHidden = true

        // A light cover takes dark content, so the clock is not forced light.
        let light = CoverImageTableViewController()
        let lightNav = UINavigationController()
        let lightWindow = showInWindow(light, cover: solidImage(.white), in: lightNav)
        XCTAssertEqual(light.preferredStatusBarStyle, .default)
        XCTAssertNotEqual(lightNav.navigationBar.barStyle, .black)
        lightWindow.isHidden = true
    }

    /// A mostly black strip with a bright patch must keep white content too, not black text on a haze.
    func testChoose_mostlyDarkCoverKeepsWhiteContent() {
        let black = Array(repeating: CoverBarShade.Cell(repeating: 0), count: 78)
        let white = Array(repeating: CoverBarShade.Cell(repeating: 1), count: 22)

        XCTAssertFalse(CoverBarShade.choose(cells: black + white, allowsDarkContent: true).textIsDark)
    }

    func testBarStyle_isRestoredOnDisappearAndLeftAloneByALateScroll() {
        let sut = CoverImageTableViewController()
        let nav = UINavigationController(rootViewController: sut)
        sut.view.layoutIfNeeded()
        sut.setCoverImage(solidImage(.black))
        sut.viewWillAppear(false)
        XCTAssertEqual(nav.navigationBar.barStyle, .black)

        sut.viewWillDisappear(false)
        XCTAssertEqual(nav.navigationBar.barStyle, .default)

        sut.tableView.contentOffset = CGPoint(x: 0, y: -400)  // the list settles after the screen has left
        sut.scrollViewDidScroll(sut.tableView)
        XCTAssertEqual(nav.navigationBar.barStyle, .default)
    }

    /// Switching the system to dark mode while the screen is open turns a light cover's content white.
    func testTitleColor_adaptsWhenTheInterfaceStyleChangesOnScreen() {
        let sut = CoverImageTableViewController()
        let window = showInWindow(sut, cover: solidImage(.white))
        XCTAssertEqual(titleColor(sut), .black)

        window.overrideUserInterfaceStyle = .dark
        window.layoutIfNeeded()
        XCTAssertEqual(titleColor(sut), .white)
        window.isHidden = true
    }

    /// An app whose own bar is `.black` has a light clock. Over a light cover the title turns dark, so
    /// the clock must too; past the cover the app's style comes back.
    func testStatusBar_isDarkOverALightCoverWhenTheAppsBarIsBlack() {
        let sut = CoverImageTableViewController()
        let nav = UINavigationController()
        nav.navigationBar.barStyle = .black
        let window = showInWindow(sut, cover: solidImage(.white), in: nav)
        XCTAssertEqual(nav.navigationBar.barStyle, .default)

        scroll(sut, to: 600)  // past the cover
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
        window.isHidden = true
    }

    /// `expandedBarHeight` only moves the list, so the shade must follow the real bar: a cover that is
    /// dark behind the bar and white below it needs no shade, however tall the reserved space is.
    func testAutomaticShade_followsTheRealBarNotTheExpandedHeight() throws {
        let sut = CoverImageTableViewController()
        sut.expandedBarHeight = 300
        let size = CGSize(width: 390, height: 444)  // the cover's own size, so nothing is cropped
        let cover = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 150))
        }
        let window = showInWindow(sut, cover: cover)
        defer { window.isHidden = true }

        let scrim = try XCTUnwrap(sut.tableView.backgroundView?.subviews.dropFirst().first?.layer as? CAGradientLayer)
        XCTAssertEqual((scrim.colors as? [CGColor])?.first?.alpha ?? 1, 0, accuracy: 0.001)
    }

    /// A transparent cover shows the table's background, so that is what the content must be read over.
    func testAutomaticShade_readsATransparentCoverOverTheTablesBackground() {
        for (background, content) in [(UIColor.black, UIColor.white), (.white, .black)] {
            let sut = CoverImageTableViewController()
            sut.tableView.backgroundColor = background
            let window = showInWindow(sut, cover: solidImage(.clear))
            XCTAssertEqual(titleColor(sut), content)
            window.isHidden = true
        }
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
            let light = UITraitCollection(userInterfaceStyle: .light)  // the same colors in dark mode too
            let colors = [UIColor.systemIndigo, .systemTeal].map { $0.resolvedColor(with: light).cgColor } as CFArray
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

    /// Downsamples both images to a small fixed grid and counts color channels that differ beyond a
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
