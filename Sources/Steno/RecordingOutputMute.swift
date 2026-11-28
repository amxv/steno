import AudioToolbox
import CoreAudio
import OSLog

/// Owns only the output change made for the current recording.
@MainActor
final class RecordingOutputMute {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var defaultOutput = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                          mScope: kAudioObjectPropertyScopeGlobal,
                                                          mElement: kAudioObjectPropertyElementMain)
    private var listener: AudioObjectPropertyListenerBlock?
    private var device: AudioDeviceID?
    private var restore: (() -> Void)?
    private var active = false
    private let log = Logger(subsystem: "com.amxv.steno", category: "output")

    func start() {
        guard !active else { return }
        active = true
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateDevice() }
        }
        if AudioObjectAddPropertyListenerBlock(system, &defaultOutput, .main, block) == noErr {
            listener = block
        }
        updateDevice()
    }

    func stop() {
        active = false
        if let listener {
            AudioObjectRemovePropertyListenerBlock(system, &defaultOutput, .main, listener)
            self.listener = nil
        }
        restore?()
        restore = nil
        device = nil
    }

    private func updateDevice() {
        guard active else { return }
        var next = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: next))
        guard AudioObjectGetPropertyData(system, &defaultOutput, 0, nil, &size, &next) == noErr,
              device != next else { return }
        restore?()
        restore = nil
        device = next
        guard next != kAudioObjectUnknown else { return }

        // Prefer the hardware mute switch so the volume slider stays where it was.
        if silence(next, selector: kAudioDevicePropertyMute, value: UInt32(1)) { return }
        if silence(next, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, value: Float32(0)) { return }
        log.notice("Output device has no writable mute or main volume control")
    }

    private func silence<Value: BitwiseCopyable & Equatable>(
        _ device: AudioDeviceID, selector: AudioObjectPropertySelector, value: Value
    ) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                mElement: kAudioObjectPropertyElementMain)
        var original = value
        var size = UInt32(MemoryLayout<Value>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &original) == noErr else { return false }
        if original == value { return true }
        var writable: DarwinBoolean = false
        var muted = value
        guard AudioObjectIsPropertySettable(device, &address, &writable) == noErr, writable.boolValue,
              AudioObjectSetPropertyData(device, &address, 0, nil, size, &muted) == noErr else { return false }
        restore = { [log] in
            var current = value
            // A volume adjustment made during capture belongs to the user. If
            // the mute write is still pending, queue the restore behind it.
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &current) == noErr,
               current != value, current != original { return }
            if AudioObjectSetPropertyData(device, &address, 0, nil, size, &original) != noErr {
                log.error("Could not restore recording output device")
            }
        }
        return true
    }
}
