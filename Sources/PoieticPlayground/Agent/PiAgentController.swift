//
//  PiAgentController.swift
//  PoieticPlayground
//
//  Owns the Pi agent process configuration and diagnostics.
//
//  The controller keeps the agent isolated from the user's normal Pi setup:
//  - sessions live under Application Support/PoieticPlayground/agent/sessions
//  - the MCP config is generated into Application Support, pointing at the
//    Poietic MCP server with a configurable workspace root
//  - RPC traffic and child stderr are logged to agent/logs/
//

import Foundation

struct PiAgentSettings: Codable {
    var nodePath: String
    var piScriptPath: String
    var mcpServerScript: String
    var poieticBinary: String
    var workspaceRoot: String
    var provider: String
    var model: String

    static func defaultSettings() -> PiAgentSettings {
        PiAgentSettings(
            nodePath: "/opt/homebrew/bin/node",
            piScriptPath: "/opt/homebrew/bin/pi",
            mcpServerScript: NSHomeDirectory() + "/Documents/github/poietic-mcp/dist/index.js",
            poieticBinary: NSHomeDirectory() + "/.swiftpm/bin/poietic",
            workspaceRoot: NSHomeDirectory() + "/Documents/poietic-designs",
            provider: "",
            model: ""
        )
    }
}

@MainActor
final class PiAgentController {
    private(set) var settings: PiAgentSettings
    let client = PiRpcClient()

    /// Chat-side event sink, set by the chat panel.
    var onEvent: ((PiEvent) -> Void)?
    var onConnectionChange: ((PiRpcClient.ConnectionState) -> Void)?

    /// Directory root: ~/Library/Application Support/PoieticPlayground/agent/
    let agentDirectory: URL
    let sessionsDirectory: URL
    let logsDirectory: URL
    let mcpConfigURL: URL
    let settingsURL: URL

    private var logFileHandle: FileHandle?
    private var logSessionFormatter: DateFormatter

    var connectionState: PiRpcClient.ConnectionState { client.state }
    var isRunning: Bool { connectionState == .connected || connectionState == .connecting }

    init() {
        let base = URL.applicationSupportDirectory
            .appendingPathComponent("PoieticPlayground", isDirectory: true)
            .appendingPathComponent("agent", isDirectory: true)
        agentDirectory = base
        sessionsDirectory = base.appendingPathComponent("sessions", isDirectory: true)
        logsDirectory = base.appendingPathComponent("logs", isDirectory: true)
        mcpConfigURL = base.appendingPathComponent("mcp.json")
        settingsURL = base.appendingPathComponent("settings.json")

        if let data = try? Data(contentsOf: settingsURL),
           let loaded = try? JSONDecoder().decode(PiAgentSettings.self, from: data) {
            settings = loaded
        }
        else {
            settings = PiAgentSettings.defaultSettings()
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        logSessionFormatter = formatter
    }

    // MARK: Lifecycle

    func start() {
        prepareDirectories()
        writeMCPConfig()
        openLogFile()

        client.onEvent = { [weak self] event in
            self?.logEvent(event)
            self?.onEvent?(event)
        }
        client.onStateChange = { [weak self] state in
            self?.onConnectionChange?(state)
        }
        client.onStderrLine = { [weak self] line in
            self?.logRaw("stderr: \(line)")
        }

        client.launch(nodePath: settings.nodePath,
                      piScriptPath: settings.piScriptPath,
                      sessionDir: sessionsDirectory.path,
                      mcpConfigPath: mcpConfigURL.path,
                      provider: settings.provider.isEmpty ? nil : settings.provider,
                      model: settings.model.isEmpty ? nil : settings.model)

        if client.state == .connecting || client.state == .connected {
            client.send(PiCommand.getState(id: UUID().uuidString))
        }
    }

    func restart() {
        client.shutdown()
        start()
    }

    func shutdown() {
        client.shutdown()
        logFileHandle?.closeFile()
        logFileHandle = nil
    }

    func updateSettings(_ newSettings: PiAgentSettings) {
        settings = newSettings
        if let data = try? JSONEncoder().encode(newSettings) {
            try? data.write(to: settingsURL, options: .atomic)
        }
    }

    // MARK: Commands

    func sendPrompt(_ message: String) {
        client.send(PiCommand.prompt(message, id: UUID().uuidString))
    }

    func abort() {
        client.send(PiCommand.abort())
    }

    func newSession() {
        client.send(PiCommand.newSession())
    }

    // MARK: Setup

    private func prepareDirectories() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

        // The workspace must exist so the MCP server can resolve design paths.
        let workspaceURL = URL(fileURLWithPath: expandingTilde(settings.workspaceRoot))
        try? fileManager.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
    }

    private func writeMCPConfig() {
        struct ServerEntry: Codable {
            var command: String
            var args: [String]
            var env: [String: String]
            var lifecycle: String
            var directTools: Bool
        }
        struct MCPConfig: Codable {
            var mcpServers: [String: ServerEntry]
        }

        let config = MCPConfig(mcpServers: [
            "poietic": ServerEntry(
                command: settings.nodePath,
                args: [expandingTilde(settings.mcpServerScript)],
                env: [
                    "POIETIC_MCP_WORKSPACE": expandingTilde(settings.workspaceRoot),
                    "POIETIC_BIN": expandingTilde(settings.poieticBinary),
                ],
                lifecycle: "lazy",
                directTools: false
            )
        ])

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: mcpConfigURL, options: .atomic)
        }
        catch {
            logRaw("Failed to write MCP config: \(error)")
        }
    }

    private func openLogFile() {
        let name = "agent-\(logSessionFormatter.string(from: Date())).jsonl"
        let url = logsDirectory.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        logFileHandle = try? FileHandle(forWritingTo: url)
        logRaw("session-start \(Date())")
    }

    private func logEvent(_ event: PiEvent) {
        guard let logFileHandle else { return }
        guard let data = try? JSONEncoder().encode(event) else { return }
        var line = data
        line.append(0x0A)
        try? logFileHandle.write(contentsOf: line)
    }

    private func logRaw(_ text: String) {
        guard let logFileHandle else { return }
        var line = Data("\(text)\n".utf8)
        try? logFileHandle.write(contentsOf: line)
    }

    private func expandingTilde(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}
