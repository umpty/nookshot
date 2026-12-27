package import Foundation

package enum SaveProblem: Error, Equatable {
  case noFolder(String)
  case notAllowed(String)
  case diskFull
  case failed(String)

  package var label: String {
    switch self {
    case .noFolder(let name): "No folder \(name)"
    case .notAllowed(let name): "No access to \(name)"
    case .diskFull: "Disk full"
    case .failed(let name): "Not saved in \(name)"
    }
  }
}

/// Writes complete files under a name that is still free. Never replaces a file.
package struct FolderWriter: Sendable {
  package let folder: URL
  private static let mostAttempts = 10_000

  package init(folder: URL) {
    self.folder = folder
  }

  @discardableResult
  package func write(_ data: Data, name: String, type: String) throws(SaveProblem) -> URL {
    try place(name: name, type: type) { try data.write(to: $0) }
  }

  /// Copies `file`, which takes no time and no space where the file system can share it.
  @discardableResult
  package func copy(_ file: URL, name: String) throws(SaveProblem) -> URL {
    try place(name: name, type: file.pathExtension) {
      try FileManager.default.copyItem(at: file, to: $0)
    }
  }

  private func place(name: String, type: String, fill: (URL) throws -> Void) throws(SaveProblem)
    -> URL
  {
    let folderName = folder.lastPathComponent
    let temporary = folder.appending(path: ".nookshot-\(UUID().uuidString)")
    do {
      if !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
        guard
          FileManager.default.fileExists(
            atPath: folder.deletingLastPathComponent().path(percentEncoded: false))
        else {
          throw SaveProblem.noFolder(folderName)
        }
        do {
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch CocoaError.fileWriteFileExists {
          // Somebody else made it in the meantime.
        }
      }
      defer { try? FileManager.default.removeItem(at: temporary) }
      try fill(temporary)
      for attempt in 1...Self.mostAttempts {
        let suffix = attempt == 1 ? "" : " \(attempt)"
        let target = folder.appending(path: "\(name)\(suffix).\(type)")
        do {
          try FileManager.default.linkItem(at: temporary, to: target)
          return target
        } catch CocoaError.fileWriteFileExists {
          continue
        } catch {
          // Some file systems have no hard links. Moving checks for an existing file too, only not in one step.
          if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) { continue }
          try FileManager.default.moveItem(at: temporary, to: target)
          return target
        }
      }
      throw SaveProblem.failed(folderName)
    } catch let problem as SaveProblem {
      throw problem
    } catch CocoaError.fileWriteOutOfSpace {
      throw .diskFull
    } catch CocoaError.fileWriteNoPermission, CocoaError.fileReadNoPermission, CocoaError
      .fileWriteVolumeReadOnly
    {
      throw .notAllowed(folderName)
    } catch {
      throw .failed(folderName)
    }
  }
}

extension URL {
  /// Removes what is in this folder and was not changed for `age` seconds.
  package func removeContents(olderThan age: TimeInterval, now: Date = Date()) {
    let key = URLResourceKey.contentModificationDateKey
    let contents =
      (try? FileManager.default.contentsOfDirectory(at: self, includingPropertiesForKeys: [key]))
      ?? []
    for item in contents {
      guard let changed = (try? item.resourceValues(forKeys: [key]))?.contentModificationDate else {
        continue
      }
      if now.timeIntervalSince(changed) > age { try? FileManager.default.removeItem(at: item) }
    }
  }
}
