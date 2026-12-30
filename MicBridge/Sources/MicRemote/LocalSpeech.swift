import Foundation
import Metal

/// Offline dictation. A local child process receives the in-memory WAV via stdin.
/// Starting another request or cancelling discards any outstanding callback.
final class LocalSpeech {
    private static let executable = URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli")

    struct Decoder {
        let executable: URL
        let arguments: [String]
    }

    static func tinyDecoder(in bundle: Bundle = .main) -> Decoder? {
        guard let helper = bundle.url(forAuxiliaryExecutable: "TinyDictate"),
              FileManager.default.isExecutableFile(atPath: helper.path),
              let model = bundle.url(forResource: "fr-de", withExtension: "tzf"),
              let vad = bundle.url(forResource: "silero_vad", withExtension: "onnx") else { return nil }
        return Decoder(executable: helper, arguments: [model.path, vad.path])
    }
    private static var model: URL? {
        let files = FileManager.default
        let paths = [
            "Library/Application Support/Record/Models/ggml-large-v3-turbo.bin",
            "Library/Application Support/com.forwardfuture.scarlet/data/models/ggml-large-v3-turbo-q5_0.bin",
            "Library/Application Support/Screen Studio/models/ggml-small.bin",
            ".cache/whisper-cpp/ggml-large-v3-turbo.bin",
            ".cache/whisper-cpp/ggml-small.bin",
            ".cache/whisper-cpp/ggml-base.bin",
            "Library/Application Support/com.bradenwong.whispering/models/whisper/ggml-tiny.bin",
            ".cache/whisper-cpp/ggml-small.en.bin",
            ".cache/whisper-cpp/ggml-base.en.bin"
        ]
        return paths.lazy.map { files.homeDirectoryForCurrentUser.appendingPathComponent($0) }
            .first { files.isReadableFile(atPath: $0.path) }
    }

    static var available: Bool {
        FileManager.default.isExecutableFile(atPath: executable.path) && model != nil
    }

    static var modelName: String {
        model?.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "ggml-", with: "") ?? "Unavailable"
    }

    private enum Failure: LocalizedError {
        case missing, silent, failed, timeout
        var errorDescription: String? {
            switch self {
            case .missing: return "Install whisper-cli and a local Whisper model."
            case .silent: return "No speech detected. Check the mic and try again."
            case .failed: return "Local transcription failed. Check the selected model."
            case .timeout: return "Local transcription timed out. Try a shorter recording."
            }
        }
    }

    // Only the main queue owns this state. Late completions cannot insert a cancelled result.
    private var active: Process?
    private var callback: ((Result<String, Error>) -> Void)?

    func transcribe(_ samples: [Float], tiny: Decoder? = nil, german: Bool = false, completion: @escaping (Result<String, Error>) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.transcribe(samples, tiny: tiny, german: german, completion: completion) }
            return
        }
        cancel()
        let model = Self.model
        guard tiny != nil || Self.available else {
            completion(.failure(Failure.missing))
            return
        }
        let job = Process()
        active = job
        // Retry an empty/failed German decode with the multilingual local model.
        // Cancellation clears the callback so a cancelled take can never retry.
        callback = { [weak self] result in
            if tiny != nil, case .failure(let failure) = result, (failure as? Failure) != .timeout, Self.available {
                self?.transcribe(samples, german: true, completion: completion)
            } else { completion(result) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let audio = Self.wav(samples)
            let cpuOnly = tiny == nil && MTLCreateSystemDefaultDevice() == nil
            DispatchQueue.main.async {
                guard self.active === job else { return }
                guard let audio else { return self.finish(job, .failure(Failure.silent)) }
                if let tiny {
                    self.run(job, decoder: tiny, audio: audio)
                } else if let model {
                    self.run(job, decoder: Self.whisper(model, cpuOnly: cpuOnly, german: german), audio: audio)
                } else { self.finish(job, .failure(Failure.missing)) }
            }
        }
    }

    func cancel() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.cancel() }
            return
        }
        let job = active
        active = nil
        callback = nil
        if let job, job.isRunning { job.terminate() }
    }

    private func finish(_ job: Process, _ result: Result<String, Error>) {
        guard active === job else { return }
        let completion = callback
        cancel()
        completion?(result)
    }

    private static func whisper(_ model: URL, cpuOnly: Bool, german: Bool) -> Decoder {
        // With stdin, whisper.cpp 1.8.4 otherwise treats "-" as an output
        // prefix and suppresses stdout. No output file format is enabled.
        let args = ["-m", model.path, "-l", model.lastPathComponent.contains(".en.") ? "en" : (german ? "de" : "auto"),
                         "-np", "-nt", "-nf", "-t", "8", "-bs", "1", "-bo", "1",
                         "-f", "-", "-of", "/dev/null"] + (cpuOnly ? ["-ng"] : [])
        return Decoder(executable: executable, arguments: args)
    }

    private func run(_ job: Process, decoder: Decoder, audio: Data) {
        let input = Pipe(), output = Pipe()
        job.executableURL = decoder.executable
        job.arguments = decoder.arguments
        job.standardInput = input
        job.standardOutput = output
        job.standardError = FileHandle.nullDevice
        // Cancellation can close the reader while we are still writing.
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            return finish(job, .failure(Failure.failed))
        }
        do { try job.run() } catch { return finish(job, .failure(error)) }
        let deadline = min(300, 45 + Double(audio.count) / 96_000)
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { [weak self, weak job] in
            if let job { self?.finish(job, .failure(Failure.timeout)) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var written = false
            do {
                try writer.write(contentsOf: audio)
                written = true
            } catch { /* The process exited early or was cancelled. */ }
            try? writer.close()
            let data = try? output.fileHandleForReading.readToEnd()
            job.waitUntilExit()
            let result: Result<String, Error>
            if !written || job.terminationStatus != 0 {
                result = .failure(Failure.failed)
            } else if let data, let text = Self.transcript(data) {
                result = .success(text)
            } else {
                result = .failure(Failure.silent)
            }
            DispatchQueue.main.async { self.finish(job, result) }
        }
    }

    private static func transcript(_ data: Data) -> String? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        let text = raw.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let content = text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|<\|[^|]*\|>"#,
                                                with: "", options: .regularExpression)
        guard content.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        return text
    }

    /// The CLI resamples 48 kHz mono internally. Require at least 80 ms of
    /// activity in 20 ms frames, excluding DC offsets and isolated clicks.
    private static func wav(_ samples: [Float]) -> Data? {
        guard samples.count >= 9_600, samples.count <= (Int(UInt32.max) - 36) / 2 else { return nil }
        let size = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + Int(size))
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(48_000))
        append(UInt32(96_000))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(size)
        var activeFrames = 0
        for offset in stride(from: 0, to: samples.count, by: 960) {
            let end = min(offset + 960, samples.count)
            var sum: Float = 0, energy: Float = 0
            for sample in samples[offset..<end] {
                let x = sample.isFinite ? min(1, max(-1, sample)) : 0
                sum += x
                energy += x * x
                append(Int16(x * 32767))
            }
            let n = Float(end - offset)
            if energy / n - (sum / n) * (sum / n) > 0.0015 * 0.0015 { activeFrames += 1 }
        }
        return activeFrames >= 4 ? data : nil
    }
}
