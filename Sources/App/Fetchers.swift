import Foundation
import Darwin

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

enum FetchError: Error, LocalizedError, Sendable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

enum ProcessEnvironment {
    static var homeDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    static func workingDirectoryURL() -> URL {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("QuotaBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func commandEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = homeDirectory
        env["HOME"] = home
        env["PATH"] = searchDirectories.joined(separator: ":")
        return env
    }

    private static var searchDirectories: [String] {
        ExecutableLocator.searchDirectories(home: homeDirectory, path: ProcessInfo.processInfo.environment["PATH"])
    }

    static func executable(_ name: String) throws -> String {
        guard let path = ExecutableLocator.find(name, in: searchDirectories) else {
            throw FetchError.message("\(name) isn't installed")
        }
        return path
    }

    static func terminateProcess(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
            if process.isRunning && pid > 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    static func shortError(stderr: Data, status: Int32, fallback: String) -> String {
        if let text = String(data: stderr, encoding: .utf8) {
            for line in text.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return truncateError(trimmed)
                }
            }
        }
        if status != 0 {
            return "Exited with code \(status)"
        }
        return fallback
    }

    static func truncateError(_ text: String, maxLength: Int = 80) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.count <= maxLength {
            return singleLine
        }
        return String(singleLine.prefix(maxLength - 1)) + "…"
    }
}

struct CommandOutput: Sendable {
    let stdout: Data
    let stderr: Data
    let exitCode: Int32
    let timedOut: Bool
}

enum SubprocessRunner {
    static let defaultTimeout: TimeInterval = 30.0

    static func runSimple(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval = defaultTimeout
    ) async throws -> CommandOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments
                process.currentDirectoryURL = ProcessEnvironment.workingDirectoryURL()
                process.environment = ProcessEnvironment.commandEnvironment()
                process.standardInput = FileHandle.nullDevice

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: FetchError.message(ProcessEnvironment.truncateError(error.localizedDescription)))
                    return
                }

                let timedOut = LockedBox(false)
                let timeoutWork = DispatchWorkItem {
                    timedOut.withLock { $0 = true }
                    ProcessEnvironment.terminateProcess(process)
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

                let stdoutData = LockedBox(Data())
                let stderrData = LockedBox(Data())
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                    stdoutData.withLock { $0 = data }
                    try? stdoutPipe.fileHandleForReading.close()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    let data = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
                    stderrData.withLock { $0 = data }
                    try? stderrPipe.fileHandleForReading.close()
                    group.leave()
                }

                process.waitUntilExit()
                timeoutWork.cancel()
                // A leftover grandchild can hold the pipes open: don't let it block refreshing.
                _ = group.wait(timeout: .now() + 3)

                let result = CommandOutput(
                    stdout: stdoutData.withLock { $0 },
                    stderr: stderrData.withLock { $0 },
                    exitCode: process.terminationStatus,
                    timedOut: timedOut.withLock { $0 }
                )
                continuation.resume(returning: result)
            }
        }
    }

    static func runCodexRateLimits(
        executablePath: String,
        timeout: TimeInterval = defaultTimeout
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = ["app-server"]
                process.currentDirectoryURL = ProcessEnvironment.workingDirectoryURL()
                process.environment = ProcessEnvironment.commandEnvironment()

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: FetchError.message(ProcessEnvironment.truncateError(error.localizedDescription)))
                    return
                }

                let timedOut = LockedBox(false)
                let timeoutWork = DispatchWorkItem {
                    timedOut.withLock { $0 = true }
                    try? stdinPipe.fileHandleForWriting.close()
                    ProcessEnvironment.terminateProcess(process)
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

                let stderrData = LockedBox(Data())
                let stderrGroup = DispatchGroup()
                stderrGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    let data = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
                    stderrData.withLock { $0 = data }
                    try? stderrPipe.fileHandleForReading.close()
                    stderrGroup.leave()
                }

                // Write JSON-RPC messages on a background queue; keep stdin open until id 2 arrives.
                let messages = [
                    #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"quota-bar","version":"1.0"}}}"#,
                    #"{"method":"initialized"}"#,
                    #"{"id":2,"method":"account/rateLimits/read"}"#
                ].joined(separator: "\n") + "\n"

                DispatchQueue.global(qos: .userInitiated).async {
                    if let payload = messages.data(using: .utf8) {
                        do {
                            try stdinPipe.fileHandleForWriting.write(contentsOf: payload)
                        } catch {
                            // Dead process or EPIPE: stdout loop will observe EOF and surface error.
                        }
                    }
                }

                var buffer = Data()
                var collectedLines: [String] = []
                var foundId2 = false
                var chunk = [UInt8](repeating: 0, count: 4096)
                let readHandle = stdoutPipe.fileHandleForReading

                while true {
                    // read(2) returns what has arrived; FileHandle.read(upToCount:) waits for the full count.
                    let count = Darwin.read(readHandle.fileDescriptor, &chunk, chunk.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { break }
                    buffer.append(contentsOf: chunk[..<count])
                    while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer[..<newlineIndex]
                        buffer.removeSubrange(...newlineIndex)
                        if let line = String(data: lineData, encoding: .utf8) {
                            collectedLines.append(line)
                            if CodexParser.isResponseId2(line) {
                                foundId2 = true
                                break
                            }
                        }
                    }
                    if foundId2 {
                        break
                    }
                }

                if !foundId2 && !buffer.isEmpty, let trailing = String(data: buffer, encoding: .utf8) {
                    collectedLines.append(trailing)
                    if CodexParser.isResponseId2(trailing) {
                        foundId2 = true
                    }
                }

                timeoutWork.cancel()
                try? stdinPipe.fileHandleForWriting.close()

                if foundId2 {
                    ProcessEnvironment.terminateProcess(process)
                    // Reap child and close stdout cleanly off the critical path.
                    DispatchQueue.global(qos: .background).async {
                        try? readHandle.close()
                        process.waitUntilExit()
                    }
                    continuation.resume(returning: collectedLines.joined(separator: "\n"))
                    return
                }

                try? readHandle.close()
                ProcessEnvironment.terminateProcess(process)
                process.waitUntilExit()
                _ = stderrGroup.wait(timeout: .now() + 3)

                if timedOut.withLock({ $0 }) {
                    continuation.resume(throwing: FetchError.message("Timed out after 30s"))
                } else {
                    let err = ProcessEnvironment.shortError(
                        stderr: stderrData.withLock { $0 },
                        status: process.terminationStatus,
                        fallback: "No rate limit response from Codex"
                    )
                    continuation.resume(throwing: FetchError.message(err))
                }
            }
        }
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct LiveFetchResult: Sendable {
    let claude: Result<SourceQuota, FetchError>
    let codex: Result<SourceQuota, FetchError>
    let gemini: Result<SourceQuota, FetchError>
    let deepSeek: Result<DeepSeekBalance, FetchError>
}

enum QuotaFetchers {
    static func fetchAll() async -> LiveFetchResult {
        async let claudeResult = fetchClaude()
        async let codexResult = fetchCodex()
        async let geminiResult = fetchGemini()
        async let deepSeekResult = fetchDeepSeek()

        return await LiveFetchResult(
            claude: claudeResult,
            codex: codexResult,
            gemini: geminiResult,
            deepSeek: deepSeekResult
        )
    }

    static func fetchClaude() async -> Result<SourceQuota, FetchError> {
        let arguments = [
            "-p", "/usage",
            "--no-session-persistence",
            "--strict-mcp-config",
            "--settings", #"{"disableAllHooks":true}"#
        ]
        do {
            let executable = try ProcessEnvironment.executable("claude")
            let output = try await SubprocessRunner.runSimple(executablePath: executable, arguments: arguments)
            if output.timedOut {
                return .failure(.message("Timed out after 30s"))
            }
            if output.exitCode != 0 {
                let err = ProcessEnvironment.shortError(stderr: output.stderr, status: output.exitCode, fallback: "Claude command failed")
                return .failure(.message(err))
            }
            let text = String(data: output.stdout, encoding: .utf8) ?? ""
            let quota = try ClaudeParser.parse(text, now: Date(), defaultTimeZone: .current)
            return .success(TokenReader.addTokens(to: quota, source: .claude))
        } catch {
            return .failure(.message(ProcessEnvironment.truncateError(error.localizedDescription)))
        }
    }

    static func fetchCodex() async -> Result<SourceQuota, FetchError> {
        do {
            let output = try await SubprocessRunner.runCodexRateLimits(executablePath: ProcessEnvironment.executable("codex"))
            let quota = try CodexParser.parse(output)
            return .success(TokenReader.addTokens(to: quota, source: .codex))
        } catch {
            return .failure(.message(ProcessEnvironment.truncateError(error.localizedDescription)))
        }
    }

    static func fetchGemini() async -> Result<SourceQuota, FetchError> {
        do {
            let executable = try ProcessEnvironment.executable("agy")
            let output = try await SubprocessRunner.runSimple(executablePath: executable, arguments: ["usage"])
            if output.timedOut {
                return .failure(.message("Timed out after 30s"))
            }
            if output.exitCode != 0 {
                let err = ProcessEnvironment.shortError(stderr: output.stderr, status: output.exitCode, fallback: "agy command failed")
                return .failure(.message(err))
            }
            let text = String(data: output.stdout, encoding: .utf8) ?? ""
            let quota = try AgyParser.parse(text)
            return .success(TokenReader.addTokens(to: quota, source: .gemini))
        } catch {
            return .failure(.message(ProcessEnvironment.truncateError(error.localizedDescription)))
        }
    }

    static func fetchDeepSeek() async -> Result<DeepSeekBalance, FetchError> {
        let settingsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".deepcode", isDirectory: true)
            .appendingPathComponent("settings.json", isDirectory: false)

        let apiKey: String
        do {
            let data = try Data(contentsOf: settingsURL)
            apiKey = try DeepSeekSettingsParser.parseAPIKey(from: data)
        } catch let error as ParseError {
            return .failure(.message(error.localizedDescription))
        } catch {
            return .failure(.message("Cannot read ~/.deepcode/settings.json"))
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false

        let delegate = NoRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        guard let url = URL(string: "https://api.deepseek.com/user/balance") else {
            return .failure(.message("Invalid DeepSeek endpoint"))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.message("Invalid HTTP response"))
            }
            if (300...399).contains(http.statusCode) {
                return .failure(.message("Redirect refused"))
            }
            guard http.statusCode == 200 else {
                return .failure(.message("HTTP \(http.statusCode)"))
            }
            let balance = try DeepSeekParser.parse(data)
            return .success(balance)
        } catch let error as ParseError {
            return .failure(.message(sanitize(error.localizedDescription, secret: apiKey)))
        } catch {
            return .failure(.message(sanitize(ProcessEnvironment.truncateError(error.localizedDescription), secret: apiKey)))
        }
    }

    private static func sanitize(_ text: String, secret: String) -> String {
        guard !secret.isEmpty else { return text }
        return text.replacingOccurrences(of: secret, with: "[redacted]")
    }
}
