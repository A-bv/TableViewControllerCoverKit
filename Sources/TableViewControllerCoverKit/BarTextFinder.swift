import UIKit

/// Finds where the clock, the battery and the title are over the cover, so a glow can go behind them.
@MainActor
final class BarTextFinder {

    /// Until the screen has settled, the title is still sliding in, so its place is only expected.
    var hasScreenSettled = false

    private var titleFrame: CGRect = .zero
    private var hasMeasuredTitle = false
    private var titleObservations: [NSKeyValueObservation] = []

    /// Calls `titleMoved` when the title or a button changes. A title often arrives with the data, after
    /// the glow was placed for the old one, and buttons added later can push it aside. Neither lays out
    /// the list.
    func follow(_ item: UINavigationItem, titleMoved: @escaping @MainActor @Sendable () -> Void) {
        func follow<Value>(_ change: KeyPath<UINavigationItem, Value>) -> NSKeyValueObservation {
            item.observe(change) { _, _ in
                Task { @MainActor in titleMoved() }
            }
        }
        titleObservations = [
            follow(\.title), follow(\.titleView),
            follow(\.leftBarButtonItem), follow(\.leftBarButtonItems),
            follow(\.rightBarButtonItem), follow(\.rightBarButtonItems),
        ]
    }

    /// The places of the clock, the battery and the title, in points from the top of the cover.
    /// `barArea` is the height of the status bar and the bar together.
    func textFrames(
        in screen: UIViewController, barArea: CGFloat, statusBarHeight status: CGFloat, titleFont: UIFont?
    ) -> [CGRect] {
        guard let view = screen.view else { return [] }
        let navigationController = screen.navigationController
        var frames: [CGRect] = []
        let bar = navigationController?.navigationBar.bounds.height ?? 0
        // In a sheet the status bar is above the list, not over it: the safe area holds only the bar.
        if status > 0, barArea >= status + bar - 1, let window = view.window {
            // In a split view they are at the sides of the window, not of this column.
            let column: UIView = navigationController?.view ?? view, width = window.bounds.width
            let columnX = column.bounds.width < width ? column.convert(CGPoint.zero, to: nil).x : 0
            frames = Self.clockAndBatteryFrames(
                statusBar: CGSize(width: width, height: status), isPad: screen.traitCollection.userInterfaceIdiom == .pad)
                .map { $0.offsetBy(dx: -columnX, dy: 0) }
        }
        updateTitleFrame(in: screen, view: view, barArea: barArea, titleFont: titleFont)
        // Scrolling adds a tiny rounding error; without the inset it could move the frame by a whole point.
        return titleFrame.isEmpty ? frames : frames + [titleFrame.insetBy(dx: 0.01, dy: 0.01).integral]
    }

    /// iOS doesn't say where they are, so this covers the places measured on each kind of screen. An iPad
    /// shows the date after the clock, and an iPhone with a home button has its clock in the middle.
    static func clockAndBatteryFrames(statusBar: CGSize, isPad: Bool) -> [CGRect] {
        let hasHomeButton = !isPad && statusBar.height <= 20
        let side: CGFloat = hasHomeButton ? 4 : 14
        let batteryWidth: CGFloat = hasHomeButton ? 82 : 116
        let leftWidth: CGFloat = isPad ? 200 : batteryWidth
        let top = max(0, statusBar.height / 2 - 6), bottom = min(statusBar.height, statusBar.height / 2 + 19)
        var spans = [(x: side, width: leftWidth), (x: statusBar.width - side - batteryWidth, width: batteryWidth)]
        if hasHomeButton { spans.append((x: statusBar.width / 2 - 35, width: 70)) }
        return spans.map { CGRect(x: $0.x, y: top, width: $0.width, height: bottom - top) }
    }

    /// iOS moves or shortens a long title to make room for the buttons, so its place is read from the bar.
    private func updateTitleFrame(in screen: UIViewController, view: UIView, barArea: CGFloat, titleFont: UIFont?) {
        guard let bar = screen.navigationController?.navigationBar else { return titleFrame = .zero }
        let item = screen.navigationItem
        // An open search hides the bar: keep the place the title comes back to.
        guard item.searchController?.isActive != true, !bar.isHidden else { return }
        let text = item.title ?? ""
        // Until the screen has settled, the title is still sliding in: expect it in the middle.
        if hasScreenSettled {
            bar.layoutIfNeeded()
            if let shown = item.titleView ?? bar.firstLabel(showing: text), shown.isDescendant(of: bar) {
                hasMeasuredTitle = true
                return titleFrame = shown.convert(shown.bounds, to: view).offsetBy(dx: 0, dy: -view.bounds.minY)
            }
        }
        // Coming back to this screen, the last known place beats a guess.
        if !hasScreenSettled, hasMeasuredTitle { return }
        guard item.titleView == nil, !text.isEmpty else { return titleFrame = .zero }
        let font = (titleFont ?? .standardBarTitle).grownLikeABarTitle(for: screen.traitCollection)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let width = min(size.width, max(0, view.bounds.width - 150))
        titleFrame = CGRect(
            x: (view.bounds.width - width) / 2, y: barArea - bar.bounds.height + 22 - size.height / 2,
            width: width, height: size.height)
    }
}

extension UIView {
    fileprivate func firstLabel(showing text: String) -> UILabel? {
        if let label = self as? UILabel, label.text == text, !label.isHidden, label.alpha > 0 { return label }
        return subviews.lazy.compactMap { $0.firstLabel(showing: text) }.first
    }
}
