package import CoreGraphics
import Foundation
package import NookshotCore
import NookshotFilm

/// The small pictures of captures in lists, which look like their cards.
@MainActor
package final class Thumbnails {
  /// Changes with everything that is written next to a capture, such as its marks.
  private struct Key: Hashable {
    let id: UUID
    let width: CGFloat
    let changed: Date?
  }

  private static let mostKnown = 400

  private let history: History
  private var known: [Key: CGImage] = [:]

  package init(history: History) { self.history = history }

  private func key(_ entry: History.Entry, _ size: CGSize) -> Key {
    let folder = history.folder(of: entry.id)
    let values = try? folder.resourceValues(forKeys: [.contentModificationDateKey])
    return Key(id: entry.id, width: size.width, changed: values?.contentModificationDate)
  }

  /// Lets go of the pictures of `size`, except those of `entries`.
  package func forget(_ size: CGSize, except entries: [History.Entry] = []) {
    let kept = Set(entries.map { key($0, size) })
    known = known.filter { $0.key.width != size.width || kept.contains($0.key) }
  }

  /// How many pictures are kept.
  var count: Int { known.count }

  func known(_ entry: History.Entry, _ size: CGSize) -> CGImage? { known[key(entry, size)] }

  package func picture(of entry: History.Entry, _ size: CGSize) async -> CGImage? {
    let key = key(entry, size)
    if let picture = known[key] { return picture }
    guard !entry.isDamaged else { return nil }
    let drawing = (try? await history.drawing(of: entry.id)) ?? Drawing()
    let picture =
      entry.film == nil
      ? await Self.picture(history.pictureFile(of: entry.id), drawing, size)
      : await Self.film(history.filmFile(of: entry.id), size)
    if known.count >= Self.mostKnown { known = [:] }
    known[key] = picture
    return picture
  }

  @concurrent
  private static func picture(_ file: URL, _ drawing: Drawing, _ size: CGSize) async -> CGImage? {
    guard let data = try? Data(contentsOf: file), let picture = try? Bitmap.decoded(data) else {
      return nil
    }
    return small((try? drawing.isEmpty ? picture : picture.drawn(drawing)) ?? picture, size)
  }

  @concurrent
  private static func film(_ file: URL, _ size: CGSize) async -> CGImage? {
    guard let picture = try? await Film(file).picture(at: 0) else { return nil }
    return small(Bitmap(image: picture, scale: 2), size)
  }

  nonisolated private static func small(_ picture: Bitmap, _ size: CGSize) -> CGImage? {
    try? picture.card(size, scale: 2).image
  }
}
