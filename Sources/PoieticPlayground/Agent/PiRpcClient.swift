//
//  PiRpcClient.swift
//  PoieticPlayground
//
//  JSONL-over-stdio client for `pi --mode rpc`.
//
//  Protocol notes (see pi docs/rpc.md):
//  - Framing is strict LF-only JSONL. We split on 0x0A bytes and never use
//    generic line readers, which would also split on U+2028/U+2029 inside
//    JSON strings.
//  - Commands are JSON objects on stdin; responses carry the request id.
//  - Events stream on stdout asynchronously.
//

import Foundation

// MARK: - Outgoing commands

struct PiCommand: Encodable {
    var id: String?
    var type: String
    var message: String?
    var streamingBehavior: String?
    var value: String?
    var confirmed: Bool?
    var cancelled: Bool?
}

extension PiCommand {
    static func prompt(_ message: String, id: String) -> PiCommand {
        PiCommand(id: id, type: "prompt", message: message, streamingBehavior: nil,
                  value: nil, confirmed: nil, cancelled: nil)
    }
    static func abort() -> PiCommand {
        PiCommand(id: nil, type: "abort", message: nil, streamingBehavior: nil,
                  value: nil, confirmed: nil, cancelled: nil)
    }
    static func newSession() -> PiCommand {
        PiCommand(id: nil, type: "new_session", message: nil, streamingBehavior: nil,
                  value: nil, confirmed: nil, cancelled: nil)
    }
    static func getState(id: String) -> PiCommand {
        PiCommand(id: id, type: "get_state", message: nil, streamingBehavior: nil,
                  value: nil, confirmed: nil, cancelled: nil)
    }
    static func uiResponse(id: String, value: String?) -> PiCommand {
        PiCommand(id: id, type: "extension_ui_response", message: nil, streamingBehavior: nil,
                  value: value, confirmed: nil, cancelled: nil)
    }
    static func uiResponse(id: String, confirmed: Bool) -> PiCommand {
        PiCommand(id: id, type: "extension_ui_response", message: nil, streamingBehavior: nil,
                  value: nil, confirmed: confirmed, cancelled: nil)
    }
    static func uiCancelled(id: String) -> PiCommand {
        PiCommand(id: id, type: "extension_ui_response", message: nil, streamingBehavior: nil,
                  value: nil, confirmed: nil, cancelled: true)
    }
}

// MARK: - Incoming events

struct PiAssistantEvent: Codable {
    var type: String
    var delta: String?
    var contentIndex: Int?
    var id: String?
    var toolName: String?
}

struct PiContentBlock: Codable {
    var type: String?
    var text: String?
}

struct PiToolResult: Codable {
    var content: [PiContentBlock]?
}

struct PiStateData: Codable {
    var isStreaming: Bool?
    var sessionFile: String?
    var sessionId: String?
}

/// The `message` field is a string in notify and extension UI events, but a
/// full message object in `message_start`, `message_end` and `turn_end`.
/// Decode either; only string values are kept.
struct PiEventMessage: Codable {
    var text: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        text = try? container.decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// Incoming RPC event or response. Only fields we consume are declared;
/// unknown fields are ignored by the synthesized decoder.
struct PiEvent: Codable {
    var type: String
    var id: String?
    var command: String?
    var success: Bool?
    var error: String?
    var willRetry: Bool?

    // message_update
    var assistantMessageEvent: PiAssistantEvent?

    // tool_execution_*
    var toolCallId: String?
    var toolName: String?
    var isError: Bool?
    var result: PiToolResult?

    // extension_ui_request
    var method: String?
    var title: String?
    var message: PiEventMessage?
    var options: [String]?
    var placeholder: String?
    var prefill: String?
    var notifyType: String?

    // get_state response payload
    var data: PiStateData?
}

// MARK: - Client

@MainActor
final class PiRpcClient {
    enum ConnectionState {
        case disconnected
        case connecting
        case connected
    }

    private(set) var state: ConnectionState = .disconnected

    /// Called on the main actor for every decoded event or response.
    var onEvent: ((PiEvent) -> Void)?
    var onStateChange: ((ConnectionState) -> Void)?
    /// Called on the main actor with stderr lines from the child process.
    var onStderrLine: ((String) -> Void)?
    /// Called on the main actor when the child process terminates.
    var onTermination: (() -> Void)?

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutFileHandle: FileHandle?
    private var stderrFileHandle: FileHandle?

    // Byte buffers are confined to the readabilityHandler thread of their
    // respective pipe handle, which serialises the calls.
    nonisolated(unsafe) private var readBuffer = Data()
    nonisolated(unsafe) private var stderrBuffer = Data()

    // MARK: Lifecycle

    func launch(nodePath: String,
                piScriptPath: String,
                sessionDir: String,
                mcpConfigPath: String,
                provider: String?,
                model: String?) {
        guard process == nil else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: nodePath)
        var arguments = [
            piScriptPath,
            "--mode", "rpc",
            "--no-builtin-tools",
            "--no-context-files",
            "--session-dir", sessionDir,
            "--mcp-config", mcpConfigPath,
        ]
        if let provider, !provider.isEmpty {
            arguments += ["--provider", provider]
        }
        if let model, !model.isEmpty {
            arguments += ["--model", model]
        }
        process.arguments = arguments

        // Minimal environment: HOME is needed for pi's credential store,
        // PATH for helper processes spawned by the MCP server.
        var environment = ["HOME": NSHomeDirectory(),
                           "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"]
        if let lang = ProcessInfo.processInfo.environment["LANG"] {
            environment["LANG"] = lang
        }
        process.environment = environment

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        self.process = process
        self.stdinHandle = stdinPipe.fileHandleForWriting
        self.stdoutFileHandle = stdoutPipe.fileHandleForReading
        self.stderrFileHandle = stderrPipe.fileHandleForReading
        self.readBuffer = Data()
        self.stderrBuffer = Data()
        state = .connecting
        onStateChange?(state)

        process.terminationHandler = { [weak self] _ in
            // Marshal to the main actor; the client may already be gone at quit.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleTermination()
                }
            }
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.ingestStdout(data)
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.ingestStderr(data)
        }

        do {
            try process.run()
        }
        catch {
            self.process = nil
            self.stdinHandle = nil
            state = .disconnected
            onStateChange?(state)
            onEvent?(PiEvent(type: "launch_error", error: "Failed to launch Pi: \(error)"))
        }
    }

    func shutdown() {
        guard let process else { return }
        self.process = nil
        self.stdinHandle = nil
        stdoutFileHandle?.readabilityHandler = nil
        stderrFileHandle?.readabilityHandler = nil
        stdoutFileHandle = nil
        stderrFileHandle = nil
        if process.isRunning {
            process.terminate()
        }
        if state != .disconnected {
            state = .disconnected
            onStateChange?(state)
        }
    }

    private func handleTermination() {
        guard process != nil else { return }
        process = nil
        stdinHandle = nil
        state = .disconnected
        onStateChange?(state)
        onTermination?()
    }

    // MARK: Commands

    func send(_ command: PiCommand) {
        guard let stdinHandle, process?.isRunning == true else {
            onEvent?(PiEvent(type: "send_error", error: "Pi process is not running"))
            return
        }
        let encoder = JSONEncoder()
        guard var data = try? encoder.encode(command) else { return }
        data.append(0x0A)
        do {
            try stdinHandle.write(contentsOf: data)
        }
        catch {
            onEvent?(PiEvent(type: "send_error", error: "Failed to write to Pi stdin: \(error)"))
        }
    }

    // MARK: Stream ingestion (child-process side, not main actor)

    private nonisolated func ingestStdout(_ data: Data) {
        readBuffer.append(data)
        while let lfIndex = readBuffer.firstIndex(of: 0x0A) {
            var lineData = readBuffer.subdata(in: readBuffer.startIndex..<lfIndex)
            readBuffer.removeSubrange(readBuffer.startIndex...lfIndex)
            if lineData.last == 0x0D {
                lineData.removeLast()
            }
            guard !lineData.isEmpty, let line = String(data: lineData, encoding: .utf8) else {
                continue
            }
            // Preserve ordering: main queue is serial, so lines are delivered
            // in the order they arrived.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.handleLine(line)
                }
            }
        }
    }

    private nonisolated func ingestStderr(_ data: Data) {
        stderrBuffer.append(data)
        while let lfIndex = stderrBuffer.firstIndex(of: 0x0A) {
            var lineData = stderrBuffer.subdata(in: stderrBuffer.startIndex..<lfIndex)
            stderrBuffer.removeSubrange(stderrBuffer.startIndex...lfIndex)
            if lineData.last == 0x0D {
                lineData.removeLast()
            }
            guard !lineData.isEmpty, let line = String(data: lineData, encoding: .utf8) else {
                continue
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.onStderrLine?(line)
                }
            }
        }
    }

    private func handleLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        let decoder = JSONDecoder()
        let event: PiEvent
        do {
            event = try decoder.decode(PiEvent.self, from: data)
        }
        catch {
            onEvent?(PiEvent(type: "parse_error", error: "Undecodable RPC line: \(error)"))
            return
        }

        if event.type == "response", state != .connected {
            state = .connected
            onStateChange?(state)
        }
        onEvent?(event)
    }
}
