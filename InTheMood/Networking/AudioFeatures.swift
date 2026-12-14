import Foundation

struct AudioFeatures: Codable, Hashable {
    let tempo: Double
    let energy: Double
    /// Newer fields; absent in features cached before they were added.
    var danceability: Double? = nil
    var loudness: Double? = nil
    var acousticness: Double? = nil
    var valence: Double? = nil
    var instrumentalness: Double? = nil

    /// Saved before the character traits were kept; worth refetching once.
    var lacksCharacter: Bool { valence == nil && acousticness == nil }
}
