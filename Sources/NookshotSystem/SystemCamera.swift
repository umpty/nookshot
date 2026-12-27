import AVFoundation
package import CoreMedia
package import Foundation
import NookshotCore
package import NookshotFilm
package import NookshotInterface
import ScreenCaptureKit

/// Records the real screen, and what is heard.
@MainActor
package final class SystemCamera: FilmCamera {
  private var stream: SCStream?
  private var receiver: Receiver?
  private var awake: (any NSObjectProtocol)?

  package init() {}

  package var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

  package var isMicrophoneAllowed: Bool? {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: true
    case .notDetermined: nil
    default: false
    }
  }

  package func askForMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

  package func freeSpace(at file: URL) -> Int64 {
    // The folder may not be there yet.
    var place = file
    while !FileManager.default.fileExists(atPath: place.path(percentEncoded: false)),
      place.pathComponents.count > 1
    { place.deleteLastPathComponent() }
    let values = try? place.resourceValues(
      forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
    guard let values else { return .max }
    // The second includes what the system would clear away, but is missing on some volumes.
    return max(
      Int64(values.volumeAvailableCapacity ?? 0),
      values.volumeAvailableCapacityForImportantUsage ?? 0)
  }

  package func start(
    _ order: FilmOrder, into writer: FilmWriter, ended: @escaping @Sendable (FilmProblem?) -> Void
  ) async throws {
    do { try await record(order, into: writer, ended: ended) } catch {
      throw ScreenProblem(system: error)
    }
  }

  private func record(
    _ order: FilmOrder, into writer: FilmWriter, ended: @escaping @Sendable (FilmProblem?) -> Void
  ) async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let configuration = Self.configuration(order.options, size: order.size)
    let filter: SCContentFilter
    switch order.source {
    case .display(let id, let part):
      guard let display = content.displays.first(where: { $0.displayID == id }) else {
        throw ScreenProblem.displayGone
      }
      // Leaves out every panel of ours, also one that is shown later. Its ordinary windows belong to the picture.
      let own = content.applications.filter { $0.processID == getpid() }
      let ordinary = content.windows.filter {
        $0.owningApplication?.processID == getpid() && $0.windowLayer == 0
      }
      filter = SCContentFilter(
        display: display, excludingApplications: own, exceptingWindows: ordinary)
      filter.includeMenuBar = true
      configuration.sourceRect = part
    case .window(let id):
      guard let window = content.windows.first(where: { $0.windowID == id }) else {
        throw ScreenProblem.windowGone
      }
      filter = SCContentFilter(desktopIndependentWindow: window)
      configuration.ignoreShadowsSingleWindow = true
    }
    let receiver = Receiver(writer: writer, ended: ended)
    let stream = SCStream(filter: filter, configuration: configuration, delegate: receiver)
    try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.queue)
    if order.options.hasSystemSound {
      try stream.addStreamOutput(receiver, type: .audio, sampleHandlerQueue: receiver.queue)
    }
    if order.options.hasMicrophone {
      try stream.addStreamOutput(receiver, type: .microphone, sampleHandlerQueue: receiver.queue)
    }
    try await stream.startCapture()
    self.stream = stream
    self.receiver = receiver
    awake = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording")
    // Where nothing moves, the system may never send a frame. Then the recording starts with a picture.
    if !writer.hasFrame,
      let sample = try? await SCScreenshotManager.captureSampleBuffer(
        contentFilter: filter, configuration: configuration)
    {
      writer.addFirst(FilmSample(sample))
    }
  }

  private static func configuration(_ options: FilmOptions, size: CGSize) -> SCStreamConfiguration {
    let configuration = SCStreamConfiguration()
    configuration.width = Int(size.width)
    configuration.height = Int(size.height)
    configuration.pixelFormat = kCVPixelFormatType_32BGRA
    // SAFETY: the name is a constant of the system, which never goes away.
    unsafe configuration.colorSpaceName = CGColorSpace.sRGB
    configuration.captureResolution = .best
    configuration.minimumFrameInterval = CMTime(
      value: 1, timescale: CMTimeScale(options.framesPerSecond))
    configuration.queueDepth = 8
    configuration.showsCursor = options.pointer
    configuration.showMouseClicks = options.clicks
    configuration.capturesAudio = options.hasSystemSound
    configuration.excludesCurrentProcessAudio = true
    configuration.sampleRate = 48_000
    configuration.channelCount = 2
    configuration.captureMicrophone = options.hasMicrophone
    return configuration
  }

  package func stop() async {
    let stream = stream
    self.stream = nil
    receiver = nil
    if let awake { ProcessInfo.processInfo.endActivity(awake) }
    awake = nil
    try? await stream?.stopCapture()
  }
}

/// Hands on what the system delivers. All of it arrives on one queue.
private final class Receiver: NSObject, SCStreamOutput, SCStreamDelegate {
  let queue = DispatchQueue(label: "io.github.umpty.nookshot.recording", qos: .userInitiated)
  private let writer: FilmWriter
  private let ended: @Sendable (FilmProblem?) -> Void

  init(writer: FilmWriter, ended: @escaping @Sendable (FilmProblem?) -> Void) {
    self.writer = writer
    self.ended = ended
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard sample.isValid else { return }
    switch type {
    case .screen:
      if sample.hasPicture, let problem = writer.add(FilmSample(sample)) { ended(problem) }
    case .audio: writer.add(FilmSample(sample), of: .system)
    case .microphone: writer.add(FilmSample(sample), of: .microphone)
    @unknown default: break
    }
  }

  func stream(_ stream: SCStream, didStopWithError error: any Error) {
    ended((error as? SCStreamError)?.code == .userStopped ? nil : .failed)
  }
}

extension CMSampleBuffer {
  /// Whether it holds a picture. While nothing moves on the screen, there are samples without one. The first of a
  /// stream has a status of its own, and is the only one of a display where nothing moves.
  fileprivate var hasPicture: Bool {
    let attachments =
      CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false)
      as? [[SCStreamFrameInfo: Any]]
    let status = attachments?.first?[.status] as? Int
    let isNew =
      status == SCFrameStatus.complete.rawValue || status == SCFrameStatus.started.rawValue
    return isNew && imageBuffer != nil
  }
}
