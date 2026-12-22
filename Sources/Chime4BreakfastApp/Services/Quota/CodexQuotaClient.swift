// Adapted from Codex Status Bar (MIT), Copyright 2026 Yijiazhen Qi.
// Only initialize and account/rateLimits/read; no thread/task/approval methods.
// See THIRD_PARTY_LICENSES/Codex-Status-Bar-MIT.txt.
import CoreFoundation
import Darwin
import Foundation

enum CodexQuotaError: LocalizedError, Equatable {
    case missingCLI, unavailable, timedOut, protocolError
    var errorDescription: String? {
        switch self {
        case .missingCLI: return L10n.text("Codex is unavailable. Install or open Codex first.")
        case .unavailable, .timedOut: return L10n.text("Codex quota is temporarily unavailable.")
        case .protocolError: return L10n.text("Codex returned invalid quota data. Retry later.")
        }
    }
}

// Uses Codex's supported read-only account interface; credentials remain CLI-owned.
enum CodexQuotaClient: Sendable {
    // GUI apps launched by launchd do not inherit the tool shell's expanded PATH.
    // Codex 26.930 moved the bundled CLI into codex-cli/CodexCLI.app.
    static func executablePaths(environmentPath: String) -> [String] {
        let bundled = ["/Applications/ChatGPT.app", "/Applications/Codex.app"].flatMap { app in
            ["\(app)/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
             "\(app)/Contents/Resources/codex-cli/bin/codex",
             "\(app)/Contents/Resources/codex"]
        }
        return bundled + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
            + environmentPath.split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/codex" }
    }
    static func executable(environmentPath: String,
                           isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) throws -> String {
        let paths = executablePaths(environmentPath: environmentPath)
        guard let executable = paths.first(where: isExecutable) else {
            throw CodexQuotaError.missingCLI
        }
        return executable
    }
    static func read() throws -> Data {
        let executable = try executable(environmentPath: ProcessInfo.processInfo.environment["PATH"] ?? "")
        return try read(executable: executable, timeout: 45)
    }

    static func read(executable: String, timeout: TimeInterval) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["app-server", "--listen", "stdio://"]
        let input = Pipe(), output = Pipe()
        // The command can exit between its initialization reply and our next write.
        // A broken pipe should fail this refresh, not terminate the menu-bar app.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw CodexQuotaError.unavailable
        }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let end = ProcessInfo.processInfo.systemUptime + timeout
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        func send(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
        }
        try send(["id": 0, "method": "initialize", "params": [
            "clientInfo": ["name": "codex_status", "title": "CodeX Status",
                           "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"],
            "capabilities": ["experimentalApi": true]
        ]])
        var expectedID = 0
        var buffer = Data()
        var outputFD = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while true {
            // Bound the read itself. Terminating the child alone cannot
            // guarantee EOF when a process still holds the pipe open.
            let remaining = end - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw CodexQuotaError.timedOut }
            let ready = poll(&outputFD, 1, Int32(ceil(remaining * 1_000)))
            if ready == 0 { throw CodexQuotaError.timedOut }
            if ready < 0, errno == EINTR { continue }
            guard ready > 0, (outputFD.revents & Int16(POLLIN | POLLHUP)) != 0 else {
                throw CodexQuotaError.unavailable
            }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { throw CodexQuotaError.unavailable }
            buffer.append(chunk)
            guard buffer.count < 256_000 else { throw CodexQuotaError.protocolError }
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                // Server requests have their own IDs and can arrive between our replies.
                guard let reply = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      reply["method"] == nil, let id = reply["id"] as? NSNumber,
                      CFGetTypeID(id) != CFBooleanGetTypeID(), id as? Int == expectedID else { continue }
                if reply["error"] != nil { throw CodexQuotaError.unavailable }
                guard reply["result"] is [String: Any] else { throw CodexQuotaError.protocolError }
                if expectedID == 0 {
                    try send(["method": "initialized"])
                    try send(["id": 1, "method": "account/rateLimits/read"])
                    expectedID = 1
                } else {
                    // QuotaReading already accepts JSON-RPC responses.
                    return line
                }
            }
        }
    }
}
