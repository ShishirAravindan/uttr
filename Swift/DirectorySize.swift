import Foundation

enum DirectorySize {
    /// Space the regular files under `directory` take on disk, counting hard links
    /// once and not following symbolic links.
    static func allocatedBytes(at directory: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .fileResourceIdentifierKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey
        ]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys))
        else { return nil }
        var allocatedBytes: Int64 = 0
        var countedFiles = Set<AnyHashable>()
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink == false else { continue }
            if let identifier = values.fileResourceIdentifier as? AnyHashable,
               !countedFiles.insert(identifier).inserted { continue }
            allocatedBytes += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return allocatedBytes
    }
}
