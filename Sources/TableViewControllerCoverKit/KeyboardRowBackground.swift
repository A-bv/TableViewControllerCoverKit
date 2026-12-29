import UIKit

/// iOS paints the row a keyboard is on with a see-through color, so the cover would show behind its
/// text. This puts the list's own background behind that row, and only that one.
@MainActor
final class KeyboardRowBackground {
    private let backingView = UIView()
    private weak var cell: UITableViewCell?

    init() {
        backingView.isUserInteractionEnabled = false
    }

    func move(to cell: UITableViewCell?, in tableView: UITableView) {
        self.cell = cell
        place(in: tableView)
    }

    /// Follows the row when the list changes under it, and leaves with it.
    func place(in tableView: UITableView) {
        guard let cell, cell.isDescendant(of: tableView), let background = tableView.backgroundView else {
            return backingView.removeFromSuperview()
        }
        backingView.backgroundColor = (tableView.backgroundColor ?? .systemBackground).opaque
        backingView.frame = cell.convert(cell.bounds, to: tableView)
        backingView.layer.cornerRadius = cell.layer.cornerRadius
        backingView.layer.maskedCorners = cell.layer.maskedCorners
        if backingView.superview == nil {
            tableView.insertSubview(backingView, aboveSubview: background)
        }
    }
}
