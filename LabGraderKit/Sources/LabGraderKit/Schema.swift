import Foundation
import SwiftData
import UniformTypeIdentifiers

/// Version 1 of the course document's data layout. When the layout changes,
/// add a version 2 and a migration stage so older course files still open.
public enum LabGraderSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        [
            Course.self, Lab.self, RubricSection.self, RubricItem.self,
            CommentSection.self, BankComment.self,
            Student.self, Submission.self, ItemScore.self, Annotation.self, SubmissionFile.self,
        ]
    }
}

public enum LabGraderMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [LabGraderSchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

extension UTType {
    /// A Lab Grader course document (a package ending in `.labgrader`).
    public static let labGraderCourse = UTType(exportedAs: "app.labgrader.course", conformingTo: .package)
}

public enum CourseStore {
    /// Opens (or creates) a course store at a file location. The app itself
    /// lets the document system do this; tests and tools use this.
    public static func container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: LabGraderSchemaV1.self)
        let config = ModelConfiguration(schema: schema, url: url)
        return try ModelContainer(for: schema, migrationPlan: LabGraderMigrationPlan.self,
                                  configurations: config)
    }

    /// A store that lives only in memory, for previews and tests.
    public static func inMemoryContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: LabGraderSchemaV1.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, migrationPlan: LabGraderMigrationPlan.self,
                                  configurations: config)
    }
}
