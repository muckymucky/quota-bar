import AppKit
import Darwin
import Foundation
import ServiceManagement

// Prevent SIGPIPE from terminating the app when writing to a dead subprocess pipe.
signal(SIGPIPE, SIG_IGN)

@MainActor
private func runEnableLoginItem() -> Int32 {
    do {
        try SMAppService.mainApp.register()
        let status = QuotaStore.describeLoginStatus(SMAppService.mainApp.status)
        print("Login item status: \(status)")
        return 0
    } catch {
        let status = QuotaStore.describeLoginStatus(SMAppService.mainApp.status)
        fputs("Failed to register login item (\(status)): \(error.localizedDescription)\n", stderr)
        return 1
    }
}

private func runDump() -> Int32 {
    let semaphore = DispatchSemaphore(value: 0)
    let outputBox = LockedBox<[String]>([])

    Task.detached {
        let result = await QuotaFetchers.fetchAll()
        let now = Date()
        var states: [QuotaSource: SourceState<SourceQuota>] = [:]

        func stateFrom(_ r: Result<SourceQuota, FetchError>) -> SourceState<SourceQuota> {
            var s = SourceState<SourceQuota>()
            switch r {
            case .success(let quota): s.applySuccess(quota, at: now)
            case .failure(let error): s.applyFailure(error.localizedDescription)
            }
            return s
        }

        states[.claude] = stateFrom(result.claude)
        states[.codex] = stateFrom(result.codex)
        states[.gemini] = stateFrom(result.gemini)

        var deepSeek = SourceState<DeepSeekBalance>()
        switch result.deepSeek {
        case .success(let balance): deepSeek.applySuccess(balance, at: now)
        case .failure(let error): deepSeek.applyFailure(error.localizedDescription)
        }

        let lines = QuotaRules.formatDumpLines(states: states, deepSeek: deepSeek)
        outputBox.withLock { $0 = lines }
        semaphore.signal()
    }

    semaphore.wait()
    for line in outputBox.withLock({ $0 }) {
        print(line)
    }
    return 0
}

@MainActor
private func runSnapshot(directory: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    do {
        try SnapshotRenderer.renderAll(to: directory)
        return 0
    } catch {
        fputs("Snapshot failed: \(error.localizedDescription)\n", stderr)
        return 1
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--enable-login-item") {
    exit(runEnableLoginItem())
} else if arguments.contains("--dump") {
    exit(runDump())
} else if let idx = arguments.firstIndex(of: "--snapshot") {
    let nextIdx = arguments.index(after: idx)
    guard nextIdx < arguments.endIndex else {
        fputs("Usage: QuotaBar --snapshot <dir>\n", stderr)
        exit(2)
    }
    exit(runSnapshot(directory: arguments[nextIdx]))
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
