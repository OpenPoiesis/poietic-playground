//
//  ChatPanel.swift
//  PoieticPlayground
//
//  Chat UI for the embedded Pi agent.
//
//  The panel owns the conversation display only. The Pi process is owned by
//  PiAgentController. The panel also drives the file handoff protocol:
//
//  1. On send, if the document has unsaved changes, it is saved first.
//  2. The prompt is sent with the exact design path, instructing the agent
//     to call poietic_use_design on that path.
//  3. On agent_settled, if the design file changed on disk, the document is
//     reloaded. If the user also edited the in-memory document during the
//     turn, the user is asked instead of silently overwriting either side.
//

import CIimgui
import Foundation
import PoieticCore

class ChatPanel: Panel {
    var isVisible: Bool = false

    weak var workspace: Workspace?
    weak var agent: PiAgentController?

    // MARK: Conversation state

    enum ToolCallState {
        case running
        case success
        case error
    }

    enum Entry {
        case user(String)
        case assistant(String)
        case toolCall(id: String, name: String, state: ToolCallState, output: String)
        case status(String)
        case error(String)
    }

    private(set) var entries: [Entry] = []
    private var streamingIndex: Int? = nil
    private var isAgentRunning: Bool = false

    // Pending extension UI dialog (select/confirm/input/editor)
    private var pendingUIRequest: PiEvent? = nil
    private var uiInputBuffer = InputTextBuffer("")

    private var inputBuffer = InputTextBuffer("")
    private var shouldScrollToBottom = false

    // File handoff state for the current agent turn
    private struct FileSnapshot {
        let path: String
        let modificationDate: Date
    }
    private var turnFileSnapshot: FileSnapshot? = nil

    // MARK: Binding

    func bindChat(workspace: Workspace, agent: PiAgentController) {
        self.workspace = workspace
        self.agent = agent
        agent.onEvent = { [weak self] event in
            self?.handleEvent(event)
        }
        agent.onConnectionChange = { [weak self] state in
            self?.handleConnectionChange(state)
        }
    }

    func update(_ timeDelta: Double) {
    }

    // MARK: Event handling

    private func handleConnectionChange(_ state: PiRpcClient.ConnectionState) {
        switch state {
        case .connected:
            entries.append(.status("Connected to Pi agent"))
        case .connecting:
            break
        case .disconnected:
            if isAgentRunning {
                entries.append(.error("Pi agent disconnected during the turn"))
                isAgentRunning = false
                streamingIndex = nil
                turnFileSnapshot = nil
            }
            else {
                entries.append(.status("Pi agent disconnected"))
            }
        }
        shouldScrollToBottom = true
    }

    private func handleEvent(_ event: PiEvent) {
        switch event.type {
        case "response":
            if event.success == false {
                entries.append(.error("Pi command '\(event.command ?? "?")' failed: \(event.error ?? "unknown error")"))
                shouldScrollToBottom = true
            }

        case "agent_start":
            isAgentRunning = true

        case "agent_end":
            // Per-run event; retries or queued continuations may follow.
            // The turn finishes on agent_settled.
            break

        case "agent_settled":
            finishTurn()

        case "message_update":
            guard let delta = event.assistantMessageEvent else { return }
            switch delta.type {
            case "text_delta":
                if streamingIndex == nil {
                    entries.append(.assistant(""))
                    streamingIndex = entries.count - 1
                }
                if case .assistant(let text) = entries[streamingIndex!] {
                    entries[streamingIndex!] = .assistant(text + (delta.delta ?? ""))
                }
                shouldScrollToBottom = true
            case "text_end":
                streamingIndex = nil
            case "toolcall_start":
                entries.append(.status("Calling tool \(delta.toolName ?? "?")..."))
                shouldScrollToBottom = true
            default:
                break
            }

        case "tool_execution_start":
            entries.append(.toolCall(id: event.toolCallId ?? "",
                                     name: event.toolName ?? "?",
                                     state: .running,
                                     output: ""))
            shouldScrollToBottom = true

        case "tool_execution_update":
            if let index = toolCallIndex(event.toolCallId),
               case .toolCall(let id, let name, let state, let output) = entries[index] {
                let partial = event.result?.content?.compactMap { $0.text }.joined() ?? output
                entries[index] = .toolCall(id: id, name: name, state: state, output: partial)
            }

        case "tool_execution_end":
            let output = event.result?.content?.compactMap { $0.text }.joined() ?? ""
            if let index = toolCallIndex(event.toolCallId) {
                if case .toolCall(let id, let name, _, _) = entries[index] {
                    let state: ToolCallState = (event.isError == true) ? .error : .success
                    entries[index] = .toolCall(id: id, name: name, state: state, output: output)
                }
            }
            else {
                let state: ToolCallState = (event.isError == true) ? .error : .success
                entries.append(.toolCall(id: event.toolCallId ?? "",
                                         name: event.toolName ?? "?",
                                         state: state,
                                         output: output))
            }
            shouldScrollToBottom = true

        case "extension_ui_request":
            handleUIRequest(event)

        case "extension_error":
            entries.append(.error("Extension error: \(event.error ?? "?")"))
            shouldScrollToBottom = true

        case "launch_error", "send_error":
            entries.append(.error(event.error ?? "Unknown agent error"))
            shouldScrollToBottom = true

        default:
            break
        }
    }

    private func toolCallIndex(_ toolCallId: String?) -> Int? {
        guard let toolCallId else { return nil }
        return entries.lastIndex { entry in
            if case .toolCall(let id, _, _, _) = entry { return id == toolCallId }
            return false
        }
    }

    private func handleUIRequest(_ event: PiEvent) {
        switch event.method {
        case "select", "confirm", "input", "editor":
            pendingUIRequest = event
            uiInputBuffer = InputTextBuffer(event.prefill ?? "")
            shouldScrollToBottom = true
        case "notify":
            let text = event.message?.text ?? ""
            switch event.notifyType {
            case "warning":
                entries.append(.status("Warning: \(text)"))
            case "error":
                entries.append(.error(text))
            default:
                entries.append(.status(text))
            }
            shouldScrollToBottom = true
        case "setStatus", "setWidget", "setTitle", "set_editor_text":
            // Fire-and-forget; displayed as status noise only when running.
            break
        default:
            break
        }
    }

    private func respondUI(value: String?) {
        guard let request = pendingUIRequest, let agent else { return }
        if let value {
            agent.client.send(PiCommand.uiResponse(id: request.id ?? "", value: value))
        }
        else {
            agent.client.send(PiCommand.uiCancelled(id: request.id ?? ""))
        }
        pendingUIRequest = nil
    }

    private func respondUI(confirmed: Bool) {
        guard let request = pendingUIRequest, let agent else { return }
        agent.client.send(PiCommand.uiResponse(id: request.id ?? "", confirmed: confirmed))
        pendingUIRequest = nil
    }

    // MARK: File handoff

    private func snapshotFile(_ url: URL) -> FileSnapshot? {
        let path = Document.normalizePathExtension(url).path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.modificationDate] as? Date
        else { return nil }
        return FileSnapshot(path: path, modificationDate: date)
    }

    private func finishTurn() {
        isAgentRunning = false
        streamingIndex = nil

        guard let workspace, let snapshot = turnFileSnapshot else { return }
        turnFileSnapshot = nil

        let fileChanged: Bool
        if let current = snapshotFile(URL(fileURLWithPath: snapshot.path)) {
            fileChanged = current.modificationDate != snapshot.modificationDate
        }
        else {
            fileChanged = true
        }

        let userEdited = workspace.currentDocument?.hasUnsavedChanges ?? false

        if fileChanged && userEdited {
            entries.append(.status("The agent modified the design file while you have unsaved in-memory changes. Save or reload manually to reconcile."))
            workspace.environment.report(
                title: "Chat",
                message: "The agent modified the design file while you have unsaved changes. Please save your work and reload the design manually.",
                style: .warning)
        }
        else if fileChanged {
            workspace.reloadCurrentDocument()
            entries.append(.status("Design reloaded from file"))
        }
        shouldScrollToBottom = true
    }

    // MARK: Sending

    func sendUserMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let agent, agent.connectionState == .connected else {
            entries.append(.error("Pi agent is not connected"))
            shouldScrollToBottom = true
            return
        }
        guard let workspace, let document = workspace.currentDocument else {
            entries.append(.error("Open a design first"))
            shouldScrollToBottom = true
            return
        }
        guard let designURL = document.designURL else {
            workspace.environment.report(
                title: "Chat",
                message: "Save the design to a file before asking the agent to edit it.",
                style: .warning)
            return
        }

        // The agent resolves design paths inside the workspace root only.
        // Designs opened from elsewhere (e.g. the app bundle template) must
        // be saved into the workspace first.
        let workspaceRootURL = URL(fileURLWithPath: (agent.settings.workspaceRoot as NSString).expandingTildeInPath)
            .standardizedFileURL
        let designFileURL = Document.normalizePathExtension(designURL).standardizedFileURL
        if !designFileURL.path.hasPrefix(workspaceRootURL.path) {
            workspace.environment.report(
                title: "Chat",
                message: "The design is outside the agent workspace (\(workspaceRootURL.path)). Save it into the workspace (Design > Save As...) and chat again.",
                style: .warning)
            entries.append(.status("Design is outside the agent workspace; not sent"))
            shouldScrollToBottom = true
            return
        }

        // Save unsaved changes so the agent edits what the user sees.
        if document.hasUnsavedChanges {
            do {
                try document.save(to: Document.normalizePathExtension(designURL))
                entries.append(.status("Design saved before sending to agent"))
            }
            catch {
                workspace.environment.report(
                    title: "Chat",
                    message: "Could not save the design before sending: \(error)",
                    style: .error)
                return
            }
        }

        guard let snapshot = snapshotFile(designURL) else {
            entries.append(.error("Cannot stat design file: \(designURL.path)"))
            shouldScrollToBottom = true
            return
        }
        turnFileSnapshot = snapshot

        let workspaceRoot = agent.settings.workspaceRoot
        let message = """
        \(trimmed)
        
        ---
        [Poietic Playground] The current design file is: \(snapshot.path)
        Call poietic_use_design with this exact path before reading or editing the design.
        The workspace root is: \(workspaceRoot)
        """

        entries.append(.user(trimmed))
        shouldScrollToBottom = true
        isAgentRunning = true
        agent.sendPrompt(message)
    }

    func stopAgent() {
        guard let agent else { return }
        agent.abort()
        entries.append(.status("Abort requested"))
        shouldScrollToBottom = true
    }

    func newChat() {
        guard let agent else { return }
        entries.removeAll()
        streamingIndex = nil
        agent.newSession()
        entries.append(.status("New chat session"))
    }

    // MARK: Drawing

    func draw() {
        guard isVisible else { return }

        ImGui.Begin("Chat", &isVisible, ImGuiWindowFlags(ImGuiWindowFlags_None.rawValue))

        drawStatusLine()

        // Pending extension dialog (confirm/select/input/editor)
        if let request = pendingUIRequest {
            drawUIDialog(request)
            ImGui.Separator()
        }

        // Conversation
        let childFlags = ImGuiChildFlags(ImGuiChildFlags_Borders.rawValue)
        if ImGui.BeginChild("chat_scroll", ImVec2(0, -ImGui.GetFrameHeightWithSpacing()), childFlags) {
            drawEntries()
            if shouldScrollToBottom {
                ImGui.SetScrollHereY(1.0)
                shouldScrollToBottom = false
            }
        }
        ImGui.EndChild()

        // Input row
        let enterPressed = ImGui.InputText("##chat_input", buffer: inputBuffer,
                                           flags: ImGuiInputTextFlags(ImGuiInputTextFlags_EnterReturnsTrue.rawValue))
        ImGui.SameLine()

        if isAgentRunning {
            if ImGui.Button("Stop", ImVec2(0, 0)) {
                stopAgent()
            }
        }
        else {
            let canSend = agent?.connectionState == .connected
            if ImGui.Button("Send", ImVec2(0, 0)) || (enterPressed && canSend) {
                let text = inputBuffer.string
                inputBuffer.string = ""
                sendUserMessage(text)
            }
        }
        ImGui.SameLine()
        if ImGui.Button("New Chat", ImVec2(0, 0)) {
            newChat()
        }

        ImGui.End()
    }

    private func drawStatusLine() {
        let connection: String
        switch agent?.connectionState {
        case .connected: connection = "connected"
        case .connecting: connection = "connecting"
        case .disconnected, .none: connection = "disconnected"
        }
        let turn = isAgentRunning ? " | agent running" : ""
        ImGui.TextUnformatted("Pi: \(connection)\(turn)")
        ImGui.Separator()
    }

    private func drawUIDialog(_ request: PiEvent) {
        ImGui.TextWrappedUnformatted(request.title ?? "Agent request")

        switch request.method {
        case "confirm":
            if let message = request.message?.text {
                ImGui.TextWrappedUnformatted(message)
            }
            if ImGui.Button("Yes##ui-confirm", ImVec2(0, 0)) {
                respondUI(confirmed: true)
            }
            ImGui.SameLine()
            if ImGui.Button("No##ui-confirm", ImVec2(0, 0)) {
                respondUI(confirmed: false)
            }

        case "select":
            if let options = request.options {
                for option in options {
                    if ImGui.Button("\(option)##ui-select-\(option)", ImVec2(0, 0)) {
                        respondUI(value: option)
                    }
                }
            }
            if ImGui.Button("Cancel##ui-select", ImVec2(0, 0)) {
                respondUI(value: nil)
            }

        case "input", "editor":
            if let message = request.message?.text {
                ImGui.TextWrappedUnformatted(message)
            }
            if request.method == "editor" {
                ImGui.InputTextMultiline("##ui-editor", buffer: uiInputBuffer,
                                         size: ImVec2(-1, 120))
            }
            else {
                ImGui.InputText("##ui-input", buffer: uiInputBuffer)
            }
            if ImGui.Button("OK##ui-input", ImVec2(0, 0)) {
                respondUI(value: uiInputBuffer.string)
            }
            ImGui.SameLine()
            if ImGui.Button("Cancel##ui-input", ImVec2(0, 0)) {
                respondUI(value: nil)
            }

        default:
            ImGui.TextWrappedUnformatted("Unsupported UI request: \(request.method ?? "?")")
            if ImGui.Button("Dismiss##ui-unknown", ImVec2(0, 0)) {
                respondUI(value: nil)
            }
        }
    }

    private func drawEntries() {
        for entry in entries {
            switch entry {
            case .user(let text):
                ImGui.TextWrappedUnformatted("You: \(text)")
            case .assistant(let text):
                if text.isEmpty {
                    ImGui.TextWrappedUnformatted("Pi: ...")
                }
                else {
                    ImGui.TextWrappedUnformatted("Pi: \(text)")
                }
            case .toolCall(_, let name, let state, let output):
                let marker: String
                switch state {
                case .running: marker = "[running]"
                case .success: marker = "[ok]"
                case .error: marker = "[error]"
                }
                ImGui.TextWrappedUnformatted("Tool \(name) \(marker)")
                if !output.isEmpty {
                    // Show tool output indented, collapsed if long
                    let lines = output.split(separator: "\n", omittingEmptySubsequences: true)
                    let preview = lines.prefix(6).joined(separator: "\n")
                    ImGui.TextWrappedUnformatted("  \(preview)")
                    if lines.count > 6 {
                        ImGui.TextWrappedUnformatted("  ... (\(lines.count - 6) more lines)")
                    }
                }
            case .status(let text):
                ImGui.TextWrappedUnformatted("* \(text)")
            case .error(let text):
                ImGui.TextWrappedUnformatted("ERROR: \(text)")
            }
            ImGui.Separator()
        }
    }
}
