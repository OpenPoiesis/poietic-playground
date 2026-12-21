//
//  NumericValueInlineEditor.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 25/02/2026.
//


import CIimgui
import PoieticCore
import Diagramming

class NumericValueInlineEditor: InlineEditor {
    static let PopupID = "##numeric_value_inline_editor"
    var worldPosition: Vector2D = .zero

    var currentEntity: RuntimeEntity?
    var currentObjectID: ObjectID?
    
    var iconKey: IconKey
    var attributeName: String

    var value: Double
    var initialValue: Double

    private var grabFocus: Bool = false
    
    init(attribute: String, iconKey: IconKey) {
        self.attributeName = attribute
        self.iconKey = iconKey
        self.value = 0
        self.initialValue = 0
    }
    
    override func open(for entity: RuntimeEntity) -> Bool {
        guard let object = entity.designObject,
              let attribute = object.type.attribute(self.attributeName),
              let block: DiagramBlock = entity.component()
        else { return false }

        self.currentEntity = entity
        self.currentObjectID = object.objectID
        self.grabFocus = true
        self.document = document
        
        self.worldPosition = block.labelAnchorPosition
        
        let defaultValue = (try? attribute.defaultValue?.doubleValue()) ?? 0
        self.value = object[attributeName] ?? defaultValue
        self.initialValue = self.value
        
        return true
    }
    
    override func draw() -> Bool {
        guard let traitEnvironment else { return false }
        guard currentObjectID != nil,
              let canvas
        else { return false } // Cancelled
        let style = traitEnvironment.interfaceStyle

        let screenPos = canvas.worldToScreen(worldPosition)
        
        ImGui.SetNextWindowPos(screenPos, 0, ImVec2(0.5, 0))
        
        let flags: ImGuiWindowFlags =
                        ImGuiWindowFlags_NoTitleBar
                        | ImGuiWindowFlags_NoResize
                        | ImGuiWindowFlags_NoMove
                        | ImGuiWindowFlags_AlwaysAutoResize
        
        if !ImGui.IsPopupOpen(Self.PopupID) {
            ImGui.OpenPopup(Self.PopupID)
        }

        if ImGui.BeginPopup(Self.PopupID, flags) {
            defer {
                ImGui.EndPopup()
                grabFocus = false
            }

            ImGui.InvisibleButton("##icon", ImVec2(20.0, 20.0))
            ImGui.DrawIconInItem(iconKey)
            ImGui.SameLine()

            if grabFocus {
                ImGui.SetKeyboardFocusHere()
            }
            
            let inputFlags: ImGuiInputTextFlags =
                                ImGuiInputTextFlags_None
                                | ImGuiInputTextFlags_AutoSelectAll
            
            let valueChanged = ImGui.InputDouble("##value", &self.value,
                                                 /* step:*/ 0.0,
                                                 /* step_fast:*/ 0.0,
                                                 /* format:*/ "%.4f",
                                                 /* flags:*/ inputFlags)

            let escapePressed = ImGui.IsKeyPressed(ImGuiKey(ImGuiKey_Escape.rawValue), false)
            
            if escapePressed {
                cancel()
                ImGui.CloseCurrentPopup()
                return true
            }
            else if ImGui.IsItemDeactivated() {
                accept()
                ImGui.CloseCurrentPopup()
                return true
            }
        }

        return false
    }

    override func close() {
        self.currentEntity = nil
        self.currentObjectID = nil
        self.value = 0
    }

    func cancel() {
        // Nothing (for now)
    }

    func accept() {
        guard value != initialValue,
              let document,
              let currentObjectID
        else { return }
        
        let draft = document.beginDraft()
        guard draft.contains(currentObjectID) else {
            document.endDraft()
            return
        }
        
        let object = draft.mutate(currentObjectID)
        
        object[attributeName] = Variant(self.value)
        document.endDraft()
    }
}
