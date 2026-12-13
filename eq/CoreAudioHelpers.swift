import CoreAudio

nonisolated struct AudioProcess: Identifiable, Hashable, Sendable {
    let id: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
}

nonisolated enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ sel: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func uint32(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var a = address(sel, scope: scope)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func int32(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Int32? {
        var a = address(sel)
        var v: Int32 = 0
        var size = UInt32(MemoryLayout<Int32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func double(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Double? {
        var a = address(sel)
        var v: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = address(sel)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let s = AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &cf)
        guard s == noErr, let cf else { return nil }
        return cf.takeRetainedValue() as String
    }

    static func defaultOutputDeviceID() -> AudioObjectID? {
        guard let dev = uint32(system, kAudioHardwarePropertyDefaultOutputDevice),
              dev != kAudioObjectUnknown else { return nil }
        return dev
    }

    static func defaultOutputDeviceUID() -> String? {
        guard let dev = defaultOutputDeviceID() else { return nil }
        return string(dev, kAudioDevicePropertyDeviceUID)
    }

    static func processObject(forPID pid: pid_t) -> AudioObjectID? {
        var a = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pidVal = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let s = AudioObjectGetPropertyData(
            system, &a,
            UInt32(MemoryLayout<pid_t>.size), &pidVal,
            &size, &obj
        )
        if s == noErr, obj != kAudioObjectUnknown { return obj }
        return audioProcesses().first(where: { $0.pid == pid })?.id
    }

    static func streamFormat(_ obj: AudioObjectID, scope: AudioObjectPropertyScope) -> AudioStreamBasicDescription? {
        var a = address(kAudioDevicePropertyStreamFormat, scope: scope)
        var fmt = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &fmt) == noErr ? fmt : nil
    }

    static func tapFormat(_ tapID: AudioObjectID) -> AudioStreamBasicDescription? {
        var a = address(kAudioTapPropertyFormat)
        var fmt = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioObjectGetPropertyData(tapID, &a, 0, nil, &size, &fmt) == noErr ? fmt : nil
    }

    static func bufferCount(_ obj: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<UInt32>.size) else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: max(Int(size), MemoryLayout<AudioBufferList>.size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, raw) == noErr else { return 0 }
        return Int(raw.load(as: UInt32.self))
    }

    static func audioProcesses() -> [AudioProcess] {
        var a = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let pid = int32(id, kAudioProcessPropertyPID) else { return nil }
            let bundle = string(id, kAudioProcessPropertyBundleID) ?? ""
            let running = (uint32(id, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0
            return AudioProcess(id: id, pid: pid, bundleID: bundle, isRunningOutput: running)
        }
    }
}
