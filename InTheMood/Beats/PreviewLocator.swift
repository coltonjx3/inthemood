import AVFAudio
import Foundation
import ShazamKit

/// Finds where a preview clip sits inside the full recording, by asking
/// Shazam to match slices of the clip. A match reports the time in the full
/// song at which the slice starts, which turns clip time into song time.
///
/// Needs the ShazamKit app service enabled for the app's bundle ID in the
/// Apple Developer portal (Identifiers → the App ID → App Services).
enum PreviewLocator {
    struct Location {
        /// Song time (seconds) at which the clip's first sample plays.
        var clipStart: Double
        /// How many slices agreed on that answer.
        var agreeing: Int
        var isrc: String?
        var title: String?
    }

    /// Slices are matched one after another; two that agree are enough.
    private static let sliceStarts: [Double] = [1, 10.5, 20]
    private static let sliceLength = 9.0
    /// Two slices agree when their answers differ by less than this.
    private static let tolerance = 0.040

    static func locate(samples: [Float], sampleRate: Double) async -> Location? {
        // ShazamKit accepts PCM at these rates only.
        guard [48000, 44100, 32000, 16000].contains(sampleRate) else { return nil }
        var found: [(start: Double, item: SHMatchedMediaItem)] = []
        for sliceStart in sliceStarts {
            let from = Int(sliceStart * sampleRate)
            let to = min(samples.count, from + Int(sliceLength * sampleRate))
            guard to - from > Int(3 * sampleRate) else { continue }
            guard let item = await match(Array(samples[from..<to]), sampleRate: sampleRate) else { continue }
            // Pitched or sped-up matches are a different master: ignore them.
            guard abs(item.frequencySkew) < 0.01 else { continue }
            let start = item.matchOffset - sliceStart
            found.append((start, item))
            if let agreed = agreement(in: found) { return agreed }
        }
        // One lone match is still usable; the caller treats it as less certain.
        if found.count == 1, let only = found.first {
            return Location(clipStart: only.start, agreeing: 1, isrc: only.item.isrc, title: only.item.title)
        }
        return nil
    }

    private static func agreement(in found: [(start: Double, item: SHMatchedMediaItem)]) -> Location? {
        for (i, a) in found.enumerated() {
            let group = found.filter { abs($0.start - a.start) < tolerance }
            if group.count >= 2 {
                let mean = group.map(\.start).reduce(0, +) / Double(group.count)
                return Location(clipStart: mean, agreeing: group.count,
                                isrc: found[i].item.isrc, title: found[i].item.title)
            }
        }
        return nil
    }

    private static func match(_ slice: [Float], sampleRate: Double) async -> SHMatchedMediaItem? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(slice.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(slice.count)
        slice.withUnsafeBufferPointer { source in
            channel.update(from: source.baseAddress!, count: slice.count)
        }
        let generator = SHSignatureGenerator()
        do {
            try generator.append(buffer, at: nil)
        } catch {
            return nil
        }
        let session = SHSession()
        switch await session.result(from: generator.signature()) {
        case .match(let match):
            return match.mediaItems.first
        case .noMatch, .error:
            return nil
        }
    }
}
