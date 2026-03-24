import Foundation

/// Copy a SQLite database to a temp directory to avoid browser locks.
func copyToTemp(_ src: URL) -> URL? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: src.path) else { return nil }

    let tmpDir = fm.temporaryDirectory.appendingPathComponent("bp_\(UUID().uuidString)")
    do {
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let dst = tmpDir.appendingPathComponent(src.lastPathComponent)
        try fm.copyItem(at: src, to: dst)

        for suffix in ["-wal", "-shm"] {
            let walSrc = src.deletingLastPathComponent()
                .appendingPathComponent(src.lastPathComponent + suffix)
            if fm.fileExists(atPath: walSrc.path) {
                let walDst = tmpDir.appendingPathComponent(src.lastPathComponent + suffix)
                try fm.copyItem(at: walSrc, to: walDst)
            }
        }
        return dst
    } catch {
        try? fm.removeItem(at: tmpDir)
        return nil
    }
}

/// Find Chromium profile directories (Default, Profile 1, etc.) within a browser data path.
func findProfiles(in basePath: URL) -> [URL] {
    guard let contents = try? FileManager.default.contentsOfDirectory(
        at: basePath, includingPropertiesForKeys: nil
    ) else { return [] }

    return contents
        .filter { $0.hasDirectoryPath }
        .filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

/// Find Firefox profile directories.
func findFirefoxProfiles() -> [URL] {
    guard FileManager.default.fileExists(atPath: firefoxPath.path),
          let contents = try? FileManager.default.contentsOfDirectory(
              at: firefoxPath, includingPropertiesForKeys: nil
          ) else { return [] }

    return contents.filter { $0.hasDirectoryPath }
}
