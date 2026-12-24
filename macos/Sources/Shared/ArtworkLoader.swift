import Foundation
import ImageIO
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// Memory-cached, off-main artwork decompression. Rows reuse already-decoded
/// thumbnails instead of re-downloading and decoding the original every time
/// they scroll back on screen.
@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    private let cache = NSCache<NSString, PlatformImage>()
    private var tasks: [String: Task<PlatformImage?, Never>] = [:]
    private let session: URLSession
    private let urlCache: URLCache

    private init() {
        cache.totalCostLimit = 64 * 1024 * 1024

        let diskCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 100 * 1024 * 1024,
            directory: nil
        )
        urlCache = diskCache

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = diskCache
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration)
    }

    private func key(for url: URL, maxPixelSize: Int) -> String {
        "\(url.absoluteString)|\(maxPixelSize)"
    }

    func cachedImage(for url: URL, maxPixelSize: Int) -> PlatformImage? {
        cache.object(forKey: key(for: url, maxPixelSize: maxPixelSize) as NSString)
    }

    func image(for url: URL, maxPixelSize: Int) async -> PlatformImage? {
        let key = key(for: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        if let existing = tasks[key] {
            return await existing.value
        }

        let session = self.session
        let task = Task<PlatformImage?, Never> {
            if url.isFileURL {
                guard let data = try? Data(contentsOf: url), !Task.isCancelled else { return nil }
                return await Self.downsample(data, maxPixelSize: maxPixelSize)
            }
            guard let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !Task.isCancelled else { return nil }
            return await Self.downsample(data, maxPixelSize: maxPixelSize)
        }
        tasks[key] = task

        let image = await task.value
        tasks[key] = nil
        if let image {
            let cost = Self.cost(of: image)
            cache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    private nonisolated static func cost(of image: PlatformImage) -> Int {
        #if canImport(UIKit)
        return image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        #else
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return 0
        }
        return cgImage.bytesPerRow * cgImage.height
        #endif
    }

    func clear() {
        cache.removeAllObjects()
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        urlCache.removeAllCachedResponses()
    }

    /// Downsamples while decoding instead of inflating the full server image
    /// and resizing it on the main thread.
    nonisolated private static func downsample(_ data: Data, maxPixelSize: Int) async -> PlatformImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return nil
        }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            return nil
        }
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage)
        #else
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
        #endif
    }
}
