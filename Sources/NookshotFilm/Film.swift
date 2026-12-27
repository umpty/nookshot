package import AVFoundation
package import CoreGraphics
package import Foundation
package import NookshotCore

/// A recording that can be played, also one that was never completed.
package struct Film: Sendable {
  package let asset: AVURLAsset
  package let size: CGSize
  package let duration: Double
  package let codec: FilmCodec
  let framesPerSecond: Int

  package init(_ file: URL) async throws(FilmProblem) {
    asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    do {
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        throw FilmProblem.noFrame
      }
      let (size, formats, rate, range) = try await track.load(
        .naturalSize, .formatDescriptions, .nominalFrameRate, .timeRange)
      self.size = size
      duration = range.end.seconds
      codec = formats.first?.mediaSubType == .hevc ? .hevc : .h264
      framesPerSecond = max(30, Int(rate.rounded(.up)))
    } catch {
      throw error as? FilmProblem ?? .failed
    }
    guard duration > 0 else { throw .noFrame }
  }

  /// Pictures at `times`, not larger than `size` in pixels.
  func pictures(at times: [Double], fitting size: CGSize) async -> [CGImage] {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.maximumSize = size
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    var pictures: [CGImage] = []
    for await result in generator.images(
      for: times.map { CMTime(seconds: $0, preferredTimescale: 600) })
    {
      // On macOS 27 it fails when a frame is wanted a second time in a row.
      if let picture = (try? result.image) ?? pictures.last { pictures.append(picture) }
    }
    return pictures
  }

  /// `count` pictures from everywhere in the film.
  package func strip(_ count: Int, fitting size: CGSize) async -> [CGImage] {
    let step = duration / Double(max(1, count))
    let times = (0..<count).map { (Double($0) + 0.5) * step }
    return await pictures(at: times, fitting: size)
  }

  /// The frame that is shown at `time`.
  package func picture(at time: Double, fitting size: CGSize = .zero) async throws(FilmProblem)
    -> CGImage
  {
    guard let picture = await pictures(at: [min(time, duration)], fitting: size).first else {
      throw .noFrame
    }
    return picture
  }
}
