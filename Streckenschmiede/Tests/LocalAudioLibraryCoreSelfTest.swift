import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case failed(String)

    var description: String {
        switch self {
        case .failed(let message): message
        }
    }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw TestFailure.failed(message) }
}

@main
enum LocalAudioLibraryCoreSelfTest {
    static func main() throws {
        try expect(LocalAudioLibraryIndex.accepts(relativePath: "Tour/01 Start.MP3"), "MP3 must be accepted case-insensitively")
        try expect(LocalAudioLibraryIndex.accepts(relativePath: "Album/Track.m4a"), "M4A must be accepted")
        try expect(LocalAudioLibraryIndex.accepts(relativePath: "Album/Track.alac"), "ALAC must be accepted")
        try expect(!LocalAudioLibraryIndex.accepts(relativePath: "../secret.mp3"), "Parent traversal must be rejected")
        try expect(!LocalAudioLibraryIndex.accepts(relativePath: "/absolute.mp3"), "Absolute paths must be rejected")
        try expect(!LocalAudioLibraryIndex.accepts(relativePath: "Cover.jpg"), "Non-audio files must be rejected")

        let descriptors = LocalAudioLibraryIndex.descriptors(from: [
            "B/02 Ziel.aac",
            "A/01 Start.mp3",
            "A/01 START.MP3",
            "A/Cover.jpg",
            "A/03 Mitte.wav"
        ])
        try expect(descriptors.map(\.title) == ["01 Start", "02 Ziel", "03 Mitte"], "Tracks must be unique and naturally sorted")
        try expect(descriptors.map(\.relativePath) == ["A/01 Start.mp3", "B/02 Ziel.aac", "A/03 Mitte.wav"], "Relative paths must remain stable")

        let limited = LocalAudioLibraryIndex.descriptors(
            from: ["3.mp3", "1.mp3", "2.mp3"],
            limit: 2
        )
        try expect(limited.map(\.title) == ["1", "2"], "Limit must apply after deterministic sorting")
        try expect(LocalAudioLibraryIndex.descriptors(from: ["1.mp3"], limit: 0).isEmpty, "Zero limit must stay empty")

        print("Local audio library core self-test passed")
    }
}
