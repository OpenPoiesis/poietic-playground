//
//  Dashboard.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 14/03/2026.
//

import CIimgui
import PoieticCore
import PoieticFlows

/// Makeshift dashboard.
@MainActor
class Dashboard: Panel, WorkspaceBound {
    var document: Document?
    static let ChartSize = ImVec2(100, 80)
    var isVisible: Bool = true
    var chartViews: [ChartView] = []
    
    func bind(workspace: any WorkspaceServices, document: Document) {
        chartViews.removeAll()
        self.document = document
    }
    func unbindWorkspace() {
        self.document = nil
        self.chartViews.removeAll()
    }
    
    func onDesignPlaneChanged(_ document: Document) {
        // TODO: Reload all charts
        let world = document.world
        guard let composite = document.world.version else {
            return
        }
        
        chartViews.removeAll()
        for chart in composite.filter(type: StockFlowDomain.Types.Chart) {
            guard let entity = world.entity(chart.objectID) else { continue }
            let view = ChartView(chart: entity)
            chartViews.append(view)
        }
    }
    
    func draw() {
        guard isVisible else { return }
        
        ImGui.Begin("Dashboard", &isVisible,
                                        ImGuiWindowFlags_NoResize
                                        | ImGuiWindowFlags_AlwaysAutoResize)

        if chartViews.isEmpty {
            // TODO: Have a nicer indicator/default size
            ImGui.TextUnformatted("(empty)")
        }
        for (index, view) in chartViews.enumerated() {
            ImGui.PushID(Int32(index))
            ImGui.BeginGroup()
            view.draw()
            let entity = view.chartEntity
            let name = entity?.designObject?.name ?? "(unnamed)"
            ImGui.TextUnformatted(name)
            ImGui.EndGroup()
            ImGui.PopID()
        }
        // TODO: Context menu: delete, select targets, inspect
        
        let canCreate = !(document?.selection.isEmpty ?? true)
        if canCreate {
            ImGui.BeginGroup()
            if ImGui.Button("Add", ImVec2()),
               let document
            {
                // TODO: Add chart
                let createChart = CreateChartCommand(
                    name: nil,
                    series: Array(document.selection.ids)
                )
                document.enqueue(createChart)
            }
            ImGui.EndGroup()
        }
        
        ImGui.End()
    }
    func update(_ timeDelta: Double) {
        // Nothing
    }
    
}
