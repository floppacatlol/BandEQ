import Foundation
import CoreAudio
import os

nonisolated enum BandType: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowShelf = "Low shelf", peak = "Peak", highShelf = "High shelf"
    var id: String { rawValue }
}

nonisolated struct EQBand: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var type: BandType
    var frequency: Double
    var gain: Double
    var q: Double
}

nonisolated struct Biquad: Sendable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
}

nonisolated final class EQDSP: @unchecked Sendable {
    static let maxBands = 10
    static let maxChannels = 8
    static let meterRingSize = 4096
    private static let meterRingMask = meterRingSize - 1

    private struct PendingMeta {
        var count = 0
        var preamp: Float = 1
        var dirty = false
        var needsReset = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: PendingMeta())
    private let pending = UnsafeMutablePointer<Biquad>.allocate(capacity: maxBands)

    private let active = UnsafeMutablePointer<Biquad>.allocate(capacity: maxBands)
    private var activeCount = 0
    private var preamp: Float = 1
    private let state = UnsafeMutablePointer<Double>.allocate(capacity: maxChannels * maxBands * 2)

    private let meterRing = UnsafeMutablePointer<Float>.allocate(capacity: meterRingSize)
    private var meterWriteIndex = 0
    private let meterLock = OSAllocatedUnfairLock(initialState: 0)

    init() {
        pending.initialize(repeating: Biquad(), count: Self.maxBands)
        active.initialize(repeating: Biquad(), count: Self.maxBands)
        state.initialize(repeating: 0, count: Self.maxChannels * Self.maxBands * 2)
        meterRing.initialize(repeating: 0, count: Self.meterRingSize)
    }

    deinit {
        pending.deallocate()
        active.deallocate()
        state.deallocate()
        meterRing.deallocate()
    }

    // MARK: Control thread

    func update(bands: [EQBand], preampDB: Double, sampleRate: Double) {
        let coefs = bands.prefix(Self.maxBands).map { Self.coefficients($0, sampleRate: sampleRate) }
        let linearPreamp = Float(pow(10, preampDB / 20))
        lock.withLock { meta in
            for i in 0..<coefs.count { pending[i] = coefs[i] }
            meta.count = coefs.count
            meta.preamp = linearPreamp
            meta.dirty = true
        }
    }

    func reset() {
        lock.withLock { meta in
            meta.needsReset = true
        }
    }

    func copyRecentSamples(into destination: inout [Float]) {
        let count = min(destination.count, Self.meterRingSize)
        guard count > 0 else { return }
        let head = meterLock.withLock { $0 }
        let start = head &- count
        for i in 0..<count {
            destination[i] = meterRing[(start &+ i) & Self.meterRingMask]
        }
    }

    // MARK: Audio thread

    func render(inData: UnsafePointer<AudioBufferList>,
                inBufferOffset: Int,
                outData: UnsafeMutablePointer<AudioBufferList>) {
        lock.withLockIfAvailable { meta in
            if meta.needsReset {
                state.update(repeating: 0, count: Self.maxChannels * Self.maxBands * 2)
                meterRing.update(repeating: 0, count: Self.meterRingSize)
                meta.needsReset = false
            }
            if meta.dirty {
                activeCount = meta.count
                for i in 0..<activeCount { active[i] = pending[i] }
                preamp = meta.preamp
                meta.dirty = false
            }
        }

        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        let outs = UnsafeMutableAudioBufferListPointer(outData)

        func zeroOutputs() {
            for buf in outs {
                if let ptr = buf.mData, buf.mDataByteSize > 0 {
                    memset(ptr, 0, Int(buf.mDataByteSize))
                }
            }
        }

        guard !outs.isEmpty, inBufferOffset < ins.count else {
            zeroOutputs()
            return
        }

        let inBufCount = ins.count - inBufferOffset
        let inPlanar = inBufCount > 1 && ins[inBufferOffset].mNumberChannels == 1
        let inCh = inPlanar ? inBufCount : Int(ins[inBufferOffset].mNumberChannels)

        let outPlanar = outs.count > 1 && outs[0].mNumberChannels == 1
        let outCh = outPlanar ? outs.count : Int(outs[0].mNumberChannels)

        guard inCh > 0, outCh > 0 else {
            zeroOutputs()
            return
        }

        if !outPlanar && outs.count > 1 {
            for i in 1..<outs.count {
                if let ptr = outs[i].mData, outs[i].mDataByteSize > 0 {
                    memset(ptr, 0, Int(outs[i].mDataByteSize))
                }
            }
        }

        let baseWrite = meterWriteIndex
        var meterFrames = 0

        for c in 0..<outCh {
            let outPtr: UnsafeMutablePointer<Float>
            let outStride: Int
            let outFrames: Int

            if outPlanar {
                let buf = outs[c]
                guard let base = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                outPtr = base
                outStride = 1
                outFrames = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            } else {
                let buf = outs[0]
                guard let base = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                outPtr = base.advanced(by: c)
                outStride = outCh
                outFrames = Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * outCh)
            }

            if c >= inCh || c >= Self.maxChannels {
                for f in 0..<outFrames { outPtr[f * outStride] = 0 }
                continue
            }

            let inPtr: UnsafePointer<Float>
            let inStride: Int
            let inFrames: Int

            if inPlanar {
                let buf = ins[inBufferOffset + c]
                guard let base = buf.mData?.assumingMemoryBound(to: Float.self) else {
                    for f in 0..<outFrames { outPtr[f * outStride] = 0 }
                    continue
                }
                inPtr = UnsafePointer(base)
                inStride = 1
                inFrames = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            } else {
                let buf = ins[inBufferOffset]
                guard let base = buf.mData?.assumingMemoryBound(to: Float.self) else {
                    for f in 0..<outFrames { outPtr[f * outStride] = 0 }
                    continue
                }
                inPtr = UnsafePointer(base).advanced(by: c)
                inStride = inCh
                inFrames = Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * inCh)
            }

            let frames = min(inFrames, outFrames)
            for f in 0..<frames {
                let raw = Double(inPtr[f * inStride] * preamp)
                var x = raw.isFinite ? raw : 0.0
                for b in 0..<activeCount {
                    let q = active[b]
                    let s = state + ((c * Self.maxBands + b) * 2)
                    let y = q.b0 * x + s[0]
                    if !y.isFinite {
                        s[0] = 0
                        s[1] = 0
                        x = 0
                        break
                    }
                    s[0] = q.b1 * x - q.a1 * y + s[1]
                    s[1] = q.b2 * x - q.a2 * y
                    x = y
                }
                let outSample = Float(max(-1.0, min(1.0, x)))
                outPtr[f * outStride] = outSample
                if c == 0 {
                    meterRing[(baseWrite &+ f) & Self.meterRingMask] = outSample
                } else if c == 1 {
                    let idx = (baseWrite &+ f) & Self.meterRingMask
                    meterRing[idx] = 0.5 * (meterRing[idx] + outSample)
                }
            }
            if frames < outFrames {
                for f in frames..<outFrames {
                    outPtr[f * outStride] = 0
                    if c == 0 {
                        meterRing[(baseWrite &+ f) & Self.meterRingMask] = 0
                    }
                }
            }
            if c == 0 { meterFrames = outFrames }
        }

        if meterFrames > 0 {
            meterWriteIndex = baseWrite &+ meterFrames
            let published = meterWriteIndex
            meterLock.withLockIfAvailable { $0 = published }
        }
    }

    // MARK: Math (RBJ cookbook)

    static func coefficients(_ band: EQBand, sampleRate fs: Double) -> Biquad {
        let f = min(max(band.frequency, 10), fs * 0.45)
        let A = pow(10, band.gain / 40)
        let w0 = 2 * Double.pi * f / fs
        let cosw = cos(w0), sinw = sin(w0)
        let q = max(band.q, 0.1)
        let alpha = sinw / (2 * q)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        let sq = 2 * sqrt(A) * alpha
        switch band.type {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cosw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cosw; a2 = 1 - alpha / A
        case .lowShelf:
            b0 = A * ((A + 1) - (A - 1) * cosw + sq)
            b1 = 2 * A * ((A - 1) - (A + 1) * cosw)
            b2 = A * ((A + 1) - (A - 1) * cosw - sq)
            a0 = (A + 1) + (A - 1) * cosw + sq
            a1 = -2 * ((A - 1) + (A + 1) * cosw)
            a2 = (A + 1) + (A - 1) * cosw - sq
        case .highShelf:
            b0 = A * ((A + 1) + (A - 1) * cosw + sq)
            b1 = -2 * A * ((A - 1) + (A + 1) * cosw)
            b2 = A * ((A + 1) + (A - 1) * cosw - sq)
            a0 = (A + 1) - (A - 1) * cosw + sq
            a1 = 2 * ((A - 1) - (A + 1) * cosw)
            a2 = (A + 1) - (A - 1) * cosw - sq
        }
        return Biquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    static func magnitudeDB(_ bq: Biquad, frequency f: Double, sampleRate fs: Double) -> Double {
        let w = 2 * Double.pi * f / fs
        let c1 = cos(w), c2 = cos(2 * w)
        let num = bq.b0*bq.b0 + bq.b1*bq.b1 + bq.b2*bq.b2 + 2*(bq.b0*bq.b1 + bq.b1*bq.b2)*c1 + 2*bq.b0*bq.b2*c2
        let den = 1 + bq.a1*bq.a1 + bq.a2*bq.a2 + 2*(bq.a1 + bq.a1*bq.a2)*c1 + 2*bq.a2*c2
        return 10 * log10(max(num / max(den, 1e-12), 1e-12))
    }
}
