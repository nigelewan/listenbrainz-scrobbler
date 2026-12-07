import Foundation

/// Reads MusicBrainz identifiers from an audio file, choosing the reader by file type.
public enum TrackTags {
    public static let extensions: Set<String> = ["m4a", "mp4", "mp3"]

    public static func read(path: String) -> MBIDs {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "mp3":
            return ID3Tags.read(path: path)
        case "m4a", "mp4":
            return MP4Tags.read(path: path)
        default:
            // An unfamiliar extension may still hold either kind of tags.
            let mp4 = MP4Tags.read(path: path)
            return mp4 == MBIDs() ? ID3Tags.read(path: path) : mp4
        }
    }
}
