import Foundation

// The user's lists, in files, in the settings and in the Keychain. They are read record by record: one that can't be read
// (another version's format, an edit by hand) costs that one, not the list. Whatever couldn't be read is put aside as it is
// before anything is written in its place, and where that fails, nothing is written.

/// A record that may be unreadable without taking the others with it.
struct Maybe<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: any Decoder) { value = try? T(from: decoder) }
}

protocol Records: Codable {
    init()
    /// nil: not even a list. `whole`: every record was read.
    static func read(_ data: Data) -> (Self, whole: Bool)?
}

extension Array: Records where Element: Codable {
    static func read(_ data: Data) -> (Self, whole: Bool)? {
        (try? JSONDecoder().decode([Maybe<Element>].self, from: data)).map { all in
            let good = all.compactMap(\.value)
            return (good, good.count == all.count)
        }
    }
}

extension Dictionary: Records where Key == String, Value: Codable {
    static func read(_ data: Data) -> (Self, whole: Bool)? {
        (try? JSONDecoder().decode([String: Maybe<Value>].self, from: data)).map { all in
            let good = all.compactMapValues(\.value)
            return (good, good.count == all.count)
        }
    }
}

enum Kept {
    /// `damaged`: some or all of it couldn't be read, and a copy is put aside. `locked`: no copy could be made, so it must not be written over.
    enum State { case missing, whole, damaged, locked }

    // MARK: Files

    static func open<T: Records>(_ file: URL) -> (T, State) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (T(), .missing) }
        let read = (try? Data(contentsOf: file)).flatMap(T.read)
        return (read?.0 ?? T(), read?.whole == true ? .whole : setAside(file) ? .damaged : .locked)
    }

    /// "bookmarks.damaged.json" beside it, then "bookmarks.damaged 2.json": an earlier copy is never replaced, the same one isn't made twice.
    static func setAside(_ file: URL) -> Bool {
        let fm = FileManager.default
        var n = 1
        while true {
            let to = URL(filePath: name(of: file) + (n == 1 ? "." : " \(n).") + file.pathExtension)
            if !fm.fileExists(atPath: to.path) { return (try? fm.copyItem(at: file, to: to)) != nil }
            if fm.contentsEqual(atPath: file.path, andPath: to.path) { return true }
            n += 1
        }
    }

    /// nil: nobody can say.
    static func copies(of file: URL) -> [URL]? {
        let name = (name(of: file) as NSString).lastPathComponent
        return (try? FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix(name) }
    }

    private static func name(of file: URL) -> String { file.deletingPathExtension().path(percentEncoded: false) + ".damaged" }

    // MARK: Settings

    static func value<T: Records>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap(T.read)?.0 }

    /// nil forgets the list. What it had that couldn't be read stays under "<key>.damaged".
    static func set<T: Records>(_ new: T?, _ key: String) {
        let d = UserDefaults.standard, aside = key + ".damaged"
        if let old = d.data(forKey: key), T.read(old)?.whole != true { d.set((d.array(forKey: aside) ?? []) + [old], forKey: aside) }
        d.set(new.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}
