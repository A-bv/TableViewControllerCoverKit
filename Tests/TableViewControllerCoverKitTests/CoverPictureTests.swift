import XCTest

@testable import TableViewControllerCoverKit

/// The cover picture: how it is prepared, replaced and drawn.
@MainActor
final class CoverPictureTests: CoverTestCase {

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

    func testCover_isHiddenFromVoiceOver() {
        let sut = makeSUT()
        sut.setCoverImage(makeImage())

        let cover = sut.tableView.backgroundView?.subviews.first as? UIImageView
        XCTAssertEqual(cover?.isAccessibilityElement, false)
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
