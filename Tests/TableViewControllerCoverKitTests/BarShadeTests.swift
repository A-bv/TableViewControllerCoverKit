import XCTest

@testable import TableViewControllerCoverKit

/// The choice between dark and light content, and the shade it needs.
@MainActor
final class BarShadeTests: CoverTestCase {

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

    /// A mostly black strip with a bright patch must keep white content too, not black text on a haze.
    func testChoose_mostlyDarkCoverKeepsWhiteContent() {
        let black = Array(repeating: CoverBarShade.Cell(repeating: 0), count: 78)
        let white = Array(repeating: CoverBarShade.Cell(repeating: 1), count: 22)

        XCTAssertFalse(CoverBarShade.choose(cells: black + white, allowsDarkContent: true).textIsDark)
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
}
