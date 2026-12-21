import Foundation
import ImageIO
import UniformTypeIdentifiers

enum Kind: String, CaseIterable {
    case image = "Images", video = "Videos"

    // Resolve extensions once. Asking Launch Services per file slows large folders.
    private static let extensions: [String: Kind] = {
        var result: [String: Kind] = [:]
        for identifier in CGImageSourceCopyTypeIdentifiers() as! [String] {
            for ext in UTType(identifier)?.tags[.filenameExtension] ?? [] {
                result[ext.lowercased()] = .image
            }
        }
        for ext in ["jpeg", "jpg", "png", "gif", "tif", "tiff", "heic", "heif",
                    "webp", "avif", "bmp", "jxl", "dng", "psd", "cr3", "nef", "arw"] {
            result[ext] = .image
        }
        for ext in ["mov", "mp4", "m4v", "mpg", "mpeg", "avi", "mts", "m2ts", "ts",
                    "dv", "3gp", "3g2", "m2v", "mkv", "webm", "wmv", "flv", "ogv"] {
            result[ext] = .video
        }
        return result
    }()

    static func identify(_ url: URL) -> Kind? { extensions[url.pathExtension.lowercased()] }
}

struct Media: Hashable {
    let url: URL
    let kind: Kind
    let size: Int
    let modified: Date
    let created: Date
    let name: String

    init(url: URL, kind: Kind, size: Int, modified: Date, created: Date) {
        self.url = url
        self.kind = kind
        self.size = size
        self.modified = modified
        self.created = created
        // Natural sorting compares each name many times in a large folder.
        name = url.lastPathComponent
    }
}

enum Ordering: String, CaseIterable {
    case name = "Name", modified = "Date Modified", created = "Date Created", size = "File Size", type = "File Type"

    func precedes(_ lhs: Media, _ rhs: Media) -> Bool {
        switch self {
        case .modified where lhs.modified != rhs.modified: return lhs.modified < rhs.modified
        case .created where lhs.created != rhs.created: return lhs.created < rhs.created
        case .size where lhs.size != rhs.size: return lhs.size < rhs.size
        case .type:
            let comparison = lhs.url.pathExtension.caseInsensitiveCompare(rhs.url.pathExtension)
            if comparison != .orderedSame { return comparison == .orderedAscending }
        default: break
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}

struct DisplayOptions {
    var kind: Kind?
    var order: Ordering = .name
    var descending = false

    func apply(to files: [Media]) -> [Media] {
        var result = files
        if let kind { result = files.filter { $0.kind == kind } }
        result.sort {
            descending ? order.precedes($1, $0) : order.precedes($0, $1)
        }
        return result
    }
}

struct Folder {
    let url: URL
    var directories = [URL]()
    var files = [Media]()

    // Read only direct children, prefetching metadata without opening media.
    static func scan(_ url: URL) throws -> Folder {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey,
                                        .fileSizeKey, .creationDateKey, .contentModificationDateKey]
        let entries = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        )
        var folder = Folder(url: url)
        for entry in entries {
            try Task.checkCancellation()
            guard let info = try? entry.resourceValues(forKeys: keys) else { continue }
            if info.isDirectory == true {
                // Only directories can be packages. Avoid a type lookup for every photo.
                if (try? entry.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true {
                    folder.directories.append(entry)
                }
            } else if info.isRegularFile == true, let kind = Kind.identify(entry) {
                folder.files.append(Media(url: entry, kind: kind, size: info.fileSize ?? 0,
                                          modified: info.contentModificationDate ?? .distantPast,
                                          created: info.creationDate ?? .distantPast))
            }
        }
        folder.directories.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return folder
    }
}

struct Navigation {
    enum Move { case open, back, forward, reload }
    private(set) var current: URL?
    private(set) var back = [URL]()
    private(set) var forward = [URL]()

    // Commit only after a successful scan so a failed open leaves the grid intact.
    mutating func visit(_ url: URL, via move: Move) {
        guard let current, current != url else { self.current = url; return }
        switch move {
        case .open: back.append(current); forward.removeAll()
        case .back: _ = back.popLast(); forward.append(current)
        case .forward: _ = forward.popLast(); back.append(current)
        case .reload: break
        }
        self.current = url
    }
}
