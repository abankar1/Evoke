// SoundForge: synthesizes the app's sound library from nothing but math.
//
// Every sound is computed here; nothing is sampled, recorded or copied. Output is deterministic:
// noise and timing jitter are seeded from each sound's id, so a rerun gives identical WAVs.
//
//   swift Tools/SoundForge/main.swift <wav-dir> <sounds.json>
//
// Tools/generate-sounds.sh compiles this with optimizations, runs it and converts the WAVs to
// IMA4 CAF. Use that script to regenerate the library.

import Foundation

// MARK: - Constants

let sampleRate = 22050.0
let nyquist = sampleRate / 2
/// Partials and FM sidebands stop short of Nyquist so nothing folds back as an inharmonic whine.
let bandLimit = nyquist * 0.92
let peakLevel = pow(10.0, -1.0 / 20.0)  // -1 dBFS
let shortestSeconds = 2.0
let alarmSeconds = 28.0
/// A tail this far below the peak counts as finished when trimming.
let tailFloor = pow(10.0, -50.0 / 20.0)
/// IMA4 encodes whole 64-frame packets; matching them keeps padding from changing the duration.
let imaPacketFrames = 64

func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

// MARK: - Random numbers

/// xorshift64*, seeded by FNV-1a so a sound's randomness depends only on its id.
final class Rng {
    private var state: UInt64

    init(seed: String) {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        state = hash == 0 ? 1 : hash
    }

    /// Uniform in 0..<1.
    func unit() -> Double {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return Double((state &* 0x2545f4914f6cdd1d) >> 11) / 9007199254740992.0
    }

    func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
    func noise() -> Double { unit() * 2 - 1 }
    func pick<T>(_ items: [T]) -> T { items[Int(unit() * Double(items.count))] }
}

// MARK: - Oscillators and filters

enum Wave {
    case sine, triangle, saw
    case pulse(Double)

    static let square = Wave.pulse(0.5)
}

/// Rounds off a waveform's jumps so saws and pulses don't alias.
func polyBlep(_ phase: Double, _ step: Double) -> Double {
    if phase < step {
        let x = phase / step
        return x + x - x * x - 1
    }
    if phase > 1 - step {
        let x = (phase - 1) / step
        return x * x + x + x + 1
    }
    return 0
}

func oscillator(_ wave: Wave, phase: Double, step: Double) -> Double {
    switch wave {
    case .sine:
        return sin(2 * .pi * phase)
    case .triangle:
        let shifted = phase + 0.75
        return 4 * abs(shifted - shifted.rounded(.down) - 0.5) - 1
    case .saw:
        return 2 * phase - 1 - polyBlep(phase, step)
    case .pulse(let width):
        let falling = phase + 1 - width
        return (phase < width ? 1.0 : -1.0) + polyBlep(phase, step)
            - polyBlep(falling - falling.rounded(.down), step)
    }
}

enum Band { case low, band, high }

/// Topology-preserving state-variable filter; stays stable while its cutoff sweeps.
struct Filter {
    private var state1 = 0.0
    private var state2 = 0.0

    mutating func process(_ x: Double, cutoff: Double, q: Double, band: Band) -> Double {
        let g = tan(.pi * min(max(cutoff, 20), bandLimit) / sampleRate)
        let k = 1 / q
        let a1 = 1 / (1 + g * (g + k))
        let a2 = g * a1
        let a3 = g * a2
        let v3 = x - state2
        let v1 = a1 * state1 + a2 * v3
        let v2 = state2 + a2 * state1 + a3 * v3
        state1 = 2 * v1 - state1
        state2 = 2 * v2 - state2
        switch band {
        case .low: return v2
        case .band: return v1
        case .high: return x - k * v1 - v2
        }
    }
}

/// Raised-cosine gate, so a voice never starts or stops with a step.
func gate(_ t: Double, _ dur: Double, attack: Double, release: Double) -> Double {
    guard t >= 0, t < dur else { return 0 }
    var level = 1.0
    if t < attack { level = 0.5 - 0.5 * cos(.pi * t / attack) }
    if dur - t < release { level *= 0.5 - 0.5 * cos(.pi * (dur - t) / release) }
    return level
}

// MARK: - Track

struct Partial {
    var ratio: Double
    var level: Double
    /// Seconds to fall 60 dB.
    var ring: Double
    /// Fixed offset in Hz, for the slow beating of real bells.
    var detune = 0.0
}

final class Track {
    var samples: [Double] = []
    let rng: Rng

    init(seed: String) { rng = Rng(seed: seed) }

    /// Mixes in `frames` samples of `value` starting at `time`, growing the track to fit.
    func add(at time: Double, frames: Int, _ value: (Int) -> Double) {
        let first = max(0, Int((time * sampleRate).rounded()))
        if samples.count < first + frames {
            samples.append(contentsOf: repeatElement(0, count: first + frames - samples.count))
        }
        samples.withUnsafeMutableBufferPointer { out in
            for i in 0..<frames { out[first + i] += value(i) }
        }
    }

    /// A single oscillator voice, optionally through a low-pass that can sweep over time.
    func tone(
        at time: Double = 0, dur: Double, gain: Double = 1, wave: Wave = .sine,
        attack: Double = 0.004, release: Double = 0.02,
        cutoff: ((Double) -> Double)? = nil, q: Double = 0.7,
        amp: (Double) -> Double = { _ in 1 }, freq: (Double) -> Double
    ) {
        var phase = 0.0
        var filter = Filter()
        add(at: time, frames: Int(dur * sampleRate)) { i in
            let t = Double(i) / sampleRate
            let step = min(max(freq(t), 1), bandLimit) / sampleRate
            var y = oscillator(wave, phase: phase, step: step)
            phase += step
            if phase >= 1 { phase -= 1 }
            if let cutoff { y = filter.process(y, cutoff: cutoff(t), q: q, band: .low) }
            return y * gain * amp(t) * gate(t, dur, attack: attack, release: release)
        }
    }

    /// Two-operator FM. The index is capped per sample so sidebands stay under `bandLimit`.
    func fm(
        at time: Double = 0, dur: Double, gain: Double = 1, ratio: Double,
        attack: Double = 0.004, release: Double = 0.02,
        index: (Double) -> Double, amp: (Double) -> Double = { _ in 1 }, freq: (Double) -> Double
    ) {
        var carrier = 0.0
        var modulator = 0.0
        add(at: time, frames: Int(dur * sampleRate)) { i in
            let t = Double(i) / sampleRate
            let f = min(max(freq(t), 1), bandLimit)
            let room = max(0, (bandLimit - f) / (f * ratio) - 1)
            let y = sin(2 * .pi * carrier + min(index(t), room) * sin(2 * .pi * modulator))
            carrier += f / sampleRate
            modulator += f * ratio / sampleRate
            if carrier >= 1 { carrier -= 1 }
            if modulator >= 1 { modulator -= 1 }
            return y * gain * amp(t) * gate(t, dur, attack: attack, release: release)
        }
    }

    /// Filtered noise with a cutoff that can move over time.
    func noise(
        at time: Double = 0, dur: Double, gain: Double = 1, band: Band = .band, q: Double = 1,
        attack: Double = 0.004, release: Double = 0.02,
        amp: (Double) -> Double = { _ in 1 }, cutoff: (Double) -> Double
    ) {
        var filter = Filter()
        add(at: time, frames: Int(dur * sampleRate)) { i in
            let t = Double(i) / sampleRate
            let y = filter.process(rng.noise(), cutoff: cutoff(t), q: q, band: band)
            return y * gain * amp(t) * gate(t, dur, attack: attack, release: release)
        }
    }

    /// A struck or plucked tone: all partials start together and each rings down at its own rate.
    func strike(
        _ freq: Double, at time: Double = 0, gain: Double = 1, partials: [Partial],
        attack: Double = 0.002, click: Double = 0
    ) {
        let rise = max(1, Int(attack * sampleRate))
        for partial in partials {
            let f = freq * partial.ratio + partial.detune
            guard f < bandLimit else { continue }
            let frames = max(rise + 1, Int(partial.ring * sampleRate))
            let taper = max(1, frames / 8)
            let step = 2 * .pi * f / sampleRate
            let fall = pow(0.001, 1 / Double(frames))
            var level = gain * partial.level
            var phase = 0.0
            add(at: time, frames: frames) { i in
                var y = level * sin(phase)
                if i < rise { y *= 0.5 - 0.5 * cos(.pi * Double(i) / Double(rise)) }
                if frames - i < taper { y *= Double(frames - i) / Double(taper) }
                phase += step
                level *= fall
                return y
            }
        }
        if click > 0 {
            let center = min(freq * 3, 7000)
            noise(at: time, dur: 0.02, gain: gain * click, q: 1.2, attack: 0.0005, release: 0.004,
                  amp: { exp(-$0 / 0.004) }, cutoff: { _ in center })
        }
    }
}

// MARK: - Effects

extension Track {
    var peak: Double { samples.reduce(0) { max($0, abs($1)) } }

    private func normalizeToUnity() {
        let top = peak
        guard top > 0 else { return }
        for i in samples.indices { samples[i] /= top }
    }

    /// Feedback delay. The dry signal stays as it is and the repeats ring out past the end.
    func echo(delay: Double, feedback: Double, mix: Double) {
        let frames = Int(delay * sampleRate)
        let repeats = Int(ceil(log(0.01) / log(feedback)))
        samples.append(contentsOf: repeatElement(0, count: frames * repeats))
        var wet = [Double](repeating: 0, count: samples.count)
        for i in frames..<samples.count {
            wet[i] = samples[i - frames] + feedback * wet[i - frames]
        }
        for i in samples.indices { samples[i] += mix * wet[i] }
    }

    /// Schroeder reverb: parallel damped combs feeding series all-passes.
    func reverb(mix: Double, seconds: Double = 1.2) {
        samples.append(contentsOf: repeatElement(0, count: Int(seconds * sampleRate)))
        var wet = [Double](repeating: 0, count: samples.count)
        for delay in [0.0297, 0.0371, 0.0411, 0.0437] {
            let frames = Int(delay * sampleRate)
            let feedback = pow(0.001, delay / seconds)
            var line = [Double](repeating: 0, count: frames)
            var head = 0
            var damped = 0.0
            for i in samples.indices {
                let out = line[head]
                damped += 0.35 * (out - damped)
                line[head] = samples[i] + damped * feedback
                head = (head + 1) % frames
                wet[i] += out * 0.25
            }
        }
        for delay in [0.005, 0.0017] {
            let frames = Int(delay * sampleRate)
            var line = [Double](repeating: 0, count: frames)
            var head = 0
            for i in wet.indices {
                let delayed = line[head]
                let out = delayed - 0.7 * wet[i]
                line[head] = wet[i] + 0.7 * out
                head = (head + 1) % frames
                wet[i] = out
            }
        }
        for i in samples.indices { samples[i] += mix * wet[i] }
    }

    /// Soft saturation. `amount` is the gain into a tanh curve after scaling to full level.
    func drive(_ amount: Double) {
        normalizeToUnity()
        for i in samples.indices { samples[i] = tanh(samples[i] * amount) }
    }

    /// Lo-fi: holds each sample for `hold` frames and quantizes to `levels` steps.
    func crush(hold: Int, levels: Double) {
        normalizeToUnity()
        var held = 0.0
        for i in samples.indices {
            if i % hold == 0 { held = (samples[i] * levels).rounded() / levels }
            samples[i] = held
        }
    }

    func tremolo(rate: Double, depth: Double) {
        for i in samples.indices {
            let t = Double(i) / sampleRate
            samples[i] *= 1 - depth * (0.5 + 0.5 * sin(2 * .pi * rate * t))
        }
    }

    func lowpass(_ cutoff: Double) {
        var filter = Filter()
        for i in samples.indices {
            samples[i] = filter.process(samples[i], cutoff: cutoff, q: 0.7, band: .low)
        }
    }
}

// MARK: - Mastering

/// Index just past the last sample louder than `floor`.
func audibleEnd(_ samples: [Double], floor: Double) -> Int {
    (samples.lastIndex { abs($0) > floor } ?? -1) + 1
}

func fade(_ samples: inout [Double], frames: Int, atEnd: Bool) {
    let frames = min(frames, samples.count)
    for i in 0..<frames {
        let level = 0.5 - 0.5 * cos(.pi * (Double(i) + 0.5) / Double(frames))
        samples[atEnd ? samples.count - 1 - i : i] *= level
    }
}

let imaStepTable = [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80,
    88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544,
    598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749,
    3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635,
    13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
]
let imaIndexShift = [-1, -1, -1, -1, 2, 4, 6, 8]

/// Peak after an IMA4 round trip, modelled here because the codec overshoots sharp edges.
func imaPeak(_ samples: [Double], gain: Double) -> Double {
    var predicted = 0
    var stepIndex = 0
    var peak = 0
    for (position, sample) in samples.enumerated() {
        if position % imaPacketFrames == 0 { predicted &= ~0x7f }  // Packet headers keep 9 bits.
        let step = imaStepTable[stepIndex]
        let difference = Int((sample * gain * 32767).rounded()) - predicted
        let code = min(7, abs(difference) * 4 / step)
        let delta = (2 * code + 1) * step / 8
        predicted = max(-32768, min(32767, predicted + (difference < 0 ? -delta : delta)))
        stepIndex = max(0, min(88, stepIndex + imaIndexShift[code]))
        peak = max(peak, abs(predicted))
    }
    return Double(peak) / 32768
}

/// Scales to -1 dBFS as decoded from the final IMA4 file, not just as written to the WAV.
func normalized(_ samples: [Double]) -> [Double] {
    let top = samples.reduce(0) { max($0, abs($1)) }
    guard top > 0 else { return samples }
    var gain = peakLevel / top
    for _ in 0..<3 { gain *= peakLevel / imaPeak(samples, gain: gain) }
    return samples.map { $0 * gain }
}

/// Blocks DC, trims the tail, fades both ends and normalizes to -1 dBFS.
func mastered(_ raw: [Double], longest: Double) -> [Double] {
    var out = raw
    let coefficient = exp(-2 * .pi * 25 / sampleRate)
    var previousIn = 0.0
    var previousOut = 0.0
    for i in out.indices {
        let x = out[i]
        previousOut = x - previousIn + coefficient * previousOut
        previousIn = x
        out[i] = previousOut
    }

    let top = out.reduce(0) { max($0, abs($1)) }
    let end = audibleEnd(out, floor: top * tailFloor)
    let limit = Int(longest * sampleRate)
    let truncated = end > limit
    out = Array(out.prefix(min(end, limit)))
    fade(&out, frames: Int(0.002 * sampleRate), atEnd: false)
    fade(&out, frames: Int((truncated ? 0.6 : 0.03) * sampleRate), atEnd: true)

    let shortest = Int(shortestSeconds * sampleRate)
    if out.count < shortest { out.append(contentsOf: repeatElement(0, count: shortest - out.count)) }
    let spare = (imaPacketFrames - out.count % imaPacketFrames) % imaPacketFrames
    out.append(contentsOf: repeatElement(0, count: spare))
    return normalized(out)
}

/// Repeats a finished sound inside one file, because AlarmKit plays a custom sound only once.
/// The repeat spacing stretches a little so the last repeat ends right at `alarmSeconds`.
func alarmVersion(of sound: [Double], gap: Double) -> [Double] {
    let length = imaPacketFrames * (Int(alarmSeconds * sampleRate) / imaPacketFrames)
    let audible = audibleEnd(sound, floor: peakLevel * pow(10, -36.0 / 20.0))
    let wanted = audible + Int(gap * sampleRate)
    let room = length - sound.count
    let repeats = max(1, room / wanted) + 1
    let period = Double(room) / Double(repeats - 1)
    var out = [Double](repeating: 0, count: length)
    for repeatIndex in 0..<repeats {
        let start = Int(Double(repeatIndex) * period)
        for i in sound.indices { out[start + i] += sound[i] }
    }
    return normalized(out)
}

// MARK: - Timbres

/// Builds partials from (ratio, level, share of `ring`) rows.
func partials(_ ring: Double, _ rows: [(Double, Double, Double)]) -> [Partial] {
    rows.map { Partial(ratio: $0.0, level: $0.1, ring: max(0.03, ring * $0.2)) }
}

/// Doubles each partial with a slightly detuned twin, for the slow beating of cast metal.
func shimmering(_ base: [Partial], by offset: Double) -> [Partial] {
    base.flatMap { partial -> [Partial] in
        var twin = partial
        twin.detune = offset
        twin.level *= 0.7
        return [partial, twin]
    }
}

enum Timbre {
    static func churchBell(_ ring: Double) -> [Partial] {
        shimmering(partials(ring, [
            (0.5, 0.35, 1), (1, 0.7, 0.75), (1.2, 0.55, 0.6), (1.5, 0.25, 0.5), (2, 1, 0.5),
            (2.5, 0.3, 0.35), (3, 0.3, 0.3), (4, 0.25, 0.22), (5.33, 0.12, 0.15),
        ]), by: 1.1)
    }
    static func templeBell(_ ring: Double) -> [Partial] {
        shimmering(partials(ring, [
            (1, 1, 1), (1.87, 0.5, 0.8), (2.74, 0.45, 0.6), (3.76, 0.3, 0.45), (5.13, 0.18, 0.3),
            (6.9, 0.1, 0.2),
        ]), by: 0.6)
    }
    static func handBell(_ ring: Double) -> [Partial] {
        partials(ring, [
            (1, 1, 1), (2, 0.45, 0.7), (3.01, 0.3, 0.5), (4.2, 0.18, 0.35), (5.43, 0.1, 0.22),
            (6.8, 0.06, 0.15),
        ])
    }
    static func tubular(_ ring: Double) -> [Partial] {
        partials(ring, [
            (1, 0.8, 1), (2.76, 1, 0.8), (5.4, 0.5, 0.5), (8.93, 0.25, 0.3), (13.34, 0.1, 0.18),
        ])
    }
    static func glass(_ ring: Double) -> [Partial] {
        partials(ring, [
            (1, 1, 1), (2.32, 0.5, 0.6), (4.25, 0.25, 0.4), (6.63, 0.12, 0.25), (9.38, 0.06, 0.15),
        ])
    }
    static func crystal(_ ring: Double) -> [Partial] {
        partials(ring, [
            (1, 1, 1), (2, 0.2, 0.5), (3, 0.35, 0.8), (4.16, 0.12, 0.3), (6, 0.1, 0.25), (8, 0.05, 0.15),
        ])
    }
    static func metalBar(_ ring: Double) -> [Partial] {
        partials(ring, [
            (1, 1, 1), (1.58, 0.7, 0.7), (2.24, 0.6, 0.5), (2.92, 0.5, 0.4), (3.7, 0.3, 0.3),
        ])
    }
    static func triangleBar(_ ring: Double) -> [Partial] {
        partials(ring, [
            (1, 0.6, 1), (2.76, 0.8, 0.9), (5.4, 0.7, 0.7), (8.93, 0.5, 0.5), (13.34, 0.3, 0.35),
        ])
    }
    static func cowbell(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (1.48, 0.8, 0.9), (2.7, 0.3, 0.4), (3.9, 0.12, 0.25)])
    }
    static func wood(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (2.7, 0.4, 0.5), (5.2, 0.12, 0.25)])
    }
    static func marimba(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (3.93, 0.35, 0.35), (9.6, 0.1, 0.12)])
    }
    static func vibes(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (4, 0.3, 0.4), (10, 0.06, 0.1)])
    }
    static func xylophone(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (3, 0.5, 0.5), (6.2, 0.2, 0.25), (9.6, 0.08, 0.12)])
    }
    static func celesta(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (4, 0.4, 0.3), (8, 0.1, 0.12)])
    }
    static func musicBox(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (2, 0.15, 0.5), (3, 0.1, 0.3), (5.4, 0.35, 0.25), (8.9, 0.12, 0.12)])
    }
    static func kalimba(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (2, 0.1, 0.4), (5.4, 0.2, 0.12), (9.1, 0.07, 0.08)])
    }
    static func steelPan(_ ring: Double) -> [Partial] {
        partials(ring, [(1, 1, 1), (2, 0.6, 0.7), (3, 0.25, 0.5), (4, 0.12, 0.3), (5, 0.08, 0.2)])
    }
    /// A harmonic string: upper partials are quieter and die sooner. Lower `dull` is brighter.
    static func string(_ ring: Double, dull: Double) -> [Partial] {
        (1...10).map { k in
            Partial(ratio: Double(k), level: pow(Double(k), -dull), ring: ring / pow(Double(k), 0.6))
        }
    }
}

// MARK: - Instruments

typealias Instrument = (_ track: Track, _ midi: Double, _ time: Double, _ velocity: Double) -> Void

/// Anything struck: high notes ring a little shorter, as they do on real bars and tines.
func mallet(_ timbre: [Partial], click: Double = 0.1, attack: Double = 0.002) -> Instrument {
    { track, midi, time, velocity in
        let shorter = pow(2, (72 - midi) / 30)
        let scaled = timbre.map { partial -> Partial in
            var partial = partial
            partial.ring *= shorter
            return partial
        }
        track.strike(hz(midi), at: time, gain: velocity, partials: scaled, attack: attack, click: click)
    }
}

/// Soft electric piano: gentle FM that loses its brightness as it decays.
let electricPiano: Instrument = { track, midi, time, velocity in
    track.fm(at: time, dur: 1.8, gain: velocity * 0.8, ratio: 1, attack: 0.003, release: 0.12,
             index: { 0.15 + 1.5 * velocity * exp(-$0 / 0.3) }, amp: { exp(-$0 / 0.6) },
             freq: { _ in hz(midi) })
    track.strike(hz(midi) * 7, at: time, gain: velocity * 0.08,
                 partials: [Partial(ratio: 1, level: 1, ring: 0.16)])
}

/// Subtractive pluck: the filter snaps shut, as on a classic analog synth lead.
func synthPluck(_ wave: Wave = .saw, length: Double = 0.5, bright: Double = 3000) -> Instrument {
    { track, midi, time, velocity in
        let f = hz(midi)
        track.tone(at: time, dur: length, gain: velocity * 0.5, wave: wave, attack: 0.002,
                   release: length * 0.2, cutoff: { f + bright * exp(-$0 / (length * 0.22)) }, q: 1.1,
                   amp: { exp(-$0 / (length * 0.4)) }, freq: { _ in f })
    }
}

/// Square-wave game console voice.
func chip(_ wave: Wave = .square, length: Double = 0.14) -> Instrument {
    { track, midi, time, velocity in
        track.tone(at: time, dur: length, gain: velocity * 0.4, wave: wave, attack: 0.002,
                   release: 0.02, amp: { exp(-$0 / (length * 1.2)) }, freq: { _ in hz(midi) })
    }
}

/// Detuned saws behind a filter that opens on the attack, like a small brass section.
func brass(length: Double) -> Instrument {
    { track, midi, time, velocity in
        for detune in [-0.07, 0, 0.08] {
            let f = hz(midi + detune)
            track.tone(at: time, dur: length, gain: velocity * 0.28, wave: .saw, attack: 0.03,
                       release: 0.08, cutoff: { f * 2 + 2600 * (1 - exp(-$0 / 0.05)) * exp(-$0 / 0.5) },
                       q: 0.9, freq: { t in f * (1 + 0.003 * sin(2 * .pi * 5.5 * t) * min(1, t * 3)) })
        }
    }
}

// MARK: - Phrases

let rest = Double.nan

extension Track {
    /// Plays semitone offsets from `root`, one per `step`; `rest` skips a step. Returns the end time.
    @discardableResult
    func play(
        _ notes: [Double], root: Double, step: Double, at start: Double = 0, gain: Double = 1,
        _ instrument: Instrument
    ) -> Double {
        for (i, note) in notes.enumerated() where !note.isNaN {
            let accent = i % 4 == 0 ? 1.0 : 0.82
            let jitter = i == 0 ? 0 : rng.range(-0.004, 0.004)
            instrument(self, root + note, start + Double(i) * step + jitter,
                       gain * accent * rng.range(0.93, 1))
        }
        return start + Double(notes.count) * step
    }
}

func every(_ interval: Double, count: Int, from start: Double = 0) -> [Double] {
    (0..<count).map { start + Double($0) * interval }
}

// MARK: - Catalog

enum Group: String { case practical, fun, whacky }

struct Sound {
    let id: String
    let name: String
    let group: Group
    let hasAlarm: Bool
    let longest: Double
    let compose: (Track) -> Void
}

var catalog: [Sound] = []

func add(
    _ id: String, _ name: String, _ group: Group, alarm: Bool = false, longest: Double = 6,
    compose: @escaping (Track) -> Void
) {
    catalog.append(Sound(id: id, name: name, group: group, hasAlarm: alarm, longest: longest,
                         compose: compose))
}

// MARK: - Practical: bells and chimes

func bell(
    _ id: String, _ name: String, _ group: Group = .practical, timbre: [Partial], pitch: Double,
    times: [Double], notes: [Double] = [0], click: Double = 0.12, room: Double = 0.18, drive: Double = 0,
    alarm: Bool = false, longest: Double = 5
) {
    add(id, name, group, alarm: alarm, longest: longest) { track in
        for (i, time) in times.enumerated() {
            track.strike(hz(pitch + notes[i % notes.count]), at: time, gain: i % 2 == 0 ? 1 : 0.85,
                         partials: timbre, click: click)
        }
        if drive > 0 { track.drive(drive) }
        track.reverb(mix: room, seconds: 1.4)
    }
}

func windChime(
    _ id: String, _ name: String, timbre: [Partial], root: Double, notes: [Double], hits: Int,
    seconds: Double
) {
    add(id, name, .practical, longest: seconds + 1.5) { track in
        track.noise(dur: seconds + 0.6, gain: 0.05, band: .low, attack: 0.5, release: 0.8,
                    amp: { 0.6 + 0.4 * sin(2 * .pi * 0.7 * $0) }, cutoff: { _ in 800 })
        for hit in 0..<hits {
            let time = hit == 0 ? 0.05 : track.rng.range(0.1, seconds)
            track.strike(hz(root + track.rng.pick(notes)), at: time, gain: track.rng.range(0.45, 1),
                         partials: timbre, click: 0.05)
        }
        track.reverb(mix: 0.2, seconds: 1.2)
    }
}

bell("bell-classic", "Classic Bell", timbre: Timbre.churchBell(4), pitch: 72,
     times: [0, 1.1, 2.2], alarm: true)
bell("bell-classic-twice", "Classic Bell Twice", timbre: Timbre.churchBell(4), pitch: 72,
     times: [0, 1.1], alarm: true)
bell("bell-classic-once", "Classic Bell Once", timbre: Timbre.churchBell(4), pitch: 72,
     times: [0], alarm: true)
bell("bell-brass-hand", "Brass Hand Bell", timbre: Timbre.handBell(1.4), pitch: 81,
     times: [0, 0.18, 0.36, 0.95, 1.13, 1.31], alarm: true, longest: 3.5)
bell("bell-temple", "Temple Bell", timbre: Timbre.templeBell(7), pitch: 64, times: [0], click: 0.25,
     room: 0.3, longest: 7)
bell("bell-front-desk", "Front Desk Bell", timbre: Timbre.handBell(2.4), pitch: 94, times: [0, 1],
     longest: 3.5)
bell("bell-bicycle", "Bicycle Bell", timbre: Timbre.crystal(0.9), pitch: 97,
     times: [0, 0.13, 0.7, 0.83, 1.4, 1.53], click: 0.2, longest: 3.5)
bell("bell-harbor", "Harbor Ship Bell", timbre: Timbre.churchBell(3), pitch: 77,
     times: [0, 0.38, 1.25, 1.63], alarm: true, longest: 4.5)
bell("bell-village-tower", "Village Tower", timbre: Timbre.churchBell(4.5), pitch: 65,
     times: every(0.85, count: 4), notes: [0, 5, 3, 7], room: 0.3, alarm: true, longest: 6.5)
bell("bell-schoolyard", "Schoolyard Ringer", timbre: Timbre.handBell(0.5), pitch: 86,
     times: every(0.055, count: 44), click: 0.25, room: 0.12, alarm: true, longest: 3.5)

bell("chime-two-tone-door", "Two-Tone Doorbell", timbre: Timbre.vibes(2.4), pitch: 76,
     times: [0, 0.62], notes: [0, -5], click: 0.08, alarm: true, longest: 4)
bell("chime-hotel-lobby", "Hotel Lobby", timbre: Timbre.glass(2), pitch: 74,
     times: [0, 0.24, 0.48], notes: [0, 7, 12], click: 0.06, longest: 4)
bell("chime-terminal", "Terminal Announcement", timbre: Timbre.vibes(2.6), pitch: 72,
     times: every(0.42, count: 4), notes: [0, 4, 9, 7], click: 0.05, room: 0.3, longest: 5)
bell("chime-gentle-triad", "Gentle Triad", timbre: Timbre.celesta(2.2), pitch: 72,
     times: [0, 0.16, 0.32], notes: [0, 4, 7], click: 0.05, longest: 3.5)
bell("chime-open-fifth", "Open Fifth", timbre: Timbre.crystal(2.6), pitch: 69,
     times: every(0.5, count: 4), notes: [0, 7], longest: 4.5)
bell("chime-crystal-stairs", "Crystal Stairs", timbre: Timbre.crystal(1.8), pitch: 79,
     times: every(0.11, count: 8), notes: [0, 2, 4, 7, 9, 12, 14, 16], click: 0.05, longest: 3.5)
bell("chime-glass-ripple", "Glass Ripple", timbre: Timbre.glass(1.6), pitch: 84,
     times: every(0.09, count: 9), notes: [19, 16, 14, 12, 9, 7, 4, 2, 0], click: 0.04, longest: 3)
bell("chime-soft-arrival", "Soft Arrival", timbre: Timbre.vibes(3), pitch: 67,
     times: [0, 0.3, 0.6], notes: [0, 7, 16], click: 0.04, room: 0.28, longest: 4.5)
bell("chime-morning-dew", "Morning Dew", timbre: Timbre.triangleBar(1.6), pitch: 88,
     times: [0, 0.4, 0.6, 1.1], notes: [0, 5, 7, 12], click: 0.03, longest: 3.5)
bell("chime-evening-halo", "Evening Halo", timbre: Timbre.templeBell(3), pitch: 72, times: [0, 0.7],
     notes: [0, 7], click: 0.05, room: 0.3, longest: 4.5)
windChime("chime-porch-steel", "Porch Wind Chimes", timbre: Timbre.tubular(1.8), root: 79,
          notes: [0, 2, 5, 7, 10, 12], hits: 12, seconds: 3.6)
windChime("chime-bamboo-breeze", "Bamboo Breeze", timbre: Timbre.wood(0.5), root: 72,
          notes: [0, 3, 5, 7, 10], hits: 15, seconds: 3.2)

// MARK: - Practical: digital beeps

struct Beep {
    var hz: Double
    var on: Double
    var off: Double
}

func pips(_ freqs: [Double], on: Double, off: Double) -> [Beep] {
    freqs.map { Beep(hz: $0, on: on, off: off) }
}

func beeps(
    _ id: String, _ name: String, _ pattern: [Beep], cycles: Int = 3, pause: Double = 0.4,
    wave: Wave = .square, cutoff: Double = 4800, alarm: Bool = false
) {
    add(id, name, .practical, alarm: alarm, longest: 7) { track in
        var time = 0.0
        for _ in 0..<cycles {
            for beep in pattern {
                track.tone(at: time, dur: beep.on, wave: wave, attack: 0.003, release: 0.008,
                           cutoff: { _ in cutoff }, freq: { _ in beep.hz })
                time += beep.on + beep.off
            }
            time += pause
        }
        track.reverb(mix: 0.06, seconds: 0.3)
    }
}

func morse(_ id: String, _ name: String, message: String, tone: Double, unit: Double, alarm: Bool) {
    let code: [Character: String] = [
        "A": ".-", "E": ".", "K": "-.-", "P": ".--.", "U": "..-", "W": ".--",
    ]
    add(id, name, .practical, alarm: alarm, longest: 7) { track in
        var time = 0.0
        for letter in message {
            guard let symbols = code[letter] else {
                time += unit * 4
                continue
            }
            for symbol in symbols {
                let length = symbol == "." ? unit : unit * 3
                track.tone(at: time, dur: length, attack: 0.005, release: 0.008, freq: { _ in tone })
                time += length + unit
            }
            time += unit * 2
        }
        track.reverb(mix: 0.08, seconds: 0.3)
    }
}

beeps("beep-double", "Double Beep", pips([1250, 1250], on: 0.09, off: 0.07), pause: 0.45, alarm: true)
beeps("beep-bedside", "Bedside Clock", pips([2050, 2050, 2050, 2050], on: 0.06, off: 0.06),
      pause: 0.4, alarm: true)
beeps("beep-microwave", "Microwave Done", pips([1870, 1870, 1870], on: 0.32, off: 0.18), cycles: 2,
      pause: 0.3)
beeps("beep-wristwatch", "Wristwatch Chirp", pips([4100, 4100], on: 0.035, off: 0.05), cycles: 4,
      pause: 0.5)
beeps("beep-pager", "Retro Pager", pips([1700, 2300, 1700, 2300], on: 0.09, off: 0.02), pause: 0.3)
beeps("beep-reversing", "Reversing Truck", pips([1040], on: 0.5, off: 0.5), pause: 0, alarm: true)
beeps("beep-vitals", "Vitals Monitor", pips([880], on: 0.13, off: 0.85), cycles: 3, pause: 0,
      wave: .sine)
beeps("beep-two-tone", "Two-Tone Alert", pips([990, 740], on: 0.24, off: 0), cycles: 4, pause: 0.12,
      wave: .triangle, alarm: true)
beeps("beep-rising-pips", "Rising Pips", pips([800, 1000, 1250, 1600], on: 0.08, off: 0.05),
      pause: 0.35)
beeps("beep-falling-pips", "Falling Pips", pips([1600, 1250, 1000, 800], on: 0.08, off: 0.05),
      pause: 0.35, wave: .triangle)
beeps("beep-starting-lights", "Starting Lights",
      pips([880, 880, 880], on: 0.18, off: 0.6) + [Beep(hz: 1760, on: 0.9, off: 0)], cycles: 1,
      wave: .triangle)
beeps("beep-soft-sine", "Soft Sine Pulse", pips([660, 880], on: 0.16, off: 0.1), pause: 0.5, wave: .sine)
morse("beep-morse-wake", "Morse Wake Up", message: "WAKE UP", tone: 760, unit: 0.06, alarm: true)

add("beep-deep-sonar", "Deep Sonar Ping", .practical, alarm: true, longest: 5) { track in
    for time in [0.0, 1.9] {
        track.tone(at: time, dur: 1, gain: 0.8, release: 0.3, amp: { exp(-$0 / 0.22) }, freq: { _ in 1180 })
        track.tone(at: time, dur: 1, gain: 0.2, release: 0.3, amp: { exp(-$0 / 0.14) }, freq: { _ in 2360 })
    }
    track.echo(delay: 0.31, feedback: 0.42, mix: 0.4)
    track.reverb(mix: 0.3, seconds: 1.6)
}

add("beep-desk-phone", "Desk Phone Trill", .practical, alarm: true) { track in
    for time in [0, 0.55, 1.75, 2.3] {
        track.tone(at: time, dur: 0.42, wave: .triangle, attack: 0.01, release: 0.03,
                   freq: { Int($0 * 40) % 2 == 0 ? 1180 : 940 })
    }
    track.reverb(mix: 0.07, seconds: 0.3)
}

add("beep-keypad-dial", "Keypad Dial", .practical) { track in
    let rows = [697.0, 770, 852, 941]
    let columns = [1209.0, 1336, 1477]
    let keys = [(0, 2), (2, 0), (1, 1), (3, 1), (0, 0), (2, 2), (1, 2), (1, 0), (2, 1), (0, 1)]
    for (i, key) in keys.enumerated() {
        let time = Double(i) * 0.21 + (i > 2 ? 0.25 : 0) + (i > 5 ? 0.15 : 0)
        track.tone(at: time, dur: 0.13, gain: 0.5, attack: 0.004, release: 0.008, freq: { _ in rows[key.0] })
        track.tone(at: time, dur: 0.13, gain: 0.5, attack: 0.004, release: 0.008, freq: { _ in columns[key.1] })
    }
    track.reverb(mix: 0.05, seconds: 0.3)
}

// MARK: - Practical: marimba melodies

func marimbaTune(
    _ slug: String, _ name: String, root: Double, step: Double, _ notes: [Double], alarm: Bool = false
) {
    add("marimba-\(slug)", name, .practical, alarm: alarm, longest: 5) { track in
        let bar = mallet(Timbre.marimba(1.1), click: 0.14, attack: 0.003)
        track.play(notes, root: root, step: step, bar)
        let bass = notes.enumerated().map { $0.offset % 4 == 0 ? $0.element - 12 : rest }
        track.play(bass, root: root, step: step, gain: 0.55, bar)
        track.reverb(mix: 0.12, seconds: 0.9)
    }
}

marimbaTune("morning-steps", "Morning Steps", root: 77, step: 0.16,
            [0, 4, 7, 12, rest, 9, 7, 4, 7, rest, 12], alarm: true)
marimbaTune("sunlit-porch", "Sunlit Porch", root: 79, step: 0.15, [0, 2, 4, 7, 4, 9, 7, 12, rest, 7, 12])
marimbaTune("coffee-walk", "Coffee Walk", root: 74, step: 0.18, [7, 5, 4, 0, 2, 4, rest, 7, 9, 7])
marimbaTune("garden-gate", "Garden Gate", root: 69, step: 0.17, [0, 3, 7, 10, 7, 3, 5, 0, rest, 12])
marimbaTune("tiptoe-stairs", "Tiptoe Stairs", root: 72, step: 0.13,
            [0, 0, 7, rest, 5, 4, rest, 2, 0, rest, 7, 12])
marimbaTune("lazy-river", "Lazy River Bend", root: 76, step: 0.22, [12, 7, 9, 4, 7, 2, 4, 0])
marimbaTune("bright-idea", "Bright Idea", root: 72, step: 0.12,
            [0, 4, 7, 9, 12, 16, 12, 9, 7, 12, rest, 12], alarm: true)
marimbaTune("market-day", "Market Day", root: 72, step: 0.15,
            [0, 7, 4, 7, 5, 9, 7, 12, rest, 11, 12], alarm: true)

// MARK: - Practical: soft keys

func keys(
    _ id: String, _ name: String, _ instrument: @escaping Instrument, root: Double,
    chords: [[Double]], step: Double, roll: Double = 0.035, alarm: Bool = false
) {
    add(id, name, .practical, alarm: alarm, longest: 5.5) { track in
        for (i, chord) in chords.enumerated() {
            for (j, note) in chord.enumerated() {
                instrument(track, root + note, Double(i) * step + Double(j) * roll,
                           0.75 * track.rng.range(0.9, 1))
            }
        }
        track.reverb(mix: 0.22, seconds: 1.5)
    }
}

keys("keys-first-light", "First Light", electricPiano, root: 72,
     chords: [[0, 7, 11, 16], [5, 9, 12, 16]], step: 1.2)
keys("keys-rainy-window", "Rainy Window", electricPiano, root: 69,
     chords: [[0, 7, 12, 15], [-4, 3, 8, 12], [-2, 5, 10, 14]], step: 0.95)
keys("keys-slow-sunrise", "Slow Sunrise", mallet(Timbre.vibes(3), click: 0.03), root: 74,
     chords: [[0, 4, 7], [2, 5, 9], [4, 7, 12, 16]], step: 0.8, roll: 0.06)
keys("keys-warm-welcome", "Warm Welcome", electricPiano, root: 65,
     chords: [[0, 4, 7, 12], [5, 9, 12, 17]], step: 0.7, alarm: true)
keys("keys-low-tide", "Low Tide", mallet(Timbre.string(3.2, dull: 1.5), click: 0.02), root: 67,
     chords: [[0, 7, 12, 16], [-3, 4, 9, 12], [2, 9, 14, 17]], step: 1, roll: 0.09)
keys("keys-night-lamp", "Night Lamp", mallet(Timbre.celesta(2.4), click: 0.03), root: 72,
     chords: [[0, 3, 7], [-2, 2, 5], [-4, 0, 3]], step: 0.6, roll: 0.05)
keys("keys-open-door", "Open Door", mallet(Timbre.string(2.4, dull: 1.2), click: 0.03), root: 74,
     chords: [[0, 5, 7], [0, 4, 7, 12]], step: 0.9, roll: 0.05)
keys("keys-quiet-focus", "Quiet Focus", electricPiano, root: 69,
     chords: [[0, 3, 7, 10], [-7, 0, 3, 7]], step: 1.1, roll: 0.08)

// MARK: - Practical: timers and clocks

bell("timer-kitchen-ring", "Kitchen Timer Ring", timbre: Timbre.metalBar(0.35), pitch: 91,
     times: every(0.04, count: 55), click: 0.3, room: 0.06, alarm: true, longest: 3.5)
bell("timer-practice-block", "Practice Block", timbre: Timbre.wood(0.12), pitch: 84,
     times: every(0.5, count: 5), notes: [12, 0, 0, 0], click: 0.2, room: 0.08, drive: 4, longest: 3.5)
bell("timer-singing-bowl", "Singing Bowl",
     timbre: shimmering(partials(6, [(1, 1, 1), (2.71, 0.6, 0.7), (5.12, 0.3, 0.4), (8.3, 0.12, 0.25)]), by: 0.9),
     pitch: 72, times: [0], click: 0.05, room: 0.2, alarm: true, longest: 6)

add("timer-egg-ticks", "Egg Timer Ticks", .practical, longest: 4.5) { track in
    var time = 0.0
    var gap = 0.22
    while time < 2.2 {
        track.strike(hz(88), at: time, gain: 0.35, partials: Timbre.wood(0.05), click: 0.5)
        time += gap
        gap *= 0.97
    }
    track.strike(hz(84), at: time + 0.1, gain: 0.6, partials: Timbre.handBell(1.4), click: 0.1)
    track.drive(2.5)
    track.reverb(mix: 0.1, seconds: 0.6)
}

add("timer-mantel-clock", "Mantel Clock", .practical, longest: 5.5) { track in
    for (i, time) in every(0.5, count: 4).enumerated() {
        track.strike(i % 2 == 0 ? 1900 : 1500, at: time, gain: 0.4, partials: Timbre.wood(0.06), click: 0.5)
    }
    track.strike(hz(69), at: 2, partials: Timbre.churchBell(2.8), click: 0.08)
    track.strike(hz(69), at: 3.1, gain: 0.85, partials: Timbre.churchBell(2.8), click: 0.08)
    track.drive(2.5)
    track.reverb(mix: 0.15, seconds: 1)
}

add("timer-wood-knock", "Knock on Wood", .practical, longest: 3) { track in
    for time in [0, 0.17, 0.34, 1.1, 1.27, 1.44] {
        track.strike(track.rng.range(500, 580), at: time, partials: Timbre.wood(0.16), click: 0.9)
    }
    track.drive(3)
    track.reverb(mix: 0.12, seconds: 0.5)
}

add("timer-typewriter", "Typewriter Return", .practical, longest: 4) { track in
    var time = 0.0
    for _ in 0..<9 {
        track.noise(at: time, dur: 0.05, gain: 0.8, band: .high, attack: 0.001, release: 0.01,
                    amp: { exp(-$0 / 0.012) }, cutoff: { _ in 2200 })
        track.strike(track.rng.range(210, 270), at: time, gain: 0.3, partials: Timbre.wood(0.07))
        time += track.rng.range(0.09, 0.2)
    }
    track.noise(at: time + 0.1, dur: 0.35, gain: 0.35, attack: 0.02, release: 0.08, cutoff: { 900 + $0 * 2800 })
    track.strike(hz(93), at: time + 0.48, gain: 0.8, partials: Timbre.handBell(1.5), click: 0.1)
    track.reverb(mix: 0.08, seconds: 0.5)
}

add("timer-hourglass", "Hourglass Finish", .practical, longest: 5) { track in
    track.noise(dur: 2.3, gain: 0.3, band: .high, attack: 0.3, release: 0.8,
                amp: { 1 - $0 / 2.6 }, cutoff: { _ in 3800 })
    track.strike(hz(79), at: 2.15, gain: 0.8, partials: Timbre.vibes(2.2), click: 0.04)
    track.strike(hz(86), at: 2.45, gain: 0.7, partials: Timbre.vibes(2.2), click: 0.04)
    track.reverb(mix: 0.2, seconds: 1)
}

add("timer-meditation-gong", "Meditation Gong", .practical, alarm: true, longest: 7) { track in
    let modes = [(1.0, 1.0), (1.41, 0.7), (1.83, 0.55), (2.31, 0.5), (2.89, 0.42), (3.57, 0.34),
                 (4.46, 0.26), (5.5, 0.18), (6.9, 0.12)]
    for (i, mode) in modes.enumerated() {
        let rise = 0.03 + Double(i) * 0.05
        let life = 2.2 - Double(i) * 0.17
        track.tone(dur: 6.4, gain: mode.1 * 0.45, attack: rise, release: 1, amp: { exp(-$0 / life) },
                   freq: { 294 * mode.0 * (1 + 0.0015 * sin(2 * .pi * 0.9 * $0 + Double(i))) })
    }
    track.noise(dur: 0.3, gain: 0.25, attack: 0.002, release: 0.1, amp: { exp(-$0 / 0.08) }, cutoff: { _ in 1100 })
    track.reverb(mix: 0.2, seconds: 1.5)
}

// MARK: - Fun: tunes

/// A melody on one instrument. `bass` plays quietly every `bassEvery` steps, an octave down.
func tune(
    _ id: String, _ name: String, _ instrument: @escaping Instrument, root: Double, step: Double,
    _ notes: [Double], bass: [Double] = [], bassEvery: Int = 4, echo: Double = 0, room: Double = 0.15,
    alarm: Bool = false, longest: Double = 5
) {
    add(id, name, .fun, alarm: alarm, longest: longest) { track in
        track.play(notes, root: root, step: step, instrument)
        if !bass.isEmpty {
            let steps = stride(from: 0, to: notes.count, by: bassEvery)
            for (i, position) in steps.enumerated() {
                instrument(track, root - 12 + bass[i % bass.count], Double(position) * step, 0.5)
            }
        }
        if echo > 0 { track.echo(delay: step * 3, feedback: 0.35, mix: echo) }
        track.reverb(mix: room, seconds: 1)
    }
}

let warmSaw = synthPluck(.saw, length: 0.5, bright: 2800)
let hollowPulse = synthPluck(.pulse(0.3), length: 0.45, bright: 2200)
let softTriangle = synthPluck(.triangle, length: 0.6, bright: 1500)
let nylon = mallet(Timbre.string(1.6, dull: 1.1), click: 0.05)

tune("arp-sunrise-climb", "Sunrise Climb", warmSaw, root: 60, step: 0.1,
     [0, 4, 7, 11, 12, 16, 19, 23, 24, rest, 24, rest, 19, 24], echo: 0.25, alarm: true)
tune("arp-neon-drive", "Neon Drive", hollowPulse, root: 57, step: 0.09,
     [0, 7, 12, 15, 19, 15, 12, 7, 0, 7, 12, 15, 19, 24, 27, 24], echo: 0.3)
tune("arp-soda-fizz", "Soda Fizz", chip(.pulse(0.25), length: 0.09), root: 72, step: 0.06,
     [0, 4, 7, 12, 7, 4, 2, 5, 9, 14, 9, 5, 4, 7, 12, 16, 12, 7, 4, 7, 12, 16, 19, 24], room: 0.1)
tune("arp-moonlit-pool", "Moonlit Pool", electricPiano, root: 64, step: 0.17,
     [0, 7, 12, 14, 19, 14, 12, 7, 5, 12, 17, 19], echo: 0.2, room: 0.25)
tune("arp-kite-string", "Kite String", nylon, root: 62, step: 0.11,
     [0, 2, 7, 9, 14, 12, 9, 7, 14, 16, 19], room: 0.18)
tune("arp-lemon-drop", "Lemon Drop", softTriangle, root: 69, step: 0.1,
     [0, 3, 7, 12, 15, 12, 7, 3, 2, 5, 10, 14, 17, 14, 10, 5], echo: 0.2)
tune("arp-city-lights", "City Lights", hollowPulse, root: 60, step: 0.12,
     [0, 10, 15, 19, 22, 19, 15, 10, -2, 8, 12, 15, 20], echo: 0.3, room: 0.2)
tune("arp-cloud-hop", "Cloud Hop", mallet(Timbre.celesta(1.4), click: 0.04), root: 79, step: 0.12,
     [0, 7, 4, 12, 7, 16, 12, 19, rest, 24], echo: 0.2)
tune("arp-gold-rush", "Gold Rush", warmSaw, root: 67, step: 0.08,
     [0, 4, 7, 12, 16, 12, 7, 4, 5, 9, 12, 17, 21, 17, 12, 9, 7, 11, 14, 19, 23, 26, 24],
     echo: 0.15, alarm: true)
tune("arp-dream-loop", "Dream Loop", electricPiano, root: 60, step: 0.21,
     [0, 11, 7, 14, 4, 16, 7, 19], echo: 0.25, room: 0.25)

let musicBoxTine = mallet(Timbre.musicBox(1.9), click: 0.06)

tune("musicbox-nursery-window", "Nursery Window", musicBoxTine, root: 84, step: 0.25,
     [0, 4, 7, 12, 7, 4, 5, 9, 7, 4, 2, 0], bass: [0, 5, 7, 0], bassEvery: 3, room: 0.2)
tune("musicbox-tin-soldier", "Tin Soldier's Nap", musicBoxTine, root: 81, step: 0.24,
     [7, 7, 9, 7, 4, 0, 2, 4, 5, 4, 2, 0], bass: [0, 0, 7, 0], bassEvery: 3, room: 0.2)
tune("musicbox-attic-trinket", "Attic Trinket", musicBoxTine, root: 83, step: 0.28,
     [0, 3, 7, 8, 7, 3, 5, 3, 2, 0], bass: [0, 8, 7, 0], bassEvery: 3, room: 0.22)
tune("musicbox-porcelain-dancer", "Porcelain Dancer", musicBoxTine, root: 86, step: 0.22,
     [12, 11, 9, 7, 9, 11, 12, 7, 4, 5, 4, 2, 0], bass: [0, 7, 5, 0], bassEvery: 3, room: 0.2)
tune("musicbox-snow-globe", "Snow Globe", musicBoxTine, root: 88, step: 0.27,
     [0, 2, 4, 7, 4, 2, 9, 7, 4, 2, 0], bass: [0, 9, 7, 0], bassEvery: 3, room: 0.25)
tune("musicbox-little-carousel", "Little Carousel", musicBoxTine, root: 84, step: 0.19,
     [0, 4, 7, 4, 2, 5, 9, 5, 4, 7, 12, 7, 5, 4, 2, 0], bass: [0, 5, 7, 0], alarm: true)
tune("musicbox-lullaby-drawer", "Lullaby Drawer", musicBoxTine, root: 79, step: 0.3,
     [4, 0, 4, 7, 4, 7, 9, 7, 4, 2, 4, 0], bass: [0, 5, 0, 7], bassEvery: 3, room: 0.25, longest: 5.5)
tune("musicbox-ribbon-spool", "Ribbon Spool", musicBoxTine, root: 86, step: 0.23,
     [7, 9, 7, 4, 5, 4, 0, 2, 4, 7, 12], bass: [0, 5, 0, 7], bassEvery: 3, room: 0.2)
tune("musicbox-clockwork-moth", "Clockwork Moth", musicBoxTine, root: 90, step: 0.21,
     [0, 5, 7, 10, 7, 5, 3, 2, 0, rest, 12], bass: [0, 10, 5, 0], bassEvery: 3, room: 0.18)
tune("musicbox-paper-lantern", "Paper Lantern", musicBoxTine, root: 81, step: 0.26,
     [0, 2, 4, 7, 9, 7, 4, 2, 0, rest, 12], bass: [0, 7, 9, 0], bassEvery: 3, room: 0.22)

let thumbTine = mallet(Timbre.kalimba(1.7), click: 0.1, attack: 0.004)
let panDrum = mallet(Timbre.steelPan(1.4), click: 0.06, attack: 0.003)

tune("kalimba-river-stones", "River Stones", thumbTine, root: 74, step: 0.16,
     [0, 7, 4, 12, 9, 7, 4, 2, 0, rest, 7, 12], room: 0.18)
tune("kalimba-sunset-hut", "Sunset Hut", thumbTine, root: 74, step: 0.19,
     [12, 9, 7, 9, 4, 7, 2, 4, 0, rest, 0], room: 0.2)
tune("kalimba-firefly-path", "Firefly Path", thumbTine, root: 74, step: 0.13,
     [0, 3, 5, 7, 10, 7, 5, 3, 0, 3, 5, 10, 12], echo: 0.2)
tune("kalimba-quiet-village", "Quiet Village", thumbTine, root: 72, step: 0.23,
     [0, 4, 7, 9, 7, 4, 2, 0, 12], room: 0.22)
tune("steel-island-hello", "Island Hello", panDrum, root: 67, step: 0.14,
     [0, 4, 7, 9, rest, 7, 9, 12, rest, 9, 7, 4, 7], room: 0.2)
tune("steel-beach-break", "Beach Break", panDrum, root: 72, step: 0.12,
     [7, 7, rest, 4, 5, 5, rest, 2, 4, 7, 12, rest, 12], room: 0.18)
tune("steel-harbor-sway", "Harbor Sway", panDrum, root: 71, step: 0.2,
     [0, 5, 9, 12, 9, 7, 4, 0, 7, 12], room: 0.22)
tune("steel-coconut-tumble", "Coconut Tumble", panDrum, root: 76, step: 0.09,
     [12, 9, 7, 4, 2, 0, 2, 4, 7, 9, 12, 14, 16, 12, 16, 19], room: 0.15)

let squareLead = chip(.square, length: 0.14)
let thinLead = chip(.pulse(0.25), length: 0.16)
let wideLead = chip(.pulse(0.4), length: 0.2)

tune("chip-stage-clear", "Stage Clear", squareLead, root: 67, step: 0.09,
     [0, 2, 7, 12, 14, 19, 24, rest, 19, 24, rest, 12, 19, 24, rest, 19, 24, rest, 31, 31], room: 0.08)
tune("chip-bonus-token", "Bonus Token", thinLead, root: 79, step: 0.07,
     [0, 5, 12, rest, rest, 0, 5, 12, rest, rest, 2, 7, 14, rest, rest, 5, 12, 17, 24, 24], room: 0.08)
tune("chip-power-surge", "Power Surge", wideLead, root: 55, step: 0.06,
     [0, 2, 4, 6, 7, 9, 11, 12, 14, 16, 18, 19, 21, 23, 24, 26, 28, 30, 31, 33, 35, 36, 38, 40, 43, 48,
      rest, 43, 48, rest, 43, 48],
     room: 0.1, longest: 3.5)
tune("chip-hidden-chest", "Hidden Chest", thinLead, root: 74, step: 0.11,
     [0, 3, 7, 10, 2, 5, 9, 12, 4, 7, 11, 14, 17, 19], room: 0.1)
tune("chip-extra-heart", "Extra Heart", squareLead, root: 76, step: 0.08,
     [0, 4, 0, 4, 7, 12, rest, 5, 9, 5, 9, 12, 17, rest, 7, 12, 16, 19, 24], room: 0.08)
tune("chip-high-score", "High Score", wideLead, root: 69, step: 0.1,
     [0, 0, 7, 0, 5, 7, 12, rest, 0, 0, 7, 0, 10, 12, 15, 12, 19], room: 0.08, alarm: true)
tune("chip-try-again", "Try Again", squareLead, root: 76, step: 0.13,
     [0, -1, -2, -3, rest, -5, -7, rest, -8, -12, rest, -12, -24], room: 0.1)
tune("chip-side-quest", "Side Quest", thinLead, root: 64, step: 0.12,
     [0, 7, 3, 10, 7, 12, 10, 15, 12, rest, 7, 12, 19], bass: [0, 3, 7], room: 0.08)

// MARK: - Fun: birds

struct Syllable {
    var from: Double
    var to: Double
    var dur: Double
    var trill = 0.0
    var depth = 0.0
    var gap = 0.03
}

func sy(
    _ from: Double, _ to: Double, _ dur: Double, trill: Double = 0, depth: Double = 0, gap: Double = 0.03
) -> Syllable {
    Syllable(from: from, to: to, dur: dur, trill: trill, depth: depth, gap: gap)
}

func birdCall(
    _ id: String, _ name: String, _ syllables: [Syllable], repeats: Int = 2, pause: Double = 0.4
) {
    add(id, name, .fun, longest: 5) { track in
        var time = 0.0
        for _ in 0..<repeats {
            for s in syllables {
                let pitch: (Double) -> Double = { t in
                    s.from + (s.to - s.from) * t / s.dur + s.depth * sin(2 * .pi * s.trill * t)
                }
                track.tone(at: time, dur: s.dur, gain: 0.8, attack: s.dur * 0.25, release: s.dur * 0.35, freq: pitch)
                track.tone(at: time, dur: s.dur, gain: 0.1, attack: s.dur * 0.25, release: s.dur * 0.35,
                           freq: { pitch($0) * 2 })
                time += s.dur + s.gap
            }
            time += pause
        }
        track.echo(delay: 0.17, feedback: 0.25, mix: 0.14)
        track.reverb(mix: 0.28, seconds: 1.3)
    }
}

birdCall("bird-dawn-sparrow", "Dawn Sparrow", [
    sy(3400, 4300, 0.07), sy(4300, 3200, 0.06), sy(3600, 5000, 0.05),
    sy(4800, 3000, 0.09, gap: 0.07), sy(3800, 3900, 0.3, trill: 38, depth: 320),
], repeats: 2)
birdCall("bird-garden-finch", "Garden Finch", [
    sy(5200, 4200, 0.08), sy(4900, 3900, 0.08), sy(4600, 3600, 0.08), sy(4300, 3300, 0.08),
    sy(4000, 3000, 0.08), sy(3100, 4700, 0.16),
], repeats: 3, pause: 0.35)
birdCall("bird-meadow-whistle", "Meadow Whistle", [
    sy(2600, 2650, 0.42, gap: 0.08), sy(3300, 3200, 0.3, gap: 0.05),
    sy(3900, 2500, 0.34, trill: 6, depth: 60),
], repeats: 2, pause: 0.6)
birdCall("bird-woodland-owl", "Woodland Owl", [
    sy(570, 620, 0.28, gap: 0.14), sy(620, 580, 0.2, gap: 0.08),
    sy(630, 530, 0.62, trill: 5, depth: 10),
], repeats: 2, pause: 0.7)
birdCall("bird-two-note-sweetie", "Two-Note Sweetie", [
    sy(3950, 3900, 0.34, gap: 0.09), sy(3250, 3200, 0.42, trill: 22, depth: 40),
], repeats: 3, pause: 0.45)
birdCall("bird-canary-roll", "Canary Roll", [
    sy(3000, 3100, 0.5, trill: 24, depth: 500, gap: 0.04),
    sy(3900, 4000, 0.5, trill: 30, depth: 420, gap: 0.04),
    sy(2500, 2400, 0.5, trill: 18, depth: 300),
], repeats: 2, pause: 0.25)

add("bird-cuckoo-clock", "Cuckoo Clock", .fun, alarm: true, longest: 4) { track in
    for time in every(0.92, count: 3) {
        for (offset, pitch) in [(0.0, 76.0), (0.26, 72.0)] {
            let f = hz(pitch)
            track.noise(at: time + offset, dur: 0.05, gain: 0.25, attack: 0.005, release: 0.03, cutoff: { _ in 900 })
            track.tone(at: time + offset, dur: 0.24, gain: 0.75, attack: 0.012, release: 0.05, freq: { _ in f })
            track.tone(at: time + offset, dur: 0.24, gain: 0.2, attack: 0.012, release: 0.05, freq: { _ in f * 2 })
        }
    }
    track.reverb(mix: 0.14, seconds: 0.6)
}

add("bird-synth-rooster", "Synth Rooster", .fun, alarm: true, longest: 4) { track in
    let shout = [(0.0, 0.16, 520.0, 700.0), (0.2, 0.15, 700.0, 840.0), (0.39, 0.5, 860.0, 980.0), (0.93, 0.62, 980.0, 520.0)]
    for (time, dur, low, high) in shout {
        track.voiced(at: time, dur: dur, q: 3.5, first: { _ in 1250 }, second: { _ in 2600 },
                     freq: { low + (high - low) * $0 / dur + 14 * sin(2 * .pi * 27 * $0) })
    }
    track.reverb(mix: 0.2, seconds: 0.8)
}

// MARK: - Fun: harp, fanfares and sparkles

let harpString = mallet(Timbre.string(2.2, dull: 1.25), click: 0.03)

tune("harp-morning-gliss", "Morning Gliss", harpString, root: 60, step: 0.055,
     [0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19, 21, 23, 24, 26, 28, 29, 31, 33, 35, 36], room: 0.28)
tune("harp-falling-petals", "Falling Petals", harpString, root: 69, step: 0.065,
     [24, 21, 19, 16, 14, 12, 9, 7, 4, 2, 0, 2, 4, 7], room: 0.28)
tune("harp-pond-reflection", "Pond Reflection", harpString, root: 62, step: 0.16,
     [0, 7, 12, 16, 12, 7, 14, 19, 12], echo: 0.2, room: 0.28)
tune("harp-long-pause", "Long Pause Harp", harpString, root: 65, step: 0.07,
     [0, 4, 7, 12, 16, 19, 24, 28, rest, rest, rest, rest, rest, 24, 19, 16], room: 0.3)
tune("harp-golden-thread", "Golden Thread", harpString, root: 58, step: 0.09,
     [0, 2, 5, 7, 9, 12, 14, 17, 19, 21, 24, 21, 19, 24], room: 0.25)
tune("harp-tiny-steps", "Tiny Steps", harpString, root: 72, step: 0.13,
     [0, 2, 4, 2, 4, 7, 4, 7, 9, 7, 12], room: 0.2)

func fanfare(
    _ id: String, _ name: String, root: Double, _ hits: [(Double, Double, [Double])], alarm: Bool = false
) {
    add(id, name, .fun, alarm: alarm, longest: 5) { track in
        for (time, length, chord) in hits {
            let horn = brass(length: length)
            for note in chord { horn(track, root + note, time, 0.8) }
        }
        track.reverb(mix: 0.22, seconds: 1)
    }
}

fanfare("fanfare-small-victory", "Small Victory", root: 60, [
    (0, 0.13, [0, 7]), (0.16, 0.13, [0, 7]), (0.32, 0.13, [4, 12]), (0.48, 0.9, [0, 7, 12, 16]),
])
fanfare("fanfare-morning-parade", "Morning Parade", root: 62, [
    (0, 0.16, [0, 4, 7]), (0.2, 0.16, [0, 4, 7]), (0.4, 0.34, [5, 9, 12]), (0.8, 0.16, [7, 11, 14]),
    (1, 0.16, [7, 11, 14]), (1.2, 1, [12, 16, 19, 24]),
], alarm: true)
fanfare("fanfare-royal-entrance", "Royal Entrance", root: 58, [
    (0, 0.45, [0, 7, 12]), (0.5, 0.2, [3, 7, 10]), (0.72, 0.2, [5, 8, 12]), (0.96, 0.45, [7, 10, 14]),
    (1.45, 1.1, [12, 15, 19, 24]),
])
fanfare("fanfare-tiny-trumpets", "Tiny Trumpets", root: 74, [
    (0, 0.1, [0]), (0.12, 0.1, [0]), (0.24, 0.1, [0]), (0.36, 0.3, [7]), (0.7, 0.1, [5]), (0.82, 0.1, [7]),
    (0.94, 0.7, [12, 7]),
])

func sparkle(
    _ id: String, _ name: String, timbre: [Partial], low: Double, high: Double, grains: Int,
    seconds: Double, rising: Bool
) {
    add(id, name, .fun, longest: seconds + 1.2) { track in
        for grain in 0..<grains {
            let progress = Double(grain) / Double(grains - 1)
            let center = low + (high - low) * (rising ? progress : 1 - progress)
            let pitch = (center + track.rng.range(-3, 3)).rounded()
            track.strike(hz(pitch), at: progress * progress.squareRoot() * seconds, gain: track.rng.range(0.35, 0.9),
                         partials: timbre)
        }
        track.echo(delay: 0.13, feedback: 0.4, mix: 0.25)
        track.reverb(mix: 0.3, seconds: 1.2)
    }
}

sparkle("sparkle-fairy-dust", "Fairy Dust", timbre: Timbre.celesta(0.8), low: 84, high: 103, grains: 26,
        seconds: 1.9, rising: true)
sparkle("sparkle-wishing-well", "Wishing Well", timbre: Timbre.glass(0.9), low: 74, high: 98, grains: 18,
        seconds: 2, rising: false)
sparkle("sparkle-starlight-swirl", "Starlight Swirl", timbre: Timbre.triangleBar(0.7), low: 79, high: 96,
        grains: 34, seconds: 2.4, rising: true)
sparkle("sparkle-magic-wand", "Magic Wand", timbre: Timbre.crystal(0.6), low: 88, high: 105, grains: 16,
        seconds: 1.4, rising: true)

// MARK: - Whacky: sirens

func siren(
    _ id: String, _ name: String, wave: Wave = .saw, low: Double, high: Double, seconds: Double,
    cutoff: Double = 3000, alarm: Bool = false, shape: @escaping (Double) -> Double
) {
    add(id, name, .whacky, alarm: alarm, longest: seconds + 1) { track in
        track.tone(dur: seconds, gain: 0.7, wave: wave, attack: 0.02, release: 0.06,
                   cutoff: { _ in cutoff }, q: 1, freq: { low + (high - low) * shape($0) })
        track.reverb(mix: 0.12, seconds: 0.7)
    }
}

/// Fractional position within a repeating cycle of `period` seconds.
func cycle(_ t: Double, _ period: Double) -> Double {
    let position = t / period
    return position - position.rounded(.down)
}

siren("siren-city-wail", "City Wail", low: 620, high: 1400, seconds: 3.4) {
    0.5 - 0.5 * cos(2 * .pi * 0.45 * $0)
}
siren("siren-rapid-yelp", "Rapid Yelp", low: 700, high: 1500, seconds: 2.6) {
    0.5 - 0.5 * cos(2 * .pi * 3.2 * $0)
}
siren("siren-hi-lo-patrol", "Hi-Lo Patrol", wave: .square, low: 660, high: 880, seconds: 3.2, alarm: true) {
    Int($0 * 2.2) % 2 == 0 ? 1 : 0
}
siren("siren-rising-whoop", "Rising Whoop", low: 420, high: 1800, seconds: 3.9, alarm: true) {
    let position = cycle($0, 1.3)
    return position * position
}
siren("siren-toy-patrol", "Toy Patrol Car", wave: .pulse(0.2), low: 1300, high: 1900, seconds: 2.4,
      cutoff: 5000) {
    abs(2 * cycle($0, 0.25) - 1)
}

add("siren-dive-klaxon", "Dive Klaxon", .whacky, alarm: true, longest: 4.5) { track in
    for time in every(1.25, count: 3) {
        for spread in [1.0, 1.007] {
            track.tone(at: time, dur: 0.85, gain: 0.5, wave: .saw, attack: 0.03, release: 0.08,
                       cutoff: { 700 + 2200 * min(1, $0 / 0.25) }, q: 1.4,
                       freq: { spread * (230 + 240 * min(1, $0 / 0.22)) })
        }
    }
    track.drive(1.6)
    track.reverb(mix: 0.1, seconds: 0.6)
}

// MARK: - Whacky: sweeps

func slideWhistle(_ id: String, _ name: String, _ slides: [(Double, Double, Double, Double)]) {
    add(id, name, .whacky, longest: 4) { track in
        for (time, dur, from, to) in slides {
            let pitch: (Double) -> Double = { from * pow(to / from, $0 / dur) }
            track.tone(at: time, dur: dur, gain: 0.8, attack: 0.03, release: 0.07,
                       freq: { pitch($0) * (1 + 0.012 * sin(2 * .pi * 6 * $0)) })
            track.noise(at: time, dur: dur, gain: 0.3, q: 7, attack: 0.03, release: 0.07, cutoff: pitch)
        }
        track.reverb(mix: 0.12, seconds: 0.6)
    }
}

slideWhistle("sweep-slide-up", "Slide Whistle Up", [(0, 0.8, 500, 2600), (1.05, 0.8, 500, 2600)])
slideWhistle("sweep-slide-down", "Slide Whistle Down", [(0, 1.3, 2800, 420), (1.45, 0.5, 900, 1300), (1.95, 0.3, 1300, 700)])

add("sweep-rocket-rise", "Rocket Rise", .whacky, longest: 4) { track in
    track.noise(dur: 2.6, gain: 0.7, q: 1.4, attack: 0.2, release: 0.4, amp: { 0.5 + 0.5 * $0 / 2.6 },
                cutoff: { 200 * pow(30, $0 / 2.6) })
    track.tone(dur: 2.6, gain: 0.3, wave: .saw, attack: 0.3, release: 0.4, cutoff: { 300 + 1500 * $0 },
               freq: { 90 * pow(10, $0 / 2.6) })
    track.reverb(mix: 0.2, seconds: 0.9)
}

add("sweep-falling-star", "Falling Star", .whacky, longest: 3.5) { track in
    track.tone(dur: 2.2, gain: 0.8, attack: 0.02, release: 0.3, amp: { 1 - 0.6 * $0 / 2.2 },
               freq: { 3200 * pow(0.06, $0 / 2.2) + 120 * sin(2 * .pi * 9 * $0) * (1 - $0 / 2.2) })
    track.echo(delay: 0.19, feedback: 0.45, mix: 0.35)
    track.reverb(mix: 0.2, seconds: 0.8)
}

add("sweep-jacket-zipper", "Jacket Zipper", .whacky, longest: 3) { track in
    for start in [0.0, 1.05] {
        var offset = 0.0
        var gap = 0.03
        while offset < 0.85 {
            let center = 1500 + offset * 3000
            track.noise(at: start + offset, dur: 0.012, gain: 0.8, band: .high, attack: 0.0005,
                        release: 0.004, cutoff: { _ in center })
            offset += gap
            gap *= 0.985
        }
    }
    track.reverb(mix: 0.06, seconds: 0.3)
}

add("sweep-wormhole", "Wormhole", .whacky, longest: 4) { track in
    for (i, f) in [220.0, 330, 494, 660].enumerated() {
        let drift = Double(i)
        track.tone(dur: 2.8, gain: 0.3, wave: .saw, attack: 0.2, release: 0.5,
                   cutoff: { 300 + 2600 * (0.5 - 0.5 * cos(2 * .pi * 0.72 * $0 + drift)) }, q: 3,
                   freq: { f * (1 + 0.01 * drift * sin(2 * .pi * 0.9 * $0)) })
    }
    track.reverb(mix: 0.3, seconds: 1)
}

add("sweep-endless-lift", "Endless Lift", .whacky, longest: 4) { track in
    // Octave layers that fade in low and out high, so the pitch seems to climb forever.
    let layers = 6.0
    for layer in 0..<Int(layers) {
        let position: (Double) -> Double = { (Double(layer) + $0 * 0.55).truncatingRemainder(dividingBy: layers) }
        track.tone(dur: 3, gain: 0.45, attack: 0.3, release: 0.5,
                   amp: { 0.5 - 0.5 * cos(2 * .pi * position($0) / layers) },
                   freq: { 110 * pow(2, position($0)) })
    }
    track.reverb(mix: 0.15, seconds: 0.7)
}

// MARK: - Whacky: boings

func boing(
    _ id: String, _ name: String, times: [Double], base: Double, seconds: Double, wobble: Double,
    rate: Double, rise: Double, wave: Wave = .triangle
) {
    add(id, name, .whacky, longest: 4.5) { track in
        for (i, time) in times.enumerated() {
            track.tone(at: time, dur: seconds, gain: pow(0.82, Double(i)), wave: wave, attack: 0.003,
                       release: 0.1, cutoff: { 700 + 3000 * exp(-$0 / 0.18) },
                       amp: { exp(-$0 / (seconds * 0.3)) },
                       freq: { t in
                           base * (1 + rise * (1 - exp(-t / 0.05)))
                               * (1 + wobble * exp(-t / (seconds * 0.35)) * sin(2 * .pi * rate * t))
                       })
        }
        track.reverb(mix: 0.1, seconds: 0.5)
    }
}

boing("boing-classic-spring", "Classic Spring", times: [0, 0.95], base: 520, seconds: 0.9, wobble: 0.28,
      rate: 13, rise: 0.5)
boing("boing-door-stop", "Door Stop Twang", times: [0], base: 640, seconds: 2.1, wobble: 0.05, rate: 36,
      rise: 0, wave: .saw)
boing("boing-desk-ruler", "Desk Ruler Twang", times: [0, 1.1], base: 340, seconds: 1, wobble: 0.1, rate: 24,
      rise: 0.7, wave: .saw)
boing("boing-trampoline", "Trampoline", times: [0, 0.55, 1.1], base: 300, seconds: 0.9, wobble: 0.18,
      rate: 9, rise: 1.4)
boing("boing-pogo-stick", "Pogo Stick", times: every(0.32, count: 6), base: 760, seconds: 0.3, wobble: 0.12,
      rate: 22, rise: 0.8, wave: .square)

add("boing-rubber-ball", "Rubber Ball", .whacky, longest: 3.5) { track in
    var time = 0.0
    var gap = 0.5
    var gain = 1.0
    while gap > 0.04 {
        track.tone(at: time, dur: 0.1, gain: gain, attack: 0.002, release: 0.04, amp: { exp(-$0 / 0.04) },
                   freq: { 760 + 2600 * $0 })
        time += gap
        gap *= 0.78
        gain *= 0.86
    }
    track.reverb(mix: 0.08, seconds: 0.4)
}

add("boing-jaw-harp", "Jaw Harp Jive", .whacky, longest: 3.5) { track in
    let vowels = [650.0, 1500, 900, 2100, 650, 1500, 1200, 2400, 900, 1500]
    for (i, vowel) in vowels.enumerated() {
        let previous = vowels[max(0, i - 1)]
        let time = Double(i) * 0.24
        track.voiced(at: time, dur: 0.23, gain: 0.8, attack: 0.004, release: 0.05, q: 7,
                     amp: { exp(-$0 / 0.2) }, first: { previous + (vowel - previous) * min(1, $0 / 0.09) },
                     second: { _ in vowel * 1.9 }, freq: { _ in 165 })
    }
    track.reverb(mix: 0.08, seconds: 0.4)
}

// MARK: - Whacky: lasers

func laser(
    _ id: String, _ name: String, wave: Wave = .square, from: Double, to: Double, dur: Double,
    shots: [Double], bite: Double = 0.25, echo: Double = 0.25, alarm: Bool = false
) {
    add(id, name, .whacky, alarm: alarm, longest: 4) { track in
        for time in shots {
            track.tone(at: time, dur: dur, gain: 0.7, wave: wave, attack: 0.001, release: dur * 0.3,
                       amp: { 1 - 0.6 * $0 / dur }, freq: { to + (from - to) * exp(-$0 / (dur * bite)) })
        }
        if echo > 0 { track.echo(delay: 0.12, feedback: 0.35, mix: echo) }
        track.reverb(mix: 0.1, seconds: 0.5)
    }
}

laser("laser-pocket-blaster", "Pocket Blaster", from: 3800, to: 180, dur: 0.24, shots: every(0.36, count: 5))
laser("laser-arcade-volley", "Arcade Volley", wave: .pulse(0.25), from: 2600, to: 420, dur: 0.13,
      shots: [0, 0.16, 0.32, 1, 1.16, 1.32], echo: 0.2, alarm: true)
laser("laser-tiny-zapper", "Tiny Zapper", wave: .saw, from: 6000, to: 1200, dur: 0.09,
      shots: [0, 0.11, 0.22, 0.33, 0.44, 0.9, 1.01, 1.12, 1.23, 1.34], echo: 0.15)
laser("laser-ricochet", "Ricochet", wave: .triangle, from: 900, to: 5200, dur: 0.3,
      shots: [0, 0.5, 0.85, 1.1], bite: 0.5, echo: 0.35)

add("laser-charge-and-fire", "Charge and Fire", .whacky, longest: 3.5) { track in
    track.tone(dur: 1.4, gain: 0.45, wave: .saw, attack: 0.1, release: 0.02, cutoff: { 400 + 2600 * $0 / 1.4 },
               amp: { 0.3 + 0.7 * $0 / 1.4 }, freq: { 160 * pow(14, $0 / 1.4) * (1 + 0.02 * sin(2 * .pi * 18 * $0)) })
    track.tone(at: 1.4, dur: 0.6, gain: 0.9, wave: .square, attack: 0.001, release: 0.2,
               amp: { 1 - $0 / 0.7 }, freq: { 120 + 4200 * exp(-$0 / 0.08) })
    track.noise(at: 1.4, dur: 0.4, gain: 0.5, attack: 0.001, release: 0.2, amp: { exp(-$0 / 0.12) }, cutoff: { _ in 1400 })
    track.echo(delay: 0.14, feedback: 0.3, mix: 0.2)
    track.reverb(mix: 0.12, seconds: 0.6)
}

add("laser-plasma-cannon", "Plasma Cannon", .whacky, longest: 3.5) { track in
    for time in [0, 1.05] {
        track.tone(at: time, dur: 0.75, gain: 0.8, wave: .saw, attack: 0.002, release: 0.2, cutoff: { _ in 2600 }, q: 1.6,
                   amp: { exp(-$0 / 0.3) }, freq: { 90 + 1300 * exp(-$0 / 0.1) })
        track.noise(at: time, dur: 0.7, gain: 0.6, band: .low, attack: 0.002, release: 0.2,
                    amp: { exp(-$0 / 0.22) }, cutoff: { 300 + 3000 * exp(-$0 / 0.12) })
    }
    track.crush(hold: 2, levels: 16)
    track.lowpass(6500)
    track.reverb(mix: 0.15, seconds: 0.7)
}

add("laser-phaser-bank", "Phaser Bank", .whacky, longest: 3.5) { track in
    for start in [0.0, 1.0] {
        track.fm(at: start, dur: 0.8, gain: 0.8, ratio: 1.5, attack: 0.01, release: 0.1,
                 index: { 2.5 + 2 * sin(2 * .pi * 27 * $0) }, freq: { 1400 - 500 * $0 })
    }
    track.reverb(mix: 0.15, seconds: 0.6)
}

add("laser-space-duel", "Space Duel", .whacky, longest: 3.5) { track in
    let shots: [(Double, Double, Double)] = [
        (0, 3000, 500), (0.26, 1500, 240), (0.52, 3000, 500), (0.78, 1500, 240),
        (1.1, 3400, 620), (1.24, 3400, 620), (1.5, 1200, 180),
    ]
    for (time, from, to) in shots {
        track.tone(at: time, dur: 0.22, gain: 0.7, wave: .pulse(0.35), attack: 0.001, release: 0.07,
                   freq: { to + (from - to) * exp(-$0 / 0.05) })
    }
    track.echo(delay: 0.1, feedback: 0.3, mix: 0.25)
    track.reverb(mix: 0.1, seconds: 0.5)
}

// MARK: - Whacky: robots

func robot(
    _ id: String, _ name: String, root: Double, scale: [Double], syllables: Int, rate: Double,
    ratio: Double, index: Double, rough: Bool = false, alarm: Bool = false
) {
    add(id, name, .whacky, alarm: alarm, longest: 4.5) { track in
        let slot = 1 / rate
        for syllable in 0..<syllables {
            let from = root + track.rng.pick(scale)
            let to = root + track.rng.pick(scale)
            let dur = slot * track.rng.range(0.55, 0.9)
            track.fm(at: Double(syllable) * slot, dur: dur, gain: 0.75, ratio: ratio, attack: 0.006,
                     index: { index * (0.5 + 0.5 * cos(2 * .pi * 14 * $0)) },
                     freq: { hz(from + (to - from) * $0 / dur) })
        }
        if rough {
            track.crush(hold: 3, levels: 12)
            track.lowpass(5000)
        }
        track.echo(delay: 0.09, feedback: 0.3, mix: 0.15)
        track.reverb(mix: 0.08, seconds: 0.4)
    }
}

robot("robot-polite-greeting", "Polite Greeting", root: 72, scale: [0, 4, 7, 12], syllables: 13, rate: 6,
      ratio: 2, index: 1.6)
robot("robot-confused-toaster", "Confused Toaster", root: 70, scale: [0, 1, 6, 7, 11, 13], syllables: 20,
      rate: 9, ratio: 1.41, index: 3, rough: true)
robot("robot-tin-can-chatter", "Tin Can Chatter", root: 76, scale: [0, 2, 3, 7, 10, 12, 15], syllables: 28,
      rate: 12, ratio: 3, index: 2)
robot("robot-mainframe-thinking", "Mainframe Thinking", root: 84, scale: [0, 7, 12, 19], syllables: 36,
      rate: 14, ratio: 1, index: 0.6)
robot("robot-wake-command", "Wake Command", root: 67, scale: [0, 0, 12, 7], syllables: 9, rate: 3.2,
      ratio: 1.5, index: 4, rough: true, alarm: true)

add("robot-reboot-sequence", "Reboot Sequence", .whacky, longest: 4) { track in
    for (i, time) in every(0.16, count: 12).enumerated() {
        let pitch = hz(60 + Double(i) * 2)
        track.fm(at: time, dur: 0.12, gain: 0.6, ratio: 2, attack: 0.003, index: { _ in 1.8 }, freq: { _ in pitch })
    }
    for note in [84.0, 88, 91, 96] {
        track.fm(at: 2, dur: 0.9, gain: 0.3, ratio: 1, attack: 0.01, release: 0.25, index: { 1.4 * exp(-$0 / 0.3) },
                 amp: { exp(-$0 / 0.5) }, freq: { _ in hz(note) })
    }
    track.reverb(mix: 0.12, seconds: 0.6)
}

add("robot-low-battery", "Low Battery Sigh", .whacky, longest: 3.5) { track in
    track.fm(dur: 2.6, gain: 0.8, ratio: 2, attack: 0.02, release: 0.3, index: { 2.2 * (1 - $0 / 3.2) },
             freq: { 900 * pow(0.14, $0 / 2.6) * (1 + 0.015 * sin(2 * .pi * 7 * $0)) })
    track.drive(1.4)
    track.reverb(mix: 0.1, seconds: 0.5)
}

add("robot-dial-up-dreams", "Dial-Up Dreams", .whacky, longest: 4) { track in
    track.tone(dur: 0.35, gain: 0.5, freq: { _ in 1375 })
    track.tone(at: 0.4, dur: 0.35, gain: 0.5, freq: { _ in 2100 })
    track.tone(at: 0.8, dur: 0.5, gain: 0.45, wave: .square, attack: 0.01, cutoff: { _ in 3400 },
               freq: { Int($0 * 44) % 2 == 0 ? 1050 : 1650 })
    track.fm(at: 1.35, dur: 1.5, gain: 0.5, ratio: 1.37, attack: 0.02, release: 0.2,
             index: { 3 + 2 * sin(2 * .pi * 19 * $0) }, freq: { 1000 + 900 * cycle($0, 0.21) })
    track.noise(at: 1.35, dur: 1.5, gain: 0.35, band: .high, attack: 0.02, release: 0.2, cutoff: { _ in 2500 })
    track.lowpass(4800)
}

// MARK: - Whacky: critters

extension Track {
    /// A buzzy source through two resonances, which is most of what makes a sound voice-like.
    func voiced(
        at time: Double = 0, dur: Double, gain: Double = 1, wave: Wave = .saw, attack: Double = 0.02,
        release: Double = 0.05, q: Double = 4, amp: (Double) -> Double = { _ in 1 },
        first: (Double) -> Double, second: (Double) -> Double, freq: (Double) -> Double
    ) {
        var phase = 0.0
        var lower = Filter()
        var upper = Filter()
        add(at: time, frames: Int(dur * sampleRate)) { i in
            let t = Double(i) / sampleRate
            let step = freq(t) / sampleRate
            let source = oscillator(wave, phase: phase, step: step)
            phase += step
            if phase >= 1 { phase -= 1 }
            let y = lower.process(source, cutoff: first(t), q: q, band: .band)
                + 0.6 * upper.process(source, cutoff: second(t), q: q, band: .band)
            return y * gain * amp(t) * gate(t, dur, attack: attack, release: release)
        }
    }
}

add("critter-pond-quack", "Pond Quack", .whacky, longest: 3) { track in
    for (time, scale) in [(0.0, 1.0), (0.3, 0.95), (0.62, 1.05), (1.25, 1.0), (1.55, 0.9)] {
        track.voiced(at: time, dur: 0.22, wave: .pulse(0.3), attack: 0.008, release: 0.04, q: 5,
                     first: { _ in 1050 }, second: { _ in 2300 },
                     freq: { 340 * scale * (1 - 2 * $0) })
    }
    track.drive(2)
    track.reverb(mix: 0.08, seconds: 0.4)
}

add("critter-squeaky-toy", "Squeaky Toy", .whacky, longest: 3) { track in
    for (time, dur) in [(0.0, 0.16), (0.24, 0.3), (0.95, 0.16), (1.19, 0.34)] {
        let pitch: (Double) -> Double = { (1500 + 1400 * sin(.pi * $0 / dur)) * (1 + 0.03 * sin(2 * .pi * 70 * $0)) }
        track.tone(at: time, dur: dur, gain: 0.8, attack: 0.01, release: 0.03, freq: pitch)
        track.tone(at: time, dur: dur, gain: 0.2, attack: 0.01, release: 0.03, freq: { pitch($0) * 2 })
    }
    track.reverb(mix: 0.08, seconds: 0.3)
}

add("critter-bog-frog", "Bog Frog", .whacky, longest: 3) { track in
    for time in [0, 0.62, 1.4, 1.75] {
        track.voiced(at: time, dur: 0.3, wave: .pulse(0.15), attack: 0.02, release: 0.06, q: 3,
                     amp: { 0.625 + 0.375 * sin(2 * .pi * 38 * $0) }, first: { _ in 620 }, second: { _ in 1500 },
                     freq: { 150 + 300 * $0 })
    }
    track.reverb(mix: 0.15, seconds: 0.6)
}

add("critter-night-cricket", "Night Cricket", .whacky, longest: 3.5) { track in
    for chirp in every(0.55, count: 5) {
        for pulse in every(0.045, count: 4) {
            track.tone(at: chirp + pulse, dur: 0.032, gain: 0.7, attack: 0.006, release: 0.01, freq: { _ in 4500 })
        }
    }
    track.reverb(mix: 0.2, seconds: 1)
}

add("critter-busy-bee", "Busy Bee", .whacky, longest: 3.5) { track in
    track.tone(dur: 2.8, gain: 0.8, wave: .saw, attack: 0.15, release: 0.4, cutoff: { _ in 1900 }, q: 1.5,
               amp: { 0.45 + 0.55 * sin(.pi * $0 / 2.8) * (0.8 + 0.2 * sin(2 * .pi * 3.1 * $0)) },
               freq: { 285 + 34 * sin(2 * .pi * 1.7 * $0) + 9 * sin(2 * .pi * 11 * $0) })
}

add("critter-digital-kitty", "Digital Kitty", .whacky, longest: 3) { track in
    for (time, top) in [(0.0, 1.0), (1.05, 1.18)] {
        let shape: (Double) -> Double = { sin(.pi * min(1, $0 / 0.7)) }
        track.voiced(at: time, dur: 0.85, attack: 0.03, release: 0.2, q: 5,
                     first: { 800 + 900 * shape($0) }, second: { 1900 + 900 * shape($0) },
                     freq: { top * (520 + 240 * shape($0)) })
    }
    track.reverb(mix: 0.1, seconds: 0.4)
}

add("critter-wobbly-sheep", "Wobbly Sheep", .whacky, longest: 3.5) { track in
    for (time, f) in [(0.0, 340.0), (1.2, 300.0)] {
        track.voiced(at: time, dur: 0.95, attack: 0.04, release: 0.2, q: 3,
                     amp: { 0.7 + 0.3 * sin(2 * .pi * 8 * $0) }, first: { _ in 850 }, second: { _ in 2000 },
                     freq: { f * (1 + 0.04 * sin(2 * .pi * 8 * $0)) })
    }
    track.reverb(mix: 0.1, seconds: 0.4)
}

add("critter-tiny-mosquito", "Tiny Mosquito", .whacky, longest: 3.5) { track in
    track.voiced(dur: 2.6, gain: 0.8, wave: .pulse(0.3), attack: 0.4, release: 0.5, q: 2,
                 amp: { 0.4 + 0.6 * sin(.pi * $0 / 2.6) }, first: { _ in 1500 }, second: { _ in 3300 },
                 freq: { 620 + 90 * sin(2 * .pi * 1.3 * $0) + 12 * sin(2 * .pi * 29 * $0) })
}

// MARK: - Whacky: cartoon effects

add("toon-clown-horn", "Clown Horn", .whacky, longest: 3) { track in
    for (time, dur) in [(0.0, 0.24), (0.32, 0.24), (0.9, 0.24), (1.22, 0.55)] {
        for f in [412.0, 518, 633] {
            track.tone(at: time, dur: dur, gain: 0.4, wave: .saw, attack: 0.015, release: 0.05,
                       cutoff: { _ in 2600 }, freq: { f * (1 + 0.04 * min(1, $0 / 0.04)) })
        }
    }
    track.drive(2.2)
    track.reverb(mix: 0.08, seconds: 0.4)
}

add("toon-banana-slip", "Banana Peel Slip", .whacky, longest: 3) { track in
    track.tone(dur: 0.55, gain: 0.8, attack: 0.02, release: 0.05, freq: { 500 * pow(5, $0 / 0.55) })
    track.tone(at: 0.6, dur: 0.75, gain: 0.8, attack: 0.02, release: 0.06, freq: { 2400 * pow(0.12, $0 / 0.75) })
    track.strike(190, at: 1.4, partials: Timbre.wood(0.3), click: 1)
    track.noise(at: 1.4, dur: 0.3, gain: 0.5, band: .low, attack: 0.001, release: 0.1, amp: { exp(-$0 / 0.07) }, cutoff: { _ in 900 })
    track.strike(hz(84), at: 1.65, gain: 0.45, partials: Timbre.cowbell(0.5), click: 0.2)
    track.reverb(mix: 0.1, seconds: 0.4)
}

add("toon-cork-pop", "Cork Pop", .whacky, longest: 3.5) { track in
    track.tone(dur: 0.09, gain: 1, attack: 0.001, release: 0.02, freq: { 500 + 29000 * $0 })
    track.noise(dur: 0.05, gain: 0.5, attack: 0.001, release: 0.02, cutoff: { _ in 1800 })
    for _ in 0..<70 {
        let time = 0.15 + pow(track.rng.unit(), 1.5) * 2
        let start = track.rng.range(1500, 3600)
        track.tone(at: time, dur: 0.03, gain: track.rng.range(0.06, 0.24), attack: 0.002, release: 0.01,
                   freq: { start + 40000 * $0 })
    }
    track.reverb(mix: 0.08, seconds: 0.3)
}

add("toon-leaky-tap", "Leaky Tap", .whacky, longest: 3.5) { track in
    for (time, f) in [(0.0, 900.0), (0.6, 1150), (1, 820), (1.7, 1300), (2.1, 1040)] {
        track.tone(at: time, dur: 0.09, gain: 0.9, attack: 0.003, release: 0.03, amp: { exp(-$0 / 0.03) },
                   freq: { f * (1 + 6 * $0) })
    }
    track.reverb(mix: 0.35, seconds: 1)
}

add("toon-deflated-trombone", "Deflated Trombone", .whacky, longest: 3.5) { track in
    let horn = brass(length: 0.42)
    for (time, note) in [(0.0, 69.0), (0.46, 67), (0.92, 64)] { horn(track, note, time, 0.8) }
    track.tone(at: 1.4, dur: 1, gain: 0.5, wave: .saw, attack: 0.03, release: 0.2, cutoff: { _ in 1500 },
               freq: { hz(60) * (1 + 0.035 * sin(2 * .pi * 6 * $0)) * pow(0.88, $0) })
    track.reverb(mix: 0.14, seconds: 0.6)
}

add("toon-kazoo-parade", "Kazoo Parade", .whacky, longest: 3.5) { track in
    let notes: [Double] = [0, 0, 4, 7, 5, 4, 2, 5, 7, 9, 7, 12]
    for (i, note) in notes.enumerated() {
        let f = hz(62 + note)
        track.voiced(at: Double(i) * 0.2, dur: 0.18, gain: 0.8, attack: 0.012, release: 0.03, q: 2.5,
                     first: { _ in 1200 }, second: { _ in 2700 }, freq: { f * (1 + 0.01 * sin(2 * .pi * 80 * $0)) })
    }
    track.drive(2.5)
    track.reverb(mix: 0.08, seconds: 0.3)
}

add("toon-bubble-wrap", "Bubble Wrap", .whacky, longest: 3) { track in
    for _ in 0..<16 {
        let time = track.rng.range(0, 2.1)
        let center = track.rng.range(900, 2600)
        track.noise(at: time, dur: 0.03, gain: track.rng.range(1.2, 2.4), q: 2, attack: 0.0005, release: 0.015,
                    cutoff: { _ in center })
    }
    track.drive(3)
    track.reverb(mix: 0.06, seconds: 0.3)
}

add("toon-tiny-kaboom", "Tiny Kaboom", .whacky, longest: 3.5) { track in
    track.noise(dur: 0.7, gain: 0.5, band: .high, attack: 0.05, release: 0.02, amp: { 0.4 + 0.6 * $0 / 0.7 },
                cutoff: { _ in 3500 })
    track.noise(at: 0.7, dur: 1.9, gain: 1.4, band: .low, q: 0.9, attack: 0.002, release: 0.6,
                amp: { exp(-$0 / 0.55) }, cutoff: { 420 + 3000 * exp(-$0 / 0.18) })
    track.tone(at: 0.7, dur: 0.6, gain: 0.7, attack: 0.002, release: 0.2, amp: { exp(-$0 / 0.18) },
               freq: { 160 + 300 * exp(-$0 / 0.08) })
    track.crush(hold: 3, levels: 10)
    track.lowpass(4200)
    track.reverb(mix: 0.15, seconds: 0.8)
}

add("toon-coin-cascade", "Coin Cascade", .whacky, longest: 3.5) { track in
    for coin in 0..<26 {
        let time = Double(coin) * 0.07 + track.rng.range(0, 0.04)
        track.strike(hz(track.rng.pick([96.0, 98, 101, 103])), at: time, gain: track.rng.range(0.4, 0.8),
                     partials: Timbre.metalBar(0.3))
    }
    track.reverb(mix: 0.12, seconds: 0.5)
}

add("toon-flying-saucer", "Flying Saucer", .whacky, longest: 4) { track in
    track.fm(dur: 3, gain: 0.7, ratio: 1.01, attack: 0.3, release: 0.5, index: { 2 + 1.5 * sin(2 * .pi * 1.1 * $0) },
             freq: { 700 + 420 * sin(2 * .pi * 6.5 * $0) * (0.5 + 0.5 * sin(2 * .pi * 0.5 * $0)) })
    track.echo(delay: 0.16, feedback: 0.4, mix: 0.25)
    track.reverb(mix: 0.15, seconds: 0.7)
}

add("toon-haunted-theremin", "Haunted Theremin", .whacky, longest: 4.5) { track in
    let path: [(Double, Double)] = [(0, 76), (0.6, 83), (1.3, 79), (1.9, 87), (2.7, 72), (3.4, 72)]
    let pitch: (Double) -> Double = { t in
        let next = path.firstIndex { $0.0 > t } ?? path.count - 1
        let (t0, m0) = path[max(0, next - 1)]
        let (t1, m1) = path[next]
        let eased = 0.5 - 0.5 * cos(.pi * min(1, (t - t0) / max(0.01, t1 - t0)))
        return m0 + (m1 - m0) * eased
    }
    track.tone(dur: 3.4, gain: 0.75, wave: .triangle, attack: 0.12, release: 0.5,
               freq: { hz(pitch($0) + 0.4 * sin(2 * .pi * 5.6 * $0)) })
    track.reverb(mix: 0.3, seconds: 1.1)
}

add("toon-friendly-ghost", "Friendly Ghost", .whacky, longest: 4) { track in
    track.noise(dur: 2.9, gain: 3, q: 7, attack: 0.4, release: 0.7, amp: { 0.5 + 0.5 * sin(2 * .pi * 0.8 * $0) },
                cutoff: { 620 + 330 * sin(2 * .pi * 0.8 * $0) })
    track.tone(dur: 2.9, gain: 0.3, attack: 0.5, release: 0.7, freq: { 460 + 170 * sin(2 * .pi * 0.8 * $0) + 7 * sin(2 * .pi * 5 * $0) })
    track.reverb(mix: 0.3, seconds: 1)
}

// MARK: - Output

func wavData(_ samples: [Double]) -> Data {
    let dataBytes = UInt32(samples.count * 2)
    var data = Data(capacity: 44 + samples.count * 2)
    func put<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: Array("RIFF".utf8))
    put(36 + dataBytes)
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    put(UInt32(16))
    put(UInt16(1))  // PCM
    put(UInt16(1))  // Mono
    put(UInt32(sampleRate))
    put(UInt32(sampleRate) * 2)
    put(UInt16(2))
    put(UInt16(16))
    data.append(contentsOf: Array("data".utf8))
    put(dataBytes)
    for sample in samples { put(Int16((max(-1, min(1, sample)) * 32767).rounded())) }
    return data
}

func quoted(_ text: String) -> String {
    let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
}

func manifest(durations: [Double]) -> String {
    let entries = zip(catalog, durations).map { sound, duration in
        let alarmFile = sound.hasAlarm ? quoted("\(sound.id)-alarm.caf") : "null"
        let seconds = String(format: "%.2f", duration)
        return "    {\"id\":\(quoted(sound.id)),\"name\":\(quoted(sound.name)),"
            + "\"group\":\(quoted(sound.group.rawValue)),\"file\":\(quoted("\(sound.id).caf")),"
            + "\"duration\":\(seconds),\"alarmFile\":\(alarmFile)}"
    }
    return "{\n  \"version\": 1,\n  \"sounds\": [\n" + entries.joined(separator: ",\n") + "\n  ]\n}\n"
}

// MARK: - Main

guard CommandLine.arguments.count == 3 else {
    print("usage: SoundForge <wav-dir> <sounds.json>")
    exit(2)
}
let wavDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let manifestFile = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: wavDirectory, withIntermediateDirectories: true)

let duplicates = Dictionary(grouping: catalog, by: \.id).filter { $0.value.count > 1 }.keys
precondition(duplicates.isEmpty, "Duplicate ids: \(duplicates.sorted())")
for sound in catalog {
    let isKebab = sound.id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil
    precondition(isKebab, "Not kebab-case: \(sound.id)")
}

let durationSlots = UnsafeMutableBufferPointer<Double>.allocate(capacity: catalog.count)
DispatchQueue.concurrentPerform(iterations: catalog.count) { index in
    let sound = catalog[index]
    let track = Track(seed: sound.id)
    sound.compose(track)
    let finished = mastered(track.samples, longest: sound.longest)
    durationSlots[index] = Double(finished.count) / sampleRate
    do {
        try wavData(finished).write(to: wavDirectory.appendingPathComponent("\(sound.id).wav"))
        if sound.hasAlarm {
            let alarm = alarmVersion(of: finished, gap: 0.35)
            try wavData(alarm).write(to: wavDirectory.appendingPathComponent("\(sound.id)-alarm.wav"))
        }
    } catch {
        fatalError("Could not write \(sound.id): \(error)")
    }
}

let durations = Array(durationSlots)
try manifest(durations: durations).write(to: manifestFile, atomically: true, encoding: .utf8)

for group in [Group.practical, .fun, .whacky] {
    let members = catalog.filter { $0.group == group }
    print("\(group.rawValue): \(members.count) sounds, \(members.filter(\.hasAlarm).count) with alarms")
}
print("total: \(catalog.count) sounds, \(catalog.filter(\.hasAlarm).count) alarms, "
    + String(format: "%.0f s of notification audio", durations.reduce(0, +)))
