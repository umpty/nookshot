import AVFoundation

/// Writes sound of any kind as one unbroken track. A pause is silence, because a file only goes on when every track does.
final class SoundTrack {
  static let rate = 48_000.0
  private static let channels: AVAudioChannelCount = 2
  private static let bytesPerFrame = 8
  /// Clocks drift. Up to this, one piece simply follows the other, in seconds.
  private static let tolerance = 0.02
  /// Sound that did not come for this long will not come any more.
  private static let patience = 1.0

  let input: AVAssetWriterInput
  private var end: CMTime?
  private var converter: AVAudioConverter?

  init() {
    input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.settings)
    input.expectsMediaDataInRealTime = true
  }

  static var settings: [String: Any] {
    [
      AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
      AVNumberOfChannelsKey: Int(channels), AVEncoderBitRateKey: 160_000,
    ]
  }

  private static var description: AudioStreamBasicDescription {
    AudioStreamBasicDescription(
      mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
      mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1,
      mBytesPerFrame: UInt32(bytesPerFrame), mChannelsPerFrame: channels, mBitsPerChannel: 32,
      mReserved: 0)
  }

  func start(at time: CMTime) {
    end = CMTimeConvertScale(time, timescale: CMTimeScale(Self.rate), method: .default)
  }

  func add(_ sample: CMSampleBuffer) {
    guard let end, input.isReadyForMoreMediaData else { return }
    let distance = sample.presentationTimeStamp.seconds - end.seconds
    guard distance > -Self.tolerance, let sound = convert(sample) else { return }
    if distance > Self.tolerance { addSilence(distance) }
    append(sound)
  }

  /// Makes up for sound that did not come.
  func fill(until time: CMTime) {
    guard let end, input.isReadyForMoreMediaData else { return }
    let missing = time.seconds - end.seconds
    if missing > Self.patience { addSilence(missing - Self.patience / 2) }
  }

  private func addSilence(_ seconds: Double) {
    let count = Int(seconds * Self.rate)
    guard count > 0,
      let block = try? CMBlockBuffer(length: count * Self.bytesPerFrame),
      (try? block.fillDataBytes(with: 0)) != nil
    else { return }
    append(block)
  }

  private func append(_ block: CMBlockBuffer) {
    guard let end,
      let format = try? CMAudioFormatDescription(audioStreamBasicDescription: Self.description),
      let sample = try? CMSampleBuffer(
        dataBuffer: block, formatDescription: format,
        numSamples: block.dataLength / Self.bytesPerFrame, presentationTimeStamp: end,
        packetDescriptions: []),
      input.append(sample)
    else { return }
    self.end = end + sample.duration
  }

  private func convert(_ sample: CMSampleBuffer) -> CMBlockBuffer? {
    guard let description = sample.formatDescription else { return nil }
    let format = AVAudioFormat(cmAudioFormatDescription: description)
    if converter?.inputFormat != format {
      // SAFETY: the description lives as long as the call.
      var wanted = Self.description
      converter = unsafe AVAudioFormat(streamDescription: &wanted).flatMap {
        AVAudioConverter(from: format, to: $0)
      }
    }
    let count = AVAudioFrameCount(sample.numSamples)
    guard let converter, count > 0,
      let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
      let result = AVAudioPCMBuffer(
        pcmFormat: converter.outputFormat,
        frameCapacity: AVAudioFrameCount(Double(count) * Self.rate / format.sampleRate) + 64)
    else { return nil }
    source.frameLength = count
    // SAFETY: the list belongs to the buffer above, which has room for all samples.
    guard
      (try? unsafe sample.copyPCMData(
        fromRange: 0..<Int(count), into: source.mutableAudioBufferList)) != nil
    else { return nil }
    var isUsed = false
    // SAFETY: the converter calls back before it returns, with a pointer to its own answer.
    unsafe converter.convert(to: result, error: nil) { _, status in
      unsafe status.pointee = isUsed ? .noDataNow : .haveData
      defer { isUsed = true }
      return isUsed ? nil : source
    }
    guard result.frameLength > 0, let data = unsafe result.floatChannelData?[0] else { return nil }
    let bytes = Int(result.frameLength) * Self.bytesPerFrame
    // SAFETY: interleaved samples lie in one piece of this length.
    let raw = unsafe UnsafeRawBufferPointer(start: data, count: bytes)
    guard let block = try? CMBlockBuffer(length: bytes),
      (try? unsafe block.replaceDataBytes(with: raw)) != nil
    else { return nil }
    return block
  }
}
