import XCTest

@testable import TableViewControllerCoverKit

/// The bar over the cover and on its solid color, its title and the status-bar clock.
@MainActor
final class BarStyleTests: CoverTestCase {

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

    /// Black on a dark bar color, or white on a light one, can't be read.
    func testSolidBar_turnsTheContentAroundOverAColorThatHidesIt() {
        let navy = UIColor(red: 0, green: 0, blue: 0.3, alpha: 1), cream = UIColor(red: 1, green: 1, blue: 0.9, alpha: 1)
        let cases: [(bar: UIColor, style: UIUserInterfaceStyle, text: UIColor, clock: UIStatusBarStyle)] = [
            (navy, .light, .white, .lightContent), (cream, .light, .black, .default),
            (navy, .dark, .white, .default), (cream, .dark, .black, .default),
        ]
        for (bar, style, text, clock) in cases {
            let sut = CoverImageTableViewController()
            sut.barBackgroundColor = bar
            let window = showInWindow(sut, cover: solidImage(.black), style: style)
            defer { window.isHidden = true }
            scroll(sut, to: 600)

            XCTAssertEqual(titleColor(sut)?.cgColor.components?.first, text.cgColor.components?.first, "\(bar) \(style.rawValue)")
            let tint = sut.navigationController?.navigationBar.tintColor
            XCTAssertEqual(tint?.cgColor.components?.first, text.cgColor.components?.first, "\(bar) \(style.rawValue)")
            XCTAssertEqual(sut.preferredStatusBarStyle, clock, "\(bar) \(style.rawValue)")
            XCTAssertEqual(sut.navigationController?.navigationBar.barStyle, clock == .lightContent ? .black : .default)
        }
    }

    /// The bar can be in dark style in light mode: it must still draw the variant the text was chosen for.
    func testSolidBar_drawsTheColorVariantOfTheScreen() {
        let sut = CoverImageTableViewController()
        sut.barBackgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        scroll(sut, to: 600)

        let drawn = sut.navigationItem.standardAppearance?.backgroundColor?
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertEqual(drawn?.cgColor.components?.first, 0)
        XCTAssertEqual(titleColor(sut), .white)
    }

    /// A pattern has no single color to compare with, so the screen's label color stays.
    func testSolidBar_keepsTheLabelColorOverAPattern() {
        let sut = CoverImageTableViewController()
        sut.barBackgroundColor = UIColor(patternImage: solidImage(.white, side: 10))
        let window = showInWindow(sut, cover: solidImage(.black))
        defer { window.isHidden = true }
        scroll(sut, to: 600)

        XCTAssertEqual(titleColor(sut), UIColor.label.resolvedColor(with: sut.traitCollection))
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

    func testBarContentStyle_doesNotForceTheViewToLoadEarly() {
        let sut = CoverImageTableViewController()
        sut.barContentStyle = .dark  // set before the view is ever accessed (e.g. right after init)
        XCTAssertFalse(sut.isViewLoaded, "setting barContentStyle must not force the view to load")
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
}
