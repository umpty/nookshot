package import AVFoundation
package import Foundation
package import NookshotCore
import Synchronization

package enum FilmProblem: Error, Equatable {
  case noFrame
  case failed
  case diskFull
}

/// A frame or a piece of sound, with the moment it belongs to.
package struct FilmSample: @unchecked Sendable {
  // SAFETY: whoever makes one hands it over complete, and nothing changes it afterwards.
  package let buffer: CMSampleBuffer

  package init(_ buffer: CMSampleBuffer) { self.buffer = buffer }

  var time: CMTime { buffer.presentationTimeStamp }
}

/// Writes a recording while it is made, so that nearly all of it is there when the program ends at any moment.
///
/// The file is a QuickTime movie in fragments. Everything up to the last fragment can be played, whatever happens then.
package final class FilmWriter: Sendable {
  package enum Sound: Sendable, CaseIterable {
    case system
    case microphone
  }

  private struct State {
    let writer: AVAssetWriter
    let video: AVAssetWriterInput
    let sounds: [Sound: SoundTrack]
    var start: CMTime?
    var frame: FilmSample?
    var last: CMTime?
    /// Whether the encoder had no time for the newest frame.
    var isBehind = false
    var isFinished = false
  }

  /// How much a crash can take away, in seconds.
  package static let fragment = 2.0
  private static let firstFragment = 0.5
  /// A screen that stands still sends no frames. One is repeated this often, so that the time goes on in the file.
  package static let rest = 1.0
  /// Frames arrive a moment after they were shown. A repeated one must not overtake them.
  private static let lateness = 0.2
  private static let bitsPerPixel = 0.09
  private static let lowestRate = 1_500_000.0
  private static let highestRate = 60_000_000.0
  private static let timescale: CMTimeScale = 600

  private let state: Mutex<State>

  package init(to file: URL, size: CGSize, options: FilmOptions, sounds: [Sound]) throws {
    let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
    writer.movieFragmentInterval = CMTime(
      seconds: Self.fragment, preferredTimescale: Self.timescale)
    writer.initialMovieFragmentInterval = CMTime(
      seconds: Self.firstFragment, preferredTimescale: Self.timescale)
    let video = AVAssetWriterInput(
      mediaType: .video, outputSettings: Self.settings(for: size, options))
    video.expectsMediaDataInRealTime = true
    writer.add(video)
    var tracks: [Sound: SoundTrack] = [:]
    for sound in sounds {
      let track = SoundTrack()
      writer.add(track.input)
      tracks[sound] = track
    }
    guard writer.startWriting() else { throw Self.problem(of: writer) }
    state = Mutex(State(writer: writer, video: video, sounds: tracks))
  }

  static func settings(for size: CGSize, _ options: FilmOptions, most: Double = .infinity)
    -> [String: Any]
  {
    let pixels = Double(size.width * size.height) * Double(options.framesPerSecond)
    let share = options.codec == .hevc ? 0.6 : 1
    let compression: [String: Any] = [
      AVVideoAverageBitRateKey: Int(
        min(most, highestRate, max(lowestRate, pixels * bitsPerPixel * share))),
      AVVideoMaxKeyFrameIntervalDurationKey: 2,
      AVVideoAllowFrameReorderingKey: false,
      AVVideoExpectedSourceFrameRateKey: options.framesPerSecond,
    ]
    return [
      AVVideoCodecKey: options.codec == .hevc ? AVVideoCodecType.hevc : .h264,
      AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
      AVVideoCompressionPropertiesKey: compression,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ]
  }

  static func problem(of writer: AVAssetWriter) -> FilmProblem {
    let error = writer.error as? AVError
    let inner = error?.userInfo[NSUnderlyingErrorKey] as? NSError
    let isFull =
      error?.code == .diskFull
      || (inner?.domain == NSPOSIXErrorDomain && inner?.code == Int(ENOSPC))
    return isFull ? .diskFull : .failed
  }

  /// Adds a frame. Returns what went wrong, after which nothing more is written.
  @discardableResult
  package func add(_ frame: FilmSample) -> FilmProblem? {
    state.withLock { state in
      guard !state.isFinished else { return nil }
      if state.start == nil {
        state.writer.startSession(atSourceTime: frame.time)
        state.start = frame.time
        for track in state.sounds.values { track.start(at: frame.time) }
      }
      state.frame = frame
      return Self.append(at: frame.time, &state)
    }
  }

  package var hasFrame: Bool { state.withLock { $0.start != nil } }

  /// Adds a frame when there is none yet, for a screen that sends none by itself.
  package func addFirst(_ frame: FilmSample) {
    if !hasFrame { add(frame) }
  }

  /// Writes the newest frame, a little later when its time is taken.
  private static func append(at time: CMTime, _ state: inout State) -> FilmProblem? {
    guard let frame = state.frame else { return nil }
    let step = CMTime(value: 1, timescale: timescale)
    let time = state.last.map { max(time, $0 + step) } ?? time
    state.isBehind = true
    if state.video.isReadyForMoreMediaData,
      let frame = try? CMSampleBuffer(
        copying: frame.buffer,
        withNewTiming: [
          CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        ]), state.video.append(frame)
    {
      state.last = time
      state.isBehind = false
    }
    return state.writer.status == .failed ? problem(of: state.writer) : nil
  }

  /// Adds sound. What was heard before the first frame is left out.
  package func add(_ sample: FilmSample, of sound: Sound) {
    state.withLock { state in
      if !state.isFinished { state.sounds[sound]?.add(sample.buffer) }
    }
  }

  /// Repeats the last frame when none came for a while. Has to be called a few times a second.
  @discardableResult
  package func rest(until now: CMTime) -> FilmProblem? {
    state.withLock { state in
      guard !state.isFinished, let last = state.last ?? state.start else { return nil }
      for track in state.sounds.values { track.fill(until: now) }
      let time = now - CMTime(seconds: Self.lateness, preferredTimescale: Self.timescale)
      guard state.isBehind || time.seconds - last.seconds >= Self.rest else { return nil }
      return Self.append(at: time, &state)
    }
  }

  /// Seconds since the first frame.
  package func duration(at time: CMTime) -> Double {
    state.withLock { state in state.start.map { max(0, time.seconds - $0.seconds) } ?? 0 }
  }

  /// Completes the file. `time` is when the recording was stopped.
  package func finish(at time: CMTime) async throws(FilmProblem) {
    let ending = state.withLock { state -> (writer: AVAssetWriter, isEmpty: Bool)? in
      guard !state.isFinished else { return nil }
      state.isFinished = true
      guard state.writer.status == .writing, state.last != nil else { return (state.writer, true) }
      _ = Self.append(at: time, &state)
      state.writer.endSession(atSourceTime: max(time, state.last ?? time))
      return (state.writer, false)
    }
    guard let ending else { return }
    if ending.writer.status == .failed { throw Self.problem(of: ending.writer) }
    if ending.isEmpty {
      ending.writer.cancelWriting()
      throw .noFrame
    }
    await ending.writer.finishWriting()
    if ending.writer.status != .completed { throw Self.problem(of: ending.writer) }
  }
}
