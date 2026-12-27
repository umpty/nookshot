import AVFoundation
import CoreImage
import Foundation
import NookshotFilm
import Testing

@testable import NookshotCore

/// Recordings that are made up, and never seen or heard.
enum Made {
  static let size = CGSize(width: 320, height: 200)
  /// One for each second.
  static let colors: [(red: Double, green: Double, blue: Double)] = [
    (0.8, 0.2, 0.2), (0.2, 0.7, 0.3), (0.2, 0.3, 0.8), (0.9, 0.8, 0.3),
  ]

  static func time(_ seconds: Double) -> CMTime {
    CMTime(seconds: seconds, preferredTimescale: 600)
  }

  /// A plain colour with a white square that moves with the time.
  static func frame(at seconds: Double, size: CGSize = size) throws -> FilmSample {
    let color = colors[Int(seconds) % colors.count]
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let area = CGRect(origin: .zero, size: size)
    let ground = CIImage(
      color: try #require(
        CIColor(red: color.red, green: color.green, blue: color.blue, colorSpace: space))
    ).cropped(to: area)
    let square = CIImage(color: .white).cropped(
      to: CGRect(x: (seconds * 60).rounded(), y: 20, width: 24, height: 24))
    var made: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
    // SAFETY: the pointer is only used during the call.
    unsafe CVPixelBufferCreate(
      nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, attributes as CFDictionary,
      &made)
    let buffer = try #require(made)
    CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
    CIContext(options: [.useSoftwareRenderer: true]).render(
      square.composited(over: ground), to: buffer, bounds: area, colorSpace: space)
    return FilmSample(
      try CMSampleBuffer(
        imageBuffer: buffer, formatDescription: CMVideoFormatDescription(imageBuffer: buffer),
        sampleTiming: CMSampleTimingInfo(
          duration: .invalid, presentationTimeStamp: time(seconds), decodeTimeStamp: .invalid)))
  }

  /// A tenth of a second of a tone.
  static func sound(at seconds: Double, pitch: Double, rate: Double = 48_000, channels: Int = 2)
    throws -> FilmSample
  {
    let count = Int(rate / 10)
    let values = (0..<count).flatMap { index -> [Float] in
      let value = Float(0.3 * sin(2 * .pi * pitch * (seconds + Double(index) / rate)))
      return Array(repeating: value, count: channels)
    }
    let block = try CMBlockBuffer(length: values.count * 4)
    // SAFETY: the bytes of the array are only read during the call.
    try values.withUnsafeBytes { try unsafe block.replaceDataBytes(with: $0) }
    let format = try CMAudioFormatDescription(
      audioStreamBasicDescription: AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
        mBytesPerFrame: UInt32(4 * channels), mChannelsPerFrame: UInt32(channels),
        mBitsPerChannel: 32,
        mReserved: 0))
    return FilmSample(
      try CMSampleBuffer(
        dataBuffer: block, formatDescription: format, numSamples: count,
        presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: CMTimeScale(rate)),
        packetDescriptions: []))
  }

  /// Adds `range` of a recording, at the speed the encoder takes it.
  static func add(
    _ range: Range<Double>, to writer: FilmWriter, sounds: [FilmWriter.Sound], from start: Double
  ) async throws {
    for tick in 0..<Int((range.upperBound - range.lowerBound) * 30) {
      let seconds = range.lowerBound + Double(tick) / 30
      let frame = try Self.frame(at: seconds)
      if tick % 3 == 0 {
        for sound in sounds {
          writer.add(
            try Self.sound(at: start + seconds, pitch: sound == .system ? 440 : 1200), of: sound)
        }
      }
      writer.add(
        FilmSample(
          try CMSampleBuffer(
            copying: frame.buffer,
            withNewTiming: [
              CMSampleTimingInfo(
                duration: .invalid, presentationTimeStamp: time(start + seconds),
                decodeTimeStamp: .invalid)
            ])))
      if tick % 8 == 0 { writer.rest(until: time(start + seconds)) }
      try await Task.sleep(for: .milliseconds(4))
    }
  }

  /// The colour in the upper right corner, which the square never reaches.
  static func color(of picture: CGImage) throws -> [Double] {
    let canvas = try Canvas(size: CGSize(width: 1, height: 1), opaque: true)
    canvas.context.draw(
      picture,
      in: CGRect(
        x: 8 - picture.width, y: 8 - picture.height, width: picture.width, height: picture.height))
    let pixel = try canvas.pixels()[0, 0]
    return [pixel.red, pixel.green, pixel.blue].map { Double($0) / 255 }
  }

  static func isSecond(_ second: Int, _ picture: CGImage) throws -> Bool {
    let color = colors[second]
    let seen = try Self.color(of: picture)
    return zip(seen, [color.red, color.green, color.blue]).allSatisfy { abs($0 - $1) < 0.03 }
  }
}

func withFolder(_ body: (URL) async throws -> Void) async throws {
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "nookshot-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: folder) }
  try await body(folder)
}
