import LabGraderKit
import SwiftData
import SwiftUI

@main
struct LabGraderApp: App {
    init() {
        SpellChecking.allowForThisApp()
    }

    var body: some Scene {
        // Each course is its own document (a `.labgrader` package) that can
        // live anywhere, such as on the AI Files drive. macOS handles
        // autosave, Open Recent, and version history.
        DocumentGroup(editing: .labGraderCourse, migrationPlan: LabGraderMigrationPlan.self) {
            CourseWindow()
        } prepareDocument: { context in
            CourseFactory.makeNewCourse(in: context)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { LabGraderCommands() }

        Settings {
            AppSettingsView()
        }
    }
}
