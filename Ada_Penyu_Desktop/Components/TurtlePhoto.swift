import AppKit
import CoreGraphics
import ImageIO
import SwiftUI

private struct TurtlePhotoLoaderKey: EnvironmentKey {
    static let defaultValue: @MainActor (String?) async -> NSImage? = { _ in nil }
}

extension EnvironmentValues {
    var turtlePhotoLoader: @MainActor (String?) async -> NSImage? {
        get { self[TurtlePhotoLoaderKey.self] }
        set { self[TurtlePhotoLoaderKey.self] = newValue }
    }
}

/// Thread-safe Retina thumbnail cache and off-main-actor ImageIO downsampler.
final class TurtleThumbnailCache: @unchecked Sendable {
    static let shared = TurtleThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    static func pixelBucket(for pointSize: CGFloat) -> Int {
        max(96, Int(ceil(max(1, pointSize) * 2.0)))
    }

    private static func key(path: String, pixelBucket: Int) -> NSString {
        "\(path)|\(pixelBucket)" as NSString
    }

    func cached(path: String, pointSize: CGFloat) -> NSImage? {
        guard !path.isEmpty else { return nil }
        return cache.object(forKey: Self.key(path: path, pixelBucket: Self.pixelBucket(for: pointSize)))
    }

    func cached(paths: [String], pointSize: CGFloat) -> NSImage? {
        let bucket = Self.pixelBucket(for: pointSize)
        for path in paths where !path.isEmpty {
            if let hit = cache.object(forKey: Self.key(path: path, pixelBucket: bucket)) {
                return hit
            }
        }
        return nil
    }

    func store(_ image: NSImage, path: String, pointSize: CGFloat) {
        guard !path.isEmpty else { return }
        cache.setObject(image, forKey: Self.key(path: path, pixelBucket: Self.pixelBucket(for: pointSize)))
    }

    nonisolated static func downsample(data: Data, maxPixelSize: Int) -> NSImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        return downsample(source: source, maxPixelSize: maxPixelSize)
    }

    nonisolated static func downsample(url: URL, maxPixelSize: Int) -> NSImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        return downsample(source: source, maxPixelSize: maxPixelSize)
    }

    private nonisolated static func downsample(source: CGImageSource, maxPixelSize: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(96, maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    nonisolated static func downsample(image: NSImage, maxPixelSize: Int) -> NSImage {
        let targetMax = max(96, maxPixelSize)
        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return image
        }
        let maxDim = max(cg.width, cg.height)
        guard maxDim > targetMax else {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        let scale = CGFloat(targetMax) / CGFloat(maxDim)
        let targetWidth = max(1, Int((CGFloat(cg.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(cg.height) * scale).rounded()))
        let colorSpace = cg.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Host.rawValue
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) ?? CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        context.interpolationQuality = CGInterpolationQuality.medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let scaled = context.makeImage() else {
            return image
        }
        return NSImage(cgImage: scaled, size: NSSize(width: scaled.width, height: scaled.height))
    }
}

/// Uses the shared authenticated transport and Retina thumbnail cache supplied by the app shell.
struct TurtlePhoto: View {
    let paths: [String]
    let size: CGFloat
    @Environment(\.turtlePhotoLoader) private var loadPhoto
    @State private var image: NSImage?

    private var taskKey: String {
        "\(paths.joined(separator: "|"))#\(TurtleThumbnailCache.pixelBucket(for: size))"
    }

    var body: some View {
        let cachedSync = TurtleThumbnailCache.shared.cached(paths: paths, pointSize: size)
        let displayed = cachedSync ?? image

        Group {
            if let displayed {
                Image(nsImage: displayed).resizable().scaledToFill()
            } else {
                PlaceholderImage(size: size)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(displayed == nil ? "Photo unavailable" : "Turtle identity photo")
        .task(id: taskKey) {
            if let hit = TurtleThumbnailCache.shared.cached(paths: paths, pointSize: size) {
                if image !== hit {
                    image = hit
                }
                return
            }
            if image != nil {
                image = nil
            }
            let targetMax = TurtleThumbnailCache.pixelBucket(for: size)
            for path in paths where !path.isEmpty {
                let loaded = await loadPhoto(path)
                guard !Task.isCancelled else { return }
                if let loaded {
                    let downsampled: NSImage
                    if !loaded.representations.isEmpty {
                        downsampled = await Task.detached(priority: .userInitiated) {
                            TurtleThumbnailCache.downsample(image: loaded, maxPixelSize: targetMax)
                        }.value
                    } else {
                        downsampled = loaded
                    }
                    guard !Task.isCancelled else { return }
                    if !downsampled.representations.isEmpty {
                        TurtleThumbnailCache.shared.store(downsampled, path: path, pointSize: size)
                    }
                    image = downsampled
                    return
                }
            }
        }
    }
}

extension Turtle {
    var identityPhotoPaths: [String] { [leftPhotoURL, rightPhotoURL].compactMap { $0 }.filter { !$0.isEmpty } }
}
