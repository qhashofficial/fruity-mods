// SHA-256 of files, data and whole folders, as lowercase hex.
import CryptoKit
import Foundation

/// SHA-256 of a file, read in pieces (FL's engine is large), as lowercase hex.
public func sha256(file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// SHA-256 of `data`, as lowercase hex.
public func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// One hash for a folder: every regular file's relative path and contents, in path order. Two folders with the same
/// files give the same hash wherever they are; hidden files (a Finder `.DS_Store`) don't count.
public func sha256(folder: URL) throws -> String {
    let base = folder.resolvingSymlinksInPath().path
    var files: [String] = []
    if let e = FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey]) {
        for case let url as URL in e where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            files.append(String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1)))
        }
    }
    var hasher = SHA256()
    for rel in files.sorted() where !rel.hasPrefix(".") && !rel.contains("/.") {
        hasher.update(data: Data(rel.utf8))
        hasher.update(data: Data(try sha256(file: folder.appendingPathComponent(rel)).utf8))
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}
