import Accelerate
import Foundation

/// Finds a constant-tempo beat grid in a short clip of music (a 30-second
/// preview). Pure signal processing, no network and no models:
///
/// 1. Onset envelope: how much the spectrum grows from one moment to the
///    next, for the whole band and for the kick band on its own.
/// 2. Rough tempo from the envelope's autocorrelation.
/// 3. Exact period and phase by sliding a comb of evenly spaced beats over
///    the envelope and keeping the best fit.
/// 4. Sanity checks: the grid must hold across the clip (steady tempo) and
///    the envelope must be clearly stronger on the grid than between beats.
///
/// Constants were tuned against a Python reference on real and synthetic
/// songs; change them there first.
enum BeatTracker {
    struct Fit {
        /// Beats per minute of the fitted grid.
        var bpm: Double
        /// Seconds per beat.
        var period: Double
        /// Clip time (seconds) of the beat nearest the middle of the clip.
        var anchor: Double
        /// Clip time (seconds) of the first beat in the clip.
        var first: Double
        /// The fit landed on a whole or half BPM and was locked to it.
        var snapped: Bool
        /// Largest phase disagreement between thirds of the clip, in seconds.
        var steadiness: Double
        /// Envelope strength on the grid divided by strength between beats.
        var contrast: Double
        /// Which beat (0...3, counted from `first`) looks like the bar's "1".
        var downbeat: Int
        /// 0...1, how clearly that beat stood out.
        var downbeatConfidence: Double

        /// Good enough to drive visuals away from the analysed clip.
        var isTrustworthy: Bool {
            steadiness <= 0.020 && contrast >= (snapped ? 2.5 : 3.5)
        }
    }

    private static let lag = 4                 // frames between compared spectra
    private static let lowHz = 180.0           // upper edge of the kick band
    private static let onsetBias = 0.006       // seconds; calibrated on click tracks

    static func analyse(samples: [Float], sampleRate: Double, hintBPM: Double? = nil) -> Fit? {
        guard let onset = onsetEnvelopes(samples, sampleRate: sampleRate) else { return nil }
        let rate = onset.rate
        let mixed = zip(onset.full, onset.low).map { $0 + 0.5 * $1 }
        guard let p0 = coarsePeriod(mixed, rate: rate, hintBPM: hintBPM) else { return nil }

        let es = smooth(mixed, sigma: 2.0)
        var (score, p, ph) = fitGrid(es, p0: p0)

        // Lock to the nearest half BPM when the fit is already that close and
        // the locked grid scores as well: most produced music sits on one.
        var bpm = 60 * rate / p
        let target = (bpm * 2).rounded() / 2
        var snapped = false
        if abs(bpm - target) / target < 0.0012 {
            let mid = ph + ((Double(es.count) / 2 - ph) / p).rounded() * p
            let ps = 60 * rate / target
            var phs = mid - (mid / ps).rounded() * ps
            if phs < 0 { phs += ps }
            let refit = refitPhase(es, period: ps, guess: phs, span: 3.0)
            if refit.score > 0.97 * score {
                p = ps
                ph = refit.phase.truncatingRemainder(dividingBy: ps)
                score = refit.score
                bpm = target
                snapped = true
            }
        }

        // On the beat or on the off-beat? The kick band decides.
        let ls = smooth(onset.low, sigma: 2.0)
        let half = (ph + p / 2).truncatingRemainder(dividingBy: p)
        if combScore(ls, period: p, phase: half) > 1.35 * combScore(ls, period: p, phase: ph),
           combScore(es, period: p, phase: half) > 0.3 * score {
            ph = half
        }

        // Steadiness: refit the phase on each third of the clip on its own.
        let third = es.count / 3
        var steadiness = 0.0
        for j in 0..<3 {
            let start = j * third
            let segment = Array(es[start..<(start + third)])
            let local = mod(ph - Double(start), p)
            let refit = refitPhase(segment, period: p, guess: local, span: min(p / 4, 8.0))
            let d = mod(refit.phase - local + p / 2, p) - p / 2
            steadiness = max(steadiness, abs(d) / rate)
        }

        let between = 0.5 * (combScore(es, period: p, phase: mod(ph + p / 4, p))
                             + combScore(es, period: p, phase: mod(ph + 3 * p / 4, p)))
        let contrast = min(999, score / (between + 1e-9))

        // Downbeat: which of the four beat positions carries the most kick.
        let beatCount = Int((Double(ls.count) - 1 - ph) / p) + 1
        var sums = [Double](repeating: 0, count: 4)
        var counts = [Int](repeating: 0, count: 4)
        for k in 0..<max(beatCount, 0) {
            let pos = ph + Double(k) * p
            sums[k % 4] += sample(ls, at: pos) + 0.3 * sample(es, at: pos)
            counts[k % 4] += 1
        }
        let means = (0..<4).map { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : 0 }
        let order = (0..<4).sorted { means[$0] > means[$1] }
        let downConfidence = (means[order[0]] - means[order[1]]) / (means[order[0]] + 1e-9)

        let mid = ph + ((Double(es.count) / 2 - ph) / p).rounded() * p
        return Fit(bpm: bpm, period: p / rate,
                   anchor: mid / rate + onset.t0, first: ph / rate + onset.t0,
                   snapped: snapped, steadiness: steadiness, contrast: contrast,
                   downbeat: order[0], downbeatConfidence: downConfidence)
    }

    // MARK: - Onset envelope

    private struct Onset {
        var full: [Double]
        var low: [Double]
        /// Envelope samples per second.
        var rate: Double
        /// Clip time of envelope sample 0.
        var t0: Double
    }

    private static func onsetEnvelopes(_ x: [Float], sampleRate sr: Double) -> Onset? {
        let n = sr >= 32000 ? 2048 : 1024
        let hop = n / 8
        guard x.count > n + hop * (lag + 64) else { return nil }
        let frames = 1 + (x.count - n) / hop
        let half = n / 2
        let log2n = vDSP_Length(n == 2048 ? 11 : 10)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }

        var window = [Float](repeating: 0, count: n)
        for i in 0..<n { window[i] = 0.5 - 0.5 * cos(2 * .pi * Float(i) / Float(n)) }

        // Log-compressed magnitude spectrogram, frames x half bins, row-major.
        var spec = [Float](repeating: 0, count: frames * half)
        var windowed = [Float](repeating: 0, count: n)
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        // vDSP's packed real FFT returns twice the textbook magnitude.
        let scale = 100.0 / Float(n / 2)

        x.withUnsafeBufferPointer { xp in
            for f in 0..<frames {
                vDSP_vmul(xp.baseAddress! + f * hop, 1, window, 1, &windowed, 1, vDSP_Length(n))
                real.withUnsafeMutableBufferPointer { rp in
                    imag.withUnsafeMutableBufferPointer { ip in
                        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                        windowed.withUnsafeBufferPointer { wp in
                            wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
                    }
                }
                for b in 0..<half {
                    spec[f * half + b] = log1pf(scale * mags[b])
                }
            }
        }

        // Half-wave rectified spectral flux against the frame `lag` back.
        let lowBins = max(2, Int(lowHz * Double(n) / sr))
        let count = frames - lag
        var full = [Double](repeating: 0, count: count)
        var low = [Double](repeating: 0, count: count)
        for i in 0..<count {
            var sumFull: Float = 0
            var sumLow: Float = 0
            let a = (i + lag) * half
            let b = i * half
            for bin in 0..<half {
                let d = spec[a + bin] - spec[b + bin]
                if d > 0 {
                    sumFull += d
                    if bin < lowBins { sumLow += d }
                }
            }
            full[i] = Double(sumFull) / Double(half)
            low[i] = Double(sumLow) / Double(lowBins)
        }

        let rate = sr / Double(hop)
        // A hit lands halfway between the two compared window centres.
        let t0 = (Double(lag * hop) + Double(n) / 2 - Double(lag * hop) / 2) / sr + onsetBias
        return Onset(full: normalise(full, rate: rate), low: normalise(low, rate: rate), rate: rate, t0: t0)
    }

    /// Removes the local average (0.75 s), keeps what rises above it, and
    /// scales to unit standard deviation.
    private static func normalise(_ e: [Double], rate: Double) -> [Double] {
        let w = Int(rate * 0.75) | 1
        let r = w / 2
        let n = e.count
        // Prefix sums over the edge-padded signal.
        var prefix = [Double](repeating: 0, count: n + 2 * r + 1)
        for i in 0..<(n + 2 * r) {
            let src = min(max(i - r, 0), n - 1)
            prefix[i + 1] = prefix[i] + e[src]
        }
        var out = [Double](repeating: 0, count: n)
        var sum = 0.0
        for i in 0..<n {
            let local = (prefix[i + w] - prefix[i]) / Double(w)
            out[i] = max(e[i] - local, 0)
            sum += out[i]
        }
        let mean = sum / Double(n)
        var variance = 0.0
        for v in out { variance += (v - mean) * (v - mean) }
        let sd = (variance / Double(n)).squareRoot()
        guard sd > 0 else { return out }
        return out.map { $0 / sd }
    }

    /// Gaussian blur, zero beyond the ends.
    private static func smooth(_ e: [Double], sigma: Double) -> [Double] {
        let r = Int(3 * sigma) + 1
        var kernel = (-r...r).map { exp(-0.5 * pow(Double($0) / sigma, 2)) }
        let total = kernel.reduce(0, +)
        kernel = kernel.map { $0 / total }
        var out = [Double](repeating: 0, count: e.count)
        for i in 0..<e.count {
            var acc = 0.0
            for j in -r...r {
                let k = i + j
                if k >= 0 && k < e.count { acc += e[k] * kernel[j + r] }
            }
            out[i] = acc
        }
        return out
    }

    // MARK: - Grid fitting

    private static func mod(_ a: Double, _ b: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: b)
        return r < 0 ? r + b : r
    }

    /// Linear interpolation at a fractional frame position.
    private static func sample(_ e: [Double], at position: Double) -> Double {
        let pos = min(max(position, 0), Double(e.count) - 1.001)
        let i = Int(pos)
        let f = pos - Double(i)
        return e[i] * (1 - f) + e[i + 1] * f
    }

    /// Mean envelope value at phase, phase + period, phase + 2·period…
    private static func combScore(_ e: [Double], period: Double, phase: Double) -> Double {
        let count = Int((Double(e.count) - 1 - phase) / period) + 1
        guard count > 0 else { return 0 }
        var sum = 0.0
        for k in 0..<count { sum += sample(e, at: phase + Double(k) * period) }
        return sum / Double(count)
    }

    /// Rough period in frames from the autocorrelation, preferring tempos
    /// near 120 BPM and folded into the hint's octave when they agree.
    private static func coarsePeriod(_ env: [Double], rate: Double, hintBPM: Double?) -> Double? {
        let n = env.count
        let lo = Int(rate * 60 / 220)
        let hi = Int(rate * 60 / 40)
        guard n > 4 * hi + 16 else { return nil }
        let mean = env.reduce(0, +) / Double(n)
        let e = env.map { $0 - mean }
        var ac = [Double](repeating: 0, count: 4 * hi + 1)
        e.withUnsafeBufferPointer { p in
            for l in 0...(4 * hi) {
                var dot = 0.0
                vDSP_dotprD(p.baseAddress!, 1, p.baseAddress! + l, 1, &dot, vDSP_Length(n - l))
                ac[l] = dot / Double(n - l)
            }
        }
        var best = lo
        var bestScore = -Double.infinity
        for l in lo...hi {
            var s = ac[l] + 0.5 * ac[2 * l] + 0.33 * ac[3 * l] + 0.25 * ac[4 * l]
            let bpm = 60 * rate / Double(l)
            s *= exp(-0.5 * pow(log2(bpm / 120.0) / 0.9, 2))
            if s > bestScore {
                bestScore = s
                best = l
            }
        }
        var period = Double(best)
        if let hintBPM, hintBPM > 0 {
            let hint = rate * 60 / hintBPM
            for ratio in [1.0, 2.0, 0.5] where abs(period * ratio / hint - 1) < 0.05 {
                period *= ratio
                break
            }
        }
        return period
    }

    /// Best (score, period, phase) in frames near the rough period.
    private static func fitGrid(_ es: [Double], p0: Double) -> (score: Double, period: Double, phase: Double) {
        var best = (score: -1.0, period: p0, phase: 0.0)
        // Coarse: ±4% in 0.05% steps, phase in whole frames.
        for i in -80...80 {
            let p = p0 * (1 + Double(i) * 0.0005)
            var ph = 0.0
            while ph < p {
                let s = combScore(es, period: p, phase: ph)
                if s > best.score { best = (s, p, ph) }
                ph += 1
            }
        }
        // Fine: ±0.08% in 0.004% steps, phase ±1.5 frames in eighths.
        let p1 = best.period
        let ph1 = best.phase
        for i in -20...20 {
            let p = p1 * (1 + Double(i) * 0.00004)
            for j in -12...12 {
                let ph = ph1 + Double(j) * 0.125
                if ph < 0 { continue }
                let s = combScore(es, period: p, phase: ph)
                if s > best.score { best = (s, p, ph) }
            }
        }
        return best
    }

    /// Best phase within ±span frames of a guess, at a fixed period.
    private static func refitPhase(_ es: [Double], period: Double, guess: Double,
                                   span: Double) -> (score: Double, phase: Double) {
        var best = (score: -1.0, phase: guess)
        let steps = Int((2 * span / 0.125).rounded())
        for j in 0...steps {
            var ph = guess - span + Double(j) * 0.125
            if ph < 0 { ph += period }
            let s = combScore(es, period: period, phase: ph)
            if s > best.score { best = (s, ph) }
        }
        return best
    }
}
