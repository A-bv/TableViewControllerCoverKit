import XCTest

@testable import TableViewControllerCoverKit

/// Where the list and the cover are placed, and the row a keyboard is on.
@MainActor
final class ListLayoutTests: CoverTestCase {

    func testExpandedBarHeight_recomputesTheInsetImmediately() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())
        sut.view.layoutIfNeeded()
        let before = sut.tableView.contentInset.top

        sut.expandedBarHeight = 300  // the setter recomputes the inset now, with no layout pass

        XCTAssertNotEqual(before, sut.tableView.contentInset.top)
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

    func testOverscrollStretch_isSuppressedUnderReduceMotion() {
        // Overscrolling past the resting offset stretches the cover, unless Reduce Motion is on.
        let normal = CoverImageTableViewController.overscrollStretch(
            restOffset: 0, offset: -120, reduceMotion: false)
        let reduced = CoverImageTableViewController.overscrollStretch(
            restOffset: 0, offset: -120, reduceMotion: true)

        XCTAssertGreaterThan(normal, 0)
        XCTAssertEqual(reduced, 0)
    }
}
