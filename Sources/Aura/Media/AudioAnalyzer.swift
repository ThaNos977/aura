import Accelerate
import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import QuartzCore

/// Hears ONLY Spotify's audio, using a Core Audio process tap (macOS 14.2+).
///
/// - No screen access of any kind (no ScreenCaptureKit, no window or display capture).
/// - The tap is built from Spotify's own processes only (bundle ID starting with "com.spotify.client"),
///   so audio from every other app is never delivered to Aura.
/// - Nothing is recorded or saved: each audio buffer is reduced to a handful of numbers
///   (loudness, bands, beat, brightness, tempo) and then dropped.
/// - When Spotify isn't running, there is no tap at all.
final class AudioAnalyzer: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle
        case waitingForSpotify
        case running
        case failed(String)
    }

    struct Snapshot {
        var level: Float      // overall loudness, 0...1 (auto-gained)
        var bass: Float       // low-end energy, 0...1
        var beatPulse: Float  // 1 right on a beat, decays to 0
        var mid: Float = 0    // 150 Hz – 2 kHz energy, 0...1
        var treble: Float = 0 // above 2 kHz, 0...1
        var onsetPulse: Float = 0  // 1 on any note/hit onset, decays fast
        var beatTime: CFTimeInterval = 0  // CACurrentMediaTime() of the last beat
    }

    /// Slow-moving description of the song, used for mood.
    struct Features {
        var valid = false
        var energy: Float = 0.5      // absolute loudness, 0...1 (~4 s average)
        var tempo: Float = 0         // beats per minute, 0 = unknown
        var brightness: Float = 0.4  // spectral centroid, 0...1
        var bassWeight: Float = 0.3  // share of energy below ~150 Hz
        var onsetRate: Float = 0     // note onsets per second
        var intensity: Float = 1     // short / long energy (>1 = building or drop)
        var sectionCount = 0         // increments at each detected drop
        var lastDrop: CFTimeInterval = 0
    }

    static let spotifyBundlePrefix = "com.spotify.client"

    @Published private(set) var status: Status = .idle

    private var wanted = false
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tappedProcesses: [AudioObjectID] = []
    private var watchTask: Task<Void, Never>?
    private let ioQueue = DispatchQueue(label: "aura.spotify-tap", qos: .userInteractive)

    // Shared between the audio thread and the render loop (guarded by `lock`).
    private let lock = NSLock()
    private var level: Float = 0
    private var bass: Float = 0
    private var lastBeat: CFTimeInterval = 0
    private var mid: Float = 0
    private var treble: Float = 0
    private var lastOnset: CFTimeInterval = 0
    private var features = Features()
    private var resetRequested = false

    // Audio-thread-only state.
    private var channels = 2
    private var interleaved = true
    private var lowpass1: Float = 0
    private var lowpass2: Float = 0
    private var history = [Float](repeating: 0, count: 43)
    private var historyIndex = 0
    private var peakRMS: Float = 0.02
    private var peakBass: Float = 0.005
    private var sampleRate: Float = 48_000

    // Spectrum (audio thread only). Buffers are allocated once and reused: no allocation per buffer.
    private static let fftSize = 1024
    private static let fftLog2: vDSP_Length = 10
    private let fftSetup: FFTSetup
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize)
    private let frame = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize)
    private let window = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize)
    private let realp = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize / 2)
    private let imagp = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize / 2)
    private let mags = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize / 2)
    private let prevMags = UnsafeMutablePointer<Float>.allocate(capacity: AudioAnalyzer.fftSize / 2)
    private var ringIndex = 0
    private var sinceFFT = 0
    private var peakMid: Float = 0.01
    private var peakTreble: Float = 0.005
    private var fluxAverage: Float = 0
    private var energyShort: Float = 0.3
    private var energyLong: Float = 0.3
    private var energySlow: Float = 0.3
    private var brightnessSlow: Float = 0.4
    private var bassWeightSlow: Float = 0.3
    private var onsetRateSlow: Float = 0
    private var lastLowIntensity: CFTimeInterval = 0
    private var beatIntervals: [Float] = []
    private var sectionCount = 0
    private var lastDrop: CFTimeInterval = 0
    private var framesSeen = 0

    override init() {
        fftSetup = vDSP_create_fftsetup(Self.fftLog2, FFTRadix(kFFTRadix2))!
        super.init()
        let n = Self.fftSize
        ring.initialize(repeating: 0, count: n)
        frame.initialize(repeating: 0, count: n)
        window.initialize(repeating: 0, count: n)
        realp.initialize(repeating: 0, count: n / 2)
        imagp.initialize(repeating: 0, count: n / 2)
        mags.initialize(repeating: 0, count: n / 2)
        prevMags.initialize(repeating: 0, count: n / 2)
        vDSP_hann_window(window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = CACurrentMediaTime()
        let since = now - lastBeat
        let pulse = Float(max(0, 1 - since / 0.35))
        let onset = Float(max(0, 1 - (now - lastOnset) / 0.18))
        return Snapshot(level: level, bass: bass, beatPulse: pulse * pulse, mid: mid, treble: treble,
                        onsetPulse: onset * onset, beatTime: lastBeat)
    }

    func currentFeatures() -> Features {
        lock.lock()
        defer { lock.unlock() }
        return status == .running ? features : Features()
    }

    /// Called on a song change: forget the old song's tempo and sections.
    func resetSong() {
        lock.lock()
        resetRequested = true
        lock.unlock()
    }

    @MainActor
    func start() async {
        guard !wanted else { return }
        wanted = true
        rebuildTap()
        // Spotify can launch, quit or spawn new audio processes; re-check every few seconds.
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.wanted else { return }
                let current = Self.spotifyProcessObjects()
                if current != self.tappedProcesses { self.rebuildTap() }
            }
        }
    }

    @MainActor
    func stop() async {
        wanted = false
        watchTask?.cancel()
        watchTask = nil
        teardown()
        status = .idle
    }

    // MARK: - Tap lifecycle

    @MainActor
    private func rebuildTap() {
        teardown()
        guard wanted else { return }

        guard #available(macOS 14.2, *) else {
            status = .failed("Beat sync needs macOS 14.2 or later.")
            return
        }

        let processes = Self.spotifyProcessObjects()
        tappedProcesses = processes
        guard !processes.isEmpty else {
            status = .waitingForSpotify
            return
        }

        do {
            try createTap(for: processes)
            status = .running
        } catch {
            teardown()
            status = .failed(error.localizedDescription)
        }
    }

    @available(macOS 14.2, *)
    private func createTap(for processes: [AudioObjectID]) throws {
        // 1) A private tap that mixes down ONLY Spotify's processes. Spotify keeps playing normally.
        // (Unmuted is the default, so Spotify keeps playing through your speakers as usual.)
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.isPrivate = true
        description.name = "Aura Spotify beat tap"

        var newTap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &newTap), "create the Spotify audio tap")
        tapID = newTap

        // Read the tap's audio format so samples are interpreted correctly.
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(newTap, &address, 0, nil, &size, &format), "read the tap format")
        channels = max(1, Int(format.mChannelsPerFrame))
        if format.mSampleRate > 0 { sampleRate = Float(format.mSampleRate) }
        interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0

        // 2) A private aggregate device whose only input is that tap.
        let outputUID = try Self.defaultOutputDeviceUID()
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aura Spotify Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate), "create the tap device")
        aggregateID = newAggregate

        // 3) Read buffers, turn them into level/bass/beat, discard them.
        var procID: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, newAggregate, ioQueue) { [weak self] _, inputData, _, _, _ in
            self?.handle(inputData)
        }, "start reading the tap")
        ioProcID = procID
        try check(AudioDeviceStart(newAggregate, procID), "start the tap device")
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) {
            AudioHardwareDestroyProcessTap(tapID)
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Finding Spotify

    /// Core Audio process objects that belong to Spotify (main app and its helpers).
    static func spotifyProcessObjects() -> [AudioObjectID] {
        guard #available(macOS 14.2, *) else { return [] }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return [] }

        return objects.filter { object in
            guard let bundleID = bundleID(of: object) else { return false }
            return bundleID.hasPrefix(spotifyBundlePrefix)
        }
        .sorted()
    }

    @available(macOS 14.2, *)
    private static func bundleID(of process: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func defaultOutputDeviceUID() throws -> String {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device),
                  "find the output device")

        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid), "read the output device ID")
        guard let uid else { throw TapError(message: "Couldn't read the output device ID.") }
        return uid.takeRetainedValue() as String
    }

    // MARK: - Analysis

    private func handle(_ list: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let buffer = buffers.first, let data = buffer.mData else { return }
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
        // Use the first channel only; interleaved stereo is L,R,L,R...
        process(samples, stride: interleaved ? channels : 1)
    }

    private func process(_ samples: UnsafeBufferPointer<Float>, stride step: Int) {
        guard !samples.isEmpty else { return }

        // Two cascaded one-pole low-pass filters (~150 Hz at 48 kHz) isolate the kick and bass.
        let a: Float = 0.0194
        var sumSquares: Float = 0
        var bassSquares: Float = 0
        var n: Float = 0
        var i = 0
        let size = Self.fftSize
        while i < samples.count {
            let x = samples[i]
            ring[ringIndex] = x
            ringIndex = (ringIndex + 1) % size
            sinceFFT += 1
            lowpass1 += a * (x - lowpass1)
            lowpass2 += a * (lowpass1 - lowpass2)
            sumSquares += x * x
            bassSquares += lowpass2 * lowpass2
            n += 1
            i += step
        }
        guard n > 0 else { return }
        let rms = (sumSquares / n).squareRoot()
        let bassEnergy = bassSquares / n

        // Beat = bass energy jumps well above its average over the last ~second.
        let average = history.reduce(0, +) / Float(history.count)
        history[historyIndex] = bassEnergy
        historyIndex = (historyIndex + 1) % history.count

        // Slowly decaying peaks give automatic gain, so quiet and loud songs both move the lights.
        peakRMS = max(rms, peakRMS * 0.9995, 0.02)
        peakBass = max(bassEnergy.squareRoot(), peakBass * 0.9995, 0.005)

        let targetLevel = min(1, rms / peakRMS)
        let targetBass = min(1, bassEnergy.squareRoot() / peakBass)
        let now = CACurrentMediaTime()

        lock.lock()
        if resetRequested {
            resetRequested = false
            beatIntervals.removeAll(keepingCapacity: true)
            framesSeen = 0
        }
        level = targetLevel > level ? targetLevel : level * 0.9 + targetLevel * 0.1
        bass = targetBass > bass ? targetBass : bass * 0.88 + targetBass * 0.12
        if bassEnergy > average * 1.4, bassEnergy > 1e-6, now - lastBeat > 0.28 {
            let interval = Float(now - lastBeat)
            if interval > 0.28, interval < 1.5 {
                beatIntervals.append(interval)
                if beatIntervals.count > 16 { beatIntervals.removeFirst() }
            }
            lastBeat = now
        }
        lock.unlock()

        // Absolute loudness for mood (mastered pop sits around 0.1–0.3 RMS).
        let absolute = min(1, (rms / 0.3).squareRoot())
        if sinceFFT >= size / 2 {
            sinceFFT = 0
            analyzeSpectrum(absoluteEnergy: absolute, now: now)
        }
    }

    /// One 1024-point FFT every ~512 samples: bands, brightness, onsets, and slow song features.
    private func analyzeSpectrum(absoluteEnergy: Float, now: CFTimeInterval) {
        let n = Self.fftSize
        let half = n / 2
        // Oldest sample first.
        let tail = n - ringIndex
        frame.update(from: ring + ringIndex, count: tail)
        (frame + tail).update(from: ring, count: ringIndex)
        vDSP_vmul(frame, 1, window, 1, frame, 1, vDSP_Length(n))

        var split = DSPSplitComplex(realp: realp, imagp: imagp)
        frame.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
            vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(half))
        }
        vDSP_fft_zrip(fftSetup, &split, 1, Self.fftLog2, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, mags, 1, vDSP_Length(half))

        let binHz = sampleRate / Float(n)
        var total: Float = 0, weighted: Float = 0
        var lowBand: Float = 0, midBand: Float = 0, highBand: Float = 0
        var flux: Float = 0
        for k in 1..<half {
            let m = mags[k].squareRoot()
            let f = Float(k) * binHz
            total += m
            weighted += m * f
            if f < 150 { lowBand += m } else if f < 2000 { midBand += m } else { highBand += m }
            let rise = m - prevMags[k]
            if rise > 0 { flux += rise }
            prevMags[k] = m
        }
        guard total > 1e-5 else { return }
        let centroid = weighted / total
        let brightness = min(1, centroid / 4000)

        peakMid = max(midBand, peakMid * 0.999, 0.01)
        peakTreble = max(highBand, peakTreble * 0.999, 0.005)

        // Onsets: spectral flux jumping above its recent average.
        let isOnset = flux > fluxAverage * 1.6 && flux > 1e-4
        fluxAverage = fluxAverage * 0.95 + flux * 0.05

        // Slow features. Time constants in frames of ~10.7 ms.
        energyShort += (absoluteEnergy - energyShort) * 0.018   // ~0.6 s
        energyLong += (absoluteEnergy - energyLong) * 0.0013    // ~8 s
        energySlow += (absoluteEnergy - energySlow) * 0.0027    // ~4 s
        brightnessSlow += (brightness - brightnessSlow) * 0.0027
        bassWeightSlow += (lowBand / total - bassWeightSlow) * 0.0027
        onsetRateSlow += ((isOnset ? 93 : 0) - onsetRateSlow) * 0.0027  // ~93 frames per second
        framesSeen += 1

        let intensity = energyShort / max(0.02, energyLong)
        if intensity < 0.85 { lastLowIntensity = now }

        lock.lock()
        mid = mid * 0.8 + min(1, midBand / peakMid) * 0.2
        treble = treble * 0.7 + min(1, highBand / peakTreble) * 0.3
        if isOnset, now - lastOnset > 0.12 { lastOnset = now }
        // A drop: energy surges after a quieter build-down, at most every 8 s.
        if intensity > 1.3, now - lastLowIntensity < 4, now - lastDrop > 8, framesSeen > 300 {
            sectionCount += 1
            lastDrop = now
        }
        var tempo: Float = 0
        if beatIntervals.count >= 6 {
            let sorted = beatIntervals.sorted()
            var bpm = 60 / sorted[sorted.count / 2]
            while bpm < 70 { bpm *= 2 }
            while bpm > 180 { bpm /= 2 }
            tempo = bpm
        }
        features = Features(
            valid: framesSeen > 180,
            energy: energySlow, tempo: tempo, brightness: brightnessSlow,
            bassWeight: bassWeightSlow, onsetRate: onsetRateSlow, intensity: intensity,
            sectionCount: sectionCount, lastDrop: lastDrop)
        lock.unlock()
    }
}

struct TapError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw TapError(message: "Couldn't \(action) (error \(status)).") }
}
