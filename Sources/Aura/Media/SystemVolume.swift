import AudioToolbox
import CoreAudio
import Foundation

/// Reads and sets the Mac's current output volume (speakers, headphones, AirPods...).
@MainActor
final class SystemVolume: ObservableObject {
    @Published private(set) var volume: Double = 0.5     // 0...1
    @Published private(set) var deviceName = ""
    @Published private(set) var canSetVolume = true

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var timer: Timer?

    init() {
        refresh()
        // Keeps the slider in sync with volume keys and output changes (e.g. AirPods connecting).
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        device = Self.defaultOutputDevice()
        deviceName = Self.name(of: device) ?? "Mac"
        if let v = Self.getVolume(device) {
            volume = Double(v)
            canSetVolume = Self.isSettable(device)
        } else {
            canSetVolume = false
        }
    }

    func set(_ value: Double) {
        let clamped = Float32(min(1, max(0, value)))
        var v = clamped
        var address = Self.volumeAddress
        let size = UInt32(MemoryLayout<Float32>.size)
        if AudioObjectSetPropertyData(device, &address, 0, nil, size, &v) == noErr {
            volume = Double(clamped)
        }
    }

    // MARK: - Core Audio helpers

    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static func defaultOutputDevice() -> AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    private static func getVolume(_ device: AudioObjectID) -> Float32? {
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func isSettable(_ device: AudioObjectID) -> Bool {
        var address = volumeAddress
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private static func name(of device: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }
}
