//
//  RetryingAsyncImage.swift
//  Swiftify
//
//  An image that asks again when the network comes back, and a few times after it failed.
//

import AppKit
import ImageIO
import SwiftUI

/// A network image, loaded again when the network returns if it has not arrived, and a few
/// times after a failure the network never noticed.
///
/// `AsyncImage` loads its url once for as long as the view keeps its identity. Artwork asked
/// for while the network was down stayed a spinner, its request waiting on a connection that
/// had gone, or a placeholder once it failed, until the view happened to be rebuilt: an album's
/// Try again brought back its tracks, and its cover went on spinning. So every artwork in the
/// app goes through this, which gives the load a new identity on each of `NetworkMonitor`'s
/// returns. An image that has arrived keeps it, so a return does not make the artwork on
/// screen flash.
///
/// **A failure while the network stays up**, a CDN's 5xx or a captive portal, counts no return.
/// So a failed image is also asked for again after `retryPauses`, and then left, until the
/// network returns or its url changes: one the CDN answers 404 for would fail every time.
///
/// `displayPoints` downsamples the decoded image to the size SwiftUI draws it at. On macOS an
/// `NSImage`-backed SwiftUI `Image` ignores `.interpolation(.high)`, so a 300 px cover drawn at
/// 24 pt comes out nearest-neighbour sampled. ImageIO makes the small bitmap instead; at the
/// view's point size SwiftUI has nothing to scale.
struct RetryingAsyncImage<Content: View>: View {
    let url: URL
    /// The side of the square the image is drawn in, in points. Nil keeps the source image.
    var displayPoints: CGFloat?
    @ViewBuilder let content: (AsyncImagePhase) -> Content

    /// The pauses before a failed image is asked for again, one per retry.
    static var retryPauses: [Duration] {
        [.seconds(5), .seconds(30), .seconds(180)]
    }

    private enum Status {
        case loading, loaded, failed
    }

    @Environment(\.displayScale) private var displayScale
    @State private var phase: AsyncImagePhase = .empty
    @State private var status = Status.loading
    /// The retries after a failure so far, for this url since the network last returned.
    @State private var retries = 0
    /// Changed to start a new load: on a network return, a timed retry, or a new url.
    @State private var attempt = 0

    var body: some View {
        content(phase)
            // Follows the phase, a new url's included, which starts over empty. A failure
            // with no network at all waits for its return.
            .onChange(of: Self.status(of: phase), initial: true) { _, now in
                status = now
            }
            .task(id: "\(url)-\(attempt)") {
                await load()
            }
            .retryingWhenNetworkReturns(if: status != .loaded) {
                retries = 0
                attempt += 1
            }
            .task(id: status) {
                guard status == .failed, retries < Self.retryPauses.count else { return }
                // Cancelled when a return or a new url starts the image over, or the view goes.
                do {
                    try await Task.sleep(for: Self.retryPauses[retries])
                } catch {
                    return
                }
                retries += 1
                attempt += 1
            }
            .onChange(of: url) { retries = 0 }
    }

    private func load() async {
        phase = .empty
        do {
            debugLog("RetryingAsyncImage", "[GET] \(url.absoluteString) (displayScale \(displayScale), screen \(NSScreen.main?.backingScaleFactor ?? 0))")
            let session = await ProxySession.currentSession()
            let (data, _) = try await session.data(from: url)
            try Task.checkCancellation()
            guard let image = Self.image(from: data, at: displayPoints, scale: displayScale) else {
                throw URLError(.cannotDecodeContentData)
            }
            phase = .success(image)
        } catch {
            if !Task.isCancelled {
                phase = .failure(error)
            }
        }
    }

    /// ImageIO's thumbnail is the high-quality downsample SwiftUI does not do for an NSImage.
    /// Its point size keeps the aspect ratio and matches the pixels at the view's scale, so the
    /// frame does not scale the bitmap again.
    private static func image(from data: Data, at points: CGFloat?, scale: CGFloat) -> Image? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        guard let points else {
            guard let image = NSImage(data: data) else { return nil }
            return Image(nsImage: image)
        }

        let maxPixels = max(1, Int(ceil(points * scale)))
        var debugPixels = 0
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        if max(width, height) <= maxPixels {
            guard let image = NSImage(data: data) else { return nil }
            return Image(nsImage: image)
        }

        debugPixels = max(width, height)

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = NSImage(
            cgImage: thumbnail,
            size: NSSize(
                width: CGFloat(thumbnail.width) / scale,
                height: CGFloat(thumbnail.height) / scale,
            ),
        )
        debugLog("RetryingAsyncImage", "thumbnail \(debugPixels)px → \(thumbnail.width)px for \(points) pt @\(scale)x (\(maxPixels)px)")
        return Image(nsImage: image)
    }

    /// An image with no network at all counts as loading: the network's return asks again.
    private static func status(of phase: AsyncImagePhase) -> Status {
        if phase.image != nil {
            return .loaded
        }
        guard let error = phase.error, (error as? URLError)?.code != .notConnectedToInternet else {
            return .loading
        }
        return .failed
    }
}
