import ImageIO
import SwiftUI
import UIKit

/// Downloads posters and keeps them at the size they are shown. Sources send
/// images up to 2.5 MB; decoding those at full size for a row the size of a
/// thumb would use hundreds of megabytes over a scroll.
actor ImageLoader {
    static let shared = ImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 150 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    func image(at url: URL, maxPixels: Int) async -> UIImage? {
        let key = "\(maxPixels) \(url.absoluteString)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: small)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// A poster filling its frame, with the category tile until (or unless) it loads.
struct PosterImage: View {
    let event: Event
    let maxPixels: Int
    var symbolSize: CGFloat = 24

    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    event.category.tint.opacity(0.18)
                    Image(systemName: event.category.symbolName)
                        .font(.system(size: symbolSize, weight: .semibold))
                        .foregroundStyle(event.category.tint)
                }
            }
            .clipped()
            .task(id: event.imageURL) {
                image = nil
                guard let url = event.imageURL else { return }
                image = await ImageLoader.shared.image(at: url, maxPixels: maxPixels)
            }
            .accessibilityHidden(true)
    }
}
