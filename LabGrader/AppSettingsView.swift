import LabGraderKit
import SwiftUI

enum AppSettingsKeys {
    static let backupsEnabled = "backupsEnabled"
    static let backupKeepCount = "backupKeepCount"
    static let colorsBySection = "colorsBySection"
}

/// The app's Settings window (Lab Grader ▸ Settings…).
struct AppSettingsView: View {
    @AppStorage(AppSettingsKeys.backupsEnabled) private var backupsEnabled = true
    @AppStorage(AppSettingsKeys.backupKeepCount) private var backupKeepCount = 20
    @AppStorage(AppSettingsKeys.colorsBySection) private var colorsBySection = true

    var body: some View {
        TabView {
            Tab("Grading", systemImage: "text.bubble") {
                Form {
                    Section {
                        Toggle("Color highlights by report section", isOn: $colorsBySection)
                    } footer: {
                        Text("Each report section's comments get their own highlight color, such as yellow for General and blue for Introduction. When this is off, every highlight is yellow.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .formStyle(.grouped)
            }

            Tab("Backups", systemImage: "clock.arrow.circlepath") {
                Form {
                    Section {
                        Toggle("Back up courses automatically", isOn: $backupsEnabled)
                        Stepper(value: $backupKeepCount, in: 5...100, step: 5) {
                            LabeledContent("Backups to keep for each course") {
                                Text("\(backupKeepCount)").monospacedDigit()
                            }
                        }
                        .disabled(!backupsEnabled)
                    } footer: {
                        Text("A backup is saved when a course opens and every 10 minutes while it's open, in a “\(BackupService.folderName)” folder next to the course file. Choose File ▸ Back Up Now to make one at any time.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .frame(width: 520, height: 280)
    }
}
