import Foundation

struct AudioFeatures: Codable, Hashable {
    let tempo: Double
    let energy: Double
    /// Newer fields; absent in features cached before they were added.
    var danceability: Double? = nil
    var loudness: Double? = nil
}
