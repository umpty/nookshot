import AVFoundation
import Foundation
import ImageIO
import NookshotCore
import NookshotFilm
import Testing

@Suite struct FilmTests {
  /// Three seconds, one in each colour.
  private func film(
    in folder: URL, codec: FilmCodec = .h264, sounds: [FilmWriter.Sound] = [],
    heard: [FilmWriter.Sound]? = nil
  ) async throws -> Film {
    let file = folder.appending(path: "recording.mov")
    var options = FilmOptions()
    options.codec = codec
    let writer = try FilmWriter(to: file, size: Made.size, options: options, sounds: sounds)
    try await Made.add(0..<3, to: writer, sounds: heard ?? sounds, from: 5000)
    try await writer.finish(at: Made.time(5003))
    return try await Film(file)
  }

  private func soundTracks(_ film: Film) async throws -> Int {
    try await film.asset.loadTracks(withMediaType: .audio).count
  }

  @Test(arguments: FilmCodec.allCases)
  func movieIsWhatWasRecorded(codec: FilmCodec) async throws {
    try await withFolder { folder in
      let film = try await film(in: folder, codec: codec, sounds: [.system, .microphone])
      #expect(film.size == Made.size)
      #expect(abs(film.duration - 3) < 0.05)
      #expect(try await soundTracks(film) == 2)
      let file = folder.appending(path: "film.mp4")
      try await film.export(FilmRange(duration: film.duration), as: .mp4, gifWidth: 0, to: file)
      let result = try await Film(file)
      #expect(result.codec == codec)
      #expect(abs(result.duration - 3) < 0.05)
      #expect(try await soundTracks(result) == 1)
      for second in 0..<3 {
        let picture = try await result.picture(at: Double(second) + 0.5)
        let color = try Made.color(of: picture)
        #expect(try Made.isSecond(second, picture), "\(color)")
      }
    }
  }

  @Test(arguments: [[], [FilmWriter.Sound.system, .microphone]])
  func recordingThatWasCutOffCanBePlayed(heard: [FilmWriter.Sound]) async throws {
    try await withFolder { folder in
      let file = folder.appending(path: "recording.mov")
      let writer = try FilmWriter(
        to: file, size: Made.size, options: FilmOptions(), sounds: [.system, .microphone])
      try await Made.add(0..<9, to: writer, sounds: heard, from: 5000)
      let rest = folder.appending(path: "rest.mov")
      try FileManager.default.copyItem(at: file, to: rest)
      let film = try await Film(rest)
      #expect(film.duration >= 9 - 2 * FilmWriter.fragment, "\(film.duration)")
      #expect(try Made.isSecond(1, await film.picture(at: 1.5)))
      let result = folder.appending(path: "film.mp4")
      try await film.export(FilmRange(duration: film.duration), as: .mp4, gifWidth: 0, to: result)
      #expect(abs(try await Film(result).duration - film.duration) < 0.1)
      try await writer.finish(at: Made.time(5009))
    }
  }

  @Test func soundThatStartsLateIsHeardAtItsTime() async throws {
    try await withFolder { folder in
      let file = folder.appending(path: "recording.mov")
      let writer = try FilmWriter(
        to: file, size: Made.size, options: FilmOptions(), sounds: [.microphone])
      try await Made.add(0..<4, to: writer, sounds: [], from: 0)
      for tick in 40..<60 {
        writer.add(
          try Made.sound(at: Double(tick) / 10, pitch: 440, rate: 44_100, channels: 1),
          of: .microphone)
        try writer.add(Made.frame(at: Double(tick) / 10))
        try await Task.sleep(for: .milliseconds(10))
      }
      try await writer.finish(at: Made.time(6))
      let film = try await Film(file)
      let track = try #require(try await film.asset.loadTracks(withMediaType: .audio).first)
      let loudness = try loudness(of: film.asset, track, 8000)
      #expect((loudness[4] ?? 1) < 0.01 && (loudness[7] ?? 1) < 0.05, "\(loudness)")
      #expect((loudness[9] ?? 0) > 0.2 && (loudness[11] ?? 0) > 0.2, "\(loudness)")

      // What was heard after the end is not in a part of it.
      var range = FilmRange(duration: film.duration)
      range.setEnd(3.5)
      let part = folder.appending(path: "part.mp4")
      try await film.export(range, as: .mp4, gifWidth: 0, to: part)
      let quiet = try await Film(part).asset
      let left = try #require(try await quiet.loadTracks(withMediaType: .audio).first)
      #expect(try await left.load(.timeRange).duration.seconds < 3.6)
      let heard = try self.loudness(of: quiet, left, 8000)
      #expect(heard.values.allSatisfy { $0 < 0.01 }, "\(heard)")
    }
  }

  /// The loudest value in each half second.
  private func loudness(of asset: AVAsset, _ track: AVAssetTrack, _ rate: Double) throws -> [Int:
    Float]
  {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true, AVNumberOfChannelsKey: 1, AVSampleRateKey: rate,
      ])
    reader.add(output)
    reader.startReading()
    var loudness: [Int: Float] = [:]
    while let sample = output.copyNextSampleBuffer() {
      let bytes = try #require(sample.dataBuffer).dataBytes()
      // SAFETY: the output was asked for values of this type.
      let values = unsafe bytes.withUnsafeBytes { unsafe Array($0.bindMemory(to: Float.self)) }
      for (index, value) in values.enumerated() {
        let half = Int((sample.presentationTimeStamp.seconds + Double(index) / rate) * 2)
        loudness[half] = max(loudness[half] ?? 0, abs(value))
      }
    }
    return loudness
  }

  @Test func partOfARecordingHasNothingElse() async throws {
    try await withFolder { folder in
      let film = try await film(in: folder, sounds: [.system])
      var range = FilmRange(duration: film.duration)
      range.setStart(1.2)
      range.setEnd(1.8)
      let file = folder.appending(path: "part.mp4")
      try await film.export(range, as: .mp4, gifWidth: 0, to: file)
      let part = try await Film(file)
      #expect(abs(part.duration - 0.6) < 0.05, "\(part.duration)")
      let track = try #require(try await part.asset.loadTracks(withMediaType: .video).first)
      let reader = try AVAssetReader(asset: part.asset)
      let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      reader.add(output)
      reader.startReading()
      var count = 0
      while let sample = output.copyNextSampleBuffer() { count += sample.numSamples }
      #expect(17...20 ~= count, "\(count)")
      #expect(try Made.isSecond(1, await part.picture(at: 0)))
      #expect(try Made.isSecond(1, await part.picture(at: part.duration - 0.05)))
    }
  }

  @Test func stillScreenGoesOnInTheFile() async throws {
    try await withFolder { folder in
      let file = folder.appending(path: "recording.mov")
      let writer = try FilmWriter(
        to: file, size: Made.size, options: FilmOptions(), sounds: [])
      try #require(writer.add(try Made.frame(at: 0)) == nil)
      for tick in 0..<20 {
        writer.rest(until: Made.time(Double(tick) / 4))
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(writer.duration(at: Made.time(4)) == 4)
      let copy = folder.appending(path: "copy.mov")
      try FileManager.default.copyItem(at: file, to: copy)
      #expect(try await Film(copy).duration >= 1)
      try await writer.finish(at: Made.time(5))
      let film = try await Film(file)
      #expect(abs(film.duration - 5) < 0.05)
      #expect(await film.strip(20, fitting: .zero).count == 20)
      var range = FilmRange(duration: film.duration)
      range.setStart(2.5)
      let part = folder.appending(path: "part.mp4")
      try await film.export(range, as: .mp4, gifWidth: 0, to: part)
      #expect(abs(try await Film(part).duration - 2.5) < 0.05)
      #expect(try Made.isSecond(0, await Film(part).picture(at: 0)))
    }
  }

  @Test func gifShowsEveryPictureAsLongAsItWasThere() async throws {
    try await withFolder { folder in
      let film = try await film(in: folder)
      var range = FilmRange(duration: film.duration)
      range.setEnd(2)
      let file = folder.appending(path: "film.gif")
      try await film.export(range, as: .gif, gifWidth: 160, to: file)
      let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
      #expect(CGImageSourceGetCount(source) == 29)
      let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
      #expect(first.width == 160 && first.height == 100)
      #expect(try Made.isSecond(0, first))
      let last = try #require(CGImageSourceCreateImageAtIndex(source, 28, nil))
      #expect(try Made.isSecond(1, last))
      let times = (0..<29).compactMap { index -> Double? in
        let all = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = all?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
      }
      #expect(abs(times.reduce(0, +) - 2.03) < 0.001)
    }
  }

  @Test func recordingWithoutAFrameIsNone() async throws {
    try await withFolder { folder in
      let file = folder.appending(path: "recording.mov")
      let writer = try FilmWriter(to: file, size: Made.size, options: FilmOptions(), sounds: [])
      await #expect(throws: FilmProblem.noFrame) { try await writer.finish(at: Made.time(1)) }
      try Data("nothing".utf8).write(to: folder.appending(path: "other.mov"))
      await #expect(throws: FilmProblem.self) {
        try await Film(folder.appending(path: "other.mov"))
      }
      #expect(throws: (any Error).self) {
        try FilmWriter(
          to: folder.appending(path: "none/recording.mov"), size: Made.size, options: FilmOptions(),
          sounds: [])
      }
    }
  }

  @Test func manyExportsAtOnceComeToAnEnd() async throws {
    try await withFolder { folder in
      let film = try await film(in: folder)
      let range = FilmRange(duration: film.duration)
      try await withThrowingTaskGroup(of: Void.self) { group in
        for number in 0..<24 {
          group.addTask {
            try await film.export(
              range, as: .mp4, gifWidth: 0, to: folder.appending(path: "\(number).mp4"))
          }
        }
        try await group.waitForAll()
      }
      #expect(try await Film(folder.appending(path: "23.mp4")).duration > 2.9)
    }
  }

  @Test func exportCanBeStopped() async throws {
    try await withFolder { folder in
      let film = try await film(in: folder)
      var range = FilmRange(duration: film.duration)
      range.setStart(0.5)
      for format in FilmFormat.allCases {
        let file = folder.appending(path: "film.\(format.rawValue)")
        let work = Task { [range] in
          try await film.export(range, as: format, gifWidth: 0, to: file)
        }
        work.cancel()
        await #expect(throws: (any Error).self) { try await work.value }
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
      }
    }
  }
}
