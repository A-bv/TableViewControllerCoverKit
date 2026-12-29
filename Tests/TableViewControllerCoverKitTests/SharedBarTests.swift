import XCTest

@testable import TableViewControllerCoverKit

/// The navigation bar belongs to all the screens: it must come back as it was.
@MainActor
final class SharedBarTests: CoverTestCase {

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
}
