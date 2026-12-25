# TableViewControllerCoverKit

A list that scrolls over its cover art, like the Music app. A `UITableViewController` that shows a cover image behind your list: as you scroll up, the navigation bar fades from transparent to a solid colour; pull down and the image stretches with a spring (see the gif below).

[![CI](https://github.com/A-bv/TableViewControllerCoverKit/actions/workflows/ci.yml/badge.svg)](https://github.com/A-bv/TableViewControllerCoverKit/actions/workflows/ci.yml)
![Swift 6.0](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![iOS 15+](https://img.shields.io/badge/iOS-15%2B-007AFF?logo=apple&logoColor=white)
![SPM](https://img.shields.io/badge/SPM-compatible-success)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey)](LICENSE)

It is a drop-in subclass with no dependencies: set a cover image, fill the table as usual, and the bar fade and the overscroll stretch are handled for you.

<p align="center">
  <img src=".github/demo.gif" alt="A list scrolling over a cover image that fades under the navigation bar" width="380">
</p>

## Install

Requires iOS 15 or later and Xcode 16 or later (Swift 6).

Swift Package Manager. In Xcode, **File ▸ Add Package Dependencies…** and paste the URL:

```
https://github.com/A-bv/TableViewControllerCoverKit
```

or declare it in `Package.swift`:

```swift
.package(url: "https://github.com/A-bv/TableViewControllerCoverKit", from: "9.0.0")
```

and add the product to your target:

```swift
.product(name: "TableViewControllerCoverKit", package: "TableViewControllerCoverKit")
```

## Usage

Subclass `CoverImageTableViewController`, give it a cover image, and fill the table like any table view controller:

```swift
import UIKit
import TableViewControllerCoverKit

final class AlbumViewController: CoverImageTableViewController {
    private let tracks = ["Intro", "Nightcall", "A Real Hero", "Outro"]

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")

        setCoverImage(UIImage(named: "album-art")!)   // the image behind the list

        // Optional. All three have sensible defaults:
        barBackgroundColor = .systemBackground        // colour the bar fades to past the cover
        usesLightBarContentOverCover = true           // white bar title/tint over the cover; false for light art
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

Your controller has to live in a `UINavigationController`, since that is the bar it fades in:

```swift
window.rootViewController = UINavigationController(rootViewController: AlbumViewController())
```

If you override `viewWillAppear`, `viewWillDisappear`, `viewDidLayoutSubviews`, or `scrollViewDidScroll`, call `super`, since the effects run inside them.

The fade targets the standard-height bar, so large titles (`prefersLargeTitles`) aren't supported.

## Behavior

- **Large covers never stall scrolling.** The image is scaled to fill and rendered off the main thread.
- **The cover's edges are gently darkened** with a vignette, so the bar's title and the first rows stay legible over bright artwork.
- **Rotation keeps the cover sharp**, re-rendering it for the new size (covered by a test). The same size-change path handles non-fullscreen scenes like split view and sheets, which the tests don't exercise.
- **The navigation bar is left clean.** Its tint is restored when the controller disappears, so the cover's colour never bleeds into the next screen.
- **Accessible.** The cover is decorative, so VoiceOver skips it, and its overscroll stretch is dropped under Reduce Motion (the list's own bounce stays, as the system draws it).

## Architecture

There are no layers to show: the package is one public class, `CoverImageTableViewController`, with no dependencies. The design is just how the work is split across one setter and the four UIKit methods it overrides:

```text
setCoverImage(_:)       take a new cover image, and install it once the view is loaded
viewDidLayoutSubviews   size and install the cover, set the content insets, position the list on first layout
scrollViewDidScroll     fade the bar from clear to solid, and stretch the cover on overscroll
viewWillAppear          make the bar transparent over the cover, and save its original tint
viewWillDisappear       restore the bar's tint, so the cover's colour never bleeds to the next screen
```

The cover lives in the table's own `backgroundView`, so it stays fixed behind the rows with no extra view to position; the overscroll stretch is a single height assignment in `scrollViewDidScroll`. The resize and the Core Image vignette run off the main thread, whichever path installs the cover. The status-bar height the insets need is read from the view's window scene, not `UIApplication.shared`, so the code still compiles in an app extension. It builds in Swift 6 with complete strict concurrency, and there is no networking or persistence.

## Tests

The package is iOS-only, so run the suite on a simulator:

```
xcodebuild test -scheme TableViewControllerCoverKit -destination 'platform=iOS Simulator,name=iPhone 17'
```

It covers the layout, the bar fade, rotation and accessibility, with a committed snapshot of the rendered cover.

## License

MIT. See [LICENSE](LICENSE).
