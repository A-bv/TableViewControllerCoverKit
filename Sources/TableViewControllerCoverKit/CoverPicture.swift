import UIKit

/// Prepares the picture shown as the cover: sized for the screen, with slightly darker edges. Free of
/// controller state, so the controller can run it off the main thread.
enum CoverPicture {

    private static let vignetteIntensity = 0.12
    // Fraction of the image diagonal at which edge-darkening begins; scales with the cover size.
    private static let vignetteRadius = 0.35

    static func vignetted(_ image: UIImage) -> UIImage {
        guard let input = CIImage(image: image), let filter = CIFilter(name: "CIVignetteEffect") else { return image }
        let extent = input.extent
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
        filter.setValue(vignetteIntensity, forKey: "inputIntensity")
        filter.setValue(vignetteRadius * hypot(extent.width, extent.height), forKey: "inputRadius")
        // A fresh CIContext per render is fine here: vignetting runs only when the cover is set or
        // resized, not per frame, so caching one (and sharing it across threads) buys nothing.
        let context = CIContext()
        guard let output = filter.outputImage,
            let cg = context.createCGImage(output, from: input.extent)
        else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    static func resizedToDisplay(_ image: UIImage, to size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let scaled = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let origin = CGPoint(x: (size.width - scaled.width) / 2, y: (size.height - scaled.height) / 2)
            image.draw(in: CGRect(origin: origin, size: scaled))
        }
    }
}
