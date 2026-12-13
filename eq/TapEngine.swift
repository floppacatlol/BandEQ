import CoreAudio
import Foundation

nonisolated enum TapError: LocalizedError {
    case noOutputDevice
    case tap(OSStatus)
    case aggregate(OSStatus)
    case unsupportedFormat
    case io(OSStatus)
    case noProcesses

    var errorDescription: String? {
        switch self {
        case .noOutputDevice: return "No default output device."
        case .tap(let s): return "Could not create audio tap (\(s)). Check the audio capture permission."
        case .aggregate(let s): return "Could not create aggregate device (\(s))."
        case .unsupportedFormat: return "Audio device uses an unsupported stream format (expected 32-bit float PCM)."
        case .io(let s): return "Could not start audio I/O (\(s))."
        case .noProcesses: return "Selected apps are not producing audio yet. Start playback first."
        }
    }
}

nonisolated enum PermissionProbeResult: Sendable {
    case granted
    case failed(OSStatus)
}

nonisolated final class TapEngine {
    static func probeAudioCapturePermission() -> PermissionProbeResult {
        var excluded: [AudioObjectID] = []
        if let selfObj = CA.processObject(forPID: ProcessInfo.processInfo.processIdentifier) {
            excluded.append(selfObj)
        }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        desc.uuid = UUID()
        desc.name = "BandEQ Permission Probe"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted

        var tapID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(desc, &tapID)
        if status == noErr, tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            return .granted
        }
        return .failed(status)
    }

    let dsp = EQDSP()
    private(set) var sampleRate: Double = 48000
    var onDefaultOutputChanged: (@Sendable () -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var outputListenerBlock: AudioObjectPropertyListenerBlock?

    var isRunning: Bool { procID != nil }

    func start(processObjects: [AudioObjectID],
               global: Bool,
               prepareDSP: ((Double) -> Void)? = nil) throws {
        stop()
        guard let outDevID = CA.defaultOutputDeviceID(),
              let outUID = CA.string(outDevID, kAudioDevicePropertyDeviceUID) else {
            throw TapError.noOutputDevice
        }
        if !global && processObjects.isEmpty { throw TapError.noProcesses }

        let desc: CATapDescription
        if global {
            var excluded: [AudioObjectID] = []
            if let selfObj = CA.processObject(forPID: ProcessInfo.processInfo.processIdentifier) {
                excluded.append(selfObj)
            }
            desc = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        } else {
            desc = CATapDescription(stereoMixdownOfProcesses: processObjects)
        }
        desc.uuid = UUID()
        desc.name = "BandEQ Tap"
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped

        var status = AudioHardwareCreateProcessTap(desc, &tapID)
        guard status == noErr else { throw TapError.tap(status) }

        let tapUID = CA.string(tapID, kAudioTapPropertyUID) ?? desc.uuid.uuidString
        let inBufferOffset = CA.bufferCount(outDevID, scope: kAudioObjectPropertyScopeInput)

        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "BandEQ Aggregate",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: tapUID
            ]]
        ]
        status = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggID)
        guard status == noErr else { cleanup(); throw TapError.aggregate(status) }

        if let outFmt = CA.streamFormat(aggID, scope: kAudioObjectPropertyScopeOutput),
           !Self.isFloat32PCM(outFmt) {
            cleanup()
            throw TapError.unsupportedFormat
        }
        if let tapFmt = CA.tapFormat(tapID), !Self.isFloat32PCM(tapFmt) {
            cleanup()
            throw TapError.unsupportedFormat
        }

        sampleRate = CA.double(aggID, kAudioDevicePropertyNominalSampleRate) ?? 48000
        dsp.reset()
        prepareDSP?(sampleRate)

        let dsp = self.dsp
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil) { _, inData, _, outData, _ in
            dsp.render(inData: inData, inBufferOffset: inBufferOffset, outData: outData)
        }
        guard status == noErr else { cleanup(); throw TapError.io(status) }

        status = AudioDeviceStart(aggID, procID)
        guard status == noErr else { cleanup(); throw TapError.io(status) }

        installOutputDeviceListener()
    }

    func stop() { cleanup() }

    private static func isFloat32PCM(_ fmt: AudioStreamBasicDescription) -> Bool {
        fmt.mFormatID == kAudioFormatLinearPCM
            && (fmt.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            && fmt.mBitsPerChannel == 32
    }

    private func installOutputDeviceListener() {
        removeOutputDeviceListener()
        guard let handler = onDefaultOutputChanged else { return }
        var addr = CA.address(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            handler()
        }
        if AudioObjectAddPropertyListenerBlock(CA.system, &addr, .main, block) == noErr {
            outputListenerBlock = block
        }
    }

    private func removeOutputDeviceListener() {
        guard let block = outputListenerBlock else { return }
        var addr = CA.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(CA.system, &addr, .main, block)
        outputListenerBlock = nil
    }

    private func cleanup() {
        removeOutputDeviceListener()
        if let p = procID {
            AudioDeviceStop(aggID, p)
            AudioDeviceDestroyIOProcID(aggID, p)
            procID = nil
        }
        if aggID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggID)
            aggID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        dsp.reset()
    }

    deinit { cleanup() }
}
