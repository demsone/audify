import AppKit
import CryptoKit
import Foundation

// MARK: - Manifest and locations

/// Pinned description of the local voice engine. Shipped inside the app as Engine/engine.json
/// and shared with the CI smoke test so both install exactly the same thing.
struct EngineManifest: Codable, Hashable {
    var engineVersion: String
    var pythonVersion: String
    var pythonURL: String
    var pythonSHA256: String
    var requirements: [String]
    var modelName: String
    var modelRepo: String
    var modelFiles: [String]
    var expectedModelBytes: Int64
    var expectedInstallBytes: Int64
}

enum EngineResources {
    static let manifestName = "engine.json"
    static let scriptName = "audify_engine.py"

    /// The folder that holds the engine script and manifest: inside Audify.app when installed,
    /// or the source tree's Resources/Engine during development and tests.
    static func folder() -> URL? {
        let fileManager = FileManager.default
        func valid(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.appendingPathComponent(manifestName).path) }

        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Engine", isDirectory: true), valid(bundled) {
            return bundled
        }
        var directory = Bundle.main.executableURL?.deletingLastPathComponent()
        for _ in 0..<8 {
            guard let current = directory else { break }
            let candidate = current.appendingPathComponent("Resources/Engine", isDirectory: true)
            if valid(candidate) { return candidate }
            directory = current.deletingLastPathComponent()
        }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Engine", isDirectory: true)
        return valid(source) ? source : nil
    }

    static func manifest() throws -> EngineManifest {
        guard let folder = folder() else { throw EngineError.missingResources }
        let data = try Data(contentsOf: folder.appendingPathComponent(manifestName))
        return try JSONDecoder().decode(EngineManifest.self, from: data)
    }

    static func script() throws -> URL {
        guard let folder = folder() else { throw EngineError.missingResources }
        return folder.appendingPathComponent(scriptName)
    }
}

struct EnginePaths {
    let root: URL

    static var standard: EnginePaths {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return EnginePaths(root: support.appendingPathComponent("Audify/Engine", isDirectory: true))
    }

    var runtime: URL { root.appendingPathComponent("python", isDirectory: true) }
    var python: URL { runtime.appendingPathComponent("bin/python3") }
    var modelCache: URL { root.appendingPathComponent("models", isDirectory: true) }
    var pipCache: URL { root.appendingPathComponent("pip-cache", isDirectory: true) }
    var logs: URL { root.appendingPathComponent("Logs", isDirectory: true) }
    var installLog: URL { logs.appendingPathComponent("install.log") }
    var engineLog: URL { logs.appendingPathComponent("engine.log") }
    var marker: URL { root.appendingPathComponent("installed.json") }

    /// Environment for every engine process: private Python, private model cache, no user site packages.
    func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in ["PYTHONPATH", "PYTHONHOME", "VIRTUAL_ENV", "CONDA_PREFIX", "PYTHONSTARTUP"] { environment.removeValue(forKey: key) }
        environment["PYTHONNOUSERSITE"] = "1"
        environment["PYTHONUNBUFFERED"] = "1"
        environment["HF_HOME"] = modelCache.path
        environment["HF_HUB_DISABLE_TELEMETRY"] = "1"
        environment["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
        environment["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
        environment["TOKENIZERS_PARALLELISM"] = "false"
        environment["PIP_CACHE_DIR"] = pipCache.path
        environment["PIP_DISABLE_PIP_VERSION_CHECK"] = "1"
        environment["PATH"] = runtime.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        return environment
    }
}

struct EngineInstallRecord: Codable, Hashable {
    var engineVersion: String
    var pythonVersion: String
    var requirements: [String]
    var installedAt: Date
    var device: String?
    var torch: String?
    var chatterbox: String?
}

enum EngineError: LocalizedError {
    case missingResources
    case unsupportedMac
    case notEnoughSpace(needed: Int64, available: Int64)
    case checksumMismatch
    case stepFailed(String, String)
    case notInstalled
    case crashed(String)
    case engine(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingResources: "Audify's voice engine files are missing from the app. Reinstall Audify from its DMG."
        case .unsupportedMac: "Voice cloning needs a Mac with Apple silicon."
        case .notEnoughSpace(let needed, let available):
            "Voice cloning needs about \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) free, and this Mac has \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)). Free up some space and try again."
        case .checksumMismatch: "The engine download was damaged. Check your connection and try again."
        case .stepFailed(let step, let detail): "\(step) did not finish. \(detail)"
        case .notInstalled: "Install Chatterbox in Models to use cloned voices."
        case .crashed(let detail): "The voice engine stopped unexpectedly. \(detail)"
        case .engine(let message): message
        case .cancelled: "Stopped."
        }
    }
}

// MARK: - Engine protocol messages

struct EngineResult: Codable, Hashable, Sendable {
    var path: String?
    var duration: Double?
    var sampleRate: Int?
    var device: String?
    var parts: Int?
    var seed: Int?
    var seconds: Double?
    var loaded: Bool?
    var mps: Bool?
    var torch: String?
    var chatterbox: String?
    var importError: String?
}

struct EngineMessage: Decodable, Sendable {
    var id: String?
    var ok: Bool?
    var error: String?
    var cancelled: Bool?
    var event: String?
    var message: String?
    var done: Int?
    var total: Int?
    var result: EngineResult?

    enum CodingKeys: String, CodingKey { case id, ok, error, cancelled, event, message, done, total, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        cancelled = try container.decodeIfPresent(Bool.self, forKey: .cancelled)
        event = try container.decodeIfPresent(String.self, forKey: .event)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        done = try container.decodeIfPresent(Int.self, forKey: .done)
        total = try container.decodeIfPresent(Int.self, forKey: .total)
        // "result" is an object for most commands but a plain string for selftest.
        result = try? container.decodeIfPresent(EngineResult.self, forKey: .result)
    }

    static func parse(_ line: String) -> EngineMessage? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(EngineMessage.self, from: data)
    }

    var fraction: Double? {
        guard let done, let total, total > 0 else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }
}

struct EngineProgress: Sendable {
    var message: String
    var fraction: Double?
}

// MARK: - Process helpers

/// Collects a pipe's output and hands it over line by line.
final class LineCollector: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    private let onLine: @Sendable (String) -> Void

    init(onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

    func append(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            lines.append(String(decoding: lineData, as: UTF8.self))
        }
        lock.unlock()
        for line in lines { onLine(line) }
    }

    func flush() {
        lock.lock()
        let rest = buffer
        buffer.removeAll()
        lock.unlock()
        if !rest.isEmpty { onLine(String(decoding: rest, as: UTF8.self)) }
    }
}

/// A finished-or-running child process that can be stopped from the UI.
final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?

    func set(_ process: Process?) { lock.lock(); self.process = process; lock.unlock() }
    func terminate() {
        lock.lock(); let process = self.process; lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }
}

enum ProcessRunner {
    /// Runs a command to completion, streaming combined output lines. Returns the exit status.
    static func run(_ executable: URL, _ arguments: [String], environment: [String: String], log: URL?,
                    handle: ProcessHandle? = nil, onLine: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        var logHandle: FileHandle?
        if let log {
            try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
            logHandle = try? FileHandle(forWritingTo: log)
            _ = try? logHandle?.seekToEnd()
            logHandle?.write(Data("\n$ \(executable.lastPathComponent) \(arguments.joined(separator: " "))\n".utf8))
        }
        let writer = logHandle
        let collector = LineCollector { line in
            writer?.write(Data((line + "\n").utf8))
            onLine(line)
        }
        pipe.fileHandleForReading.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            if !data.isEmpty { collector.append(data) }
        }

        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                if !rest.isEmpty { collector.append(rest) }
                collector.flush()
                try? writer?.close()
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
                handle?.set(process)
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
        handle?.set(nil)
        return status
    }

    static func tail(of url: URL, lines: Int = 6) -> String {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text.split(separator: "\n").suffix(lines).joined(separator: "\n")
    }
}

enum FileSize {
    static func of(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey], options: [], errorHandler: nil) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    static func available(at url: URL) -> Int64? {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path) && probe.pathComponents.count > 1 { probe.deleteLastPathComponent() }
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

// MARK: - Download with progress

final class ProgressDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private let onProgress: @Sendable (Double) -> Void
    private var session: URLSession?
    private var task: URLSessionDownloadTask?

    init(onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func download(_ url: URL) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
                self.session = session
                let task = session.downloadTask(with: url)
                self.task = task
                task.resume()
            }
        } onCancel: { [weak self] in
            self?.task?.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("audify-\(UUID().uuidString).download")
        do {
            if let response = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
                throw EngineError.stepFailed("The download", "The server answered with status \(response.statusCode).")
            }
            try FileManager.default.moveItem(at: location, to: kept)
            continuation?.resume(returning: kept)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        continuation?.resume(throwing: (error as? URLError)?.code == .cancelled ? EngineError.cancelled : error)
        continuation = nil
        session.finishTasksAndInvalidate()
    }
}

enum Checksum {
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Long-running engine client

/// Talks to `audify_engine.py serve` over stdin/stdout. Starts on demand, stops when idle.
@MainActor
final class EngineClient {
    private struct Pending {
        let continuation: CheckedContinuation<EngineResult, Error>
        let onEvent: @MainActor (EngineMessage) -> Void
    }

    private let paths: EnginePaths
    private var process: Process?
    private var input: FileHandle?
    private var pending: [String: Pending] = [:]
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var idleTask: Task<Void, Never>?
    private var activeRequestID: String?
    var idleTimeout: Duration = .seconds(300)
    var onStateChange: ((Bool) -> Void)?

    init(paths: EnginePaths) { self.paths = paths }

    var isRunning: Bool { process?.isRunning == true }

    func start() async throws {
        if isRunning { return }
        let script = try EngineResources.script()
        guard FileManager.default.isExecutableFile(atPath: paths.python.path) else { throw EngineError.notInstalled }
        try FileManager.default.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: paths.engineLog.path) { FileManager.default.createFile(atPath: paths.engineLog.path, contents: nil) }
        let log = try FileHandle(forWritingTo: paths.engineLog)
        _ = try? log.seekToEnd()
        log.write(Data("\n--- engine start \(Date().formatted(.iso8601)) ---\n".utf8))

        let process = Process()
        process.executableURL = paths.python
        process.arguments = ["-u", script.path, "serve"]
        process.environment = paths.environment()
        process.currentDirectoryURL = paths.root
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = log

        let collector = LineCollector { [weak self] line in
            Task { @MainActor in self?.handle(line: line) }
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { collector.append(data) }
        }
        process.terminationHandler = { [weak self] finished in
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            let status = finished.terminationStatus
            Task { @MainActor in self?.processEnded(status: status) }
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            readyContinuation = continuation
            do {
                try process.run()
                self.process = process
                self.input = stdinPipe.fileHandleForWriting
                onStateChange?(true)
            } catch {
                readyContinuation = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func request(_ command: String, _ parameters: [String: Any] = [:], onEvent: @escaping @MainActor (EngineMessage) -> Void = { _ in }) async throws -> EngineResult {
        try await start()
        idleTask?.cancel()
        let id = UUID().uuidString
        var body = parameters
        body["id"] = id
        body["cmd"] = command
        let data = try JSONSerialization.data(withJSONObject: body) + Data([0x0A])
        activeRequestID = id
        defer { if activeRequestID == id { activeRequestID = nil }; scheduleIdleStop() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = Pending(continuation: continuation, onEvent: onEvent)
            do { try input?.write(contentsOf: data) } catch {
                pending[id] = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func cancelActive() {
        guard activeRequestID != nil, let input else { return }
        let data = (try? JSONSerialization.data(withJSONObject: ["cmd": "cancel", "id": UUID().uuidString])) ?? Data()
        try? input.write(contentsOf: data + Data([0x0A]))
    }

    func stop() {
        idleTask?.cancel()
        guard let process, process.isRunning else { return }
        if let input, let data = try? JSONSerialization.data(withJSONObject: ["cmd": "shutdown", "id": "shutdown"]) {
            try? input.write(contentsOf: data + Data([0x0A]))
            try? input.close()
        }
        let running = process
        Task {
            try? await Task.sleep(for: .seconds(3))
            if running.isRunning { running.terminate() }
        }
    }

    /// Called when the app quits: never leave a model in memory behind.
    nonisolated func terminateNow(_ process: Process?) {
        if let process, process.isRunning { process.terminate() }
    }

    var currentProcess: Process? { process }

    private func scheduleIdleStop() {
        idleTask?.cancel()
        let timeout = idleTimeout
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    private func handle(line: String) {
        guard let message = EngineMessage.parse(line) else { return }
        if message.event == "ready", let readyContinuation {
            self.readyContinuation = nil
            readyContinuation.resume()
            return
        }
        guard let id = message.id, let request = pending[id] else { return }
        if message.event != nil {
            request.onEvent(message)
            return
        }
        pending[id] = nil
        if message.ok == true {
            request.continuation.resume(returning: message.result ?? EngineResult())
        } else if message.cancelled == true {
            request.continuation.resume(throwing: EngineError.cancelled)
        } else {
            request.continuation.resume(throwing: EngineError.engine(message.error ?? "The voice engine could not finish."))
        }
    }

    private func processEnded(status: Int32) {
        process = nil
        input = nil
        onStateChange?(false)
        let detail = status == 0 || status == 15 ? "" : ProcessRunner.tail(of: paths.engineLog, lines: 4)
        if let readyContinuation {
            self.readyContinuation = nil
            readyContinuation.resume(throwing: EngineError.crashed(detail))
        }
        let waiting = pending
        pending.removeAll()
        for (_, request) in waiting { request.continuation.resume(throwing: EngineError.crashed(detail)) }
    }
}

// MARK: - Engine manager (install, remove, generate)

enum EngineState: Equatable {
    case checking
    case notInstalled(note: String?)
    case installing(step: Int, title: String, detail: String, progress: Double?)
    case ready
    case failed(String)
    case unsupported(String)

    var isReady: Bool { self == .ready }
    var isInstalling: Bool { if case .installing = self { true } else { false } }
}

struct CloneGenerationRequest {
    var text: String
    var reference: URL
    var destination: URL
    var exaggeration: Double
    var cfgWeight: Double
    var temperature: Double
    var pause: Double
    var seed: Int
}

@MainActor
final class VoiceEngine: ObservableObject {
    static let installStepCount = 4

    @Published private(set) var state: EngineState = .checking
    @Published private(set) var record: EngineInstallRecord?
    @Published private(set) var diskBytes: Int64 = 0
    @Published private(set) var isRunning = false
    @Published private(set) var warning: String?

    let paths: EnginePaths
    let manifest: EngineManifest?
    private let client: EngineClient
    private var installTask: Task<Void, Never>?
    private let installProcess = ProcessHandle()
    private var terminationObserver: NSObjectProtocol?

    init(paths: EnginePaths = .standard) {
        self.paths = paths
        self.manifest = try? EngineResources.manifest()
        self.client = EngineClient(paths: paths)
        client.onStateChange = { [weak self] running in self?.isRunning = running }
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.installProcess.terminate()
                self.client.terminateNow(self.client.currentProcess)
            }
        }
        refresh()
    }

    var modelName: String { manifest?.modelName ?? "Chatterbox" }

    var deviceDescription: String {
        switch record?.device {
        case "mps", "mps+cpu":
            // Before macOS 15.1, PyTorch can't run the model's final audio step on the GPU,
            // so the engine runs that step on the CPU (see vocoder_can_use_gpu in audify_engine.py).
            VoiceEngine.vocoderCanUseGPU ? "Apple GPU" : "Apple GPU + CPU"
        case "cpu": "CPU only (slower)"
        default: "Apple silicon"
        }
    }

    nonisolated static var vocoderCanUseGPU: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 1, patchVersion: 0))
    }

    func refresh() {
        #if !arch(arm64)
        state = .unsupported("Voice cloning needs a Mac with Apple silicon. Apple System Voice still works on this Mac.")
        return
        #else
        guard let manifest else {
            state = .failed(EngineError.missingResources.localizedDescription)
            return
        }
        let installed = (try? Data(contentsOf: paths.marker)).flatMap { try? JSONDecoder.audify.decode(EngineInstallRecord.self, from: $0) }
        record = installed
        if let installed, FileManager.default.isExecutableFile(atPath: paths.python.path) {
            if installed.engineVersion == manifest.engineVersion {
                state = .ready
            } else {
                state = .notInstalled(note: "An engine update is available. Your voices are kept.")
            }
        } else {
            state = .notInstalled(note: nil)
        }
        Task { await updateDiskUse() }
        #endif
    }

    func updateDiskUse() async {
        let root = paths.root
        let size = await Task.detached { FileSize.of(root) }.value
        diskBytes = size
    }

    func revealInFinder() {
        try? FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([paths.root])
    }

    func openLog() {
        let log = FileManager.default.fileExists(atPath: paths.engineLog.path) ? paths.engineLog : paths.installLog
        if FileManager.default.fileExists(atPath: log.path) { NSWorkspace.shared.open(log) } else { revealInFinder() }
    }

    // MARK: Install

    func install() {
        guard !state.isInstalling, let manifest else { return }
        installTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.performInstall(manifest)
            } catch is CancellationError {
                self.state = .notInstalled(note: "Install cancelled. Nothing was left half-installed that blocks a retry.")
            } catch EngineError.cancelled {
                self.state = .notInstalled(note: "Install cancelled. Nothing was left half-installed that blocks a retry.")
            } catch {
                self.state = .failed(error.localizedDescription)
            }
            await self.updateDiskUse()
        }
    }

    func cancelInstall() {
        installTask?.cancel()
        installProcess.terminate()
    }

    private func setStep(_ step: Int, _ title: String, _ detail: String, _ progress: Double?) {
        state = .installing(step: step, title: title, detail: detail, progress: progress)
    }

    private func performInstall(_ manifest: EngineManifest) async throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: paths.root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        try? fileManager.removeItem(at: paths.installLog)
        client.stop()

        let currentSize = FileSize.of(paths.root)
        let needed = max(0, manifest.expectedInstallBytes - currentSize) + 1_000_000_000
        if let available = FileSize.available(at: paths.root), available < needed {
            throw EngineError.notEnoughSpace(needed: needed, available: available)
        }

        // 1. Private Python runtime
        setStep(1, "Downloading the engine runtime", "Python \(manifest.pythonVersion), about 25 MB", 0)
        guard let pythonURL = URL(string: manifest.pythonURL) else { throw EngineError.missingResources }
        let downloader = ProgressDownloader { [weak self] fraction in
            Task { @MainActor in self?.setStep(1, "Downloading the engine runtime", "Python \(manifest.pythonVersion), about 25 MB", fraction) }
        }
        let archive = try await downloader.download(pythonURL)
        defer { try? fileManager.removeItem(at: archive) }
        try Task.checkCancellation()
        setStep(1, "Checking the download", "Verifying it is exactly the expected file", nil)
        let digest = try await Task.detached { try Checksum.sha256(of: archive) }.value
        guard digest == manifest.pythonSHA256 else { throw EngineError.checksumMismatch }
        try? fileManager.removeItem(at: paths.runtime)
        try? fileManager.removeItem(at: paths.marker)
        let untar = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xzf", archive.path, "-C", paths.root.path],
                                                environment: paths.environment(), log: paths.installLog, handle: installProcess) { _ in }
        guard untar == 0, fileManager.isExecutableFile(atPath: paths.python.path) else {
            throw EngineError.stepFailed("Unpacking the engine runtime", "See the install log for details.")
        }
        // We own this private runtime, so let pip manage it.
        if let libraries = try? fileManager.contentsOfDirectory(at: paths.runtime.appendingPathComponent("lib"), includingPropertiesForKeys: nil) {
            for library in libraries { try? fileManager.removeItem(at: library.appendingPathComponent("EXTERNALLY-MANAGED")) }
        }
        try Task.checkCancellation()

        // 2. Python packages
        setStep(2, "Installing the voice engine", "Fetching packages. This step takes a few minutes.", nil)
        let pipArguments = ["-m", "pip", "install", "--no-input", "--progress-bar", "off", "--no-warn-script-location"] + manifest.requirements
        let pipStatus = try await ProcessRunner.run(paths.python, pipArguments, environment: paths.environment(), log: paths.installLog, handle: installProcess) { [weak self] line in
            guard let detail = VoiceEngine.pipDetail(from: line) else { return }
            Task { @MainActor in self?.setStep(2, "Installing the voice engine", detail, nil) }
        }
        try Task.checkCancellation()
        guard pipStatus == 0 else {
            throw EngineError.stepFailed("Installing the voice engine", ProcessRunner.tail(of: paths.installLog, lines: 3))
        }
        try? fileManager.removeItem(at: paths.pipCache)

        // 3. Model weights
        setStep(3, "Downloading the \(manifest.modelName) model", "About \(ByteCountFormatter.string(fromByteCount: manifest.expectedModelBytes, countStyle: .file)), one time only", 0)
        let script = try EngineResources.script()
        let cache = paths.modelCache
        let expected = Double(manifest.expectedModelBytes)
        let monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                let size = await Task.detached { FileSize.of(cache) }.value
                let fraction = min(0.99, Double(size) / expected)
                let detail = "\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) of about \(ByteCountFormatter.string(fromByteCount: Int64(expected), countStyle: .file))"
                self?.setStep(3, "Downloading the \(manifest.modelName) model", detail, fraction)
            }
        }
        let downloadStatus = try await ProcessRunner.run(paths.python, ["-u", script.path, "download"], environment: paths.environment(), log: paths.installLog, handle: installProcess) { _ in }
        monitor.cancel()
        try Task.checkCancellation()
        guard downloadStatus == 0 else {
            throw EngineError.stepFailed("Downloading the model", "Check your internet connection, then try again. Already-downloaded parts are kept.")
        }

        // 4. Check the engine starts on this Mac
        setStep(4, "Checking the engine on this Mac", "Making sure everything loads", nil)
        let collected = CheckCollector()
        let checkStatus = try await ProcessRunner.run(paths.python, ["-u", script.path, "check"], environment: paths.environment(), log: paths.installLog, handle: installProcess) { line in
            if let message = EngineMessage.parse(line), let result = message.result { collected.set(result) }
        }
        guard checkStatus == 0, let result = collected.result, result.importError == nil else {
            throw EngineError.stepFailed("Checking the engine", collected.result?.importError ?? ProcessRunner.tail(of: paths.installLog, lines: 3))
        }

        let installRecord = EngineInstallRecord(engineVersion: manifest.engineVersion, pythonVersion: manifest.pythonVersion,
                                                requirements: manifest.requirements, installedAt: Date(),
                                                device: result.mps == true ? "mps" : "cpu", torch: result.torch, chatterbox: result.chatterbox)
        try JSONEncoder.audify.encode(installRecord).write(to: paths.marker, options: .atomic)
        record = installRecord
        state = .ready
    }

    nonisolated static func pipDetail(from line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("Collecting ") { return "Fetching " + (trimmed.dropFirst("Collecting ".count).split(separator: " ").first.map(String.init) ?? "packages") }
        if trimmed.hasPrefix("Downloading ") { return "Downloading " + (trimmed.dropFirst("Downloading ".count).split(separator: " ").first.map(String.init) ?? "") }
        if trimmed.hasPrefix("Installing collected packages") { return "Installing packages. Almost there." }
        if trimmed.hasPrefix("Building wheel") { return "Preparing a package for this Mac" }
        return nil
    }

    // MARK: Remove

    func remove() {
        cancelInstall()
        client.stop()
        if let process = client.currentProcess { client.terminateNow(process) }
        let root = paths.root
        Task {
            await Task.detached { try? FileManager.default.removeItem(at: root) }.value
            record = nil
            refresh()
            await updateDiskUse()
        }
    }

    // MARK: Generation

    func generate(_ request: CloneGenerationRequest, onProgress: @escaping @MainActor (EngineProgress) -> Void) async throws -> EngineResult {
        guard state.isReady else { throw EngineError.notInstalled }
        warning = nil
        let parameters: [String: Any] = [
            "text": request.text,
            "reference": request.reference.path,
            "out": request.destination.path,
            "exaggeration": request.exaggeration,
            "cfgWeight": request.cfgWeight,
            "temperature": request.temperature,
            "pause": request.pause,
            "seed": request.seed
        ]
        if !client.isRunning { onProgress(EngineProgress(message: "Starting the voice engine…", fraction: nil)) }
        return try await client.request("generate", parameters) { [weak self] message in
            if message.event == "warning" { self?.warning = message.message }
            onProgress(EngineProgress(message: message.message ?? "Working…", fraction: message.fraction))
        }
    }

    func convert(source: URL, reference: URL, destination: URL, onProgress: @escaping @MainActor (EngineProgress) -> Void) async throws -> EngineResult {
        guard state.isReady else { throw EngineError.notInstalled }
        return try await client.request("convert", ["source": source.path, "reference": reference.path, "out": destination.path]) { message in
            onProgress(EngineProgress(message: message.message ?? "Working…", fraction: message.fraction))
        }
    }

    func encodeMP3(source: URL, destination: URL, bitRate: Int) async throws -> EngineResult {
        guard state.isReady else { throw EngineError.notInstalled }
        return try await client.request("encode_mp3", ["source": source.path, "out": destination.path, "bitrate": bitRate])
    }

    func cancelGeneration() { client.cancelActive() }

    func unloadNow() { client.stop() }
}

/// Holds the result of the `check` command across the process boundary.
final class CheckCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: EngineResult?
    func set(_ result: EngineResult) { lock.lock(); stored = result; lock.unlock() }
    var result: EngineResult? { lock.lock(); defer { lock.unlock() }; return stored }
}
