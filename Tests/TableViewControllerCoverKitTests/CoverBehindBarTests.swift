import XCTest

@testable import TableViewControllerCoverKit

/// What an app is told about the cover being behind the bar, and when.
@MainActor
final class CoverBehindBarTests: CoverTestCase {

    /// Keeps the value it reads at each call.
    private final class Listener: CoverImageTableViewController {
        var told: [Bool] = []
        override func coverBehindBarDidChange() { told.append(isCoverBehindBar) }
    }

    private final class Search: UISearchController {
        var isOpen = false
        override var isActive: Bool {
            get { isOpen }
            set { isOpen = newValue }
        }
    }

    private func show(_ sut: Listener) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        renderingSynchronously(sut)
        window.rootViewController = UINavigationController(rootViewController: sut)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    func testNoCover_isNeverBehindTheBar() {
        let sut = Listener()
        let window = show(sut)
        defer { window.isHidden = true }

        scroll(sut, to: 600)
        scroll(sut, to: -400)

        XCTAssertFalse(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [])
    }

    func testCoverFromTheStart_isToldOnceAtTheFirstLayout() {
        let sut = Listener()
        XCTAssertFalse(sut.isCoverBehindBar)
        sut.setCoverImage(makeImage())
        XCTAssertTrue(sut.isCoverBehindBar, "readable before the view loads")
        sut.loadViewIfNeeded()
        sut.view.layoutIfNeeded()
        XCTAssertEqual(sut.told, [], "nothing is told before the view is in a window")

        let window = show(sut)
        defer { window.isHidden = true }

        XCTAssertTrue(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [true])
    }

    func testFirstCoverAddedLater_isToldWithoutWaitingForALayout() {
        let sut = Listener()
        let window = show(sut)
        defer { window.isHidden = true }

        sut.setCoverImage(makeImage())
        XCTAssertEqual(sut.told, [true])

        sut.setCoverImage(solidImage(.black))
        window.layoutIfNeeded()
        XCTAssertEqual(sut.told, [true], "another cover changes nothing for the bar")
    }

    func testScrolling_isToldOncePerChangeInBothDirections() {
        let sut = Listener()
        sut.setCoverImage(makeImage())
        let window = show(sut)
        defer { window.isHidden = true }

        for offset in [-300, 0, 300, 600] as [CGFloat] { scroll(sut, to: offset) }
        XCTAssertFalse(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [true, false])

        for offset in [300, -300, -400] as [CGFloat] { scroll(sut, to: offset) }
        XCTAssertTrue(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [true, false, true])
    }

    func testRotation_keepsTheAppInStepWithTheBar() {
        let sut = Listener()
        sut.setCoverImage(makeImage())
        let window = show(sut)
        defer { window.isHidden = true }
        let portrait = window.frame, landscape = CGRect(x: 0, y: 0, width: 844, height: 390)

        window.frame = landscape
        window.layoutIfNeeded()
        XCTAssertEqual(sut.told, [true], "at rest, the cover stays behind the bar")

        // From just under the landscape bar: the taller portrait bar reaches the rows without a scroll.
        scroll(sut, to: -sut.view.safeAreaInsets.top - 10)
        XCTAssertEqual(sut.told, [true])
        sut.additionalSafeAreaInsets.top = 40
        window.frame = portrait
        window.layoutIfNeeded()

        let rowsAreUnderTheBar = sut.tableView.contentOffset.y + sut.view.safeAreaInsets.top < 0
        XCTAssertEqual(sut.isCoverBehindBar, rowsAreUnderTheBar)
        XCTAssertEqual(sut.told.last, sut.isCoverBehindBar)
    }

    func testTallerBar_isToldWithoutAScroll() {
        let sut = Listener()
        sut.setCoverImage(makeImage())
        let window = show(sut)
        defer { window.isHidden = true }
        scroll(sut, to: -sut.view.safeAreaInsets.top - 10)
        XCTAssertEqual(sut.told, [true])

        let offset = sut.tableView.contentOffset
        sut.additionalSafeAreaInsets.top = 40
        window.layoutIfNeeded()
        sut.tableView.contentOffset = offset
        sut.viewDidLayoutSubviews()

        XCTAssertFalse(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [true, false])
    }

    func testOpenSearch_countsAsSolidUntilItCloses() {
        let sut = Listener()
        let search = Search(searchResultsController: nil)
        sut.navigationItem.searchController = search
        sut.setCoverImage(makeImage())
        let window = show(sut)
        defer { window.isHidden = true }

        search.isOpen = true
        sut.viewDidLayoutSubviews()
        XCTAssertFalse(sut.isCoverBehindBar)

        search.isOpen = false
        sut.viewDidLayoutSubviews()
        XCTAssertTrue(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [true, false, true])
    }

    func testFirstCoverAddedDuringASearch_isToldOnlyOnceItCloses() {
        let sut = Listener()
        let search = Search(searchResultsController: nil)
        sut.navigationItem.searchController = search
        let window = show(sut)
        defer { window.isHidden = true }

        search.isOpen = true
        sut.setCoverImage(makeImage())
        XCTAssertFalse(sut.isCoverBehindBar)
        XCTAssertEqual(sut.told, [])

        search.isOpen = false
        sut.viewDidLayoutSubviews()
        XCTAssertEqual(sut.told, [true])
    }

    func testChangeWhileHidden_isToldWhenTheScreenIsBack() {
        let sut = Listener()
        let window = show(sut)
        window.rootViewController = nil

        sut.setCoverImage(makeImage())
        sut.view.layoutIfNeeded()
        XCTAssertEqual(sut.told, [])

        window.rootViewController = UINavigationController(rootViewController: sut)
        window.layoutIfNeeded()
        defer { window.isHidden = true }
        XCTAssertEqual(sut.told, [true])
    }
}
