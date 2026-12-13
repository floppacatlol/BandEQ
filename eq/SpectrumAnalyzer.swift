import Accelerate
import Foundation

nonisolated final class SpectrumAnalyzer {
    static let fftSize = 2048
    static let displayBins = 72
    static let minFreq = 20.0
    static let maxFreq = 20000.0

    private let log2n = vDSP_Length(11) // 2^11 = 2048
    private let halfN = fftSize / 2
    private let fftSetup: FFTSetup?
    private var window: [Float]
    private var samples: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var mags: [Float]
    private var rawBins: [Float]
    private(set) var levels: [Float]

    var hasEnergy: Bool {
        levels.contains { $0 > 0.002 }
    }

    init() {
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        window = [Float](repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        samples = [Float](repeating: 0, count: Self.fftSize)
        windowed = [Float](repeating: 0, count: Self.fftSize)
        real = [Float](repeating: 0, count: halfN)
        imag = [Float](repeating: 0, count: halfN)
        mags = [Float](repeating: 0, count: halfN)
        rawBins = [Float](repeating: 0, count: Self.displayBins)
        levels = [Float](repeating: 0, count: Self.displayBins)
    }

    deinit {
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    func update(from dsp: EQDSP, sampleRate: Double, running: Bool) -> [Float] {
        guard running, sampleRate > 0, let fftSetup else {
            decayToZero()
            return levels
        }

        dsp.copyRecentSamples(into: &samples)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(Self.fftSize))

        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                guard let rPtr = rBuf.baseAddress, let iPtr = iBuf.baseAddress else { return }
                var split = DSPSplitComplex(realp: rPtr, imagp: iPtr)
                windowed.withUnsafeBytes { raw in
                    if let base = raw.bindMemory(to: DSPComplex.self).baseAddress {
                        vDSP_ctoz(base, 2, &split, 1, vDSP_Length(halfN))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfN))
            }
        }

        let binHz = sampleRate / Double(Self.fftSize)
        let normFactor = Float(Self.fftSize) * 0.5
        let minDB: Double = -64.0
        let maxDB: Double = -8.0
        let spanDB = maxDB - minDB
        let ratio = Self.maxFreq / Self.minFreq
        let count = Self.displayBins

        for i in 0..<count {
            let t0 = max(0.0, (Double(i) - 0.5) / Double(count - 1))
            let tMid = Double(i) / Double(count - 1)
            let t1 = min(1.0, (Double(i) + 0.5) / Double(count - 1))

            let fLow = Self.minFreq * pow(ratio, t0)
            let fMid = Self.minFreq * pow(ratio, tMid)
            let fHigh = Self.minFreq * pow(ratio, t1)

            let bLow = fLow / binHz
            let bMid = fMid / binHz
            let bHigh = fHigh / binHz

            let magSq: Float
            if bHigh - bLow < 1.0 {
                let clamped = min(max(bMid, 1.0), Double(halfN - 2))
                let lo = Int(floor(clamped))
                let frac = Float(clamped - Double(lo))
                magSq = mags[lo] * (1 - frac) + mags[lo + 1] * frac
            } else {
                let lo = max(1, min(halfN - 1, Int(floor(bLow))))
                let hi = max(lo, min(halfN - 1, Int(ceil(bHigh))))
                var peak: Float = 0
                for b in lo...hi {
                    if mags[b] > peak { peak = mags[b] }
                }
                magSq = peak
            }

            let amp = Double(sqrt(max(magSq, 0)) / normFactor)
            let tilt = 2.5 * log2(fMid / 1000.0)
            let db = 20.0 * log10(max(amp, 1e-6)) + tilt
            let normalized = Float(min(max((db - minDB) / spanDB, 0.0), 1.0))
            rawBins[i] = normalized
        }

        // Light 3-point spatial smoothing + fast-attack / smooth-decay ballistics
        for i in 0..<count {
            let prev = rawBins[max(0, i - 1)]
            let cur = rawBins[i]
            let next = rawBins[min(count - 1, i + 1)]
            let target = 0.2 * prev + 0.6 * cur + 0.2 * next
            let alpha: Float = target > levels[i] ? 0.55 : 0.18
            levels[i] += (target - levels[i]) * alpha
            if levels[i] < 0.001 { levels[i] = 0 }
        }

        return levels
    }

    func clear() {
        for i in 0..<levels.count { levels[i] = 0 }
    }

    private func decayToZero() {
        for i in 0..<levels.count {
            levels[i] *= 0.72
            if levels[i] < 0.001 { levels[i] = 0 }
        }
    }
}
