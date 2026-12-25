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

The library is one public class for UIKit, `CoverImageTableViewController`: it has no app, no storage, no networking and no dependencies. Its work is split across one setter and the four UIKit methods it overrides:

- **`setCoverImage(_:)`** takes a new cover image, and installs it once the view is loaded.
- **`viewDidLayoutSubviews`** sizes and installs the cover, sets the content insets, and positions the list on the first layout.
- **`scrollViewDidScroll`** fades the bar from clear to solid, and stretches the cover on overscroll.
- **`viewWillAppear`** saves the bar's tint, then styles the bar if a cover is set.
- **`viewWillDisappear`** restores the bar's tint.

Design choices:

- **Cover:** the cover is in the table's own `backgroundView`, so it stays fixed behind the rows. The overscroll stretch is one height assignment.
- **Rendering:** the resize and the Core Image vignette run off the main thread. When a newer render starts, an older one that finishes late is dropped.
  - e.g. a fast rotation, a replaced cover.
- **Bar fade:** the bar's background goes from clear to `barBackgroundColor` over a short scroll distance. The title and the back button stay opaque and switch color halfway through the fade.
- **Shared bar:** the bar's tint is shared with the other screens, so the class leaves it alone when its screen is not visible. A scroll that ends after the screen has left does not change the tint.
- **App extensions:** the status-bar height comes from the view's window scene, not from `UIApplication.shared`, so the code compiles in an app extension.
- **Concurrency:** the code builds in the Swift 6 language mode, which checks concurrency completely.

## Tests

The package is iOS-only, so run the suite on a simulator:

```
xcodebuild test -scheme TableViewControllerCoverKit -destination 'platform=iOS Simulator,name=iPhone 17'
```

It covers the layout, the bar fade, rotation and accessibility, with a committed snapshot of the rendered cover.

## License

MIT. See [LICENSE](LICENSE).
