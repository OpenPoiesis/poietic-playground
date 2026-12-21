//
//  ModellingCommands.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 20/03/2026.
//

import PoieticCore
import PoieticFlows
import Foundation
import CIimgui

struct CreateChartCommand: Command {
    var name: String { "create_chart" }

    let ids: [ObjectID]
    let chartName: String?
    
    /// A chart command with series from numeric values of given objects.
    init(name: String? = nil, series: [ObjectID]) {
        self.ids = series
        self.chartName = name
    }
    
    func run(_ context: CommandContext) throws (CommandError) {
        let document = context.document
        let draft = document.beginDraft()
        let chart = draft.createNode(StockFlowDomain.Types.Chart)
        
        if let chartName {
            chart["name"] = Variant(chartName)
        }

        for objectID in ids {
            guard let target = draft[objectID],
                  target.type.hasTrait(StockFlowDomain.Traits.ComputedValue)
            else { continue }
            draft.createEdge(StockFlowDomain.Types.ChartSeries,
                             origin: chart.objectID,
                             target: objectID)
        }
        document.endDraft()
    }
}

struct ResetMidpointsCommand: Command {
    let ids: [ObjectID]
    var name: String { "reset_midpoints" }
    
    init(_ ids: [ObjectID]) {
        self.ids = ids
    }
    
    @MainActor
    func run(_ context: CommandContext) throws (CommandError) {
        let draft = context.document.beginDraft()
        for objectID in ids {
            guard let object = draft[objectID],
                  let midpoints: [Point] = object["midpoints"],
                  !midpoints.isEmpty
            else { continue }
            let mutable = draft.mutate(objectID)
            let empty: Variant = .array(VariantArray(type:.point))
            mutable.setAttribute(value: empty, forKey: "midpoints")
        }
        context.document.endDraft()
    }
}

