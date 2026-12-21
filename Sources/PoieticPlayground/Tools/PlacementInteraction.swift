//
//  PlacementInteraction.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 21/09/2026.
//

import PoieticCore
import Diagramming

class PlacementInteraction: ToolInteraction {
    let context: ToolContext
    var document: Document { context.document }
    var canvas: DiagramCanvas { context.canvas }

    var world: World { document.world }

    let selectedType: String?
    var blockIntent: RuntimeEntity? = nil
    
    init(context: ToolContext, selectedType: String?) {
        self.context = context
        self.selectedType = selectedType
    }
    
    func begin() {
        document.changeSelection(.removeAll)
    }

    func end () {
        removeBlockIntent()
        document.endInteractivePreview()
    }

    func createBlockIntent(position: Vector2D, typeName: String) {
        guard let presentation = canvas.presentation,
              let notation: Notation = world.singleton(),
              let type = document.design.metamodel.objectType(name: typeName)
        else { return }

        let localPosition = canvas.worldToPresentation(position)
                                                                                                                                                                                                                
        removeBlockIntent()
                                                                                                                                                                                                                
        let blockNode = world.spawn(
            BlockIntent(type: type),
            PresentationNode(),
            BlockNode(),
            LocalPosition(position: localPosition),
            NodeStyle(class: .block, modifiers: .preview),
            DirtyContent.geometry,
            Visibility.visible,
        )
        blockNode.relate(ChildOf(), to: presentation)
        blockNode.relate(MemberOf(), to: presentation)

        let pictogram = notation.pictogram(type.name)

        let pictogramNode = world.spawn(
            PresentationNode(),
            PictogramNode(pictogram: pictogram),
            LocalPosition(position: .zero),
            Visibility.visible,
        )
        pictogramNode.relate(ChildOf(), to: blockNode)
        blockNode.relate(PresentationNode.Pictogram(), to: pictogramNode)

        self.blockIntent = blockNode
    }

    func removeBlockIntent() {
        guard let blockIntent else { return }
        world.despawn(blockIntent)
        self.blockIntent = nil
    }
    
    @discardableResult
    func ensureBlockIntent(at screenPosition: Vector2D) -> Bool {
        guard blockIntent == nil else { return true }
        guard let typeName = selectedType else { return false }
        let worldPos: Vector2D = canvas.screenToWorld(screenPosition)
        createBlockIntent(position: worldPos, typeName: typeName)
        guard blockIntent != nil else { return false }
        document.beginInteractivePreview()
        return true
    }
    
    func handleEvent(_ event: ToolEvent) -> EventDisposition {
        switch event.type {
        case .hoverStart: return self.hoverStart(event)
        case .pointerMove: return self.pointerMove(event)
        case .hoverEnd: return self.hoverEnd(event)
        case .pointerUp: return self.pointerUp(event)
        default: return .ignored
        }
    }
    func hoverStart(_ event: ToolEvent) -> EventDisposition {
        removeBlockIntent()
        ensureBlockIntent(at: event.screenPos)
        document.queueInteractivePreviewUpdate()
        return .ignored
    }
    
    func pointerMove(_ event: ToolEvent) -> EventDisposition {
        guard ensureBlockIntent(at: event.screenPos),
              let blockIntent
        else { return .ignored }
        
        let worldPos: Vector2D = canvas.screenToWorld(event.screenPos)
        let canvasPos: Vector2D = canvas.worldToPresentation(worldPos)

        blockIntent.setComponent(LocalPosition(position: canvasPos))
        blockIntent.setComponent(DirtyContent.geometry)
        
        document.queueInteractivePreviewUpdate()
        return .ignored
    }
    
    func hoverEnd(_ event: ToolEvent) -> EventDisposition {
        removeBlockIntent()
        document.queueInteractivePreviewUpdate()
        return .ignored
    }
    
    func pointerUp(_ event: ToolEvent)  -> EventDisposition {
        let worldPos: Vector2D = canvas.screenToWorld(event.screenPos)

        guard let blockIntent,
              let intent: BlockIntent = blockIntent.component()
        else { return .ignored }

        if let objectID = placeObject(type: intent.type, at: worldPos) {
            document.changeSelection(.replaceAllWithOne(objectID))
            context.switchTool(.selection)
        }
        document.queueInteractivePreviewUpdate()
        document.endInteractivePreview()
        return .handled
    }
    
    func placeObject(type: ObjectType, at position: Vector2D) -> ObjectID? {
        let draft = document.beginDraft()
        
        let count = draft.filter(type: type).count
        // TODO: Have a better auto-naming mechanism. Right now the new name might collide, which is somewhat fine - users will get node error (indicated), but easy to spot and fix.
        let name = type.name.toSnakeCase() + String(count)

        let node = draft.createNode(type)
        node.position = position
        node["name"] = Variant(name)
        
        document.endDraft()
        
        return node.objectID
    }

    
}
