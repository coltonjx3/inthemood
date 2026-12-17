import AVFAudio
import Foundation
import MusicKit

/// Finds and decodes a 30-second preview of a song. The audio is analysed in
/// memory and never stored: only the resulting numbers are kept.
enum PreviewSource {
    struct Clip {
        var samples: [Float]      // mono
        var sampleRate: Double
        var origin: String        // for logs: "musickit" or "itunes"
    }

    /// What we know about the song we want a preview of.
    struct Query {
        var name: String
        var artist: String
        var isrc: String?
        var durationMs: Int?
    }

    static func clip(for query: Query) async -> Clip? {
        guard let found = await previewURL(for: query) else { return nil }
        do {
            let (tempURL, _) = try await URLSession.shared.download(from: found.url)
            // AVAudioFile picks its decoder from the file extension.
            let ext = found.url.pathExtension.isEmpty ? "m4a" : found.url.pathExtension
            let fileURL = tempURL.deletingPathExtension().appendingPathExtension(ext)
            try? FileManager.default.removeItem(at: fileURL)
            try FileManager.default.moveItem(at: tempURL, to: fileURL)
            defer { try? FileManager.default.removeItem(at: fileURL) }
            guard let decoded = try decodeMono(fileURL) else { return nil }
            return Clip(samples: decoded.samples, sampleRate: decoded.sampleRate, origin: found.origin)
        } catch {
            return nil
        }
    }

    // MARK: - Finding a preview

    private static func previewURL(for query: Query) async -> (url: URL, origin: String)? {
        // Exact recording by ISRC when Apple Music access was already granted.
        if let isrc = query.isrc, MusicAuthorization.currentStatus == .authorized,
           let url = await musicKitPreview(isrc: isrc) {
            return (url, "musickit")
        }
        if let url = await iTunesPreview(for: query) {
            return (url, "itunes")
        }
        return nil
    }

    private static func musicKitPreview(isrc: String) async -> URL? {
        let request = MusicCatalogResourceRequest<Song>(matching: \.isrc, equalTo: isrc)
        guard let response = try? await request.response() else { return nil }
        for song in response.items {
            if let url = song.previewAssets?.first?.url { return url }
        }
        return nil
    }

    private struct ITunesResponse: Decodable {
        struct Result: Decodable {
            let trackName: String?
            let artistName: String?
            let trackTimeMillis: Int?
            let previewUrl: String?
        }
        let results: [Result]
    }

    /// Public iTunes Search API: no key, text search only, so the match is
    /// checked by title and, when known, by duration.
    private static func iTunesPreview(for query: Query) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        let primaryArtist = query.artist.components(separatedBy: ",").first ?? query.artist
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(query.name) \(primaryArtist)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "15"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let decoded = try? JSONDecoder().decode(ITunesResponse.self, from: data) else { return nil }

        let wanted = normalised(query.name)
        let candidates = decoded.results.filter { result in
            guard result.previewUrl != nil, let title = result.trackName else { return false }
            let got = normalised(title)
            return got == wanted || got.hasPrefix(wanted) || wanted.hasPrefix(got)
        }
        let match: ITunesResponse.Result?
        if let durationMs = query.durationMs {
            // Same recording, not a live take or a re-recording.
            match = candidates
                .compactMap { result -> (result: ITunesResponse.Result, error: Int)? in
                    guard let ms = result.trackTimeMillis else { return nil }
                    return (result, abs(ms - durationMs))
                }
                .filter { $0.error <= 2500 }
                .min { $0.error < $1.error }?
                .result
        } else {
            match = candidates.first
        }
        return match?.previewUrl.flatMap(URL.init(string:))
    }

    /// Lowercased title with brackets, "feat." tails and punctuation removed.
    private static func normalised(_ title: String) -> String {
        var s = title.lowercased()
        for opener in ["(", "[", " - ", " feat", " ft."] {
            if let range = s.range(of: opener) { s = String(s[..<range.lowerBound]) }
        }
        return String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    // MARK: - Decoding

    private static func decodeMono(_ url: URL) throws -> (samples: [Float], sampleRate: Double)? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat      // deinterleaved Float32
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { return nil }
        let count = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: count)
        for c in 0..<channelCount {
            let source = channels[c]
            for i in 0..<count { mono[i] += source[i] }
        }
        if channelCount > 1 {
            let scale = 1 / Float(channelCount)
            for i in 0..<count { mono[i] *= scale }
        }
        return (mono, format.sampleRate)
    }
}
