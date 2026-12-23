import AVFoundation
import CoreGraphics
import Vision

/// A click on something the app gave no name, as in the pages of Chromium browsers.
public struct UnnamedClick: Sendable, Equatable {
    /// Such as `button`, if the app said at least that much.
    public let kind: String?
    public let app: String
    public let window: String?

    public init(kind: String?, app: String, window: String?) {
        self.kind = kind
        self.app = app
        self.window = window
    }

    public func described(by text: ClickText?) -> String {
        let place = switch (text, kind) {
        case (.on(let words), let kind?): "\"\(words)\" \(kind)"
        case (.on(let words), nil): "\"\(words)\""
        case (.near(let words), let kind?): "a \(kind) near \"\(words)\""
        case (.near(let words), nil): "near \"\(words)\""
        case (nil, let kind?): "a \(kind)"
        case (nil, nil): "somewhere"
        }
        return "\(place) in \(app)" + (window.map { ", window \"\($0)\"" } ?? "")
    }
}

/// What the picture says where the user clicked. It is read on this Mac after the recording, so it
/// changes nothing about the app being shown.
public enum ClickText: Sendable, Equatable {
    case on(String), near(String)

    /// In points: how much around a click is read, and how far from it words still help.
    static let around = CGSize(width: 600, height: 200)
    static let reach = 80.0

    /// `point` is in pixels of the video, which has `scale` of them in a point.
    @concurrent public static func read(_ video: URL, at time: Double, point: CGPoint, scale: Double) async throws -> ClickText? {
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        // Just before the click, which may close or change what was clicked.
        let frame = try await frames.image(at: CMTime(seconds: max(0, time - 0.03), preferredTimescale: 600)).image
        return try await read(frame, point: point, scale: scale)
    }

    static func read(_ frame: CGImage, point: CGPoint, scale: Double) async throws -> ClickText? {
        let area = CGRect(x: point.x - around.width * scale / 2, y: point.y - around.height * scale / 2,
                          width: around.width * scale, height: around.height * scale)
            .intersection(CGRect(x: 0, y: 0, width: frame.width, height: frame.height)).integral
        // Small text needs the two pixels a point that only Retina displays have.
        let size = CGSize(width: area.width * 2 / scale, height: area.height * 2 / scale)
        guard !area.isEmpty, let part = frame.cropping(to: area),
              let canvas = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(part, in: CGRect(origin: .zero, size: size))
        guard let image = canvas.makeImage() else { return nil }
        var request = RecognizeTextRequest()
        // The accurate level can take a minute the first time an app uses it.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        let points = CGSize(width: area.width / scale, height: area.height / scale)
        let lines = try await request.perform(on: image).compactMap { line in
            line.topCandidates(1).first.map { ($0.string, line.boundingBox.toImageCoordinates(points, origin: .upperLeft)) }
        }
        return pick(lines, at: CGPoint(x: (point.x - area.minX) / scale, y: (point.y - area.minY) / scale))
    }

    /// The line under the click, or else the closest one. All in points, from the top left.
    static func pick(_ lines: [(text: String, box: CGRect)], at point: CGPoint) -> ClickText? {
        let close = lines.compactMap { line -> (text: String, distance: Double)? in
            guard line.text.count(where: { $0.isLetter || $0.isNumber }) > 1 else { return nil }
            let x = max(line.box.minX - point.x, 0, point.x - line.box.maxX)
            let y = max(line.box.minY - point.y, 0, point.y - line.box.maxY)
            let distance = Double(hypot(x, y))
            return distance <= reach ? (line.text.shortened(), distance) : nil
        }
        guard let best = close.min(by: { $0.distance < $1.distance }) else { return nil }
        return best.distance <= 4 ? .on(best.text) : .near(best.text)
    }
}

extension String {
    /// One line that is short enough for a name.
    public func shortened(to length: Int = 60) -> String {
        let line = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > length ? line.prefix(length - 1) + "…" : line
    }
}
