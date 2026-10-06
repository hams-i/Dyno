import AppKit
import AudioToolbox
import CoreAudio

/// Only a transient amplitude is retained. No audio files or microphone input.
struct AudioAudibility {
    private var lastSoundAt: TimeInterval?

    mutating func update(peak: Float, volume: Float, muted: Bool, time: TimeInterval) -> Bool {
        guard !muted, volume > 0 else { lastSoundAt = nil; return false }
        if peak.isFinite, peak * volume > 0.0001 { lastSoundAt = time }
        return lastSoundAt.map { time - $0 < 0.15 } ?? false
    }
}

private final class AudioPeakMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: Float = 0
    func put(_ value: Float) { lock.lock(); peak = max(peak, value); lock.unlock() }
    func take() -> Float { lock.lock(); defer { lock.unlock() }; let value = peak; peak = 0; return value }
}

@MainActor
final class AudioActivityService: ObservableObject {
    @Published private(set) var isAudible = false
    @Published private(set) var isMonitoringAvailable = false
    private let peaks = AudioPeakMailbox()
    private let audioQueue = DispatchQueue(label: "com.dynoisland.audio-level", qos: .userInteractive)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var outputID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var timer: Timer?
    private var audibility = AudioAudibility()
#if DEBUG
    private(set) var debugPeak: Float = 0
    private(set) var debugOutputMuted = false
    private(set) var debugOutputVolume: Float = 0
#endif

    func start() {
        guard timer == nil else { return }
        outputID = defaultOutputDevice()
        configureTap()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        destroyTap()
        isAudible = false
    }

    private func poll() {
        let currentOutput = defaultOutputDevice()
        if currentOutput != outputID {
            destroyTap()
            outputID = currentOutput
            audibility = AudioAudibility()
            _ = peaks.take()
            configureTap()
        }
        let muted = outputID == kAudioObjectUnknown
            || readUInt(outputID, kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput) == 1
        let volume = readFloat(outputID, kAudioDevicePropertyVolumeScalar)
            ?? readFloat(outputID, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            ?? max(readFloat(outputID, kAudioDevicePropertyVolumeScalar, element: 1) ?? 1,
                   readFloat(outputID, kAudioDevicePropertyVolumeScalar, element: 2) ?? 1)
        let peak = peaks.take()
#if DEBUG
        debugPeak = max(debugPeak, peak)
        debugOutputMuted = muted
        debugOutputVolume = volume
#endif
        let value = audibility.update(peak: peak, volume: volume, muted: muted,
                                     time: ProcessInfo.processInfo.systemUptime)
        if value != isAudible { isAudible = value }
    }

    private func configureTap() {
        guard #available(macOS 14.2, *), outputID != kAudioObjectUnknown,
              let outputUID = deviceUID(outputID) else { return }
        let description = CATapDescription(excludingProcesses: [], deviceUID: outputUID, stream: 0)
        description.name = "Dyno audio activity"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else { return }
        var format = AudioStreamBasicDescription()
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 || format.mBitsPerChannel == 64 else {
            destroyTap(); return
        }
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Dyno audio meter",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        guard AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregateID) == noErr else {
            destroyTap(); return
        }
        let mailbox = peaks
        let bits = format.mBitsPerChannel
        let status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregateID, audioQueue) { _, input, _, _, _ in
            var peak: Float = 0
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = buffer.mData else { continue }
                if bits == 32 {
                    let samples = data.assumingMemoryBound(to: Float.self)
                    for index in 0..<(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) {
                        let value = abs(samples[index])
                        if value.isFinite { peak = max(peak, value) }
                    }
                } else {
                    let samples = data.assumingMemoryBound(to: Double.self)
                    for index in 0..<(Int(buffer.mDataByteSize) / MemoryLayout<Double>.size) {
                        let value = abs(samples[index])
                        if value.isFinite { peak = max(peak, Float(min(value, 1))) }
                    }
                }
            }
            mailbox.put(peak)
        }
        guard status == noErr, AudioDeviceStart(aggregateID, ioProc) == noErr else {
            destroyTap(); return
        }
        isMonitoringAvailable = true
    }

    private func destroyTap() {
        if let ioProc, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProc)
            AudioDeviceDestroyIOProcID(aggregateID, ioProc)
        }
        ioProc = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if #available(macOS 14.2, *), tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        isMonitoringAvailable = false
    }

    private func defaultOutputDevice() -> AudioObjectID {
        readUInt(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                 scope: kAudioObjectPropertyScopeGlobal) ?? AudioObjectID(kAudioObjectUnknown)
    }

    private func deviceUID(_ device: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid.map { $0.takeRetainedValue() as String }
    }

    private func readUInt(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func readFloat(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                           element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> Float32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
