//
//  Document+Transaction.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 05/03/2026.
//

import PoieticCore

extension Document {
    /// Creates a new transaction or reuses the existing one.
    ///
    /// The transaction is automatically accepted at the end of the update cycle.
    ///
    /// Transaction is non-cancellable. Canvas Tools must create a transaction only when their operation
    /// is concluded successfully.
    ///
    /// - ToDo:  Known issue: If there are multiple commands using the transaction, any of them can
    ///   discard and others in the queue will get a new one. At this stage of development it is
    ///   unlikely to happen, but it is important to acknowledge it.
    ///
    func createOrReuseDraft() -> CompositeDraft {
        if let draft {
            return draft
        }
        guard let original = world.version else {
            preconditionFailure("World has no assigned composite")
        }

        let transaction = design.beginTransaction()
        let draft = transaction.create(deriving: original.id)
        
        self.transaction = transaction
        self.draft = draft
        return draft
    }
    
    /// Commands call this when they fail to successfully complete the transaction.
    ///
    /// See note about discarding in ``createOrReuseTransaction()``
    ///
    func discardDraft() {
        guard let draft else { return }
        design.abortTransaction(draft.transaction)
        self.transaction = nil
        self.draft = nil
    }
    
    /// Accept transaction
    func commitDraft() throws (CompositeValidationError) {
        guard let draft else { return }
        defer {
            if design.transactionPending {
                design.abortTransaction(draft.transaction)
            }
            self.draft = nil
            self.transaction = nil
        }
        
        guard draft.hasChanges else { return }
        do {
            try design.commit(draft.transaction, appendHistory: true)
        }
        catch {
            guard let validationError = error.validation[draft.id] else {
                fatalError("Transaction has no draft from the document")
            }
            throw validationError
        }

        self.needsWorldPlaneUpdate = true
        self.hadTransactionSinceSave = true
    }
}
