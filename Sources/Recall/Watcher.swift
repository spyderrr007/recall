import CoreServices
import Foundation

/// Reports which folders changed. FSEvents merges bursts of events, so callers rescan a folder instead of tracking files.
final class Watcher {
  private var stream: FSEventStreamRef?
  private let changed: ([String]) -> Void

  /// Calls `changed` on the main queue with the affected entries of `folders`.
  init?(folders: [String], latency: TimeInterval = 2, changed: @escaping ([String]) -> Void) {
    guard !folders.isEmpty else { return nil }
    let resolved = folders.map { (folder: $0, real: Self.resolve($0)) }
    self.changed = { paths in
      let touched = resolved.filter { item in paths.contains { $0 == item.real || $0.hasPrefix(item.real + "/") } }
      if !touched.isEmpty { changed(touched.map(\.folder)) }
    }
    var context = FSEventStreamContext()
    context.info = Unmanaged.passUnretained(self).toOpaque()
    stream = FSEventStreamCreate(
      nil,
      { _, info, _, paths, _, _ in
        guard let info, let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
        Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue().changed(
          paths.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 })
      }, &context, resolved.map(\.real) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
      FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
    guard let stream else { return nil }
    FSEventStreamSetDispatchQueue(stream, .main)
    guard FSEventStreamStart(stream) else { return nil }
  }

  /// Events carry resolved paths, such as /private/tmp for /tmp. A folder that is missing now is resolved
  /// through its nearest existing parent, so it reports changes once it is back.
  private static func resolve(_ folder: String) -> String {
    if let path = realpath(folder, nil) {
      defer { free(path) }
      return String(cString: path)
    }
    let parent = (folder as NSString).deletingLastPathComponent
    guard parent != folder, !parent.isEmpty else { return folder }
    return (resolve(parent) as NSString).appendingPathComponent((folder as NSString).lastPathComponent)
  }

  deinit {
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }
}
