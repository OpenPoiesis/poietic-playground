//
//  Document+World.swift
//  PoieticPlayground
//
//  Created by Stefan Urbanek on 05/03/2026.
//

import PoieticCore
import Diagramming
import PoieticFlows

/// Systems run on every document update
///
enum DocumentUpdateSchedule: ScheduleLabel { }
enum DocumentCleanupSchedule: ScheduleLabel { }

/// System run when diagram properties changed, such as notation.
enum DiagramSchedule: ScheduleLabel { }

/// Schedule run on simulation player set.
///
/// - SeeAlso: ``ResultPlayer``
///
enum PlayerStepSchedule: ScheduleLabel { }

/// Systems run during interactive editing such as selection movement or handle dragging.
///
enum InteractivePreviewSchedule: ScheduleLabel { }

// Action-specific schedules
enum ParameterResolutionSchedule: ScheduleLabel { }

extension Document {
    static func setupSchedules(_ world: World) {
        let schedules: [Schedule] = [
            Schedule(
                label: DocumentUpdateSchedule.self,
                systems: [
                        PresentationUpdateSystem.self,
                        HitRegionSystem.self,
                    ],
                order: [
                    (PresentationUpdateSystem.self, before: HitRegionSystem.self),
                ]
            ),
            Schedule(
                label: DocumentCleanupSchedule.self,
                systems: [
                        DocumentCleanupSystem.self,
                ]
            ),
            Schedule(
                label: PlaneChangeSchedule.self,
                systems:
                    PoieticFlows.SimulationPlanningSystems
                    + [
                        ChartResolutionSystem.self,
                        TraitsToDiagramObjectsSystem.self,
                        VisualMetadataSystem.self,
                    ]
            ),
            Schedule(
                label: DiagramSchedule.self,
                systems:
                    PoieticFlows.SimulationPlanningSystems
                    + [
                        TraitsToDiagramObjectsSystem.self,
//                        VisualMetadataSystem.self,
                    ]
            ),
            Schedule(
                label: InteractivePreviewSchedule.self,
                systems: [ ]
            ),
            Schedule(
                label: SimulationSchedule.self,
                systems: [
                    StockFlowSimulationSystem.self,
                    TimeSeriesProcessingSystem.self,
                    SimulationSamplingSystem.self,
                ],
                order: [
                    (TimeSeriesProcessingSystem.self, before: SimulationSamplingSystem.self),
                ]
            ),
            Schedule(
                label: PlayerStepSchedule.self,
                systems: [
                    SimulationSamplingSystem.self,
                ]
            )
        ]
        for schedule in schedules {
            world.addSchedule(schedule)
        }

    }

    /// Set world singletons when the world changes.
    func setupWorld(notation: Notation? = nil) {
        Self.setupSchedules(world)
        
        if let notation {
            world.setSingleton(notation)
        }
        else {
            world.setSingleton(Notation.DefaultNotation)
        }
    }
    
    /// Update the world by running system schedules.
    ///
    /// When design plane changes:
    ///
    /// 1. Run plane change schedule
    /// 2. Update selection overview – ``SelectionOverview`` stats in ``selectionOverview``.
    /// 3. Run simulation schedule
    /// 4. If required, run interactive preview schedule
    ///
    func update(_ timeDelta: Double) throws (InternalSystemError) {
        if needsWorldPlaneUpdate || design.currentVersion !== world.version {
            try changeWorldPlaneAndSimulate()
        }
        else if needsDiagramObjectsUpdate {
            try world.run(schedule: DiagramSchedule.self)
            needsDiagramObjectsUpdate = false
            trigger(.notationChanged)
        }

        try world.run(schedule: DocumentUpdateSchedule.self)
        
        if requiresInteractivePreviewUpdate {
            try world.run(schedule: InteractivePreviewSchedule.self)
            resetInteractivePreviewUpdate()
            trigger(.previewChanged)
        }
    }

    func changeWorldPlaneAndSimulate() throws (InternalSystemError) {
        if let version = design.currentVersion {
            world.setVersion(version)
        }
        else {
            world.removeVersion()
        }
        try world.run(schedule: PlaneChangeSchedule.self)
        createOrUpdateMainDiagram()
        updateSelectionOverview()
        trigger(.designPlaneChanged)
        trigger(.selectionChanged)
        
        try world.run(schedule: SimulationSchedule.self)
        
        if world.hasSingleton(SimulationResult.self) {
            trigger(.simulationFinished)
        }
        else {
            trigger(.simulationFailed)
        }
        
        needsWorldPlaneUpdate = false
    }
    func createOrUpdateMainDiagram() {
        let diagram = PresentationBuilder.createDiagramFromAll(world: world, diagram: mainDiagram)
        self.mainDiagram = diagram
    }
    
    func updatePlayerStep(step: Int, time: Double) throws (InternalSystemError) {
        world.setSingleton(SimulationReplayTime(step: step, time: time))
        try world.run(schedule: PlayerStepSchedule.self)
        trigger(.simulationPlayerStep)
    }
}
