//
//  Workspace+Document.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 14/09/2026.
//

import PoieticCore
import PoieticFlows
import Foundation


/// Why opening a design file did not produce an editable document.
enum OpenDesignError: Error, CustomStringConvertible {
    /// The file could not be read or loaded as a design.
    case loadFailed(DesignStoreError)

    /// The design contains several composites and guessing which one to use was not successful.
    case ambiguousMainComposite

    var description: String {
        switch self {
        case .loadFailed(let error):
            "Loading the design failed: \(error)"

        case .ambiguousMainComposite:
            "No main composite is set in the document and it was not possible to determine which one to use. File needs to be repaired manually first."
        }
    }
}


/// An edit done to the document so that it could be opened by the application.
///
enum LoadRepair: Equatable, CustomStringConvertible {
    /// The design contained no composites at all; a new empty main composite was created.
    case createdMain(CompositeID)

    /// No main composite was designated and exactly one could be determined without guessing.
    case promotedToMain(CompositeID)

    /// History head did not select any version of the given composite; an initial history point
    /// was appended to make its latest version current.
    case seededCurrentVersion(CompositeID)

    var description: String {
        switch self {
        case .createdMain(let compositeID):
            "The design held no composites, so a new empty main composite (\(compositeID)) has been created."

        case .promotedToMain(let compositeID):
            "Composite \(compositeID) was chosen as the main composite."

        case .seededCurrentVersion(let compositeID):
            "An initial history point was added, making the latest version of composite \(compositeID) current."
        }
    }
}


extension Workspace {
    func newDesign() {
        let design = Design(metamodel: StockFlowDomain.StockFlowMetamodel)
        // Create a new empty plane, so we can undo first action (can't undo to no-plane)
        _createMainComposite(in: design)
        
        let document = Document(design: design, url: nil, notation: notation)
        self.replaceDocument(document)
    }

    // MARK: - Opening

    /// Open the design file at `url` and make it the current document.
    ///
    /// A loaded file is not always ready for editing. Two independent things may be missing:
    ///
    /// 1. Designation of a main composite (`Design/mainCompositeID`).
    /// 2. Selection of a current version by the history head.
    ///
    /// - Throws: `OpenDesignError` when loading fails or when the main composite cannot be
    ///   determined without guessing.
    func openDesign(url: URL) throws (OpenDesignError) {
        let store = DesignStore(url: url)

        let design: Design
        do {
            design = try store.load(metamodel: StockFlowDomain.StockFlowMetamodel)
        }
        catch {
            throw .loadFailed(error)
        }

        var repairs: [LoadRepair] = []

        if let mainID = design.mainCompositeID {
            if let repair = _ensureCurrentVersion(of: mainID, in: design) {
                repairs.append(repair)
            }
        }
        else if design.composites.isEmpty {
            // Nothing to choose from - create a new empty composite.
            let compositeID = _createMainComposite(in: design)
            repairs.append(.createdMain(compositeID))
        }
        else {
            // Several composites are present
            // Designate one by evidence or refuse the file.
            let mainID = try _designateMainComposite(in: design)
            repairs.append(.promotedToMain(mainID))

            if let repair = _ensureCurrentVersion(of: mainID, in: design) {
                repairs.append(repair)
            }
        }

        if !repairs.isEmpty {
            let message = repairs.map { $0.description }.joined(separator: " ")
            environment.report(title: "Design Repaired",
                               message: message,
                               style: .info)
        }

        let document = Document(design: design, url: url, notation: notation)
        self.replaceDocument(document)
    }

    // MARK: - Repairing loaded designs

    /// Make sure that the head history state contains a version of given composite.
    ///
    /// If the head history state does not include given composite, use the last
    /// version from the list of composite versions and create a new history point.
    ///
    /// - Returns: `nil` if head contains given composite, otherwise
    ///   `LoadRepair.seededCurrentVersion` when a version was selected and new history point was
    ///   appended.
    ///
    func _ensureCurrentVersion(of compositeID: CompositeID, in design: Design) -> LoadRepair? {
        if let head = design.history.head, head.contains(composite: compositeID) {
            return nil
        }

        guard let version = design.compositeVersions(of: compositeID).last else {
            // Loader should have rejected the design.
            preconditionFailure("Composite \(compositeID) has no versions")
        }

        var state = design.history.head?.state ?? [:]
        state[compositeID] = version.id
        design.appendHistory(state: state)

        return .seededCurrentVersion(compositeID)
    }

    /// Choose which composite becomes the main one when a loaded design does not specify it.
    ///
    /// Rules in order of preference:
    ///
    /// 1. Design contains exactly one composite. Promote it to main – there is no other choice.
    /// 2. The history head contains exactly one composite – that that composite, even if there
    ///    might be other composites in the design.
    /// 3. Otherwise refuse: we are not trying to guess. User should repair the file using a
    ///    command-line tool.
    ///
    /// - Returns: The ID of the composite that is now set as main.
    /// - Throws: `OpenDesignError.ambiguousMainComposite` when no rule applies.
    ///
    func _designateMainComposite(in design: Design) throws (OpenDesignError) -> CompositeID {
        // 1. A single composite is unambiguous by itself.
        if design.composites.count == 1, let only = design.composites.first {
            design.setMain(composite: only.compositeID)
            return only.compositeID
        }

        // 2. History hint: the composites selected at the history head, if any.
        let selected = design.history.state().keys
        if selected.count == 1, let onlyID = selected.first {
            design.setMain(composite: onlyID)
            return onlyID
        }

        // 3. Refuse rather than guess - see rule list above.
        // TODO: Add an option to select a composite, once they are not anonymous and we have sensible metadata to display to the user.
        throw .ambiguousMainComposite
    }


    /// Create an empty composite and set it as main.
    ///
    /// This method is intended for designs without any composites.
    ///
    /// - Returns: The ID of the created composite.
    @discardableResult
    func _createMainComposite(in design: Design) -> CompositeID {
        let trans = design.beginTransaction()
        let draft = trans.createComposite()
        // An empty composite cannot violate any constraint
        try! design.commit(trans)
        design.setMain(composite: draft.compositeID)
        return draft.compositeID
    }
}
