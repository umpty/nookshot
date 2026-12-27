import AVFoundation
package import CoreGraphics
package import Foundation
package import NookshotCore
import VideoToolbox

/// Reading a film blocks its thread until the system has decoded something, which can need the threads that all tasks
/// share. So an export runs on threads of its own.
private final class ExportThreads: TaskExecutor {
  private let queue = DispatchQueue(
    label: "io.github.umpty.nookshot.export", qos: .userInitiated, attributes: .concurrent)

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    // SAFETY: a job is handed over once and run once, and the closure keeps this object for as long as it runs.
    queue.async { unsafe job.runSynchronously(on: self.asUnownedTaskExecutor()) }
  }
}

extension Film {
  package typealias Progress = @Sendable (Double) -> Void

  private static let threads = ExportThreads()

  /// Writes the part in `range` to `file`. Nothing outside of it is in the result.
  @concurrent
  package func export(
    _ range: FilmRange, as format: FilmFormat, gifWidth: Int, to file: URL,
    progress: Progress = { _ in }
  ) async throws {
    do {
      try await withTaskExecutorPreference(Self.threads) {
        switch format {
        case .mp4: try await exportMovie(range, to: file, progress)
        case .gif: try await exportGif(range, width: gifWidth, progress).write(to: file)
        }
      }
    } catch {
      try? FileManager.default.removeItem(at: file)
      throw error
    }
  }

  // MARK: Movie

  /// One track on its way from the recording to the result.
  private final class Lane {
    let reader: AVAssetReader
    let output: AVAssetReaderOutput
    let input: AVAssetWriterInput
    /// The first moment that is wanted. A frame that began before it is shown from there on.
    let start: CMTime
    private var early: CMSampleBuffer?
    private var next: CMSampleBuffer?
    private(set) var isDone = false
    private(set) var time: CMTime

    init(
      reader: AVAssetReader, output: AVAssetReaderOutput, input: AVAssetWriterInput, start: CMTime
    )
      throws
    {
      self.reader = reader
      self.output = output
      self.input = input
      self.start = start
      time = start
      output.alwaysCopiesSampleData = false
      reader.add(output)
      guard reader.startReading() else { throw FilmProblem.failed }
    }

    private func read() throws -> CMSampleBuffer? {
      if let next {
        self.next = nil
        return next
      }
      while let sample = output.copyNextSampleBuffer() {
        guard sample.numSamples > 0 else { continue }
        guard sample.presentationTimeStamp < start else {
          guard let first = early else { return sample }
          early = nil
          if sample.presentationTimeStamp == start { return sample }
          next = sample
          return try CMSampleBuffer(
            copying: first,
            withNewTiming: [
              .init(
                duration: .invalid, presentationTimeStamp: start, decodeTimeStamp: .invalid)
            ])
        }
        early = sample
      }
      if reader.status != .completed { throw FilmProblem.failed }
      guard let last = early else { return nil }
      early = nil
      return try CMSampleBuffer(
        copying: last,
        withNewTiming: [
          .init(
            duration: .invalid, presentationTimeStamp: start, decodeTimeStamp: .invalid)
        ])
    }

    /// Hands on as much as the writer takes now. Returns whether there was any.
    func advance() throws -> Bool {
      var moved = false
      while !isDone, input.isReadyForMoreMediaData {
        try Task.checkCancellation()
        moved = true
        guard let sample = try read() else {
          input.markAsFinished()
          isDone = true
          break
        }
        time = sample.presentationTimeStamp
        guard input.append(sample) else { throw FilmProblem.failed }
      }
      return moved
    }
  }

  private static let timescale: CMTimeScale = 600
  private static let leastRate = 300_000.0
  private static let pause = Duration.milliseconds(2)

  private func exportMovie(_ range: FilmRange, to file: URL, _ progress: Progress) async throws {
    let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true
    let start = CMTime(seconds: range.start, preferredTimescale: Self.timescale)
    let end = CMTime(seconds: range.end, preferredTimescale: Self.timescale)
    var lanes = [try await pictures(range, start: start, end: end)]
    if let sound = try await sound(start: start, end: end) { lanes.append(sound) }
    for lane in lanes { writer.add(lane.input) }
    guard writer.startWriting() else { throw FilmWriter.problem(of: writer) }
    writer.startSession(atSourceTime: start)
    do {
      while lanes.contains(where: { !$0.isDone }) {
        var moved = false
        for lane in lanes where try lane.advance() { moved = true }
        progress(min(1, max(0, (lanes[0].time.seconds - range.start) / range.length)))
        if writer.status == .failed { throw FilmProblem.failed }
        if !moved { try await Task.sleep(for: Self.pause) }
      }
    } catch {
      let problem = writer.status == .failed ? FilmWriter.problem(of: writer) : nil
      writer.cancelWriting()
      throw problem ?? error
    }
    writer.endSession(atSourceTime: end)
    await writer.finishWriting()
    guard writer.status == .completed else { throw FilmWriter.problem(of: writer) }
  }

  /// The frames as they are when all of them are wanted. Otherwise they are made again, because a frame in the middle
  /// needs those before it, and they would stay in the file.
  private func pictures(_ range: FilmRange, start: CMTime, end: CMTime) async throws -> Lane {
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw FilmProblem.noFrame
    }
    let reader = try AVAssetReader(asset: asset)
    let input: AVAssetWriterInput
    let output: AVAssetReaderTrackOutput
    if range.isWhole {
      let format = try await track.load(.formatDescriptions).first
      output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
    } else {
      let early = max(0, range.start - 2 * FilmWriter.rest)
      reader.timeRange = CMTimeRange(
        start: CMTime(seconds: early, preferredTimescale: Self.timescale), end: end)
      output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
          kCVPixelBufferPixelFormatTypeKey as String:
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
      var options = FilmOptions()
      options.codec = codec
      options.framesPerSecond = framesPerSecond
      // A part does not need more than the recording took, and a little over it for what is lost on the way.
      let rate = Double(try await track.load(.estimatedDataRate)) * 1.25
      input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: FilmWriter.settings(for: size, options, most: max(rate, Self.leastRate)))
    }
    return try Lane(reader: reader, output: output, input: input, start: start)
  }

  /// All sound in one track, because most players only play the first.
  private func sound(start: CMTime, end: CMTime) async throws -> Lane? {
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard !tracks.isEmpty else { return nil }
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: start, end: end)
    let output = AVAssetReaderAudioMixOutput(
      audioTracks: tracks,
      audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SoundTrack.rate,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
      ])
    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: SoundTrack.settings)
    return try Lane(reader: reader, output: output, input: input, start: start)
  }

  // MARK: GIF

  /// Hundredths of a second that a picture of a GIF is shown. Browsers slow down anything faster than two.
  private static let gifStep = 7
  private static let gifSamples = 16

  /// The size of a GIF that is at most `width` wide.
  package func gifSize(width: Int) -> CGSize {
    let ratio = width == 0 ? 1 : min(1, CGFloat(width) / size.width)
    return CGSize(
      width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded())
    )
  }

  private func exportGif(_ range: FilmRange, width: Int, _ progress: Progress) async throws -> Data
  {
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw FilmProblem.noFrame
    }
    let size = gifSize(width: width)
    var gif = try Gif(size: size, samples: await samples(range, size: size))
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(
      start: CMTime(
        seconds: max(0, range.start - 2 * FilmWriter.rest), preferredTimescale: Self.timescale),
      end: CMTime(seconds: range.end, preferredTimescale: Self.timescale))
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw FilmProblem.failed }

    let step = Double(Self.gifStep) / 100
    let count = max(1, Int((range.length / step).rounded(.up)))
    var shown: CVPixelBuffer?
    var ticks = 0
    /// Adds the frame that is shown for all steps before `time`.
    func add(until time: Double) throws {
      let next = min(count, Int(((time - range.start) / step).rounded(.up)))
      guard let shown, next > ticks else { return }
      try gif.add(Self.picture(of: shown), time: (next - ticks) * Self.gifStep)
      ticks = next
      progress(Double(ticks) / Double(count))
    }
    while let sample = output.copyNextSampleBuffer() {
      try Task.checkCancellation()
      guard let frame = sample.imageBuffer else { continue }
      try add(until: sample.presentationTimeStamp.seconds)
      shown = frame
    }
    guard reader.status == .completed, shown != nil else { throw FilmProblem.failed }
    try add(until: range.end)
    return gif.finish()
  }

  private func samples(_ range: FilmRange, size: CGSize) async throws -> [CGImage] {
    let step = range.length / Double(Self.gifSamples)
    let times = (0..<Self.gifSamples).map { range.start + (Double($0) + 0.5) * step }
    let samples = await pictures(at: times, fitting: size)
    try Task.checkCancellation()
    return samples
  }

  private static func picture(of frame: CVPixelBuffer) throws -> CGImage {
    var picture: CGImage?
    // SAFETY: the pointer is only used during the call.
    unsafe VTCreateCGImageFromCVPixelBuffer(frame, options: nil, imageOut: &picture)
    guard let picture else { throw FilmProblem.failed }
    return picture
  }
}
