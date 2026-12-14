import LabGraderKit
import SwiftData
import SwiftUI

/// The rubric panel on the right. With a student selected, it's where their
/// report is scored; otherwise it shows the lab's rubric.
struct RubricInspector: View {
    var lab: Lab?
    var student: Student?
    var submission: Submission?
    /// 1 for the first round, 2 for the resubmission.
    var round = 1
    var editRubric: () -> Void
    var importRubrics: () -> Void
    @Environment(\.dataRevision) private var dataRevision

    var body: some View {
        let _ = dataRevision
        return Group {
            if let lab, !lab.rubricSections.isEmpty {
                if let student {
                    // The same list for every student, so switching students
                    // only updates the rows; it clears its own per-student state.
                    RubricScoringList(lab: lab, student: student, submission: submission, round: round,
                                      editRubric: editRubric)
                } else {
                    RubricOutline(lab: lab, editRubric: editRubric)
                }
            } else {
                ContentUnavailableView {
                    Label("No Rubric", systemImage: "checklist")
                } description: {
                    Text(lab == nil
                         ? "Choose a lab to see its rubric."
                         : "Import \(lab!.name)'s rubric from your rubric workbook, or make one here.")
                } actions: {
                    if lab != nil {
                        VStack(spacing: 8) {
                            Button("Import from Excel…", action: importRubrics)
                                .buttonStyle(.borderedProminent)
                            Button("Create Rubric", action: editRubric)
                        }
                        .controlSize(.large)
                        .fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The rubric without a student: what each item is worth.
struct RubricOutline: View {
    var lab: Lab
    var editRubric: () -> Void

    var body: some View {
        List {
            ForEach(lab.orderedRubricSections) { section in
                Section {
                    ForEach(section.orderedItems) { item in
                        RubricOutlineRow(item: item)
                    }
                } header: {
                    HStack {
                        Text(section.title)
                        Spacer()
                        Text("/\(Scoring.format(section.maxPoints))").monospacedDigit()
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            RubricHeader(title: lab.name, total: lab.maxPoints, studentName: nil, editRubric: editRubric)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Text("Choose a student to score their report.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.bar)
        }
    }
}

// MARK: - Scoring

/// One student's rubric, with the three level buttons on every item.
struct RubricScoringList: View {
    var lab: Lab
    var student: Student
    var submission: Submission?
    var round = 1
    var editRubric: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.courseHistory) private var history
    @Environment(\.dataRevision) private var dataRevision

    @State private var selection: PersistentIdentifier?
    /// The item whose Needs Improvement points are being typed, and what's
    /// typed so far.
    @State private var editingPoints: PersistentIdentifier?
    @State private var pointsText = ""
    @State private var pointsError: String?
    @FocusState private var pointsFieldFocused: Bool
    /// A request to go to the next item left to score, in one section or
    /// anywhere. Each click makes a new request, so clicking again moves on.
    @State private var jump: JumpRequest?

    struct JumpRequest: Equatable {
        var section: PersistentIdentifier?
        var id = UUID()
    }

    /// Scores change only this student's report for this lab, so Undo keeps
    /// just that.
    private var reportScope: CourseState.ReportScope { .init(student: student, lab: lab) }

    private var scoredItems: [RubricItem] {
        lab.orderedRubricSections.flatMap(\.orderedItems).filter { !$0.isHeading }
    }

    /// The scores on screen. A resubmission that isn't started yet shows
    /// the first round's scores, which it starts from on the first change.
    private var shown: Submission? {
        if let submission { return submission }
        return round > 1 ? student.submission(for: lab, round: 1) : nil
    }

    var body: some View {
        let _ = dataRevision
        // Read every score here, in the list's own body, so any change to a
        // score redraws the rows. Rows are built later, where SwiftUI
        // doesn't always notice a change to the records they read.
        let scores = currentScores()
        return ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(lab.orderedRubricSections) { section in
                    Section {
                        ForEach(section.orderedItems) { item in
                            row(for: item, score: scores[item.persistentModelID])
                                // A selected row would switch its text to white for
                                // the blue selection, which the row's own background
                                // below covers, leaving the item blank. Keep the
                                // normal text color instead.
                                .foregroundStyle(Color(nsColor: .labelColor))
                                .tag(item.persistentModelID)
                                .id(item.persistentModelID)
                                .listRowBackground(rowBackground(for: item, score: scores[item.persistentModelID],
                                                                 isSelected: selection == item.persistentModelID))
                                .listRowSeparatorTint(Color.primary.opacity(Self.itemLineOpacity))
                        }
                    } header: {
                        sectionHeader(section, scores: scores)
                            .id(section.persistentModelID)
                    }
                }
            }
            .onKeyPress(characters: ["1", "2", "3"]) { press in
                guard editingPoints == nil, let item = selectedItem, item.isScored else { return .ignored }
                let level: RubricLevel = switch press.characters {
                case "1": .unsatisfactory
                case "2": .needsImprovement
                default: .proficient
                }
                choose(level, for: item)
                if level != .needsImprovement || Scoring.automaticNeedsImprovementPoints(maxPoints: item.maxPoints) != nil {
                    selectNext(after: item, proxy: proxy)
                }
                return .handled
            }
            .onChange(of: jump) {
                guard let jump else { return }
                goToUnscored(in: jump.section, proxy: proxy)
            }
            .onKeyPress(.space) {
                guard let item = selectedItem, item.isCheckOnly else { return .ignored }
                setChecked(!(shown?.isChecked(item) ?? false), item)
                return .handled
            }
            // Start fresh for each student: no selection or half-typed points
            // carry over, and the rubric starts at the top.
            .onChange(of: student.persistentModelID) {
                selection = nil
                editingPoints = nil
                pointsText = ""
                pointsError = nil
                pointsFieldFocused = false
                if let first = lab.orderedRubricSections.first {
                    proxy.scrollTo(first.persistentModelID, anchor: .top)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ScoringHeader(lab: lab, student: student, submission: shown, isPreview: submission == nil && shown != nil,
                          isLate: submission?.isLate ?? false,
                          editRubric: editRubric,
                          setDone: setDone, setLate: setLate,
                          goToUnscored: { jump = JumpRequest(section: nil) })
        }
    }

    /// Scored items are gray and items still to score are white, so the
    /// ones left stand out. On a resubmission, a score copied from the first
    /// submission that's below the top score is light orange until it's
    /// set again, to show what to review. The selected item gets a light accent tint and
    /// edge, in place of the list's blue selection. Headings keep the
    /// list's own background.
    @ViewBuilder
    private func rowBackground(for item: RubricItem, score: ScoreValue?, isSelected: Bool) -> some View {
        if item.isHeading {
            Color.clear
        } else {
            let done = score != nil && (item.isCheckOnly || editingPoints != item.persistentModelID)
            ZStack {
                Color(nsColor: .textBackgroundColor)
                if done && score?.needsReview == true {
                    Self.reviewColor
                } else if done {
                    Color.primary.opacity(0.10)
                }
                if isSelected {
                    Color.accentColor.opacity(0.15)
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.5)
                }
            }
            .padding(.vertical, 1)
        }
    }

    /// How dark the line between rubric items is: a little darker than the
    /// list's own line.
    static let itemLineOpacity = 0.25

    /// The light orange behind resubmission scores to review.
    static let reviewColor = Color.orange.opacity(0.22)

    /// Each scored item's score, as plain values.
    private func currentScores() -> [PersistentIdentifier: ScoreValue] {
        var table: [PersistentIdentifier: ScoreValue] = [:]
        for score in shown?.scores ?? [] {
            guard let item = score.item else { continue }
            table[item.persistentModelID] = ScoreValue(level: score.level, points: score.points,
                                                       needsReview: shown?.needsReview(item) ?? false)
        }
        return table
    }

    private var selectedItem: RubricItem? {
        scoredItems.first { $0.persistentModelID == selection }
    }

    /// Selects the next item without a score after the selected one (or the
    /// first, going round to the top), in one section or the whole rubric,
    /// and scrolls to it.
    private func goToUnscored(in section: PersistentIdentifier?, proxy: ScrollViewProxy) {
        let items = section.flatMap { id in lab.orderedRubricSections.first { $0.persistentModelID == id } }
            .map { $0.orderedItems.filter { !$0.isHeading } } ?? scoredItems
        let left = items.filter { $0.isScored && shown?.score(for: $0) == nil }
        guard !left.isEmpty else { return }
        let start = selection.flatMap { id in items.firstIndex { $0.persistentModelID == id } } ?? -1
        let next = left.first { item in (items.firstIndex { $0 === item } ?? 0) > start } ?? left[0]
        editingPoints = nil
        pointsError = nil
        selection = next.persistentModelID
        withAnimation { proxy.scrollTo(next.persistentModelID, anchor: UnitPoint(x: 0.5, y: 0.25)) }
    }

    private func selectNext(after item: RubricItem, proxy: ScrollViewProxy) {
        guard let index = scoredItems.firstIndex(where: { $0.persistentModelID == item.persistentModelID }),
              index + 1 < scoredItems.count else { return }
        let next = scoredItems[index + 1].persistentModelID
        selection = next
        // A plain scrollTo moves only far enough to touch the item, which
        // left it cut off at the bottom edge. Bring it a quarter of the way
        // down instead, so it shows in full with the items after it. Wait
        // for the scored row to redraw first, as its height can change.
        Task { @MainActor in
            withAnimation { proxy.scrollTo(next, anchor: UnitPoint(x: 0.5, y: 0.25)) }
        }
    }

    @ViewBuilder
    private func row(for item: RubricItem, score: ScoreValue?) -> some View {
        if item.isHeading {
            Text(item.text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .selectionDisabled()
        } else if item.isCheckOnly {
            Toggle(isOn: Binding(get: { score != nil },
                                 set: { setChecked($0, item) })) {
                Text(item.text)
            }
            .toggleStyle(.checkbox)
            .help("A check only. It doesn't change the score.")
        } else {
            RubricScoreRow(item: item, score: score,
                           isEditingPoints: editingPoints == item.persistentModelID,
                           pointsText: $pointsText, pointsError: pointsError,
                           pointsFieldFocused: $pointsFieldFocused,
                           choose: { choose($0, for: item) },
                           submitPoints: { submitPoints(for: item) },
                           cancelPoints: cancelPoints)
        }
    }

    /// `scores` is passed so the header redraws when a score changes.
    private func sectionHeader(_ section: RubricSection, scores: [PersistentIdentifier: ScoreValue]) -> some View {
        let summary = shown?.summary(for: section)
        let unscored = summary?.unscoredCount ?? section.items.filter(\.isScored).count
        return HStack(spacing: 6) {
            Text(section.title)
            Spacer()
            if unscored > 0 {
                Button("\(unscored) left") { jump = JumpRequest(section: section.persistentModelID) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.orange)
                    .help("Go to the next item in this section that has no score yet")
            }
            Text("\(summary.map { Scoring.format($0.earned) } ?? "–")/\(Scoring.format(section.maxPoints))")
                .monospacedDigit()
            Menu {
                Button("Mark Unscored Items Proficient") { markProficient(section) }
                    .disabled(unscored == 0)
                Button("Mark Unscored Items Unsatisfactory") { markUnsatisfactory(section) }
                    .disabled(unscored == 0)
                Button("Clear Section's Scores") { clear(section) }
                    .disabled(summary == nil || (summary!.unscoredCount == section.items.filter(\.isScored).count
                                                 && !section.items.contains { shown?.isChecked($0) ?? false }))
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Score this whole section")
        }
    }

    // MARK: Changing scores

    /// The student's submission for this lab, made if there isn't one yet
    /// (a report can be scored before its PDF is added). Call inside an
    /// undo step.
    private func scoringSubmission() -> Submission {
        if let submission { return submission }
        // A new resubmission starts from the first round's scores.
        return student.makeSubmission(for: lab, round: round, context: context)
    }

    private func choose(_ level: RubricLevel, for item: RubricItem) {
        selection = item.persistentModelID
        pointsError = nil
        // On a 1-point item, Needs Improvement is 0.5: nothing to type.
        if level == .needsImprovement, let points = Scoring.automaticNeedsImprovementPoints(maxPoints: item.maxPoints) {
            editingPoints = nil
            history.perform("Score", scope: reportScope) {
                let submission = scoringSubmission()
                _ = try? submission.setScore(.needsImprovement, for: item, entered: points)
                submission.updateStatus()
            }
            return
        }
        if level == .needsImprovement {
            let current = shown?.score(for: item)
            pointsText = current?.level == .needsImprovement ? Scoring.format(current!.points) : ""
            editingPoints = item.persistentModelID
            pointsFieldFocused = true
            return
        }
        editingPoints = nil
        history.perform("Score", scope: reportScope) {
            let submission = scoringSubmission()
            _ = try? submission.setScore(level, for: item)
            submission.updateStatus()
        }
    }

    private func submitPoints(for item: RubricItem) {
        let typed = pointsText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let points = Double(typed) else {
            pointsError = ScoringError.needsImprovementRequiresPoints.localizedDescription
            return
        }
        do {
            _ = try Scoring.points(for: .needsImprovement, maxPoints: item.maxPoints, entered: points)
        } catch {
            pointsError = error.localizedDescription
            return
        }
        history.perform("Score", scope: reportScope) {
            let submission = scoringSubmission()
            _ = try? submission.setScore(.needsImprovement, for: item, entered: points)
            submission.updateStatus()
        }
        editingPoints = nil
        pointsError = nil
    }

    private func cancelPoints() {
        editingPoints = nil
        pointsError = nil
    }

    private func setChecked(_ checked: Bool, _ item: RubricItem) {
        history.perform(checked ? "Check" : "Uncheck", scope: reportScope) {
            scoringSubmission().setChecked(checked, for: item)
        }
    }

    private func markProficient(_ section: RubricSection) {
        history.perform("Mark Section Proficient", scope: reportScope) {
            scoringSubmission().scoreUnscoredProficient(in: section)
        }
    }

    private func markUnsatisfactory(_ section: RubricSection) {
        history.perform("Mark Section Unsatisfactory", scope: reportScope) {
            scoringSubmission().scoreUnscored(.unsatisfactory, in: section)
        }
    }

    private func clear(_ section: RubricSection) {
        guard shown != nil else { return }
        history.perform("Clear Scores", scope: reportScope) { scoringSubmission().clearScores(in: section) }
    }

    private func setLate(_ late: Bool) {
        history.perform(late ? "Mark as Late" : "Mark as Not Late", scope: reportScope) {
            scoringSubmission().isLate = late
        }
    }

    private func setDone(_ done: Bool) {
        guard shown != nil else { return }
        history.perform(done ? "Mark as Done" : "Mark as Not Done", scope: reportScope) { scoringSubmission().setDone(done) }
    }
}

/// One item's score, copied out of the record. Rows take this rather than
/// the record itself: a record changed in place looks the same to SwiftUI,
/// so the row wouldn't redraw.
struct ScoreValue: Equatable {
    var level: RubricLevel?
    var points: Double
    /// Copied from the first submission and below the top score.
    var needsReview = false
}

/// One scored item: its text, the points it got, and the level buttons.
struct RubricScoreRow: View {
    var item: RubricItem
    var score: ScoreValue?
    var isEditingPoints: Bool
    @Binding var pointsText: String
    var pointsError: String?
    var pointsFieldFocused: FocusState<Bool>.Binding
    var choose: (RubricLevel) -> Void
    var submitPoints: () -> Void
    var cancelPoints: () -> Void

    private var shownLevel: RubricLevel? { isEditingPoints ? .needsImprovement : score?.level }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.text)
                Spacer(minLength: 8)
                Text("\(score.map { Scoring.format($0.points) } ?? "–")/\(Scoring.format(item.maxPoints))")
                    .monospacedDigit()
                    .foregroundStyle(score == nil ? .secondary : .primary)
                    .fontWeight(score == nil ? .regular : .semibold)
            }
            HStack(spacing: 4) {
                levelButton(.unsatisfactory, ["Unsatisfactory", "Unsatisf.", "U"], key: "1")
                levelButton(.needsImprovement, ["Needs Improvement", "Needs Impr.", "NI"], key: "2")
                levelButton(.proficient, ["Proficient", "Prof."], key: "3")
            }
            .controlSize(.small)
            if isEditingPoints {
                HStack(spacing: 6) {
                    Text("Points:")
                    TextField("Points", text: $pointsText, prompt: Text("0.5–\(Scoring.format(item.maxPoints - 0.5))"))
                        .labelsHidden()
                        .frame(width: 64)
                        .focused(pointsFieldFocused)
                        .onSubmit(submitPoints)
                    Text("of \(Scoring.format(item.maxPoints))")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    // Escape reaches a key equivalent before the text
                    // field, so this is what makes Escape cancel.
                    Button("Cancel", action: cancelPoints)
                        .keyboardShortcut(.cancelAction)
                        .controlSize(.small)
                    Button("OK", action: submitPoints)
                        .controlSize(.small)
                }
                .font(.callout)
                if let pointsError {
                    // On a light background, so it stays readable on a
                    // selected (blue) row.
                    Text(pointsError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.background, in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }
        .padding(.vertical, 3)
    }

    /// `titles` runs from longest to shortest; the longest that fits is shown.
    private func levelButton(_ level: RubricLevel, _ titles: [String], key: String) -> some View {
        let selected = shownLevel == level
        return Button {
            choose(level)
        } label: {
            ViewThatFits(in: .horizontal) {
                ForEach(titles, id: \.self) { Text($0).lineLimit(1).fixedSize() }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(selected ? tint(level) : nil)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 5).fill(tint(level).opacity(0.25))
            }
        }
        .fontWeight(selected ? .semibold : .regular)
        .help(help(level) + " (press \(key))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tint(_ level: RubricLevel) -> Color {
        switch level {
        case .unsatisfactory: .red
        case .needsImprovement: .orange
        case .proficient: .green
        }
    }

    private func help(_ level: RubricLevel) -> String {
        switch level {
        case .unsatisfactory: "Unsatisfactory: 0 points"
        case .needsImprovement:
            if let points = Scoring.automaticNeedsImprovementPoints(maxPoints: item.maxPoints) {
                "Needs Improvement: \(Scoring.format(points)) points"
            } else {
                "Needs Improvement: type the points"
            }
        case .proficient: "Proficient: all \(Scoring.format(item.maxPoints)) points"
        }
    }
}

/// The top of the scoring panel: the student, their total, what's left,
/// and Mark as Done.
struct ScoringHeader: View {
    var lab: Lab
    var student: Student
    var submission: Submission?
    /// The first round's scores, shown for a resubmission not started yet.
    var isPreview = false
    /// Whether this round's report is marked late.
    var isLate = false
    var editRubric: () -> Void
    var setDone: (Bool) -> Void
    var setLate: (Bool) -> Void
    /// Goes to the next item left to score.
    var goToUnscored: () -> Void = {}
    @Environment(\.dataRevision) private var dataRevision

    var body: some View {
        let _ = dataRevision
        let summary = submission?.summary
        let unscored = summary?.unscoredCount ?? lab.rubricSections.flatMap(\.items).filter(\.isScored).count
        let isDone = !isPreview && submission?.status == .done
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(student.fullName.isEmpty ? "Unnamed Student" : student.fullName)
                        .font(.headline)
                    Text(lab.name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let earned = summary?.earned ?? 0
                let total = isLate ? max(0, earned - Scoring.latePenalty) : earned
                Text("\(Scoring.format(total))/\(Scoring.format(lab.maxPoints))")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isLate ? .red : .primary)
                    .help(isLate ? "Rubric \(Scoring.format(earned)), less \(Scoring.format(Scoring.latePenalty)) for being late" : "")
                Button("Edit Rubric", systemImage: "pencil", action: editRubric)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Edit this rubric (⌥⌘E)")
            }
            HStack {
                Toggle("Late (−\(Scoring.format(Scoring.latePenalty)) points)",
                       isOn: Binding(get: { isLate }, set: setLate))
                    .toggleStyle(.checkbox)
                    .help("Takes \(Scoring.format(Scoring.latePenalty)) points off this report's total. The rubric scores as normal.")
                if isLate {
                    Text("Rubric \(Scoring.format(summary?.earned ?? 0)) − \(Scoring.format(Scoring.latePenalty))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
            }
            .font(.callout)
            HStack {
                if isPreview {
                    Text("Starts from the first round's scores")
                        .foregroundStyle(.secondary)
                } else if isDone {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if unscored > 0 {
                    Button(unscored == 1 ? "1 item left to score" : "\(unscored) items left to score", action: goToUnscored)
                        .buttonStyle(.plain)
                        .foregroundStyle(.orange)
                        .help("Go to the next item that has no score yet")
                } else {
                    Text("Every item is scored")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(isDone ? "Mark as Not Done" : "Mark as Done") { setDone(!isDone) }
                    .disabled(!isDone && !(submission?.canMarkDone ?? false))
                    .help(isDone ? "Reopen this report for grading"
                          : "Mark this report finished (every item must be scored first)")
            }
            .font(.callout)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct RubricHeader: View {
    var title: String
    var total: Double
    var studentName: String?
    var editRubric: () -> Void
    @Environment(\.dataRevision) private var dataRevision

    var body: some View {
        let _ = dataRevision
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Text("\(Scoring.format(total)) pts")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Edit Rubric", systemImage: "pencil", action: editRubric)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Edit this rubric (⌥⌘E)")
            }
            if let studentName {
                Text(studentName).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct RubricOutlineRow: View {
    var item: RubricItem
    @Environment(\.dataRevision) private var dataRevision

    var body: some View {
        let _ = dataRevision
        if item.isHeading {
            Text(item.text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(item.text)
                Spacer()
                Text(item.isCheckOnly ? "check" : Scoring.format(item.maxPoints))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}
