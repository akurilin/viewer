import Foundation

// macOS can rename an item in Trash. Keep its actual location for this session only.
struct TrashEntry {
    let file: Media
    let location: URL

    static func move(_ file: Media) async throws -> TrashEntry? {
        let manager = FileManager.default
        // A stale grid entry must never move a directory with the same name.
        let attributes = try manager.attributesOfItem(atPath: file.url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileReadUnknown, userInfo: [
                NSLocalizedDescriptionKey: "The selected item is no longer a regular file."
            ])
        }
        var destination: NSURL?
        try manager.trashItem(at: file.url, resultingItemURL: &destination)
        guard let location = destination as URL? else { return nil }
        return TrashEntry(file: file, location: location)
    }

    func restore() async throws {
        // moveItem fails if another file has since taken the original name.
        try FileManager.default.moveItem(at: location, to: file.url)
    }
}
