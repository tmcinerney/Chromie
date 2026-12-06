import AVFoundation
import CoreAudio
import Foundation

struct AudioInputDevice: Identifiable, Hashable {
    let uid: String
    let deviceID: AudioDeviceID
    let name: String
    let channelCount: Int

    var id: String { uid }
}

enum AudioInputHelper {
    static func listInputDevices() -> [AudioInputDevice] {
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &propAddr, 0, nil, &size
        ) == noErr, size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var devs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &propAddr, 0, nil, &size, &devs
        ) == noErr else { return [] }

        var result: [AudioInputDevice] = []
        for dev in devs {
            let channels = inputChannelCount(for: dev)
            guard channels > 0 else { continue }
            guard let uid = stringProperty(kAudioDevicePropertyDeviceUID, on: dev), !uid.isEmpty else { continue }
            let name = stringProperty(kAudioObjectPropertyName, on: dev) ?? uid
            result.append(AudioInputDevice(uid: uid, deviceID: dev, name: name, channelCount: channels))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func defaultInputDevice() -> AudioInputDevice? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
        ) == noErr, deviceID != 0 else { return nil }
        guard let uid = stringProperty(kAudioDevicePropertyDeviceUID, on: deviceID) else { return nil }
        let name = stringProperty(kAudioObjectPropertyName, on: deviceID) ?? uid
        let channels = inputChannelCount(for: deviceID)
        return AudioInputDevice(uid: uid, deviceID: deviceID, name: name, channelCount: max(1, channels))
    }

    static func effectiveDevice(forUID uid: String) -> AudioInputDevice? {
        let clean = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty, let match = listInputDevices().first(where: { $0.uid == clean }) {
            return match
        }
        return defaultInputDevice()
    }

    static func applyInputDevice(uid: String, to engine: AVAudioEngine) {
        let clean = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let dev = listInputDevices().first(where: { $0.uid == clean }),
              let audioUnit = engine.inputNode.audioUnit else { return }
        var devID = dev.deviceID
        AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &devID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
    }

    /// Extracts a clean 1-channel Float32 buffer from single- or multi-channel hardware input.
    /// Multi-channel interfaces (e.g. 20ch USB audio) produce digital zeroes if fed straight into
    /// CoreAudio's AVAudioConverter without a channel layout matrix.
    nonisolated static func extractMonoFloat32(
        from buffer: AVAudioPCMBuffer,
        preferredChannel: Int
    ) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let monoFmt = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: buffer.format.sampleRate,
            channels: 1,
            interleaved: false
        ) else { return nil }

        guard let out = AVAudioPCMBuffer(pcmFormat: monoFmt, frameCapacity: buffer.frameLength),
              let dst = out.floatChannelData?[0] else { return nil }
        out.frameLength = buffer.frameLength

        let channels = Int(buffer.format.channelCount)
        if let floatChannels = buffer.floatChannelData, channels > 0 {
            if preferredChannel >= 1 && preferredChannel <= channels {
                let src = floatChannels[preferredChannel - 1]
                for i in 0..<frames { dst[i] = src[i] }
                return out
            }
            if channels == 1 || channels > 2 {
                // On multi-channel USB interfaces (>2ch), default Auto to Channel 1 so loopback/ADAT channels don't bleed in.
                let src = floatChannels[0]
                for i in 0..<frames { dst[i] = src[i] }
                return out
            }
            // Stereo (2ch): sum active channels so L-only or R-only mics work automatically.
            // Auto mode: sum active channels (peak > -54 dBFS) so silent channels never dilute the mic.
            var active = 0
            for c in 0..<channels {
                let src = floatChannels[c]
                var peak: Float = 0
                for i in 0..<frames {
                    let a = abs(src[i])
                    if a > peak { peak = a }
                }
                if peak > 0.002 {
                    active += 1
                    for i in 0..<frames { dst[i] += src[i] }
                }
            }
            if active == 0 {
                let src = floatChannels[0]
                for i in 0..<frames { dst[i] = src[i] }
            } else if active > 1 {
                let scale = 1.0 / sqrt(Float(active))
                for i in 0..<frames {
                    dst[i] = max(-1.0, min(1.0, dst[i] * scale))
                }
            }
            return out
        }

        // Fallback for non-Float32 inputs (rare): convert first or copy via float converter if needed.
        if let int16Channels = buffer.int16ChannelData, channels > 0 {
            let idx = (preferredChannel >= 1 && preferredChannel <= channels) ? (preferredChannel - 1) : 0
            let src = int16Channels[idx]
            for i in 0..<frames { dst[i] = Float(src[i]) / 32768.0 }
            return out
        }
        return nil
    }

    /// Probes input levels per channel for 0.8s so users can see which channel carries their mic.
    static func probeLevels(uid: String) async -> Result<[(channel: Int, peak: Float)], Error> {
        let granted = await withCheckedContinuation { cont in
            AVCaptureDevice.requestAccess(for: .audio) { cont.resume(returning: $0) }
        }
        guard granted else {
            return .failure(LLMError.invalidResponse("Microphone access denied."))
        }

        let engine = AVAudioEngine()
        applyInputDevice(uid: uid, to: engine)
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
            return .failure(LLMError.invalidResponse("No usable audio input format."))
        }

        let chCount = Int(fmt.channelCount)
        final class PeakBox: @unchecked Sendable {
            var peaks: [Float]
            let lock = NSLock()
            init(count: Int) { self.peaks = [Float](repeating: 0, count: count) }
            func update(from buf: AVAudioPCMBuffer, channels: Int) {
                guard let chs = buf.floatChannelData else { return }
                let n = Int(buf.frameLength)
                lock.lock()
                for c in 0..<min(channels, peaks.count) {
                    let src = chs[c]
                    var m = peaks[c]
                    for i in 0..<n {
                        let a = abs(src[i])
                        if a > m { m = a }
                    }
                    peaks[c] = m
                }
                lock.unlock()
            }
            func snapshot() -> [Float] {
                lock.lock()
                defer { lock.unlock() }
                return peaks
            }
        }

        let box = PeakBox(count: chCount)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buf, _ in
            box.update(from: buf, channels: chCount)
        }
        do {
            engine.prepare()
            try engine.start()
            try await Task.sleep(for: .milliseconds(800))
            input.removeTap(onBus: 0)
            engine.stop()
            let peaks = box.snapshot().enumerated().map { (channel: $0.offset + 1, peak: $0.element) }
            return .success(peaks)
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            return .failure(error)
        }
    }

    private static func inputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, on deviceID: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfValue: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &cfValue) == noErr,
              let val = cfValue?.takeRetainedValue() else { return nil }
        return val as String
    }
}
