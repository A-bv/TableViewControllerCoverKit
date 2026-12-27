# TableViewControllerCoverKit

**A table list over a cover image: the navigation bar fades in as you scroll up, and the image stretches when you pull down.**

[![CI](https://github.com/A-bv/TableViewControllerCoverKit/actions/workflows/ci.yml/badge.svg)](https://github.com/A-bv/TableViewControllerCoverKit/actions/workflows/ci.yml)
![Swift 6.0](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![iOS 15+](https://img.shields.io/badge/iOS-15%2B-007AFF?logo=apple&logoColor=white)
![SPM](https://img.shields.io/badge/SPM-compatible-success)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey)](LICENSE)

It is a drop-in subclass with no dependencies.

<p align="center">
  <img src=".github/demo.gif" alt="A list scrolling over a cover image that fades under the navigation bar" width="380">
</p>

## Install

In Xcode, **File ▸ Add Package Dependencies…** and paste:

```
https://github.com/A-bv/TableViewControllerCoverKit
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
        barBackgroundColor = .systemBackground        // color the bar fades to past the cover
        barContentStyle = .automatic                  // keep the bar readable over the cover; .light or .dark to force it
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

If you override `viewWillAppear`, `viewWillDisappear`, `viewDidLayoutSubviews`, `scrollViewDidScroll`, or `traitCollectionDidChange`, call `super`, since the effects run inside them.

The fade targets the standard-height bar, so large titles (`prefersLargeTitles`) aren't supported.

A screen you present over the cover with `.overFullScreen` keeps the cover's light status bar unless you set its `modalPresentationCapturesStatusBarAppearance = true`.

## Behavior

- **Before any scrolling or search, the bar's title, buttons and clock stay readable over the cover,** dark on a light photo or light on a dark one. In dark mode they are light by default, over a shade when the photo needs it.
- **Large covers never stall scrolling.**
- **The cover's edges are gently darkened** with a vignette, so the first rows are easier to read over bright artwork.
- **Rotation keeps the cover sharp**, re-rendering it for the new size (covered by a test). The same size-change path handles non-fullscreen scenes like split view and sheets, which the tests don't exercise.
- **The navigation bar is left clean,** so the cover's color never bleeds into the next screen.

## Accessibility

**Grade: 2/3.** Every WCAG 2.1 AA criterion reviewed on December 27, 2026, two still open.

**To reach 3/3:** keep the bar readable while the list scrolls or a search is open, keep the highlighted rows readable over a dark cover, let a keyboard reach the back button, then listen to it with VoiceOver.

## Architecture

The library is one public table view controller, with a small `BarContentStyle` enum for the bar's content: it has no app, no storage and no networking. The class works at these moments:

- **Setting a cover** keeps the new image, and installs it once the view is loaded.
  - e.g. `setCoverImage(_:)`.
- **Appearing** saves the navigation bar's tint and style (the color of its buttons and the status-bar clock), then styles the bar if a cover is set.
  - e.g. `viewWillAppear`.
- **Each layout** sizes and installs the cover, sets the list's top inset so the cover shows above the rows, and scrolls the list to its top the first time.
  - e.g. `viewDidLayoutSubviews`.
- **Each scroll** fades the bar from clear to solid, and stretches the cover when the list is pulled past its top.
  - e.g. `scrollViewDidScroll`.
- **Disappearing** restores the tint and style.
  - e.g. `viewWillDisappear`.

Design choices:

- **Cover:** the cover is in the table's `backgroundView`, so it stays fixed behind the rows.
- **Stretch:** the cover's height grows by the distance the list is pulled.
- **Rendering:** the cover's resize and its Core Image vignette run off the main thread.
- **Latest render:** a render that finishes after a newer one has started is dropped.
  - e.g. a fast rotation, a replaced cover.
- **Bar fade:** the bar's background fades in over a short scroll distance. The class sets it with a `UINavigationBarAppearance` on its own screen's navigation item, so no other screen's bar changes. The title and the bar's buttons stay opaque and switch color halfway through the fade.
- **Readable bar:** `.automatic` samples the strip of cover behind the bar and picks dark content on a light photo, or white content over the least shade the photo needs. In dark mode it always picks white, because iOS 26 can keep the buttons white over a light photo.
- **Shared bar:** the tint and style belong to the bar that every screen shares, so the class saves them on the way in, restores them on the way out, and leaves them alone when its screen is not visible.
  - e.g. a scroll that ends after the screen has left does not change the tint.
- **App extensions:** the status-bar height comes from the view's window scene, not from `UIApplication.shared`, so the code compiles in an app extension.
- **Concurrency (Swift 6):** the code passes Swift 6's strict concurrency checks.

## Tests

```sh
xcodebuild test -scheme TableViewControllerCoverKit -destination 'platform=iOS Simulator,name=iPhone 17'
```

The tests cover the layout, the bar fade, rotation and accessibility, and compare the rendered cover with a recorded picture.

## License

MIT. See [LICENSE](LICENSE).
