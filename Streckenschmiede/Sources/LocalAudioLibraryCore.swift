import Foundation

enum RideMusicSource: String, CaseIterable, Codable {
    case appleMusic
    case localFiles

    static let storageKey = "rideMusicSource"

    var title: String {
        switch self {
        case .appleMusic: "Apple Music"
        case .localFiles: "Dateien / iCloud"
        }
    }
}

struct LocalAudioTrackDescriptor: Identifiable, Equatable {
    let relativePath: String
    let title: String

    var id: String { relativePath }
}

enum LocalAudioLibraryIndex {
    static let maximumTrackCount = 5_000
    static let supportedFilenameExtensions: Set<String> = [
        "mp3", "aac", "m4a", "m4b", "alac", "caf", "wav", "aif", "aiff"
    ]

    static func accepts(relativePath: String) -> Bool {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty,
              !normalized.hasPrefix("/"),
              !normalized.split(separator: "/", omittingEmptySubsequences: false)
                .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return false
        }
        let fileExtension = URL(fileURLWithPath: normalized)
            .pathExtension
            .lowercased()
        return supportedFilenameExtensions.contains(fileExtension)
    }

    static func descriptors(
        from relativePaths: [String],
        limit: Int = maximumTrackCount
    ) -> [LocalAudioTrackDescriptor] {
        let safeLimit = min(max(limit, 0), maximumTrackCount)
        guard safeLimit > 0 else { return [] }

        var seen: Set<String> = []
        let candidates = relativePaths.compactMap { rawPath -> LocalAudioTrackDescriptor? in
            let path = rawPath.replacingOccurrences(of: "\\", with: "/")
            guard accepts(relativePath: path) else { return nil }
            let uniquenessKey = path.folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            guard seen.insert(uniquenessKey).inserted else { return nil }

            let url = URL(fileURLWithPath: path)
            let title = url.deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return LocalAudioTrackDescriptor(relativePath: path, title: title)
        }

        return candidates.sorted { lhs, rhs in
            let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
            if titleOrder == .orderedSame {
                return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
            }
            return titleOrder == .orderedAscending
        }
        .prefix(safeLimit)
        .map { $0 }
    }
}
