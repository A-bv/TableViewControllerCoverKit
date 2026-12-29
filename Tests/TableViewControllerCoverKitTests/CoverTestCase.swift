import XCTest

@testable import TableViewControllerCoverKit

/// What the tests share: a controller to test, pictures, and jobs that finish in a chosen order.
@MainActor
class CoverTestCase: XCTestCase {

    /// Holds jobs instead of running them, so a test chooses the order in which they finish.
    @MainActor
    final class HeldJobs {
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
    func makeSUT(width: CGFloat = 390, height: CGFloat = 844) -> CoverImageTableViewController {
        let sut = CoverImageTableViewController()
        sut.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        sut.view.layoutIfNeeded()
        return sut
    }

    /// A controller on screen in a window, which the shade needs: without one the bar has no height, so
    /// nothing is sampled. The caller keeps the window alive.
    func showInWindow(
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

    func titleColor(_ sut: CoverImageTableViewController) -> UIColor? {
        sut.navigationItem.standardAppearance?.titleTextAttributes[.foregroundColor] as? UIColor
    }

    func scroll(_ sut: CoverImageTableViewController, to offset: CGFloat) {
        sut.tableView.contentOffset = CGPoint(x: 0, y: offset)
        sut.scrollViewDidScroll(sut.tableView)
    }

    func makeImage(_ side: CGFloat = 1200) -> UIImage {
        solidImage(.systemPurple, side: side)
    }

    func solidImage(_ color: UIColor, side: CGFloat = 400) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    /// The cover normally renders off the main thread. A test that asserts on the rendered image
    /// calls this to render inline instead, so the assertion can't race a wall-clock timeout
    /// (flaky on slow or contended CI runners).
    func renderingSynchronously(_ sut: CoverImageTableViewController) {
        sut.runner = { job in job()() }
    }

    /// Average brightness (0–255) of a single pixel of `image`, sampled at fractional coordinates.
    func pixelBrightness(_ image: UIImage, atX fx: CGFloat, y fy: CGFloat) -> CGFloat {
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
}
