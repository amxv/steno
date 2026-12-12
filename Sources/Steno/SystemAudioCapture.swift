import AVFAudio
import CoreAudio
import StenoCore

/// A private aggregate gives the mic and the process tap one clock without
/// changing the Mac's default devices or routing playback through steno.
final class SystemAudioCapture {
    private let hardware = AudioHardwareSystem.shared
    private var tap: AudioHardwareTap?
    private var aggregate: AudioHardwareAggregateDevice?
    private var callback: AudioDeviceIOProcID?
    private var mixer: MixedAudioInput?
    private var rateListener: AudioObjectPropertyListenerBlock?
    private var rateAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    struct Unavailable: LocalizedError {
        var errorDescription: String? {
            "Could not record mic and system audio. Check System Settings → Privacy & Security → Screen & System Audio Recording."
        }
    }

    func start(receive: @escaping MixedAudioInput.Receiver,
               emit: @escaping @Sendable (CaptureEvent) -> Void) throws {
        guard let mic = try hardware.defaultInputDevice else { throw RecordingError.unsupportedFormat }
        let uid = try mic.uid
        let micStreams = try mic.inputStreamConfiguration.count
        guard micStreams > 0 else { throw RecordingError.unsupportedFormat }
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "steno system audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard let tap = try hardware.makeProcessTap(description: description) else { throw Unavailable() }
        self.tap = tap
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: "steno mic and system audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: try tap.uid, kAudioSubTapDriftCompensationKey: true]]
        ]
        guard let device = try hardware.makeAggregateDevice(description: configuration) else { throw Unavailable() }
        aggregate = device
        let streams = try device.streams.filter { try $0.direction == .input }
        guard streams.count == micStreams + 1 else { throw Unavailable() }
        for stream in streams {
            let format = try stream.virtualFormat
            guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32 else { throw Unavailable() }
        }
        let mixer = try MixedAudioInput(rate: device.nominalSampleRate, micStreams: micStreams,
            capacity: AVAudioFrameCount(max(4096, try device.bufferFrameSize)), receive: receive,
            failed: { emit(.failure("Mic and system audio fell out of sync. Check the audio devices and try again.")) })
        self.mixer = mixer
        let status = AudioDeviceCreateIOProcIDWithBlock(&callback, device.id, nil) { @Sendable _, input, time, _, _ in
            mixer.push(input, hostTime: time.pointee.mHostTime)
        }
        guard status == noErr, let callback else { throw Unavailable() }
        try device.start(IOProcID: callback)
        let listener: AudioObjectPropertyListenerBlock = { @Sendable _, _ in emit(.deviceChanged) }
        if AudioObjectAddPropertyListenerBlock(device.id, &rateAddress, .main, listener) == noErr {
            rateListener = listener
        }
    }

    func stop() {
        if let aggregate {
            if let rateListener {
                AudioObjectRemovePropertyListenerBlock(aggregate.id, &rateAddress, .main, rateListener)
                self.rateListener = nil
            }
            if let callback {
                AudioDeviceStop(aggregate.id, callback)
                AudioDeviceDestroyIOProcID(aggregate.id, callback)
                self.callback = nil
            }
            mixer?.finish()
            mixer = nil
            try? hardware.destroyAggregateDevice(aggregate)
            self.aggregate = nil
        }
        if let tap {
            try? hardware.destroyProcessTap(tap)
            self.tap = nil
        }
    }
}
