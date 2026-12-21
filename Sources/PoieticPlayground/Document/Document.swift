//
//  Document.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 05/02/2026.
//

import PoieticCore
import Foundation
import Diagramming

// Design + world, url, trans, selection, observes, change state
/// Represents and controls the design document.
///
/// Responsibilities:
/// - Owns Design – the user created content, the model (Design)
/// - Owns World – derived and simulation data
/// - Manages file I/O
/// - Manages transactions, command queue
/// - Selection state
/// - Observer/event system
///
class Document {
    static let FileExtension = "poietic"
    
    /// - SeeAlso: ``Application/connectObservers(_:)``.
    enum Event {
        /// Triggered when world plane has been changed, usually after a transaction or
        /// on undo/redo action.
        ///
        /// Handled by:
        /// - inspector
        /// - canvas
        /// - control bar
        /// - player
        /// - dashboard
        case designPlaneChanged
        
        /// Triggered:
        /// - when selection is changed, through ``Document/changeSelection(_:)
        /// - on plane change
        /// Handled by:
        /// - ``InspectorPanel``
        case selectionChanged

        /// Triggered:
        /// - by selection tool on selection move or handle move
        /// Handled by:
        /// - Canvas
        case previewStarted
        case previewChanged
        /// Triggered:
        /// - when selection move is concluded or cancelled
        /// Handled by:
        /// - Canvas
        case previewEnded

        case simulationFinished
        case simulationFailed

//        case simulationPlayerStarted
        case simulationPlayerStep
//        case simulationPlayerStopped
        case notationChanged
    }

    typealias EventObserver = ((Document) -> Void)

    var observers: [Event:[EventObserver]]
    var commandQueue: [CommandInvocation]
    
    let design: Design
    var designURL: URL? = nil

    // TODO: Use design hash
    var hadTransactionSinceSave: Bool = false
    // NOTE: Unlike typical applications, here the undo/redo is part of the design (and it is persisted),
    //       Undo/redo is not application session-only, so undo/redo IS a timeline change.
    var hasUnsavedChanges: Bool {
        // FIXME: [IMPORTANT] Implement this with design hash
        hadTransactionSinceSave
    }
    
    var transaction: Transaction?
    var draft: CompositeDraft?
    var transactionErrors: [CompositeValidationError]
    
    var hasTransaction: Bool { draft != nil }

    let world: World
    
    /// Flag whether we need to update the world plane on next call to update.
    var needsWorldPlaneUpdate: Bool = false

    /// Flag whether diagram objects need to be re-derived on the next `update(_:)`,
    /// for example after a notation change.
    var needsDiagramObjectsUpdate: Bool = false
    
    var selection: Selection
    var selectionOverview: SelectionOverview
    
    
    // Known entities
    var mainDiagram: RuntimeEntity? = nil
    
    /// Flag whether ``InteractivePreviewSchedule`` is run at the end of the update.
    /// The flag is reset each application plane.
    internal private(set) var requiresInteractivePreviewUpdate: Bool
    /// Interactive preview in progress.
    var isPreviewing: Bool
    
    // MARK: - Static
    
//    static func fileURL(fromPath path: String) -> URL {
//        let url = URL(fileURLWithPath: path)
//        return Self.normalisePathExtension(url)
//    }
    
    /// Append document path extension if needed.
    static func normalizePathExtension(_ url: URL,
                                       extension pathExtension: String = Document.FileExtension) -> URL {
        let result: URL
        if url.pathExtension.isEmpty || url.pathExtension != pathExtension {
            result = url.appendingPathExtension(pathExtension)
        }
        else {
            result = url
        }
        return result
    }
    
    
    // MARK: - Initialisation
    
    init(design: Design, url: URL? = nil, notation: Notation? = nil) {
        self.observers = [:]
        
        self.design = design
        self.designURL = url
        self.world = World(design: design)

        self.draft = nil
        self.transaction = nil
        self.transactionErrors = []

        self.selection = Selection()
        self.selectionOverview = SelectionOverview()
        self.commandQueue = []

        // Flags
        self.requiresInteractivePreviewUpdate = false
        self.isPreviewing = false
        
        // TODO: Validate necessity of this (moved here during refactoring)
        self.needsWorldPlaneUpdate = true
        
        
        setupWorld(notation: notation)
    }
  
    // MARK: - Observers

    func removeAllObservers() {
        observers.removeAll()
    }
    func addObserver(_ observer: @escaping EventObserver, on event: Event) {
        observers[event, default: []].append(observer)
    }
    
    func trigger(_ event: Event) {
        guard let receivers = self.observers[event] else { return }
        for receiver in receivers {
            receiver(self)
        }
    }
    
    // MARK: - Commands
    func enqueue(_ command: Command, canvas: DiagramCanvas? = nil) {
        let item = CommandInvocation(command: command, canvas: canvas)
        self.commandQueue.append(item)
    }
    
    // MARK: - Selection

    func changeSelection(_ change: SelectionChange) {
        selection.apply(change)
        
        updateSelectionOverview()
        trigger(.selectionChanged)
    }
    /// Called on:
    /// - selection changed with ``changeSelection(_:)``
    /// - plane changed with ``Application/accept(_:)``
    func updateSelectionOverview() {
        if self.selection.isEmpty {
            self.selectionOverview.clear()
        }
        if let composite = world.version {
            self.selectionOverview.update(selection, composite: composite)
        }
        else {
            self.selectionOverview.clear()
        }

        syncSelection()
    }
    func syncSelection() {
        for entity: RuntimeEntity in world.query(IsSelected.self) {
            guard let id = entity.objectID, !selection.contains(id) else { continue }
            entity.removeComponent(IsSelected.self)
        }
        for id in selection {
            guard let entity = world.entity(id), !entity.contains(IsSelected.self) else { continue }
            entity.setComponent(IsSelected())
        }
        world.setSingleton(selection)
    }

    // MARK: - Notation
    /// Set the notation on next document update and re-create diagram objects.
    ///
    /// - SeeAlso: `DiagramSchedule`
    ///
    func setNotation(_ notation: Notation) {
        self.needsDiagramObjectsUpdate = true
        self.world.setSingleton(notation)
    }

    // MARK: - Interactive Preview

    func beginInteractivePreview() {
        self.isPreviewing = true
        self.trigger(.previewStarted)
        self.requiresInteractivePreviewUpdate = true
    }
    
    func queueInteractivePreviewUpdate() {
        self.requiresInteractivePreviewUpdate = true
    }
    func resetInteractivePreviewUpdate() {
        self.requiresInteractivePreviewUpdate = false
    }
    
    func endInteractivePreview() {
        self.isPreviewing = false
        
        world.removeComponentForAll(PreviewPosition.self)
        world.removeComponentForAll(PreviewMidpoints.self)
        self.trigger(.previewEnded)
    }
}
