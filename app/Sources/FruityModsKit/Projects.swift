// Recent projects (FL's own list and the platform's journal) and the project backups the platform made.
import Foundation

/// A recent project: its path as FL recorded it and, from the journal, when it was last opened with mods and the
/// backup made then.
public struct RecentEntry: Codable, Equatable, Identifiable {
    public var path: String, opened: String?, backup: String?
    public var id: String { path }
    public init(path: String, opened: String? = nil, backup: String? = nil) { self.path = path; self.opened = opened; self.backup = backup }
}

/// Recent projects: FL's own list (read only) and the platform's journal, and the backups the platform made.
public enum Projects {
    /// The `MRU` list of FL's `reg.xml` for one FL major version, in FL's order. FL's file is only read.
    public static func flMRU(regXML: URL, flMajor: Int) -> [String] {
        guard let doc = try? XMLDocument(contentsOf: regXML, options: []),
              let nodes = try? doc.nodes(forXPath: "//Key[@Name='FL Studio \(flMajor)']/Key[@Name='MRU']/Value") else { return [] }
        let values: [(Int, String)] = nodes.compactMap { node in
            guard let e = node as? XMLElement, let n = Int(e.attribute(forName: "Name")?.stringValue ?? ""),
                  let v = e.stringValue, !v.isEmpty else { return nil }
            return (n, v)
        }
        return values.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// `state/recent.json`, newest first.
    public static func journal(_ paths: Paths) -> [RecentEntry] {
        guard let data = try? Data(contentsOf: paths.recentFile) else { return [] }
        return (try? JSONDecoder().decode([RecentEntry].self, from: data)) ?? []
    }

    /// The journal first, newest first, then FL's other recent projects; each path once.
    public static func merged(mru: [String], journal: [RecentEntry]) -> [RecentEntry] {
        var seen = Set<String>(), out: [RecentEntry] = []
        let sorted = journal.enumerated().sorted { a, b in
            (a.element.opened ?? "", -a.offset) > (b.element.opened ?? "", -b.offset)
        }.map(\.element)
        for e in sorted where seen.insert(e.path).inserted { out.append(e) }
        for p in mru where seen.insert(p).inserted { out.append(RecentEntry(path: p)) }
        return out
    }

    /// `<file name without extension> <first 8 hex of sha256 of the UTF-8 path>`, as the platform names it.
    public static func backupFolderName(project: String) -> String {
        let name = ((project as NSString).lastPathComponent as NSString).deletingPathExtension
        return "\(name) \(sha256(Data(project.utf8)).prefix(8))"
    }

    /// A project's backups, newest first: the platform's own (`yyyy-MM-dd HH.mm.ss.<ext>`), not a file left beside
    /// them.
    public static func backups(_ paths: Paths, project: String) -> [URL] {
        let dir = paths.projectBackups.appendingPathComponent(backupFolderName(project: project))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2}\.[^/]+$"#, options: .regularExpression) != nil }
            .sorted(by: >).map { dir.appendingPathComponent($0) }
    }

    /// A backup's date from its name (`yyyy-MM-dd HH.mm.ss.flp`, local time).
    public static func backupDate(_ backup: URL) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.date(from: backup.deletingPathExtension().lastPathComponent)
    }

    /// Copies a backup to where the user chose (never over the project itself unless they chose that).
    public static func restoreCopy(_ backup: URL, to destination: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: backup, to: destination)
    }
}
