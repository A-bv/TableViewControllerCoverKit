import XCTest

@testable import TableViewControllerCoverKit

/// The glow behind the bar's texts (iOS 26, light mode).
@MainActor
final class BarGlowTests: CoverTestCase {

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

    /// Where the clock, the signal and the battery were on screenshots of each device, on iOS 26.5.
    func testClockAndBattery_areCoveredOnEveryKindOfScreen() {
        typealias Text = (left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat)
        let screens: [(name: String, statusBar: CGSize, isPad: Bool, texts: [Text])] = [
            ("iPhone 17e", CGSize(width: 390, height: 47), false, [(31, 74, 19, 31), (302, 372, 18, 31)]),
            ("iPhone 17 Pro Max", CGSize(width: 440, height: 54), false, [(59, 108, 26, 39), (312, 399, 25, 39)]),
            ("iPhone Air", CGSize(width: 420, height: 54), false, [(53, 102, 32, 45), (298, 385, 31, 45)]),
            ("iPhone 13 mini", CGSize(width: 375, height: 50), false, [(22, 62, 21, 32), (286, 349, 21, 32)]),
            (
                "iPhone SE", CGSize(width: 375, height: 20), false,
                [(6, 85, 4, 16), (170, 204, 6, 15), (346, 370, 4, 16)]
            ),
            ("iPad mini", CGSize(width: 744, height: 32), true, [(17, 194, 10, 22), (660, 729, 10, 22)]),
            ("iPad Pro 13-inch", CGSize(width: 1032, height: 32), true, [(26, 204, 10, 22), (937, 1006, 10, 22)]),
        ]
        for screen in screens {
            let frames = BarTextFinder.clockAndBatteryFrames(statusBar: screen.statusBar, isPad: screen.isPad)
            for text in screen.texts {
                let shown = CGRect(x: text.left, y: text.top, width: text.right - text.left, height: text.bottom - text.top)
                XCTAssertTrue(frames.contains { $0.contains(shown) }, "\(screen.name): \(shown) is outside \(frames)")
            }
        }
    }

    /// The title slides aside when buttons arrive: the old glow stays under it on the way, then goes.
    func testGlow_coversTheTitleWhileItSlides() {
        let view = CoverGlowView(frame: CGRect(origin: .zero, size: coverSize))
        let window = UIWindow(frame: view.frame)
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        let still = CoverBarShade.Glow(frame: clock, opacity: 0.5)
        let before = CoverBarShade.Glow(frame: title, opacity: 0.5)
        let after = CoverBarShade.Glow(frame: title.offsetBy(dx: -90, dy: 0), opacity: 0.5)
        view.show([still, before])
        let patches = view.subviews

        view.show([still, after])
        XCTAssertEqual(view.subviews.count, 3, "the clock's glow is kept, not drawn twice")
        XCTAssertEqual(Array(view.subviews.prefix(2)), patches)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(view.subviews.count, 2)
        XCTAssertFalse(view.subviews.contains(patches[1]))

        view.show([still, before])
        view.show([])
        XCTAssertEqual(view.subviews, [], "nothing white lingers behind white text, even in the middle of a slide")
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
}
