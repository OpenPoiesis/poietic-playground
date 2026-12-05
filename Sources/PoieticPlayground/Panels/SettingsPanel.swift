//
//  Settings.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 19/02/2026.
//

import CIimgui

class SettingsPanel: Panel {
    weak var app: Application? = nil
    var interfaceStyle: InterfaceStyle? { app?.interfaceStyle }
    var isVisible: Bool = false
    var interfaceStyleSelection: Int32 = 0

    // Chat/Agent settings buffers, lazily initialised from the controller.
    private var nodePathBuffer: InputTextBuffer?
    private var piScriptBuffer: InputTextBuffer?
    private var mcpServerBuffer: InputTextBuffer?
    private var poieticBinBuffer: InputTextBuffer?
    private var workspaceRootBuffer: InputTextBuffer?
    private var providerBuffer: InputTextBuffer?
    private var modelBuffer: InputTextBuffer?

    func bind(_ app: Application) {
        self.app = app
    }

    func draw() {
        guard isVisible else { return }
        ImGui.Begin("Settings", &isVisible, ImGuiWindowFlags_None | ImGuiWindowFlags_NoCollapse)
        drawInterfaceAppearanceSettings()
        drawNotationSettings()
        drawAgentSettings()
        ImGui.End()
    }
   
    func drawInterfaceAppearanceSettings() {
        let appearance: InterfaceStyle.Appearance
        if let app {
            appearance = app.interfaceStyle.appearance
        }
        else {
            appearance = .dark
        }
        
        ImGui.TextUnformatted("Appearance")
        ImGui.SameLine()
        if ImGui.RadioButton("Dark", appearance == .dark) {
            app?.setInterfaceAppearance(.dark)
        }
        ImGui.SameLine()
        if ImGui.RadioButton("Light", appearance == .light) {
            app?.setInterfaceAppearance(.light)
        }

    }

    func drawNotationSettings() {
        // TODO: Later, make this per-document setting.
        
        ImGui.TextUnformatted("Notation")
        ImGui.SameLine()
        if ImGui.RadioButton("Standard", app?.notationName == "Standard") {
            app?.setNotation(named: "Standard")
        }
        ImGui.SameLine()
        if ImGui.RadioButton("Jolly", app?.notationName == "Jolly") {
            app?.setNotation(named: "Jolly")
        }

    }
    
    func update(_ timeDelta: Double) {
    }

    // MARK: - Agent

    private func drawAgentSettings() {
        guard let controller = app?.agentController else { return }

        ImGui.Separator()
        ImGui.TextUnformatted("Chat Agent (Pi)")

        let connection: String
        switch controller.connectionState {
        case .connected: connection = "connected"
        case .connecting: connection = "connecting"
        case .disconnected: connection = "disconnected"
        }
        ImGui.TextUnformatted("Status: \(connection)")
        ImGui.SameLine()
        if ImGui.Button("Restart Agent", ImVec2(0, 0)) {
            controller.updateSettings(collectAgentSettings(controller))
            controller.restart()
        }

        let settings = controller.settings
        let nodePathBuffer = agentBuffer(&self.nodePathBuffer, value: settings.nodePath)
        let piScriptBuffer = agentBuffer(&self.piScriptBuffer, value: settings.piScriptPath)
        let mcpServerBuffer = agentBuffer(&self.mcpServerBuffer, value: settings.mcpServerScript)
        let poieticBinBuffer = agentBuffer(&self.poieticBinBuffer, value: settings.poieticBinary)
        let workspaceRootBuffer = agentBuffer(&self.workspaceRootBuffer, value: settings.workspaceRoot)
        let providerBuffer = agentBuffer(&self.providerBuffer, value: settings.provider)
        let modelBuffer = agentBuffer(&self.modelBuffer, value: settings.model)

        ImGui.InputText("Node path", buffer: nodePathBuffer)
        ImGui.InputText("Pi script", buffer: piScriptBuffer)
        ImGui.InputText("MCP server script", buffer: mcpServerBuffer)
        ImGui.InputText("Poietic CLI", buffer: poieticBinBuffer)
        ImGui.InputText("Workspace root", buffer: workspaceRootBuffer)
        ImGui.InputText("Provider (optional)", buffer: providerBuffer)
        ImGui.InputText("Model (optional)", buffer: modelBuffer)
        ImGui.TextWrappedUnformatted("Path and provider changes take effect after Restart Agent. Logs: \(controller.logsDirectory.path)")
    }

    private func agentBuffer(_ storage: inout InputTextBuffer?, value: String) -> InputTextBuffer {
        if let buffer = storage {
            return buffer
        }
        let buffer = InputTextBuffer(value)
        storage = buffer
        return buffer
    }

    private func collectAgentSettings(_ controller: PiAgentController) -> PiAgentSettings {
        var settings = controller.settings
        if let nodePathBuffer { settings.nodePath = nodePathBuffer.string }
        if let piScriptBuffer { settings.piScriptPath = piScriptBuffer.string }
        if let mcpServerBuffer { settings.mcpServerScript = mcpServerBuffer.string }
        if let poieticBinBuffer { settings.poieticBinary = poieticBinBuffer.string }
        if let workspaceRootBuffer { settings.workspaceRoot = workspaceRootBuffer.string }
        if let providerBuffer { settings.provider = providerBuffer.string }
        if let modelBuffer { settings.model = modelBuffer.string }
        return settings
    }
}
