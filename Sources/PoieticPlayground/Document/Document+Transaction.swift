//
//  Document+Transaction.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 05/03/2026.
//

import PoieticCore

extension Document {
    /// Opens a transaction and derives an editable draft from the current version.
    ///
    /// - SeeAlso: ``endDraft()``, ``discardDraft()``
    ///
    /// - Precondition: no other transaction is open — one action at a time.
    func beginDraft() -> CompositeDraft {
        precondition(self.transaction == nil)
        precondition(self.draft == nil)

        guard let original = design.currentVersion else {
            preconditionFailure("World has no assigned composite")
        }

        let transaction = design.beginTransaction()
        let draft = transaction.create(deriving: original.id)
        
        self.transaction = transaction
        self.draft = draft
        return draft
    }

    /// Closes the editing action. Commits when the draft has changes, closes silently
    /// when nothing changed, and collects the error when validation fails.
    /// Never throws; never leaves a transaction open. Does nothing if no draft is open.
    ///
    /// - SeeAlso: ``beginDraft()``, ``discardDraft()``
    ///
    func endDraft() {
        guard let draft else { return }
        
        let transaction = draft.transaction
        defer {
            if design.transactionPending {
                design.abortTransaction(transaction)
            }
            self.draft = nil
            self.transaction = nil
        }
        
        guard draft.hasChanges else { return }
        
        do {
            try design.commit(draft.transaction, appendHistory: true)
            self.needsWorldPlaneUpdate = true
            self.hadTransactionSinceSave = true
        }
        catch {
            guard let validationError = error.validation[draft.id] else {
                fatalError("Transaction has no draft from the document")
            }
            self.transactionErrors.append(validationError)
        }
    }
    
    func consumeTransactionErrors() -> [CompositeValidationError] {
        let errors = self.transactionErrors
        self.transactionErrors.removeAll()
        return errors
    }

    /// Abandons an action whose content must not be committed (failure mid-action).
    ///
    /// Commands call this when they fail to successfully complete the transaction.
    ///
    /// - SeeAlso: ``beginDraft()``, ``endDraft()``
    ///
    func discardDraft() {
        guard let draft else { return }
        design.abortTransaction(draft.transaction)
        self.transaction = nil
        self.draft = nil

    }
}
