import AVFoundation
import Accelerate
import AudioToolbox
import CoreAudio
import Foundation

enum AudioRecorderError: LocalizedError {
    case alreadyRecording
    case notRecording
    case engineSetupFailed(String)
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .alreadyRecording: "Recorder is already recording"
        case .notRecording: "Recorder is not recording"
        case .engineSetupFailed(let msg): "Audio engine setup failed: \(msg)"
        case .conversionFailed(let msg): "Audio conversion failed: \(msg)"
        }
    }
}

/// Captures microphone audio and produces a clean 16 kHz mono 16-bit WAV.
///
/// Design notes:
/// - We capture the input in the hardware's native format and store the raw
///   buffers. The 48 kHz → 16 kHz downsample happens **once**, at `stop()`, with
///   `sampleRateConverterQuality = .max`. Converting per-tap-buffer (the old
///   approach) discards the resampler's filter history at every buffer boundary,
///   producing aliasing/clicks that degrade transcription accuracy: especially
///   for Arabic fricatives. One-shot conversion of the whole stream avoids that.
/// - After resampling we remove the DC offset and peak-normalize to ~0.95, so a
///   quiet mic doesn't hand Whisper a near-silent signal (a common accuracy killer).
final class AudioRecorder: @unchecked Sendable {
    private let targetSampleRate: Double = 16_000
    private let targetChannels: AVAudioChannelCount = 1
    /// Hard cap on captured audio (~10 min at any hardware rate) so a forgotten
    /// recording session can't grow memory unboundedly (~23 MB/min at 48 kHz).
    private static let maxCapturedSeconds: Double = 600

    private let engine = AVAudioEngine()
    private var capturedBuffers: [AVAudioPCMBuffer] = []  // guarded by lock
    private var capturedFrames: Int = 0  // guarded by lock
    private var hardwareFormat: AVAudioFormat?  // guarded by lock
    private var streamingConverter: StreamingPCM16Converter?  // audio-tap thread only
    private let lock = NSLock()
    private var isRecording = false
    /// True once the audio unit was pinned to a device; from then on System
    /// Default must re-point it, since the unit no longer follows macOS.
    private var didSelectDevice = false

    /// Called on the main thread with an RMS level in 0.0-1.0 at ~15 FPS.
    var onAudioLevel: ((Float) -> Void)?
    /// Canonical raw PCM (16 kHz, mono, Int16 little-endian) delivered in
    /// ~100 ms frames. This is deliberately invoked on the audio tap thread;
    /// consumers must only enqueue/copy it and never perform network or UI work.
    var onPCMChunk: ((Data) -> Void)?

    // MARK: - Recording

    /// - Parameter inputDeviceID: the device to record from; nil = the current
    ///   system default input.
    func start(inputDeviceID: AudioDeviceID? = nil) throws {
        var alreadyRecording = false
        lock.withLock {
            alreadyRecording = isRecording
            if !isRecording {
                isRecording = true
                capturedBuffers.removeAll()
                capturedFrames = 0
            }
        }
        guard !alreadyRecording else {
            throw AudioRecorderError.alreadyRecording
        }

        let inputNode = engine.inputNode
        // With System Default and no device ever chosen, leave the unit alone
        // (the engine follows macOS, as before). Once a device was chosen, the
        // engine keeps it, so going back to System Default re-points it.
        let target = inputDeviceID ?? (didSelectDevice ? AudioInputDevices.defaultInputID() : nil)
        if let target {
            do {
                try Self.setInputDevice(target, on: inputNode)
                didSelectDevice = true
            } catch {
                lock.withLock { isRecording = false }
                throw error
            }
        }
        let hwFormat = inputNode.outputFormat(forBus: 0)

        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            lock.withLock { isRecording = false }
            throw AudioRecorderError.engineSetupFailed("Invalid audio input format")
        }

        lock.withLock { self.hardwareFormat = hwFormat }
        streamingConverter = StreamingPCM16Converter(sourceFormat: hwFormat) { [weak self] chunk in
            self?.onPCMChunk?(chunk)
        }

        let maxFrames = Int(Self.maxCapturedSeconds * hwFormat.sampleRate)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }

            // 1. Store a copy of the raw buffer; the tap reuses its buffer memory.
            //    Skip buffers whose format diverged (input device switched mid-recording:
            //    the converter was built for the original format) and stop appending
            //    past the memory cap; everything captured so far still transcribes.
            if buffer.format == hwFormat, let copy = Self.copyBuffer(buffer) {
                self.lock.withLock {
                    guard self.capturedFrames < maxFrames else { return }
                    self.capturedBuffers.append(copy)
                    self.capturedFrames += Int(copy.frameLength)
                }
                // Keep an independent stateful realtime converter for Live
                // transport. The existing one-shot conversion below remains the
                // high-quality source of the retained WAV/fallback audio.
                self.streamingConverter?.append(buffer)
            }

            // 2. Compute RMS level for the overlay waveform.
            if let channelData = buffer.floatChannelData {
                let frameCount = vDSP_Length(buffer.frameLength)
                var rms: Float = 0
                vDSP_rmsqv(channelData[0], 1, &rms, frameCount)
                let normalised = min(rms * 10, 1.0)
                let callback = self.onAudioLevel
                DispatchQueue.main.async { callback?(normalised) }
            }
        }

        do {
            try engine.start()
        } catch {
            lock.withLock {
                isRecording = false
                capturedBuffers.removeAll()
            }
            inputNode.removeTap(onBus: 0)
            throw AudioRecorderError.engineSetupFailed(error.localizedDescription)
        }
    }

    private static func setInputDevice(_ device: AudioDeviceID, on inputNode: AVAudioInputNode) throws {
        guard let unit = inputNode.audioUnit else { return }
        var current = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if AudioUnitGetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &current, &size) == noErr, current == device
        {
            return
        }
        var target = device
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &target, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else {
            throw AudioRecorderError.engineSetupFailed("Could not select the microphone (CoreAudio \(status))")
        }
    }

    func stop() throws -> Data {
        var wasRecording = false
        lock.withLock {
            wasRecording = isRecording
            if isRecording { isRecording = false }
        }
        guard wasRecording else {
            throw AudioRecorderError.notRecording
        }

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        streamingConverter?.finish()
        streamingConverter = nil

        let levelCallback = onAudioLevel
        DispatchQueue.main.async { levelCallback?(0) }

        let (buffers, hwFormat): ([AVAudioPCMBuffer], AVAudioFormat?) = lock.withLock {
            let b = capturedBuffers
            capturedBuffers.removeAll()
            capturedFrames = 0
            return (b, hardwareFormat)
        }

        guard let hwFormat, !buffers.isEmpty else {
            return WAVBuilder.buildWAV(pcmData: Data(), sampleRate: UInt32(targetSampleRate), channels: UInt16(targetChannels))
        }

        var floatSamples = try resampleToMono16kFloat(buffers: buffers, from: hwFormat)
        normalize(&floatSamples)
        let pcm = floatToInt16Data(floatSamples)

        return WAVBuilder.buildWAV(pcmData: pcm, sampleRate: UInt32(targetSampleRate), channels: UInt16(targetChannels))
    }

    // MARK: - One-shot resampling

    /// Converts all captured buffers to 16 kHz mono float32 in a single pass with
    /// the highest-quality sample-rate converter, so resampler state is preserved
    /// across the whole recording (no per-buffer boundary artifacts).
    private func resampleToMono16kFloat(buffers: [AVAudioPCMBuffer], from hwFormat: AVAudioFormat) throws -> [Float] {
        guard
            let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: targetSampleRate,
                channels: targetChannels,
                interleaved: false
            )
        else {
            throw AudioRecorderError.conversionFailed("Cannot create target float format")
        }

        guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            throw AudioRecorderError.conversionFailed("Cannot create converter")
        }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering

        let totalInputFrames = buffers.reduce(0) { $0 + Int($1.frameLength) }
        guard totalInputFrames > 0 else { return [] }

        // Output capacity = inputFrames * (outRate / inRate), plus a small margin
        // for the resampler's priming/trailing frames.
        let ratio = targetSampleRate / hwFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(totalInputFrames) * ratio) + 4096

        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            throw AudioRecorderError.conversionFailed("Cannot allocate output buffer")
        }

        var index = 0
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if index < buffers.count {
                let next = buffers[index]
                index += 1
                outStatus.pointee = .haveData
                return next
            } else {
                outStatus.pointee = .endOfStream
                return nil
            }
        }

        var convError: NSError?
        let status = converter.convert(to: outputBuffer, error: &convError, withInputFrom: inputBlock)
        if status == .error, let convError {
            throw AudioRecorderError.conversionFailed(convError.localizedDescription)
        }

        let produced = Int(outputBuffer.frameLength)
        guard produced > 0, let channel = outputBuffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: produced))
    }

    // MARK: - Normalization

    /// Removes DC offset and peak-normalizes the signal to ~0.95 full-scale, with a
    /// gain cap so we don't blow up the noise floor of a near-silent recording.
    private func normalize(_ samples: inout [Float]) {
        let count = vDSP_Length(samples.count)
        guard samples.count > 0 else { return }

        // DC offset removal: subtract the mean.
        var mean: Float = 0
        vDSP_meanv(samples, 1, &mean, count)
        var negMean = -mean
        vDSP_vsadd(samples, 1, &negMean, &samples, 1, count)

        // Peak normalize.
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, count)
        guard peak > 1e-5 else { return }  // effectively silent: leave as-is

        let targetPeak: Float = 0.95
        let maxGain: Float = 30.0  // avoid over-amplifying ambient noise
        var gain = min(targetPeak / peak, maxGain)
        vDSP_vsmul(samples, 1, &gain, &samples, 1, count)
    }

    /// Converts float32 [-1, 1] samples to little-endian Int16 PCM with clipping.
    private func floatToInt16Data(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        let count = vDSP_Length(samples.count)

        var scaled = [Float](repeating: 0, count: samples.count)
        var scale = Float(Int16.max)
        vDSP_vsmul(samples, 1, &scale, &scaled, 1, count)

        var low = Float(Int16.min)
        var high = Float(Int16.max)
        vDSP_vclip(scaled, 1, &low, &high, &scaled, 1, count)

        var ints = [Int16](repeating: 0, count: samples.count)
        vDSP_vfix16(scaled, 1, &ints, 1, count)
        return ints.withUnsafeBytes { Data($0) }
    }

    // MARK: - Buffer copy

    /// Deep-copies a PCM buffer because the tap recycles its buffer's backing store.
    private static func copyBuffer(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return nil
        }
        copy.frameLength = buffer.frameLength
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)

        if let src = buffer.floatChannelData, let dst = copy.floatChannelData {
            for ch in 0..<channels {
                memcpy(dst[ch], src[ch], frames * MemoryLayout<Float>.size)
            }
        } else if let src = buffer.int16ChannelData, let dst = copy.int16ChannelData {
            for ch in 0..<channels {
                memcpy(dst[ch], src[ch], frames * MemoryLayout<Int16>.size)
            }
        } else if let src = buffer.int32ChannelData, let dst = copy.int32ChannelData {
            for ch in 0..<channels {
                memcpy(dst[ch], src[ch], frames * MemoryLayout<Int32>.size)
            }
        } else {
            return nil
        }
        return copy
    }

    /// Converts hardware buffers continuously and frames PCM for the Live API.
    /// It owns no networking and is only touched by the serial audio-tap path.
    private final class StreamingPCM16Converter {
        private static let chunkBytes = 3_200  // 100 ms × 16 kHz × Int16 mono
        private let converter: AVAudioConverter
        private let targetFormat: AVAudioFormat
        private var pending = Data()
        private let emit: (Data) -> Void

        init?(sourceFormat: AVAudioFormat, emit: @escaping (Data) -> Void) {
            guard
                let target = AVAudioFormat(
                    commonFormat: .pcmFormatInt16,
                    sampleRate: 16_000,
                    channels: 1,
                    interleaved: true
                ), let converter = AVAudioConverter(from: sourceFormat, to: target)
            else {
                return nil
            }
            converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            self.targetFormat = target
            self.converter = converter
            self.emit = emit
        }

        func append(_ input: AVAudioPCMBuffer) {
            let capacity = AVAudioFrameCount(
                max(1, Double(input.frameLength) * 16_000 / input.format.sampleRate + 256)
            )
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var supplied = false
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
                if supplied {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                outStatus.pointee = .haveData
                return input
            }
            guard status != .error, output.frameLength > 0,
                let list = output.audioBufferList.pointee.mBuffers.mData
            else { return }
            pending.append(Data(bytes: list, count: Int(output.frameLength) * 2))
            emitFullFrames()
        }

        func finish() {
            emitFullFrames()
            if !pending.isEmpty {
                emit(pending)
                pending.removeAll(keepingCapacity: false)
            }
        }

        private func emitFullFrames() {
            while pending.count >= Self.chunkBytes {
                emit(pending.prefix(Self.chunkBytes))
                pending.removeFirst(Self.chunkBytes)
            }
        }
    }
}
