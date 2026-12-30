// player-tap.swift: what an AVPlayer does with a processing tap in its item's audio mix (FU47).
//
// The Audio pitch of an audiobook is made by a tap that runs Apple's time-pitch unit, which holds back about 93 ms.
// To give those back, TextMouth has to know what a live player does, which no document says: which part of the file each
// call of the tap gets, how the player's clock stands to what is heard, and what clock, calls, and sound do at a file's
// end, at `forwardPlaybackEndTime`, after a pause, a seek, and a change of speed, between two files of a queue, and when a tap
// joins an item that plays already.
//
// run.py builds this and runs it on GitHub's Macs only, as it plays a test signal and listens to the Mac's own output,
// with whatever permission the Mac already has.
// `player-tap offline FOLDER` reads the signal through the tap into memory instead, to try the measuring itself.
import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import MediaToolbox
import ScreenCaptureKit

setvbuf(stdout, nil, _IOLBF, 0)

// MARK: - The machine's clock

/// The seconds one tick of the machine's clock lasts.
let secondsPerTick: Double = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return Double(info.numer) / Double(info.denom) / 1e9
}()

/// The machine's clock now, in seconds.
func hostNow() -> Double { Double(mach_absolute_time()) * secondsPerTick }

/// `seconds` in milliseconds, signed.
func ms(_ seconds: Double) -> String { String(format: "%+.1f", seconds * 1_000) }

/// `seconds` with three decimals.
func s3(_ seconds: Double) -> String { String(format: "%.3f", seconds) }

// MARK: - The test signal

/// A short tone in the test signal, known by its frequency and its neighbours.
struct Mark {
    let at: Double
    let hertz: Double
}

/// The test signal: a faint tone throughout, which shows where there is sound at all, a mark every quarter of a second, and one
/// that ends exactly with the clip (2 s) and one that ends exactly with the file (4 s). Right behind the clip's end comes a mark
/// that must never be heard with it.
enum Signal {
    static let seconds = 4.0
    static let clipEnd = 2.0
    static let markSeconds = 0.03
    /// The frequencies of the marks at 0, 0.25, 0.5 and 0.75 s, and so on, and of the two that end the clip and the file.
    static let cycle = [600.0, 900, 1_300, 1_800]
    static let ending = 2_400.0
    static let marks: [Mark] = {
        let regular = (0..<Int(seconds * 4)).map { Mark(at: Double($0) / 4, hertz: cycle[$0 % 4]) }
        let endings = [clipEnd, seconds].map { Mark(at: $0 - markSeconds, hertz: ending) }
        return (regular + endings).sorted { $0.at < $1.at }
    }()

    /// The signal's sample `time` seconds into it.
    static func sample(at time: Double) -> Float {
        var value = 0.02 * sin(2 * .pi * 200 * time)
        for mark in marks where time >= mark.at && time < mark.at + markSeconds {
            let into = time - mark.at
            // A millisecond of fade keeps the edges from clicking.
            let fade = min(1, into / 0.001, (markSeconds - into) / 0.001)
            value += 0.5 * fade * sin(2 * .pi * mark.hertz * into)
        }
        return Float(value)
    }

    /// Writes the signal as a mono 32-bit float WAVE file at `rate`.
    static func write(to url: URL, rate: Double) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let count = Int(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0..<count { buffer.floatChannelData![0][index] = sample(at: Double(index) / rate) }
        try file.write(from: buffer)
    }
}

// MARK: - Finding the marks again

/// A mark found in some samples: where it begins, how long it lasts, and its frequency before any shift of pitch.
struct Found {
    let at: Double
    let length: Double
    let hertz: Double
}

/// The strength of `hertz` in `count` samples from `samples` (Goertzel).
func strength(of hertz: Double, in samples: UnsafePointer<Float>, count: Int, rate: Double) -> Double {
    let factor = 2 * cos(2 * .pi * hertz / rate)
    var one = 0.0, two = 0.0
    for index in 0..<count {
        let next = Double(samples[index]) + factor * one - two
        two = one
        one = next
    }
    return one * one + two * two - factor * one * two
}

/// The marks in `count` samples, which a tap may have shifted by `pitch`: stretches of loud windows of 8 ms, 2 ms apart, that
/// have the same frequency.
func findMarks(in samples: UnsafePointer<Float>, count: Int, rate: Double, pitch: Double) -> [Found] {
    let window = Int(rate * 0.008), hop = Int(rate * 0.002)
    guard count > window else { return [] }
    let candidates = Signal.cycle + [Signal.ending]
    /// The frequency each window holds, or nil for a quiet one.
    var classes = [Double?]()
    for start in stride(from: 0, to: count - window, by: hop) {
        var energy = 0.0
        for index in start..<start + window { energy += Double(samples[index] * samples[index]) }
        guard (energy / Double(window)).squareRoot() > 0.1 else { classes.append(nil); continue }
        classes.append(candidates.max {
            strength(of: $0 * pitch, in: samples + start, count: window, rate: rate)
                < strength(of: $1 * pitch, in: samples + start, count: window, rate: rate)
        })
    }
    var found = [Found]()
    var index = 0
    while index < classes.count {
        guard let hertz = classes[index] else { index += 1; continue }
        var end = index
        while end + 1 < classes.count, classes[end + 1] == hertz { end += 1 }
        // Windows at the join of two marks may hold either: a stretch of under 8 ms is no mark.
        if end - index >= 4 {
            var first = index * hop
            if index == 0 || classes[index - 1] == nil {
                // After quiet: the first loud sample.
                while first < count - 1, abs(samples[first]) < 0.08 { first += 1 }
            } else {
                first += window / 2
            }
            found.append(Found(at: Double(first) / rate, length: Double(end * hop + window - first) / rate, hertz: hertz))
        }
        index = end + 1
    }
    return found
}

/// The stretches of `count` samples that have any sound, the faint tone among it, in seconds; breaks under 8 ms don't count.
func findSound(in samples: UnsafePointer<Float>, count: Int, rate: Double) -> [ClosedRange<Double>] {
    let window = Int(rate * 0.005), hop = Int(rate * 0.001)
    guard count > window else { return [] }
    var stretches = [ClosedRange<Double>]()
    for start in stride(from: 0, to: count - window, by: hop) {
        var energy = 0.0
        for index in start..<start + window { energy += Double(samples[index] * samples[index]) }
        guard (energy / Double(window)).squareRoot() > 0.005 else { continue }
        let place = (Double(start) + Double(window) / 2) / rate
        if let last = stretches.last, place - last.upperBound < 0.008 {
            stretches[stretches.count - 1] = last.lowerBound...place
        } else {
            stretches.append(place...place)
        }
    }
    return stretches
}

/// The true place of a mark of `hertz` found near `place`, the file's time it was expected at: the nearest one of that frequency.
func truePlace(of hertz: Double, near place: Double) -> Double {
    Signal.marks.filter { $0.hertz == hertz }.map(\.at).min { abs($0 - place) < abs($1 - place) } ?? .nan
}

// MARK: - The tap

/// One call of the tap, and the fetch it made.
struct Call {
    var host: UInt64 = 0
    var wanted = 0, asked = 0, got = 0
    /// The flags the fetch gave, and those the call passed on.
    var flags: UInt32 = 0, passed: UInt32 = 0
    /// The item's time the fetch named.
    var start = Double.nan, duration = Double.nan
    /// Where the call's audio stands in the tap's stores of what went in and came out.
    var into = 0, out = 0
    var wasReset = false
    /// The gap in listening seconds at the faster of the two calls,
    /// retaining the reader's 50 ms minimum in recording time.
    var listeningGap = Double.nan

    /// The source range is in recording time, the samples in listening
    /// time. A rate above the reader's maximum cannot excuse a jump.
    func speed(at rate: Double) -> Double {
        guard got > 0, duration.isFinite else { return 1 }
        return min(4, duration * rate / Double(got))
    }
}

/// What a tap of the probe does.
struct TapKind {
    /// The pitch of a time-pitch unit in the tap, or nil to pass the audio on as it is.
    var pitch: Double?
    /// How many frames after the source's end the tap passes that end on: 0 at once, as the app did, nil never.
    /// With -1, once the unit's delay is out.
    var holdsEnd: Int? = 0
    /// Whether each call fetches the most frames it may, not those it wants.
    var fetchesMost = false
    /// Use the reader's source-time rule instead of the stream flag.
    var resetsAtJumps = false

    static let raw = TapKind()
    static let unit = TapKind(pitch: 1.5)
    static let unitHoldingEnd = TapKind(pitch: 1.5, holdsEnd: -1)
    static let reader = TapKind(pitch: 1.5, resetsAtJumps: true)
}

/// The tap's state, in memory of its own. Its callbacks write only here.
struct TapState {
    static let callCapacity = 4_000
    var kind = TapKind()
    var unit: AudioComponentInstance?
    var maxFrames = 0, channels = 0, latency = 0
    var rate = 0.0
    /// All that went in and came out, first channel, and the calls.
    let input: UnsafeMutablePointer<Float>
    let output: UnsafeMutablePointer<Float>
    let capacity: Int
    let calls: UnsafeMutablePointer<Call>
    var callCount = 0, stored = 0, returned = 0
    /// The last fetch covering audio, skipping a stop's empty calls.
    var previous: Call?
    /// Where the unit pulls next, and up to where it may.
    var pullFrom = 0, pullEnd = 0
    /// Frames of silence fed since the source ended, or nil before.
    var fedAfterEnd: Int?
    var sampleTime = 0.0
    var lost = 0, unprepared: UInt64 = 0, prepares = 0
}

/// A tap of the probe with its state, which outlives it so that it can be read afterwards.
final class ProbeTap {
    let state: UnsafeMutablePointer<TapState>
    private(set) var tap: MTAudioProcessingTap!

    init(_ kind: TapKind) {
        let capacity = 96_000 * 24
        let input = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        input.initialize(repeating: 0, count: capacity)
        let output = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        output.initialize(repeating: 0, count: capacity)
        let calls = UnsafeMutablePointer<Call>.allocate(capacity: TapState.callCapacity)
        calls.initialize(repeating: Call(), count: TapState.callCapacity)
        state = .allocate(capacity: 1)
        state.initialize(to: TapState(kind: kind, input: input, output: output, capacity: capacity, calls: calls))
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: UnsafeMutableRawPointer(state),
            init: { _, info, storage in storage.pointee = info }, finalize: { _ in },
            prepare: prepareTap, unprepare: unprepareTap, process: processTap
        )
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr
        else { fatalError("no tap") }
    }

    /// Frees the state. Only once the player is gone and the tap unprepared.
    func free() {
        tap = nil
        if let unit = state.pointee.unit { AudioComponentInstanceDispose(unit) }
        state.pointee.input.deallocate()
        state.pointee.output.deallocate()
        state.pointee.calls.deallocate()
        state.deallocate()
    }

    /// A mix with this tap for `track`.
    func mix(for track: AVAssetTrack) -> AVAudioMix {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}

/// The state behind `tap`.
func stateOf(_ tap: MTAudioProcessingTap) -> UnsafeMutablePointer<TapState> {
    MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: TapState.self)
}

/// Sets the unit up for the audio's format.
func prepareTap(_ tap: MTAudioProcessingTap, _ maxFrames: CMItemCount, _ format: UnsafePointer<AudioStreamBasicDescription>) {
    let state = stateOf(tap)
    state.pointee.prepares += 1
    state.pointee.previous = nil
    state.pointee.maxFrames = maxFrames
    state.pointee.channels = Int(format.pointee.mChannelsPerFrame)
    state.pointee.rate = format.pointee.mSampleRate
    guard let pitch = state.pointee.kind.pitch, state.pointee.unit == nil else { return }
    var description = AudioComponentDescription(
        componentType: kAudioUnitType_FormatConverter, componentSubType: kAudioUnitSubType_NewTimePitch,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
    )
    guard let component = AudioComponentFindNext(nil, &description) else { return }
    var instance: AudioComponentInstance?
    AudioComponentInstanceNew(component, &instance)
    guard let unit = instance else { return }
    var audio = format.pointee, most = UInt32(maxFrames)
    var supply = AURenderCallbackStruct(inputProc: supplyUnit, inputProcRefCon: UnsafeMutableRawPointer(state))
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &audio, UInt32(MemoryLayout.size(ofValue: audio)))
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &audio, UInt32(MemoryLayout.size(ofValue: audio)))
    AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &most, 4)
    AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &supply, UInt32(MemoryLayout.size(ofValue: supply)))
    AudioUnitSetParameter(unit, kNewTimePitchParam_Pitch, kAudioUnitScope_Global, 0, Float(1_200 * log2(pitch)), 0)
    guard AudioUnitInitialize(unit) == noErr else { return }
    var latency = 0.0, size = UInt32(8)
    AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &size)
    state.pointee.latency = Int((latency * state.pointee.rate).rounded())
    state.pointee.unit = unit
}

/// Notes when the player let the tap go.
func unprepareTap(_ tap: MTAudioProcessingTap) {
    stateOf(tap).pointee.unprepared = mach_absolute_time()
}

/// The unit's input: the frames the call has just fetched.
func supplyUnit(_ info: UnsafeMutableRawPointer, _: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _: UnsafePointer<AudioTimeStamp>,
                _: UInt32, _ frames: UInt32, _ list: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    let state = info.assumingMemoryBound(to: TapState.self)
    guard let list, let into = list.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return kAudio_ParamError }
    let given = min(Int(frames), state.pointee.pullEnd - state.pointee.pullFrom)
    into.update(from: state.pointee.input + state.pointee.pullFrom, count: given)
    if given < Int(frames) { (into + given).update(repeating: 0, count: Int(frames) - given) }
    state.pointee.pullFrom += given
    return noErr
}

/// One call: fetches, keeps what came, renders the unit over it, and keeps what it returns.
func processTap(_ tap: MTAudioProcessingTap, _ frames: CMItemCount, _ flags: MTAudioProcessingTapFlags,
                _ list: UnsafeMutablePointer<AudioBufferList>, _ framesOut: UnsafeMutablePointer<CMItemCount>,
                _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>) {
    let state = stateOf(tap)
    let wanted = Int(frames), asked = state.pointee.kind.fetchesMost ? state.pointee.maxFrames : wanted
    guard state.pointee.channels == 1, state.pointee.stored + asked < state.pointee.capacity, state.pointee.callCount < TapState.callCapacity
    else {
        state.pointee.lost += 1
        MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, nil, framesOut)
        return
    }
    var call = Call(host: mach_absolute_time(), wanted: wanted, asked: asked, into: state.pointee.stored, out: state.pointee.returned)
    let into = state.pointee.input + call.into, out = state.pointee.output + call.out
    list.pointee.mBuffers.mData = UnsafeMutableRawPointer(into)
    list.pointee.mBuffers.mDataByteSize = UInt32(asked * 4)
    var range = CMTimeRange(), got: CMItemCount = 0, given: MTAudioProcessingTapFlags = 0
    MTAudioProcessingTapGetSourceAudio(tap, asked, list, &given, &range, &got)
    // The source may have handed its own buffer.
    if let data = list.pointee.mBuffers.mData, data != UnsafeMutableRawPointer(into) { memcpy(into, data, got * 4) }
    if got < asked { (into + got).update(repeating: 0, count: asked - got) }
    call.got = got
    call.flags = given
    call.start = range.start.isNumeric ? range.start.seconds : .nan
    call.duration = range.duration.isNumeric ? range.duration.seconds : .nan
    state.pointee.stored += asked

    let starts = given & kMTAudioProcessingTapFlag_StartOfStream != 0
    if starts { state.pointee.fedAfterEnd = nil }
    // Log what the reader would reset in the control cases too. A
    // delayed callback alone never counts as a gap in the recording.
    var jumped = false
    if !(call.duration <= 0) {
        if let last = state.pointee.previous, last.start.isFinite, last.duration.isFinite,
           call.start.isFinite, call.duration.isFinite {
            let rate = state.pointee.rate
            let gap = call.start - (last.start + last.duration)
            call.listeningGap = gap / max(1, last.speed(at: rate), call.speed(at: rate))
            jumped = call.start < last.start || call.listeningGap > 0.05
        }
        state.pointee.previous = call
    }
    call.wasReset = state.pointee.kind.resetsAtJumps ? jumped : starts && state.pointee.callCount > 0
    if call.wasReset, let unit = state.pointee.unit { AudioUnitReset(unit, kAudioUnitScope_Global, 0) }
    if let fed = state.pointee.fedAfterEnd {
        state.pointee.fedAfterEnd = fed + asked
    } else if given & kMTAudioProcessingTapFlag_EndOfStream != 0 {
        state.pointee.fedAfterEnd = asked - got
    }

    list.pointee.mBuffers.mData = UnsafeMutableRawPointer(out)
    list.pointee.mBuffers.mDataByteSize = UInt32(wanted * 4)
    if let unit = state.pointee.unit {
        state.pointee.pullFrom = call.into
        state.pointee.pullEnd = call.into + wanted
        var stamp = AudioTimeStamp(), actions = AudioUnitRenderActionFlags()
        stamp.mFlags = .sampleTimeValid
        stamp.mSampleTime = state.pointee.sampleTime
        AudioUnitRender(unit, &actions, &stamp, 0, UInt32(wanted), list)
        state.pointee.sampleTime += Double(wanted)
    } else {
        out.update(from: into, count: wanted)
    }
    let holds = state.pointee.kind.holdsEnd.map { $0 < 0 ? state.pointee.latency : $0 }
    var passed = given
    if let fed = state.pointee.fedAfterEnd, holds.map({ fed < $0 }) ?? true { passed &= ~kMTAudioProcessingTapFlag_EndOfStream }
    call.passed = passed
    framesOut.pointee = holds == 0 ? min(got, wanted) : wanted
    flagsOut.pointee = passed
    state.pointee.returned += wanted
    state.pointee.calls[state.pointee.callCount] = call
    state.pointee.callCount += 1
}

// MARK: - Listening to the Mac's own output

/// What the Mac's output carried, mixed to one channel, with the machine's clock at each piece.
final class Listener: NSObject, SCStreamOutput {
    static let capacity = 48_000 * 900
    let samples = UnsafeMutablePointer<Float>.allocate(capacity: Listener.capacity)
    private(set) var rate = 48_000.0
    /// Guards the count and the anchors, which the sound's thread writes.
    private let lock = NSLock()
    private var count = 0
    private var anchors = [(host: Double, frame: Int)]()
    private var stream: SCStream?

    /// Listens in `way`: "process-tap", "screen", or not at all. Returns what went wrong, or "".
    func listen(_ way: String) -> String {
        switch way {
        case "process-tap": return listenThroughCoreAudio() ?? ""
        case "screen": return beside(20) { [self] in await listenThroughScreenCapture() ?? "" } ?? "no answer"
        default: return "not listening"
        }
    }

    /// Keeps `frames` frames of `list`, which began to sound at `host`.
    func keep(_ list: UnsafeMutableAudioBufferListPointer, frames: Int, host: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard count + frames < Self.capacity else { return }
        for index in 0..<frames { samples[count + index] = 0 }
        for buffer in list {
            let channels = Int(max(buffer.mNumberChannels, 1))
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let share = 1 / Float(channels * list.count)
            for index in 0..<min(frames, Int(buffer.mDataByteSize) / 4 / channels) {
                for channel in 0..<channels { samples[count + index] += share * data[index * channels + channel] }
            }
        }
        anchors.append((host, count))
        count += frames
    }

    /// The loudest sample kept since `frame`.
    func peak(since frame: Int = 0) -> Float {
        lock.lock()
        defer { lock.unlock() }
        return (frame..<max(frame, count)).reduce(0) { max($0, abs(samples[$1])) }
    }

    /// The frames kept so far.
    var kept: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// The frames kept between two times of the machine's clock, and the clock at the place of any of them.
    func stretch(from: Double, to: Double) -> (frames: Range<Int>, host: (Int) -> Double)? {
        lock.lock()
        let anchors = self.anchors, count = self.count
        lock.unlock()
        guard let first = anchors.lastIndex(where: { $0.host <= from }), let last = anchors.lastIndex(where: { $0.host <= to }) else { return nil }
        let rate = self.rate
        let begin = anchors[first].frame, end = last + 1 < anchors.count ? anchors[last + 1].frame : count
        return (begin..<max(begin, end), { frame in
            let anchor = anchors.lastIndex { $0.frame <= frame } ?? 0
            return anchors[anchor].host + Double(frame - anchors[anchor].frame) / rate
        })
    }

    /// Listens through Core Audio's tap of every program's output. Returns what went wrong, or nil.
    func listenThroughCoreAudio() -> String? {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true
        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { return "AudioHardwareCreateProcessTap \(status)" }
        guard let output = outputDeviceUID() else { return "no output device" }
        let parts: [String: Any] = [
            kAudioAggregateDeviceNameKey: "player-tap", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(parts as CFDictionary, &device)
        guard status == noErr else { return "AudioHardwareCreateAggregateDevice \(status)" }
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr { rate = format.mSampleRate }
        var procedure: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&procedure, device, DispatchQueue(label: "listener", qos: .userInteractive)) {
            [self] _, input, time, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = list.first, first.mNumberChannels > 0 else { return }
            keep(list, frames: Int(first.mDataByteSize) / 4 / Int(first.mNumberChannels), host: Double(time.pointee.mHostTime) * secondsPerTick)
        }
        guard status == noErr, let procedure else { return "AudioDeviceCreateIOProcIDWithBlock \(status)" }
        status = AudioDeviceStart(device, procedure)
        return status == noErr ? nil : "AudioDeviceStart \(status)"
    }

    /// Listens through ScreenCaptureKit, which records the Mac's sound beside its screen. Returns what went wrong, or nil.
    func listenThroughScreenCapture() async -> String? {
        rate = 48_000
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else { return "no display" }
            let settings = SCStreamConfiguration()
            settings.capturesAudio = true
            settings.excludesCurrentProcessAudio = false
            settings.sampleRate = 48_000
            settings.channelCount = 2
            settings.width = 64
            settings.height = 64
            settings.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let stream = SCStream(filter: SCContentFilter(display: display, excludingApplications: [], exceptingWindows: []),
                                  configuration: settings, delegate: nil)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "screen sound", qos: .userInteractive))
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "screen"))
            try await stream.startCapture()
            self.stream = stream
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// Takes a piece of sound from ScreenCaptureKit; its pictures are let go.
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        try? buffer.withAudioBufferList { list, _ in
            keep(list, frames: buffer.numSamples, host: buffer.presentationTimeStamp.seconds)
        }
    }
}

/// The unique ID of the Mac's output device.
func outputDeviceUID() -> String? {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
    address.mSelector = kAudioDevicePropertyDeviceUID
    var uid: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<CFString?>.size)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else { return nil }
    return uid?.takeRetainedValue() as String?
}

// MARK: - The player's clock

/// The clock of whatever item a player plays, looked at every 2 ms.
final class ClockLog {
    struct Look {
        let host: Double, time: Double, rate: Double
        let item: Int
    }

    private let lock = NSLock()
    private var looks = [Look]()
    private var timer: DispatchSourceTimer?

    /// Begins to look at `player`, whose items are numbered as in `items`.
    func start(_ player: AVQueuePlayer, items: [AVPlayerItem]) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "clock", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .never)
        timer.setEventHandler { [self] in
            guard let item = player.currentItem, let index = items.firstIndex(where: { $0 === item }), let timebase = item.timebase else { return }
            let look = Look(host: hostNow(), time: CMTimebaseGetTime(timebase).seconds, rate: CMTimebaseGetRate(timebase), item: index)
            lock.withLock { looks.append(look) }
        }
        timer.resume()
        self.timer = timer
    }

    /// Stops looking, and gives all looks.
    func stop() -> [Look] {
        timer?.cancel()
        return lock.withLock { looks }
    }
}

/// The time the clock of `item` showed at `host`, between two looks, or its nearest look's.
func clock(_ looks: [ClockLog.Look], of item: Int, at host: Double) -> Double {
    let own = looks.filter { $0.item == item }
    guard let after = own.firstIndex(where: { $0.host >= host }) else { return own.last?.time ?? .nan }
    guard after > 0 else { return own[after].time }
    let one = own[after - 1], two = own[after]
    return one.time + (two.time - one.time) * (host - one.host) / max(two.host - one.host, 1e-9)
}

/// Where the clock changed its pace or jumped, in words.
func story(of looks: [ClockLog.Look], since start: Double) -> String {
    var told = [String](), anchor: ClockLog.Look?
    for look in looks {
        if let anchor, anchor.item == look.item, anchor.rate == look.rate,
           abs(anchor.time + (look.host - anchor.host) * anchor.rate - look.time) < 0.003 { continue }
        told.append("+\(s3(look.host - start)) item \(look.item) at \(s3(look.time)) rate \(look.rate)")
        anchor = look
    }
    if let last = looks.last { told.append("+\(s3(last.host - start)) last look at \(s3(last.time))") }
    return told.joined(separator: "; ")
}

// MARK: - Playing one case

/// What the player does at an item's end.
enum Ending {
    case pause, advance, nothing
    /// The clock runs on past the end, and so many seconds after the end's notice the player pauses, is told to advance at an
    /// item's end, or is moved to the next item.
    case pauseLater(Double), advanceLater(Double), nextLater(Double)
}

/// Lets the main thread's work go on until `done`, or for `limit` seconds. Returns whether it was done.
@discardableResult
func wait(_ limit: Double, until done: () -> Bool = { false }) -> Bool {
    let deadline = hostNow() + limit
    while hostNow() < deadline {
        if done() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
    }
    return done()
}

/// Runs `work` beside the main thread, whose run loop goes on meanwhile, and gives its result, or nil after `limit` seconds.
func beside<Value>(_ limit: Double, _ work: @escaping () async -> Value) -> Value? {
    var result: Value?
    let lock = NSLock()
    Task.detached {
        let value = await work()
        lock.withLock { result = value }
    }
    wait(limit) { lock.withLock { result != nil } }
    return lock.withLock { result }
}

/// The clocks at a pause in the middle of the signal. The two reads of
/// the host clock bound the pause independently of the player's seek.
struct PauseTrial {
    let paused: Double, resumed: Double
    let target: Double, speed: Double
}

/// Everything a running case can reach.
@MainActor
final class Stage {
    let player: AVQueuePlayer
    let items: [AVPlayerItem]
    var events = [(host: Double, what: String)]()
    var pauseTrial: PauseTrial?
    /// The first periodic tick that proves the queue's tail was heard.
    var heardEndAt: Double?
    private var latestSeek = 0
    private(set) var seeking = false

    init(player: AVQueuePlayer, items: [AVPlayerItem]) {
        self.player = player
        self.items = items
    }

    /// Notes that `what` happened now.
    func note(_ what: String) { events.append((hostNow(), what)) }

    /// Waits until the current item's clock reaches `time`.
    func waitForClock(_ time: Double, limit: Double = 8) {
        if !wait(limit, until: { player.currentTime().seconds >= time }) { note("the clock never reached \(time)") }
    }

    /// Seeks to `time` exactly, as the app does, without waiting for it.
    func seek(to time: Double, scale: CMTimeScale = 48_000) {
        latestSeek += 1
        let token = latestSeek
        seeking = true
        note("seek to \(s3(time)) from \(s3(player.currentTime().seconds))")
        player.seek(to: CMTime(seconds: time, preferredTimescale: scale), toleranceBefore: .zero, toleranceAfter: .zero) { [self] done in
            DispatchQueue.main.async {
                if token == self.latestSeek { self.seeking = false }
                self.note("seek done \(done)")
            }
        }
    }
}

/// How many cases ran, and how many showed nothing.
var ran = 0, failed = 0
let listener = Listener()

@MainActor
/// Plays `urls` from `from` with a tap of `kind` for each item, and prints what the clock, the tap, and the Mac's output did.
/// With `joinsAt` the first item plays without its tap up to there and is held while the tap joins, as the app does with a first
/// pitch set while a file plays.
func play(_ name: String, _ urls: [URL], tap kind: TapKind?, joinsAt: Double? = nil, speed: Float = 1, from: Double, ending: Ending = .pause,
          clipEnd: Double? = nil, during: ((Stage) -> Void)? = nil) {
    ran += 1
    print("\n== \(name)")
    let items = urls.map { url in
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }
    var taps = [ProbeTap]()
    /// Gives `item` a tap of `kind`, and waits until it has joined the item's mix.
    func join(_ item: AVPlayerItem, _ kind: TapKind) {
        let tap = ProbeTap(kind)
        taps.append(tap)
        var joined = false
        item.asset.loadTracks(withMediaType: .audio) { tracks, _ in
            DispatchQueue.main.async {
                if let track = tracks?.first { item.audioMix = tap.mix(for: track) }
                joined = true
            }
        }
        if !wait(5, until: { joined }) { print("  the track never loaded") }
    }
    for item in items {
        if let kind, joinsAt == nil { join(item, kind) }
        if let clipEnd { item.forwardPlaybackEndTime = CMTime(seconds: clipEnd, preferredTimescale: 48_000) }
    }
    let player = AVQueuePlayer(items: items)
    player.automaticallyWaitsToMinimizeStalling = false
    switch ending {
    case .pause: player.actionAtItemEnd = .pause
    case .advance: player.actionAtItemEnd = .advance
    default: player.actionAtItemEnd = .none
    }
    let stage = Stage(player: player, items: items)
    var ended = 0
    let observers = items.enumerated().map { index, item in
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: nil) { _ in
            stage.note("end notice of item \(index) at \(s3(item.currentTime().seconds))")
            ended += 1
            // Only the first item's end is put off; the last one's is the end of the case.
            func later(_ delay: Double, _ what: String, _ act: @escaping () -> Void) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    stage.note("\(what) at \(s3(item.currentTime().seconds))")
                    act()
                }
            }
            switch ending {
            case .pauseLater(let delay): later(delay, "pause") { player.pause() }
            case .advanceLater(let delay) where index + 1 < items.count: later(delay, "advance") { player.actionAtItemEnd = .advance }
            case .nextLater(let delay) where index + 1 < items.count: later(delay, "next") { player.advanceToNextItem() }
            default: break
            }
        }
    }
    let log = ClockLog()
    log.start(player, items: items)
    wait(5) { items[0].status != .unknown }
    let began = hostNow()
    stage.seek(to: from)
    player.rate = speed
    stage.note("rate \(speed)")
    if let kind, let joinsAt {
        stage.waitForClock(joinsAt)
        player.rate = 0
        stage.note("held at \(s3(player.currentTime().seconds))")
        join(items[0], kind)
        player.rate = speed
        stage.note("joined, and played on from \(s3(player.currentTime().seconds))")
    }
    if let during { during(stage) }
    if !wait(9, until: { ended >= items.count }) { stage.note("no end notice of the last item") }
    wait(0.5)
    let looks = log.stop()
    player.pause()
    observers.forEach(NotificationCenter.default.removeObserver)
    player.removeAllItems()
    items.forEach { $0.audioMix = nil }
    wait(1) { taps.allSatisfy { $0.state.pointee.prepares == 0 || $0.state.pointee.unprepared != 0 } }
    let over = hostNow()

    print("  clock: \(story(of: looks, since: began))")
    print("  events: " + stage.events.sorted { $0.host < $1.host }.map { "+\(s3($0.host - began)) \($0.what)" }.joined(separator: "; "))
    for (index, tap) in taps.enumerated() { report(tap, item: index, looks: looks, since: began) }
    reportHeard(from: began - 0.05, to: over, looks: looks, items: items.count, pitch: kind?.pitch ?? 1)
    if let trial = stage.pauseTrial, let tap = taps.first { reportPause(trial, tap: tap) }
    if looks.allSatisfy({ $0.rate == 0 }) {
        failed += 1
        print("  FAILED: the clock never ran")
    }
    taps.forEach { $0.free() }
}

/// Prints the calls of `tap`, which had item `item`, and where the marks stand in what went in and came out.
func report(_ tap: ProbeTap, item: Int, looks: [ClockLog.Look], since start: Double) {
    let state = tap.state.pointee
    print("  tap \(item): \(state.rate) Hz, \(state.channels) channel, \(state.maxFrames) frames at most, latency \(state.latency), \(state.callCount) calls, \(state.lost) not kept, prepares \(state.prepares), unprepared \(state.unprepared == 0 ? "never" : "+" + s3(Double(state.unprepared) * secondsPerTick - start))")
    guard state.callCount > 0 else { return }
    let calls = (0..<state.callCount).map { state.calls[$0] }
    var expected = Double.nan
    for (index, call) in calls.enumerated() {
        let host = Double(call.host) * secondsPerTick
        let jump = call.start - expected
        expected = call.duration > 0 ? call.start + call.duration : expected
        var line = "    \(index) +\(s3(host - start)) clock \(s3(clock(looks, of: item, at: host))) wants \(call.wanted) got \(call.got) of \(s3(call.start))+\(String(format: "%.4f", call.duration))"
        if abs(jump) > 0.0005 { line += " JUMP \(ms(jump))" }
        if abs(call.listeningGap) > 0.0005 { line += " after speed \(ms(call.listeningGap)) ms" }
        if call.flags != 0 { line += " flags \(call.flags)" }
        if call.passed != call.flags { line += " passed \(call.passed)" }
        if call.wasReset { line += " RESET" }
        // A fetch of the most frames: whether the call after it goes on behind what was fetched, or behind what was wanted.
        if call.asked != call.wanted, index + 1 < calls.count {
            let next = UnsafeBufferPointer(start: state.input + calls[index + 1].into, count: 64)
            let behindWanted = UnsafeBufferPointer(start: state.input + call.into + call.wanted, count: 64)
            if next.elementsEqual(behindWanted), call.got - call.wanted >= 64 { line += " peeked" }
            if index + 2 < calls.count, call.got > call.wanted, !next.elementsEqual(behindWanted) { line += " did not peek" }
        }
        print(line)
    }
    for (side, samples, count, pitch) in [("in", state.input, state.stored, 1.0), ("out", state.output, state.returned, state.kind.pitch ?? 1)] {
        if state.kind.fetchesMost, side == "in" { continue }
        if side == "out", state.kind.pitch == nil { continue }
        let told = findMarks(in: samples, count: count, rate: state.rate, pitch: pitch).map { mark -> String in
            // The item's time that the call's own range gives the mark.
            let frame = Int(mark.at * state.rate)
            let call = calls.last { (side == "in" ? $0.into : $0.out) <= frame } ?? calls[0]
            let into = Double(frame - (side == "in" ? call.into : call.out)) / Double(call.wanted)
            let named = call.start + into * call.duration
            let place = truePlace(of: mark.hertz, near: named)
            return "\(s3(place)) named \(s3(named)) (\(ms(named - place)) ms, \(Int(mark.length * 1_000)) long, frame \(frame))"
        }
        print("  marks \(side): " + told.joined(separator: "; "))
        let sound = findSound(in: samples, count: count, rate: state.rate)
        print("  sound \(side): " + sound.map { "\(s3($0.lowerBound))-\(s3($0.upperBound))" }.joined(separator: ", ") + " of \(s3(Double(count) / state.rate)) s")
    }
}

/// Prints what the Mac's output carried between two times of the machine's clock, against the clock of the item then playing.
func reportHeard(from: Double, to: Double, looks: [ClockLog.Look], items: Int, pitch: Double) {
    guard let stretch = listener.stretch(from: from, to: to), !stretch.frames.isEmpty else { return print("  heard: nothing kept") }
    let samples = listener.samples + stretch.frames.lowerBound
    /// The item playing at `host`, by the nearest look before it.
    func item(at host: Double) -> Int { looks.last { $0.host <= host }?.item ?? 0 }
    let told = findMarks(in: samples, count: stretch.frames.count, rate: listener.rate, pitch: pitch).map { mark -> String in
        let host = stretch.host(stretch.frames.lowerBound + Int(mark.at * listener.rate))
        let playing = item(at: host), shown = clock(looks, of: playing, at: host)
        let place = truePlace(of: mark.hertz, near: shown)
        return "\(s3(place)) at +\(s3(host - from - 0.05)) clock \(playing):\(s3(shown)) (\(ms(shown - place)) ms, \(Int(mark.length * 1_000)) long)"
    }
    print("  heard marks: " + told.joined(separator: "; "))
    let sound = findSound(in: samples, count: stretch.frames.count, rate: listener.rate).map { piece -> String in
        let one = stretch.host(stretch.frames.lowerBound + Int(piece.lowerBound * listener.rate))
        let two = stretch.host(stretch.frames.lowerBound + Int(piece.upperBound * listener.rate))
        return "+\(s3(one - from - 0.05)) (clock \(s3(clock(looks, of: item(at: one), at: one)))) to +\(s3(two - from - 0.05)) (clock \(s3(clock(looks, of: item(at: two), at: two))))"
    }
    print("  heard sound: " + sound.joined(separator: ", "))
}

/// Compare the first recording sample after the pause's seek with the
/// target, then allow for what output capture actually heard after Pause.
/// Positive means omitted recording, negative means possible repetition.
/// This is an estimate from the tap's ranges and the signal's quiet tone.
func reportPause(_ trial: PauseTrial, tap: ProbeTap) {
    let state = tap.state.pointee
    let calls = UnsafeBufferPointer(start: state.calls, count: state.callCount)
    guard let reset = calls.lastIndex(where: { $0.wasReset && Double($0.host) * secondsPerTick >= trial.paused }) else {
        return print("  pause: no reset after pause, cannot identify the restart")
    }
    for call in calls[reset...] where call.start.isFinite && call.duration > 0 && call.got > 0 {
        let count = min(call.got, call.asked)
        let input = UnsafeBufferPointer(start: state.input + call.into, count: count)
        guard let frame = input.firstIndex(where: { abs($0) > 0.002 }) else { continue }
        let first = call.start + call.duration * Double(frame) / Double(call.got)
        let skipped = first - trial.target
        print("  pause: first input \(s3(first)), without run-on \(ms(skipped)) ms of recording")
        guard let audio = listener.stretch(from: trial.paused - 0.25, to: trial.resumed - 0.05), !audio.frames.isEmpty,
              let sound = findSound(in: listener.samples + audio.frames.lowerBound, count: audio.frames.count, rate: listener.rate).last
        else { return print("  pause: no output measurement") }
        let end = audio.frames.lowerBound + Int(sound.upperBound * listener.rate)
        let runOn = audio.host(end) - trial.paused
        print("  pause: output continued \(ms(runOn)) ms, with run-on \(ms(skipped - runOn * trial.speed)) ms of recording")
        return
    }
    print("  pause: no recording after the reset")
}

// MARK: - The cases

/// Reads the signal at `url` through a tap into memory, as a trial of the measuring. Returns what went wrong, or "".
func readOffline(_ url: URL, tap kind: TapKind, rate: Double) async -> String {
    let asset = AVURLAsset(url: url)
    guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return "no track" }
    let tap = ProbeTap(kind)
    let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
    ])
    output.audioMix = tap.mix(for: track)
    reader.add(output)
    reader.startReading()
    var frames = 0
    while let buffer = output.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(buffer) }
    print("\n== offline \(url.lastPathComponent): \(frames) frames of \(Int(Signal.seconds * rate)), status \(reader.status.rawValue)")
    report(tap, item: 0, looks: [], since: 0)
    return ""
}

/// The signal's file at each sample rate, written into `folder` where it isn't there yet.
func signal(_ rate: Double, in folder: URL, named name: String = "one") throws -> URL {
    let url = folder.appendingPathComponent("\(name)-\(Int(rate)).wav")
    if !FileManager.default.fileExists(atPath: url.path) { try Signal.write(to: url, rate: rate) }
    return url
}

/// Plays the signal's end without a tap while it listens in `way`. Returns whether it heard anything.
@MainActor
func hears(_ way: String, in folder: URL) throws -> Bool {
    let problem = listener.listen(way)
    play("trial of \(way): \(problem.isEmpty ? "started" : problem)", [try signal(44_100, in: folder)], tap: nil, from: 3)
    print("  kept \(listener.kept) frames at \(listener.rate) Hz, peak \(listener.peak())")
    return listener.peak() > 0.05
}

/// Plays every case while it listens in `way`.
@MainActor
func playAll(in folder: URL, listening way: String) throws {
    let one = try signal(44_100, in: folder), two = try signal(44_100, in: folder, named: "two")
    let tail = 0.0929
    print("output device \(outputDeviceUID() ?? "none"); listening through \(way): \(listener.listen(way))")

    // What is heard against the clock, and a file's end.
    play("no tap, speed 1", [one], tap: nil, from: 2.6)
    play("no tap, speed 2", [one], tap: nil, speed: 2, from: 2.1)
    play("no tap, speed 0.5", [one], tap: nil, speed: 0.5, from: 3.1)
    play("raw tap, speed 1", [one], tap: .raw, from: 2.6)
    play("raw tap, speed 2", [one], tap: .raw, speed: 2, from: 2.1)
    play("raw tap, speed 0.5", [one], tap: .raw, speed: 0.5, from: 3.1)
    play("unit as the app has it, speed 1", [one], tap: .unit, from: 2.6)
    play("unit, end held, pause at the end, speed 1", [one], tap: .unitHoldingEnd, from: 2.6)
    play("unit, end held, clock runs on, speed 1", [one], tap: .unitHoldingEnd, from: 2.6, ending: .pauseLater(tail))
    play("unit, end held, clock runs on, speed 2", [one], tap: .unitHoldingEnd, speed: 2, from: 2.1, ending: .pauseLater(tail))
    play("unit, end held, clock runs on, speed 3", [one], tap: .unitHoldingEnd, speed: 3, from: 1.1, ending: .pauseLater(tail))
    play("unit, end held, clock runs on, speed 0.5", [one], tap: .unitHoldingEnd, speed: 0.5, from: 3.1, ending: .pauseLater(tail))
    play("unit, end passed at once, clock runs on", [one], tap: .unit, from: 2.6, ending: .pauseLater(tail))
    play("unit, end held, player told to do nothing", [one], tap: .unitHoldingEnd, from: 2.6, ending: .nothing)
    play("raw tap, end never passed, player told to do nothing", [one], tap: TapKind(holdsEnd: nil), from: 2.6, ending: .nothing)

    // A clip that ends in the middle of the file.
    play("clip, no tap", [one], tap: nil, from: 1.1, clipEnd: Signal.clipEnd)
    play("clip, raw tap", [one], tap: .raw, from: 1.1, clipEnd: Signal.clipEnd)
    play("clip, raw tap, clock runs on", [one], tap: .raw, from: 1.1, ending: .pauseLater(tail), clipEnd: Signal.clipEnd)
    play("clip, unit, end held, clock runs on, speed 1", [one], tap: .unitHoldingEnd, from: 1.1, ending: .pauseLater(tail), clipEnd: Signal.clipEnd)
    play("clip, unit, end held, clock runs on, speed 2", [one], tap: .unitHoldingEnd, speed: 2, from: 0.6, ending: .pauseLater(tail), clipEnd: Signal.clipEnd)
    play("clip, unit, end held, then another clip of the file", [one], tap: .unitHoldingEnd, from: 1.4, ending: .nothing, clipEnd: Signal.clipEnd) { stage in
        wait(5) { stage.events.contains { $0.what.hasPrefix("end notice") } }
        wait(tail)
        stage.items[0].forwardPlaybackEndTime = CMTime(seconds: 3.6, preferredTimescale: 48_000)
        stage.seek(to: 3)
        wait(2)
        stage.player.pause()
    }

    // From one file to the next.
    play("queue, no tap", [one, two], tap: nil, from: 3.4, ending: .advance)
    play("queue, raw tap", [one, two], tap: .raw, from: 3.4, ending: .advance)
    play("queue, unit as the app has it", [one, two], tap: .unit, from: 3.4, ending: .advance)
    play("queue, unit, end held", [one, two], tap: .unitHoldingEnd, from: 3.4, ending: .advance)
    play("queue, unit, end held, speed 2", [one, two], tap: .unitHoldingEnd, speed: 2, from: 2.9, ending: .advance)
    play("queue, unit, end held, told to advance later", [one, two], tap: .unitHoldingEnd, from: 3.4, ending: .advanceLater(tail))
    play("queue, unit, end held, moved on later", [one, two], tap: .unitHoldingEnd, from: 3.4, ending: .nextLater(tail))

    // Pause and Play, a change of speed, and a seek, while it plays.
    for (name, kind) in [("no tap", nil), ("raw tap", TapKind.raw), ("unit", TapKind.unitHoldingEnd)] as [(String, TapKind?)] {
        play("pause and play, \(name)", [one], tap: kind, from: 0.6) { stage in
            stage.waitForClock(1.4)
            stage.player.pause()
            stage.note("paused at \(s3(stage.player.currentTime().seconds))")
            wait(0.6)
            stage.note("played on from \(s3(stage.player.currentTime().seconds))")
            stage.player.rate = 1
        }
        play("speed 1 to 2 to 1.1, \(name)", [one], tap: kind, from: 0.6) { stage in
            stage.waitForClock(1.4)
            stage.note("speed 2 at \(s3(stage.player.currentTime().seconds))")
            stage.player.rate = 2
            stage.waitForClock(2.6)
            stage.note("speed 1.1 at \(s3(stage.player.currentTime().seconds))")
            stage.player.rate = 1.1
        }
        play("seeks, \(name)", [one], tap: kind, from: 0.6) { stage in
            stage.waitForClock(1.3)
            stage.seek(to: 2.4)
            wait(0.6)
            stage.seek(to: 2.6)
            wait(0.5)
        }
    }
    for (speed, again) in [(1.0, false), (1.0, true), (2.0, false)] {
        play("pause, seek back by the delay\(again ? ", seek there again" : ""), play, unit, speed \(speed)", [one], tap: .unitHoldingEnd, speed: Float(speed), from: 0.6) { stage in
            stage.waitForClock(1.4)
            stage.player.pause()
            let place = stage.player.currentTime().seconds - tail * speed
            stage.seek(to: place)
            wait(0.6)
            // A player that plays on from a pause leaves out its first moments; does one that seeks as it starts?
            if again { stage.seek(to: place) }
            stage.note("played on from \(s3(stage.player.currentTime().seconds))")
            stage.player.rate = Float(speed)
        }
    }
    for speed in [1.0, 2] {
        // The marks keep their frequencies at this pitch, so those before the tap joined are known as well.
        play("a tap joins while it plays, unit, speed \(speed)", [one], tap: TapKind(pitch: 1.0001, holdsEnd: -1), joinsAt: 1.4, speed: Float(speed), from: 0.6)
    }
    play("speed 1 to 2 to 1.1, each from the place heard, unit", [one], tap: .unitHoldingEnd, from: 0.6) { stage in
        for (clock, old, new) in [(1.4, 1.0, 2.0), (2.6, 2.0, 1.1)] {
            stage.waitForClock(clock)
            // The app asks for the new speed before the seek has landed.
            stage.seek(to: stage.player.currentTime().seconds - tail * old)
            stage.player.rate = Float(new)
            stage.note("speed \(new)")
        }
    }

    tryReaderChanges(one, two, delay: tail)

    // Fetching the most frames a call may, and other sample rates.
    play("raw tap that fetches the most, speed 1", [one], tap: TapKind(fetchesMost: true), from: 2.6)
    play("raw tap that fetches the most, speed 2", [one], tap: TapKind(fetchesMost: true), speed: 2, from: 2.1)
    for rate in [8_000.0, 22_050, 48_000, 96_000] {
        play("unit, end held, clock runs on, a file at \(Int(rate)) Hz", [try signal(rate, in: folder)], tap: .unitHoldingEnd, from: 2.6, ending: .pauseLater(tail))
    }
    let aac = folder.appendingPathComponent("one-44100.m4a")
    if FileManager.default.fileExists(atPath: aac.path) {
        play("raw tap, an AAC file, from its start", [aac], tap: .raw, from: 0)
        play("unit, end held, clock runs on, an AAC file", [aac], tap: .unitHoldingEnd, from: 2.6, ending: .pauseLater(tail))
    }
    print("\nChecks: \(ran), failed: \(failed)")
}

/// FU47 review. The reader passes the source flags and the actual frame
/// count through and resets on a change of source time. Keep the original
/// flag-based cases above for comparison on the same device.
@MainActor
func tryReaderChanges(_ one: URL, _ two: URL, delay: Double) {
    // A unit at zero cents should still put each mark one delay late.
    play("reader at zero cents, expect the same delay", [one], tap: TapKind(pitch: 1, resetsAtJumps: true), from: 2.5)
    // Even at 3x, no RESET without a seek. The second case supplies
    // a real forward seek to distinguish it from a gap between calls.
    play("reader at speed 3, expect no reset", [one], tap: .reader, speed: 3, from: 0)
    play("reader at speed 3, expect one reset", [one], tap: .reader, speed: 3, from: 0) { stage in
        stage.waitForClock(1)
        stage.seek(to: 2.8, scale: 600)
    }
    // Ignore the notice. The first item's last mark should survive
    // and the second item should start exactly once.
    play("reader queue, move on by clock alone", [one, two], tap: .reader, speed: 2, from: 2.8, ending: .nothing) { stage in
        let heardEnd = Signal.seconds + 2 * delay
        // Use the service's quarter-second observer, since the raw
        // clock can run on without the player delivering another tick.
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        let observer = stage.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { _ in
            MainActor.assumeIsolated {
                let clock = stage.player.currentTime().seconds
                if clock >= heardEnd, stage.heardEndAt == nil { stage.heardEndAt = clock }
            }
        }
        defer { stage.player.removeTimeObserver(observer) }
        wait(4) { stage.heardEndAt != nil }
        if let proof = stage.heardEndAt {
            stage.note("next by tick at \(s3(proof))")
        } else {
            let clock = stage.player.currentTime().seconds
            stage.note("no tick after the end, watchdog clock \(s3(clock))")
            guard clock >= heardEnd else { return }
        }
        stage.player.advanceToNextItem()
    }
    // A 30 ms mark begins just beyond the heard place. A single seek
    // may lose its start on a device with no run-on. Seeking again as
    // playback starts should recover it at the cost of a longer pause.
    for speed in [0.5, 1, 2, 3] {
        for again in [false, true] {
            play("reader pause before 1.25, speed \(speed), seek again \(again)", [one], tap: .reader, speed: Float(speed), from: 0) { stage in
                stage.waitForClock(1.24 + delay * speed)
                let paused = hostNow()
                stage.player.pause()
                let target = stage.player.currentTime().seconds - delay * speed
                stage.seek(to: target, scale: 600)
                wait(0.6)
                let resumed = hostNow()
                if again { stage.seek(to: target, scale: 600) }
                stage.pauseTrial = PauseTrial(paused: paused, resumed: resumed, target: target, speed: speed)
                stage.note("resume from \(s3(target))")
                stage.player.rate = Float(speed)
            }
        }
    }
    // Compare one key with a burst. The fast burst should usually cost
    // one seek and one start, with all five rates reaching the player.
    for spacing in [0.0, 0.06, 0.15] {
        play("reader speed keys \(ms(spacing)) ms apart (zero means one key)", [one], tap: .reader, from: 0.6) { stage in
            stage.waitForClock(1.4)
            var start = 0.6, speed = 1.0
            for next in spacing == 0 ? [1.5] : [1.1, 1.2, 1.3, 1.4, 1.5] {
                let clock = stage.player.currentTime().seconds
                if !stage.seeking, clock > start + 0.001 {
                    start = max(start, clock - delay * speed)
                    stage.seek(to: start, scale: 600)
                }
                stage.player.rate = Float(next)
                stage.note("speed \(next) at \(s3(clock))")
                speed = next
                if next < 1.5 { wait(spacing) }
            }
        }
    }
}

let mode = CommandLine.arguments.count > 2 ? CommandLine.arguments[1] : ""
/// How the Mac's output is listened to: "process-tap", "screen", or "none".
let way = CommandLine.arguments.count > 3 ? CommandLine.arguments[2] : "none"
let isOnGitHub = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
let folder = URL(fileURLWithPath: CommandLine.arguments.last ?? "", isDirectory: true)
switch mode {
case "offline":
    for (rate, kind) in [(44_100, TapKind.raw), (44_100, .unitHoldingEnd), (22_050, .unitHoldingEnd), (8_000, .unitHoldingEnd)] as [(Double, TapKind)] {
        let url = try signal(rate, in: folder)
        print(beside(60) { await readOffline(url, tap: kind, rate: rate) } ?? "no answer")
    }
case "trial" where isOnGitHub, "live" where isOnGitHub:
    try MainActor.assumeIsolated {
        // ScreenCaptureKit needs a program that has met the window server.
        _ = NSApplication.shared
        if mode == "live" { return try playAll(in: folder, listening: way) }
        exit(try hears(way, in: folder) ? 0 : 1)
    }
default:
    print("usage: player-tap offline FOLDER, or on GitHub's Macs player-tap trial|live process-tap|screen|none FOLDER")
    exit(2)
}
exit(0)
