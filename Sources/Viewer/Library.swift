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
    let fileExtension: String

    init(url: URL, kind: Kind, size: Int, modified: Date, created: Date) {
        self.url = url
        self.kind = kind
        self.size = size
        self.modified = modified
        self.created = created
        // Sorting compares names and types many times in a large folder. Extract them once.
        name = url.lastPathComponent
        fileExtension = url.pathExtension.lowercased()
    }

    static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey,
                                            .fileSizeKey, .creationDateKey, .contentModificationDateKey]

    init?(_ url: URL, _ info: URLResourceValues) {
        guard info.isRegularFile == true, let kind = Kind.identify(url) else { return nil }
        self.init(url: url, kind: kind, size: info.fileSize ?? 0,
                  modified: info.contentModificationDate ?? .distantPast,
                  created: info.creationDate ?? .distantPast)
    }

    /// Describe one file without listing its folder. Nil for anything a scan would leave out.
    static func read(_ url: URL) -> Media? {
        guard let info = try? url.resourceValues(forKeys: keys.union([.isHiddenKey])), info.isHidden != true else { return nil }
        return Media(url, info)
    }

    func hasSameContent(as other: Media) -> Bool { size == other.size && modified == other.modified }
}

enum Ordering: String, CaseIterable {
    case name = "Name", modified = "Date Modified", created = "Date Created", size = "File Size", type = "File Type"

    func precedes(_ lhs: Media, _ rhs: Media) -> Bool {
        switch self {
        case .modified where lhs.modified != rhs.modified: return lhs.modified < rhs.modified
        case .created where lhs.created != rhs.created: return lhs.created < rhs.created
        case .size where lhs.size != rhs.size: return lhs.size < rhs.size
        case .type where lhs.fileExtension != rhs.fileExtension: return lhs.fileExtension < rhs.fileExtension
        default: break
        }
        let comparison = lhs.name.localizedStandardCompare(rhs.name)
        // Subfolders often repeat camera names like IMG_0001. Keep those in a fixed order.
        return comparison == .orderedSame ? lhs.url.path < rhs.url.path : comparison == .orderedAscending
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
    var parent: URL? { url.path == "/" ? nil : url.deletingLastPathComponent() }
    /// Whether `files` also holds everything in the folders below. `directories` never does.
    var recursive = false
    var directories = [URL]()
    var files = [Media]()

    /// Path from this folder to one of its files, or nil for a file it wouldn't list.
    /// Nested entries can come back under an alias, such as /private/var for /var.
    func relativePath(of file: URL) -> String? {
        let base = url.path == "/" ? "/" : url.path + "/"
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(base) else { return nil }
        let relative = String(path.dropFirst(base.count))
        return recursive || !relative.contains("/") ? relative : nil
    }

    // Prefetch metadata without opening media.
    static func scan(_ url: URL, recursive: Bool = false) throws -> Folder {
        let entries = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Array(Media.keys), options: .skipsHiddenFiles
        )
        var folder = Folder(url: url, recursive: recursive)
        for entry in entries {
            try Task.checkCancellation()
            guard let info = try? entry.resourceValues(forKeys: Media.keys) else { continue }
            if info.isDirectory == true {
                // Only directories can be packages. Avoid a type lookup for every photo.
                if (try? entry.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true {
                    folder.directories.append(entry)
                }
            } else if let file = Media(entry, info) {
                folder.files.append(file)
            }
        }
        folder.directories.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if recursive {
            for directory in folder.directories { try folder.addFiles(below: directory) }
        }
        return folder
    }

    // Skips hidden folders and packages, and never follows links, so it can't loop.
    // Folders that can't be read are left out instead of failing the rest.
    private mutating func addFiles(below directory: URL) throws {
        guard let entries = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(Media.keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }
        ) else { return }
        for case let entry as URL in entries {
            try Task.checkCancellation()
            if let info = try? entry.resourceValues(forKeys: Media.keys), let file = Media(entry, info) { files.append(file) }
        }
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
