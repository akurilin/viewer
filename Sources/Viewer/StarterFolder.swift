import Foundation

/// The folder Viewer opens at launch. This is the only location Viewer ever saves,
/// and only when someone picks it. Browsing never changes it.
struct StarterFolder {
    private static let key = "starterFolder"
    var defaults = UserDefaults.standard

    var url: URL? {
        get { defaults.string(forKey: Self.key).map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL } }
        nonmutating set {
            if let newValue { defaults.set(newValue.path, forKey: Self.key) } else { defaults.removeObject(forKey: Self.key) }
        }
    }
}
