import Foundation

// macOS can rename an item in Trash. Keep its actual location for this session only.
struct TrashEntry {
    let file: Media
    let location: URL

    // Process one selection off the main thread. Every successful move belongs to one undo.
    static func move(_ files: [Media]) async -> (moved: Set<URL>, entries: [TrashEntry], problems: [String]) {
        var moved = Set<URL>()
        var entries = [TrashEntry]()
        var problems = [String]()
        for file in files {
            do {
                if let entry = try move(file) {
                    entries.append(entry)
                } else {
                    problems.append("Use Finder to put “\(file.name)” back from Trash.")
                }
                moved.insert(file.url)
            } catch {
                problems.append("Couldn’t move “\(file.name)” to Trash. \(error.localizedDescription)")
            }
        }
        return (moved, entries, problems)
    }

    private static func move(_ file: Media) throws -> TrashEntry? {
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

    // Keep failed entries together for a retry without undoing any earlier batch.
    static func restore(_ entries: [TrashEntry]) async -> (restored: [Media], remaining: [TrashEntry], problems: [String]) {
        var restored = [Media]()
        var remaining = [TrashEntry]()
        var problems = [String]()
        for entry in entries {
            do {
                // moveItem fails if another file has since taken the original name.
                try FileManager.default.moveItem(at: entry.location, to: entry.file.url)
                restored.append(entry.file)
            } catch {
                remaining.append(entry)
                let reason = (error as? CocoaError)?.code == .fileWriteFileExists
                    ? "Rename the newer file in Finder, then press ⌘Z again." : error.localizedDescription
                problems.append("Couldn’t restore “\(entry.file.name)”. \(reason)")
            }
        }
        return (restored, remaining, problems)
    }
}
