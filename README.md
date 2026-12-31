# TableViewControllerCoverKit

**A table list over a cover picture: the picture stretches when you pull down, and the navigation bar turns solid when you scroll up.**

[![CI](https://github.com/A-bv/TableViewControllerCoverKit/actions/workflows/ci.yml/badge.svg)](https://github.com/A-bv/TableViewControllerCoverKit/actions/workflows/ci.yml)
![Swift 6.0](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![iOS 15+](https://img.shields.io/badge/iOS-15%2B-007AFF?logo=apple&logoColor=white)
![SPM](https://img.shields.io/badge/SPM-compatible-success)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey)](LICENSE)

<p align="center">
  <img src=".github/demo.gif" alt="A list scrolls up over a cover picture until the navigation bar turns solid, then comes back down, and the picture stretches" width="380">
</p>

## Install

In Xcode, **File ▸ Add Package Dependencies…** and paste:

```
https://github.com/A-bv/TableViewControllerCoverKit
```

## Usage

Subclass `CoverImageTableViewController`, give it a picture, and fill the table as usual:

```swift
import UIKit
import TableViewControllerCoverKit

final class AlbumViewController: CoverImageTableViewController {
    private let tracks = ["Intro", "Nightcall", "A Real Hero", "Outro"]

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")

        setCoverImage(UIImage(named: "album-art")!)   // the image behind the list

        // Optional. They all have sensible defaults:
        barBackgroundColor = .systemBackground        // color of the solid bar
        barContentStyle = .automatic                  // keep the bar readable over the cover; .light or .dark to force it
        barTitleFont = nil                            // font of the title in the bar (nil = the standard one)
        expandedBarHeight = nil                       // resting space for the bar (nil = from the safe area)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tracks.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.textLabel?.text = tracks[indexPath.row]
        return cell
    }
}
```

Put it in a navigation controller, whose bar it uses:

```swift
window.rootViewController = UINavigationController(rootViewController: AlbumViewController())
```

- **Overriding:** call `super` in the `view…` methods (such as `viewDidLoad`), `scrollViewDidScroll`, `traitCollectionDidChange` and `didUpdateFocus`, since the effects run there.
- **Large titles:** not supported.
- **Screens shown with `.overFullScreen`:** they keep the status bar of the cover, unless you set `modalPresentationCapturesStatusBarAppearance = true` on them.
- **Different bar buttons over the picture:** set the usual ones in `viewDidLoad`. Then override `coverBehindBarDidChange()` to change them when the bar turns clear or solid: `isCoverBehindBar` says which.

## Behavior

- **Readable bar:** the title, the buttons and the clock turn dark over a light picture, and light over a dark one. In dark mode they stay light. When the rows reach the bar or a search opens, the bar turns solid.
- **Forced style:** avoid `barContentStyle = .dark` in dark mode, because iOS can keep the buttons and the clock light.
- **Large pictures:** they are prepared in the background, so scrolling stays smooth.
- **Rotation:** the picture is drawn again for the new size, so it stays sharp.
- **Next screen:** it gets the navigation bar back as it was.
- **Reduce Motion:** when this iPhone setting is on, the picture doesn't stretch.

## Accessibility

Meets every [WCAG 2.1 AA](https://www.w3.org/WAI/WCAG21/quickref/) criterion, self-assessed on December 28, 2026.

## Architecture

The library is one table view controller that you subclass:

- **Cover:** sits behind the rows, so it stays in place while the list scrolls.
- **Bar:** either clear or solid. It never stays half-clear, because iOS could pick the wrong color for the clock.
- **Contrast:** by default, the library measures how light the picture is behind the bar, to choose the color of the text. If the text is still hard to read, a see-through layer lightens or darkens the picture behind it.

## Tests

```sh
xcodebuild test -scheme TableViewControllerCoverKit -destination 'platform=iOS Simulator,name=iPhone 17'
```

The tests cover the layout, the bar, rotation and accessibility, and compare the picture with a recorded one.

## License

MIT. See [LICENSE](LICENSE).
