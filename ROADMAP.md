# Lab Report Grader: Roadmap

*Drafted 2026-12-02. Nothing is built yet. Each phase starts only when you ask.*

## What the app does

1. Holds a **rubric** for each lab report (Lab 1, Lab 2, …).
2. Holds a **comment bank**: pre-written comments, grouped by report section
   (Introduction, Methods, Results, Discussion, References, Figures, …).
3. Lets each lab use **its own subset** of the bank. Lab 1 shows one set and
   Lab 3 shows another. A comment can belong to more than one lab, so you
   don't have to copy it.
4. Opens a student's **PDF**. You drag a comment from the sidebar onto the
   text. The text is highlighted, and the comment appears in a margin column
   with a line running from the highlight to the comment, like Word's
   comment margin.
5. Tracks **rubric scores for each student** while you grade.
6. **Exports**, for each student, the commented PDF and the filled-in rubric.
   It also exports a gradebook file for the whole class.

---

## Main design decisions (to confirm before building)

| Decision | Recommendation | Why |
|---|---|---|
| Kind of app | A desktop app for your Mac that works entirely offline | Student work and grades stay on your computer (FERPA). Nothing is uploaded. |
| Other users | **Decided:** each instructor runs their own separate copy with their own students. Nothing is shared live. | No accounts or syncing are needed. A lab setup can be handed over as a file. |
| LMS | **Decided:** D2L. Rosters and submissions come from D2L downloads, and graded files and the gradebook CSV go back to D2L. | It's where you collect and return work. |
| Technology | **Decided:** a native Mac app built with Apple's current tools: **Swift 6, SwiftUI, and PDFKit**. See "Mac technologies and look" below. | It looks and behaves like a real Mac app (Dark Mode, keyboard shortcuts, menus, undo), and PDFKit gives exact text positions for highlights. |
| Storage | Each course is a **Mac document** (for example `BIO211 Fall 2026.labgrader`) saved on the `AI Files` drive. It holds a SwiftData database and copies of the PDFs. | Open it from File ▸ Open Recent like any document. Autosave and version history come from macOS, and it doesn't use the nearly full main disk. |
| Original PDFs | Never changed. Comments are stored separately and only added at export. | You can always re-grade or re-export. |
| Exported PDF | **Decided:** comments sit as close as possible to the text they refer to (see "Comment placement" below). The main export is a flattened PDF, so it looks the same in every viewer, including D2L's. Standard clickable PDF notes could be added later as an extra. | Students should see at a glance which sentence each comment is about. |
| Rubric source | **Decided:** read from **one Excel workbook that holds the rubrics for all labs** | It's the format you already use, so the rubrics don't need to be typed in again. |
| Rubric export | PDF by default, plus an Excel copy if you want | A PDF matches the commented report. |
| Gradebook export | **Decided (you liked this):** a CSV that matches your example files exactly | It drops straight into your gradebook. |

### Mac technologies and look

**Apple frameworks**

| Job | Framework |
|---|---|
| Windows, sidebar, toolbar, inspector, settings | SwiftUI |
| Showing the PDF, finding words and sentences, text positions | PDFKit |
| Comment boxes and connector lines drawn over the page | PDFKit page overlays, Core Graphics |
| Saving courses, labs, comments, grades | SwiftData in a document-based app |
| Exporting the commented PDF and the rubric PDF | PDFKit, Core Graphics, SwiftUI's `ImageRenderer` |
| Undo and redo, spell-check, Dark Mode, accent color | Built into macOS |
| Tests | Swift Testing |

The app uses no outside packages. It has its own small readers for Excel
workbooks, ZIP files, and CSV files, built on Apple's XML and compression
code. (The first plan named CoreXLSX and ZIPFoundation; the built-in readers
replaced them in Phase 2.) Phase 5 added a small ZIP writer, used to save the
student rubric workbooks (an .xlsx file is a ZIP).

**Layout:** one window with three areas, the standard Mac pattern used by
Mail and Xcode.

```
┌──────────────┬───────────────────────────────┬──────────────┐
│ Students     │                               │ Rubric       │
│  ✓ Gino O.   │   Student PDF                 │  Intro  4/5  │
│  ● Steve S.  │   with highlights and         │  Methods …   │
│    Sarah S.  │   comment boxes beside        │  …           │
│──────────────│   the text                    │  Total 52/68 │
│ Comments     │                               │              │
│ ▸ Intro      │                               │              │
│ ▾ Methods    │                               │              │
│   "stats"    │  ← drag comments onto the PDF │              │
└──────────────┴───────────────────────────────┴──────────────┘
```

- **Left sidebar:** the student list with grading status, and below it the
  comment bank for the current lab, grouped by section, with search.
- **Middle:** the student's PDF.
- **Right inspector:** the rubric and running total. It can be hidden with
  a toolbar button, like Finder's or Xcode's inspector.
- **Toolbar:** lab and group picker, previous and next student, zoom, and
  Export.
- **Polish:** SF Symbols icons, the system accent color for highlights and
  selections, full Dark Mode, smooth animations when comment boxes move
  aside, standard menus and shortcuts (⌘Z, ⌘F, ⌘[ and ⌘] for previous and
  next student), a Settings window, and a custom app icon.
- **macOS version:** built for macOS 15 Sequoia, which this Mac runs. On
  macOS 26 Tahoe it automatically picks up the newer Liquid Glass look.

**Developer tools (decided):** Xcode is installed at the top level of the
`AI Files` drive, as `/Volumes/AI Files/Xcode.app`, so any project or app on
the Mac can use it. It is set as the Mac's active developer tools, and its
build files go to `/Volumes/AI Files/Xcode Build Files`, so the main disk
stays free. Only the macOS platform is installed, with no iOS simulators,
because those take several more GB on the main disk. The drive is APFS, so
Xcode runs from it normally. The `AI Files` drive has to be connected
whenever you build.

### Rubric workbook (as read from `211 - Rubrics 202630.xlsx`)

- One sheet per rubric: `Rubric - Intro`, `Rubric - Lab 1`, `Rubric - Lab 2`,
  `Rubric - Lab 3 full`, and `Rubric - Proposal`. A `Grade Breakdown` sheet
  lists every graded item and its points.
- Each sheet's `Final Paper Grade` row gives the total (for example `/68`).
- Each section starts with a header row: *section name | Possible points |
  Unsatisfactory | Needs Improvement | Proficient | Points awarded*.
- Rows with a value under Possible points are the items you score. Rows
  without one (such as "Methods content") are sub-headings and are shown as
  labels.
- Each section ends with a "… Grade" row such as `Methods Grade … /10`.
- Every section and sheet total in the current workbook adds up correctly.
  The importer re-checks this each time and warns if a section's items don't
  add up to its "/N".
- Items worth 0 points (the AI statement items) are shown as simple
  done / not done checks. They don't change the score.

### Rubric scoring (in the rubric panel)

Each rubric item has three buttons:

```
Contains the experimental design …          4 pts
[ Unsatisfactory ]  [ Needs Improvement ___ ]  [ Proficient ]      → 4
```

| Choice | Points |
|---|---|
| **Unsatisfactory** | 0 |
| **Needs Improvement** | Whatever you type in its box. It must be more than 0 and less than the item's maximum, and half points are allowed. The box takes focus as soon as you pick this level. |
| **Proficient** | The item's full points |

- Section subtotals and the paper total **recalculate instantly**, and show
  how many items are still unscored ("3 left").
- Keyboard: `1`, `2`, `3` choose the level for the selected item, the arrow
  keys move between items, and `Return` confirms the number you typed for
  Needs Improvement.
- Optional buttons to mark a whole section Proficient at once, then adjust
  only the items that lose points.
- A student is "Done" only when every item is scored. The app warns before
  you export a rubric that isn't finished.
- The exported rubric PDF looks like your Excel rubric: the same sections
  and columns, with the chosen level marked and the points awarded filled
  in.

### Comment placement (keeping comments close to the text)

- Each comment box is placed **level with the highlighted line**, in the
  margin **closest to that text** (left or right), so the connector line is
  as short as possible.
- The page's margin is widened only as much as needed, so the comment column
  sits right next to the text, not off at the far edge of the page.
- When several comments land near each other, boxes are spread out
  **as little as possible** and stay as close to their own lines as they can.
- Short comments can optionally appear as a small callout right next to the
  highlighted text itself, if there is blank space there.
- The on-screen view while grading and the exported PDF use the **same
  layout**, so what you see is what students get.

### D2L file names (from your sample download)

A D2L submission download names each file like this:

```
2207450-4017958 - Gino Ocotpus - Nov 17, 2026 849 PM - LAB 3 - Final Report.pdf
└─ submission ─┘   └ student ┘   └─ submitted at ──┘   └ student's own file name ┘
   number - folder number
```

- **The leading `number-number` is what lets D2L match bulk feedback to the
  right student.** The first number identifies the submission. The second
  (`4017958` in the sample) is the same for every file in that assignment
  folder.
- Every file the app exports **keeps that prefix and the student's name**.
  Only the end changes, for example:
  - `2207450-4017958 - Gino Ocotpus - Lab 3 Report - Commented.pdf`
  - `2207450-4017958 - Gino Ocotpus - Lab 3 Report - Rubric.pdf`
- A lab's feedback PDFs are saved together in one folder for the lab
  (not a ZIP; changed 2026-12-03).
- What the download showed that the import has to handle:
  - **More than one PDF from one student** (same prefix, two reports). The
    app **warns you**, shows both files side by side, and you choose which
    one to grade. The one you didn't choose is kept with the submission, so
    you can switch later.
  - **Excel and other attachments** next to the report (data sheets,
    research trackers). They're kept and listed with the student's report,
    but they aren't graded.
  - **D2L's `index.html`** in the download, which lists submission times.
    The app can read it for each student's submission time.
- Group A and Group B are separate D2L assignments, each with its own
  download and its own gradebook column. The app keeps them apart but lets
  them share the same rubric and comments.

### Matching files to the gradebook

- The gradebook identifies students by `OrgDefinedId`, which isn't in the
  file names. The app links them by **student name**: the name in the file
  name is matched to `First Name` + `Last Name` in the gradebook.
- Exact matches are linked automatically. Anything that doesn't match (a
  nickname, a hyphenated or changed name) is shown for you to pair by hand
  once, and the app remembers the pairing.
- The `Alternating Lab Groups` column decides which grade column a score
  goes into, for example `SDH - Lab 3 Report - Group A` or `… - Group B`.
  If a student's group doesn't match the assignment they submitted to (a
  Group B student in the Group A download), the app warns you instead of
  guessing.
- The exported gradebook CSV keeps D2L's layout: `OrgDefinedId`, the name
  columns, the grade column being filled, and `End-of-Line Indicator`.

---

## Phase 0: Gather samples and settle the details *(no code)*

Files to put in the project folder (you'll get a reminder of this list when
building begins):

1. ✅ **The rubric Excel workbook** (`211 - Rubrics 202630.xlsx`).
2. ✅ **A D2L gradebook export** (`Fall 2026 BIO211L-51 …GradesExport….csv`),
   edited to add `Last Name`, `First Name`, and `Alternating Lab Groups`
   (Group A / Group B) after `OrgDefinedId`. All 7 names in
   `D2L Names.xlsx` match a gradebook row exactly.
3. ✅ **Practice reports** (`Lab 3a.pdf`, `Lab 3b.pdf`).
4. ✅ **Comment list** (`211 - Hill QuickMarks.csv`, converted from Turnitin,
   with a **Lab Report** column you added).
5. ✅ **A D2L submissions download** (the `A SDH - Lab 3 Report Final…` ZIP
   and folder) and **example file names** (`D2L Names.xlsx`).

**Done when:** we have real samples to design against, and the decision
table above is confirmed or changed.

## Phase 1: Foundation

- Xcode project and app shell: a document-based SwiftUI app with the
  sidebar, PDF, and inspector layout shown above, a toolbar, menus, and a
  placeholder app icon. All build files are kept on the `AI Files` drive.
- Data model:
  - **Course**: has Students, Labs, and a Comment Bank.
  - **Lab**: has a Rubric (criteria with point levels), a list of report
    sections, and the comments it uses.
  - **Comment**: text, a section, and optional tags. Comments never change
    scores.
  - **Submission**: one student's PDF for one lab, with its annotations and
    rubric scores.
  - **Annotation**: page, highlighted text range, comment (from the bank or
    a one-off), and any edits to the comment text.
- Saving and loading, autosave, and automatic backups.
- A test setup that follows your rules: test files go in a gitignored
  per-run folder inside the project, every run cleans up after itself,
  leftovers from killed runs are removed, and large inputs are cached once.

**Done when:** the app opens, creates a course, and survives a restart with
its data intact.

**Status: ✅ built 2026-12-02.**

- **What works:** new course documents (File ▸ New), the three-area window,
  a lab picker, previous and next student (⌘[ and ⌘]), Course Settings
  (General, Labs, Students), a Settings window for backups, File ▸ Back Up
  Now, and the app icon.
- **Checked by hand:** labs and students added in the app were still there
  after the app was force-quit and reopened.
- **Automated tests:** 22 tests pass (`swift test` in `LabGraderKit`). They
  cover saving and reopening a course, the rubric scoring rules and totals,
  comments shown only in their labs, and backups. Test files go in
  `.test-runs/` and are removed after every run.
- **Not covered yet:** a backup made from inside the running app (the
  backup code is tested directly), and saving with the Save dialog (checked
  through macOS autosave instead).
- **Project layout:**
  - `LabGrader.xcodeproj`: open this in Xcode.
  - `LabGrader/`: the app's windows and views.
  - `LabGraderKit/`: data, scoring, and backups, which can be tested without
    opening the app.
  - `Tools/make-app-icon.swift`: redraws the app icon.
  - Build files go to `/Volumes/AI Files/Xcode Build Files/LabGrader`.

## Phase 2: Rubric and comment bank editor

- Rubric editor for each lab: criteria, point levels or ranges, and
  descriptions.
- **Import rubrics from your Excel workbook.** The app reads the single file,
  finds each lab's rubric in it (by sheet or by section, depending on how
  your workbook is laid out), and creates the labs from it. A preview screen
  shows what was read before anything is saved. Re-importing an updated
  workbook updates the rubrics without losing grades already entered.
- The rubric can still be edited in the app afterwards, for small fixes.
- Comment bank editor:
  - Group comments by section, with sections you can rename and reorder.
  - Add, edit, duplicate, and delete comments.
  - Choose which labs use each comment, using checkboxes or a
    "Lab 1 / Lab 3 / all labs" picker.
  - **Import the comment list CSV**, reading its Lab Report column:
    `all` means every lab, and a list like `Lab 1, 2, 3, IP` means Lab 1,
    Lab 2, Lab 3, and the Independent Project. Rows the app can't read are
    shown for you to fix instead of being guessed at.
- Copy a whole lab setup (rubric and comment set) to start the next lab or
  next semester.
- Export and import a lab setup (rubric and comment bank) as a single file,
  so another instructor can start their own copy of the app from yours.

**Done when:** you can set up Lab 1 and Lab 3 with different rubrics and
different comment sets, and switching labs changes what the sidebar shows.

**Status: ✅ built and checked in the app 2026-12-02, including Undo.**

- **Checked by hand:** imported the real workbook (5 rubrics) and comment list
  (fixing the centrifuge row in the import table), switched labs and saw the
  sidebar and rubric change, added and deleted a comment, and edited points.
- **Undo (fixed 2026-12-02):** SwiftData's built-in undo didn't save undone
  changes once the file had autosaved, could lose links between records,
  and made the app quit during an autosave. The app now keeps its own
  history: before each change it notes the whole course (everything but
  report PDFs) and Undo puts that back, so the result is saved like any
  other edit. Typing in one box counts as one step until a 3-second pause.
  Checked in the app: change points → autosave → Undo → autosave, and the
  file has the old points; delete Lab 3 → autosave → Undo, and its 10
  sections, 57 lines, and 23 comment links are all back in the file.
  Undo also works from inside the editing windows (Edit Rubric, Comment
  Bank, Course Settings).

- **What works:**
  - **File ▸ Import ▸ Rubrics from Excel… (⇧⌘I)** reads every rubric sheet
    in the workbook and shows a preview. For each rubric you choose a new
    lab or an existing one; it picks the lab with the same short name
    (Lab 1, Lab 2, Lab 3, IP, Intro) when there is one. The preview says
    what will change and warns before scores would be lost. Re-importing
    keeps scores for items whose wording hasn't changed.
  - **File ▸ Import ▸ Comment List (CSV)…** shows every row, marks new
    comments, comments already in the bank, and rows whose Lab Report value
    can't be read. You can fix the Labs value right in the table. Rows still
    unreadable are skipped.
  - **Comment Bank (⌥⌘K):** report sections (rename, reorder, add, remove
    empty ones), comments (add, duplicate, delete, reorder, search, show one
    lab only), and an editor for the title, section, text, and which labs
    use each comment.
  - **Edit Rubric (⌥⌘E):** sections and items, points, labels, reordering.
    Deleting something that already has scores asks first.
  - The sidebar shows the selected lab's comments by section, with search.
  - **Course Settings ▸ Labs ▸ Duplicate** copies a lab's rubric and
    comments (not grades).
  - **Course Settings ▸ Labs ▸ −** asks first when the lab has grades,
    placed comments, or reports, and says how many students it affects.
    If reports are stored, it warns that Undo won't bring them back.
  - **File ▸ Export Course Setup… / Import ▸ Course Setup…** move labs,
    rubrics, and comments (no students or grades) to another course file.
- **Automated tests:** 50 tests pass, including seven for Undo and Redo. They read the real workbook (totals
  15, 36, 64, 68, and 52) and the real comment list (Lab 1 gets 30
  comments, Lab 2 38, Lab 3 40, IP 40).
- **Your comment list:** the “centrifuge speed” row has
  `method - centrifuge speed` in its Lab Report column, so it is skipped
  until that's fixed (in the CSV, or in the import screen's Labs column).

## Phase 3: PDF viewer and comment placement *(the core of the app)*

- Open a student PDF with selectable text, zoom, and page navigation.
- Sidebar shows the current lab's comments, grouped by section, in
  collapsible groups, with a search box.
- **Ways to place a comment:**
  1. Select text, then drag a comment onto the selection (or click it).
  2. Drag a comment straight onto a word. The sentence under the pointer is
     highlighted. You can adjust the highlight afterwards with handles.
  3. Drop a comment on blank space for a general comment, which gets a pin
     instead of a highlight.
- Comment boxes are placed next to their highlights, following the
  "Comment placement" rules above: level with the line, in the nearest
  margin, with short connector lines, and only spread apart as much as
  needed to avoid overlapping.
- Edit a placed comment's text for one student only, without changing the
  bank. You can also add a one-off comment.
- Move, delete, and undo or redo. (Undo keeps the course without report
  PDFs, so deleting a submission that has a PDF needs its PDF kept for
  Undo too. See the note in `CourseState.swift`.)
- Highlight colors by section (optional).
- Reports are always typed PDFs with selectable text, so scanned reports
  aren't supported.

**Done when:** you can fully comment a real sample report, close the app,
reopen it, and everything is still where you left it.

**Status: ✅ built and checked in the app 2026-12-02.**

- **Checked by hand** on `Lab 3a.pdf` (19 pages), for a practice student:
  - Dragged a comment onto a word: the whole sentence was highlighted
    (five lines), with its box level with the first line in the right
    margin.
  - Selected text, then clicked a comment: it went on exactly that text.
  - Dropped a comment on blank space: it got a pin.
  - Added a one-off comment (⌥⌘M).
  - Edited a placed comment's wording for this student only.
  - Shortened a highlight with its handle, moved a pin, deleted a comment,
    and used Undo and Redo for each.
  - Saved, quit, and reopened: all four comments came back where they
    were, with the edited wording.
- **How it works:**
  - Drag any comment from the sidebar onto the report. A dashed outline
    shows what will be highlighted before you let go.
  - Click a comment in the sidebar to put it on the selected text.
  - Click a box (or its pin) to select it. Handles appear at both ends of
    its highlight, and they snap to whole words. Double-click or press
    Return to edit the wording. Delete removes it; right-click has the
    same choices.
  - **Grading ▸ Add Your Own Comment… (⌥⌘M)** puts a comment that isn't
    in the bank on the selected text, or as a pin.
  - The page widens for the comment column only when there are comments,
    and every page widens by the same amount.
  - Highlights are colored by report section. Turn this off in
    **Settings ▸ Grading** to make them all yellow.
  - Zoom with ⌘+, ⌘−, and ⌘0, or the buttons under the report. The bar
    under the report shows the page number and how many comments there are.
  - **Grading ▸ Add Report for This Student…**, or drop a PDF on the empty
    report area. Scanned PDFs with no text are turned away with a message.
- **Fixed during the check:**
  - Some reports have a big title on page 1. That made every body line on
    the page look like the end of a paragraph, so only one line was
    highlighted. Paragraph ends are now found the way text is set: a line
    ends a paragraph only if the next line's first word would have fit
    on it.
  - The sidebar's "No report" and the comment count now update right away,
    not only after a save.
  - Comments on a report that was just opened now draw straight away. Before,
    they only appeared after scrolling.
- **Saved data:** the course file gained a few fields for this phase: the
  report's ID, and each comment's text range and pin position. These were
  added to the existing file format, which is fine because there are no
  real course files yet. Once real grading starts, format changes will need
  a proper upgrade step.
- **Automated tests:** 68 tests pass. The new ones cover finding sentences
  and paragraphs in both sample reports, snapping highlights to words,
  where boxes go (level with the line, nearest margin, no overlaps,
  spilling to the other side when a margin is full), pins, and drawing
  comments into a PDF.

## Phase 4: Rubric scoring and class roster

- Roster: import from a D2L classlist CSV or a gradebook export that
  includes names, or type names in.
- Import submissions in bulk, by pointing the app at the folder or ZIP you
  download from D2L. Files are grouped by their D2L prefix (see "D2L file
  names" above), and the prefix is saved with each submission for export.
- Rubric panel next to the PDF, for scoring each student with the
  Unsatisfactory / Needs Improvement / Proficient buttons and automatic
  totals (see "Rubric scoring" above).
- Files that aren't PDFs (for example, an occasional .docx) are not
  imported. They are listed in a short report so you can convert them to
  PDF and import them again.
- You enter every score yourself. Placing a comment never changes a score.
- Running total, a grading status for each student (not started / in
  progress / done), and Next and Previous student buttons.

**Done when:** you can grade a whole sample class from start to finish
without leaving the app.

### Phase 4 status: built and checked (2026-12-02)

- **Checked by hand** with the sample gradebook export and a copy of the
  Lab 3 D2L download (renamed to the practice students):
  - Imported the class list: 7 students with their groups. Importing it
    again changes nothing.
  - Imported the download into Lab 3. The app guessed the lab and the
    group from the download's name, matched 5 students by name, and
    flagged the rest: one D2L name that didn't match (paired by hand),
    one student with two PDFs (the bigger one was chosen), and students
    from the other group.
  - Scored a whole report with the buttons, keys 1/2/3, Space for the
    check-only items, typed Needs Improvement points (bad values are
    refused with a message), and "Mark Unscored Items Proficient".
    Totals, "n left" counts, and the sidebar status updated as I went.
    Mark as Done (⇧⌘D) only turned on once every item was scored.
  - Switched a student to their other PDF, and undid it.
  - Next / Previous student, and the group filter.
  - Saved, quit, and reopened: scores, status, other files, and the
    remembered D2L name all came back. Importing the same download again
    matched every student, skipped reports already there, and offered
    "Replace their report" for each. Replacing one and undoing it worked.
- **How it works:**
  - **File ▸ Import ▸ Class List (CSV)…** reads a D2L gradebook export or
    classlist. Students are matched by OrgDefinedId, then by name. It adds
    and updates students; it never removes anyone, and grades in the file
    are ignored. Also in **Course Settings**.
  - **File ▸ Import ▸ Submissions from D2L… (⌥⌘I)** takes the folder or the
    ZIP. Each row shows who the files belong to, which PDF will be graded,
    the other files, and anything to check. A name you pair by hand is
    remembered, so the next download matches it.
  - Files that aren't PDFs (such as Excel data) are kept with the student,
    not dropped. The bar under the report lists them ("2 Other Files"):
    open any of them, or for a PDF, **Grade This PDF Instead**. A student
    with no PDF is still imported with their files, and the summary says
    to convert the report and add it.
  - Each section header shows its points, how many items are left, and a
    menu to mark the rest Proficient or clear the section.
- **Fixed during the check:** the score buttons were cut off ("Unsatisfac…")
  and now shorten neatly; Escape now cancels typing points; a points error
  is readable on a selected row; the import table's Notes column was cut
  off; and after an import the window switches to that lab.
- **Not done:** D2L's `index.html` isn't read (the hand-in times come from
  the file names). The course backup file doesn't yet include remembered
  D2L names or the other files.
- **Saved data:** students gained their remembered D2L names, and
  submissions gained their other files. As in Phase 3, these were added to
  the existing format.
- **Automated tests:** 82 tests pass. The new ones cover reading the class
  list, matching names (accents, case, remembered pairings), reading D2L
  file names and dates, the real sample folder and ZIP, choosing between
  two PDFs, replacing a report, grading the other PDF, undoing an import,
  and the grading status.
- **Not tried in the app:** opening an Excel file from the "Other Files"
  menu (it would have opened Excel on your screen).

### Changes after Phase 4, from your first grading (2026-12-03)

All built and **checked in the app** on 2026-12-03, in a practice course
(the sample rubrics, comment list, practice class list, and `Lab 3a.pdf`):

- **Rubric shading:** scored items are gray, items still to score are
  white (check-only items turn gray when checked).
- **Bug fix:** after a few clicks, scored items stayed white and showed
  "–" even though the score was saved and the total was right. Each row
  now redraws whenever any score changes. Checked by clicking Proficient
  on 10 items in a row, and by changing a score that was already set.
- **Add Comment button** (solid blue) appears just below selected text,
  for a comment written for this student only. Also in the right-click
  menu and Grading ▸ Add Your Own Comment… (⌥⌘M).
- **Double-click the report** to type a comment there: on the sentence,
  or as a pin on blank space.
- **Note under a placed bank comment:** hover over or select the comment,
  click the round + hanging below it, and type. The note shows in italics
  under the comment, on this student's report only, and the button turns
  into a pencil for editing it. Also in the comment's editor and its
  right-click menu. Undo and Redo work, and notes are kept when the
  course is saved and reopened.
- **New course start-up** says **Import Rubrics…** (each rubric in the
  workbook becomes a lab) instead of Add Labs….
- **Fixed during the check:** the Add Comment button had no background and
  sat on top of the next line of text; the + button covered the last line
  of a note.
- **Automated tests:** 83 pass, including the note.

Open question: "highlight an area" was taken to mean selecting text. If it
meant drawing a box around a figure or table, that's a new kind of
comment (for now, use a pin).

## Phase 5: Export

- **Commented PDF** for each student, with comments placed next to the text
  exactly as they appear on screen.
- **Filled rubric** for each student: scores, criterion comments, and the
  total.
- **One combined PDF per student** for D2L: the filled rubric first, then
  the report with your comments (decided 2026-12-03).
- **Batch export** for a whole lab. Every file keeps its D2L prefix and
  student name (see "D2L file names" above). The PDFs are saved as plain
  files in a folder for the lab, not a ZIP, since each student gets one PDF
  (changed 2026-12-03).
- **Gradebook CSV** that matches your example CSVs column for column, so it
  imports without editing. It can export one lab or all labs at once.
- **A rubric workbook for each student** *(added 2026-12-03, details
  2026-12-03)*:
  - The app makes each student's file by copying the same workbook the
    rubrics were loaded from (`211 - Rubrics 202630.xlsx`), so it keeps
    every tab: Grade Breakdown and one rubric tab per lab, with your
    formatting. The app keeps its own copy of that workbook in the course
    file when the rubrics are imported, so the original can be moved or
    renamed later.
  - Each file is named **Last, First** for the student, as in
    `Ocotpus, Gino.xlsx`.
  - When a lab is exported, the app fills in that lab's tab in each
    student's file:
    - an "x" in the Unsatisfactory, Needs Improvement, or Proficient
      column for each scored item, the "check boxes" the sheet already
      uses (its "Points awarded" formulas read those x's);
    - an "x" under Proficient for each check-only item that's checked
      (the AI statement rows), and none if it isn't;
    - the points awarded for each item. For a Needs Improvement score the
      points are typed straight into "Points awarded" in place of that
      row's formula (decided 2026-12-03), since the formula only handles
      Unsatisfactory and Proficient.
  - The workbook's own formulas (section totals, Final Paper Grade, Grade
    Breakdown) are kept, and Excel is told to recalculate them when the
    file opens, so the totals are right.
  - Exporting a lab again updates that tab only. Other labs' tabs, and
    anything you've typed in the file yourself, are left alone.
  - This is in addition to the rubric PDF for the lab, not instead of it.
  - **Where:** one folder for the course. You pick it the first time;
    the app remembers it and updates the same files at every export.
  - **Scores only:** comments stay on the PDF and don't go into the tab.

- **Resubmission round (Lab 2 only)** *(decided 2026-12-03)*: your
  gradebook has Report and Resubmit columns for Lab 2 only.
  - A lab can be marked as having a resubmission round (on for Lab 2). It
    has its own scores and comments, starting from the first round's
    scores, and its score goes to the Resubmit column. D2L works out the
    "Final" column itself, so the app doesn't export it.
  - In each student's workbook, exporting the resubmission copies the
    Lab 2 tab to a new tab labelled as the resubmit (such as
    "Rubric - Lab 2 Resubmit") if the file doesn't already have one, and
    fills that tab in. The first-round Lab 2 tab is left as it was.
  - The Grade Breakdown tab only lists points possible and doesn't link
    to the rubric tabs, so nothing there needs changing.

**Done when:** the exported files open correctly in Preview, Acrobat, and
D2L's viewer, the gradebook CSV imports into your gradebook, and a
student's workbook opens in Excel with the graded lab's tab filled in and
its totals right.

**Note from Phase 3:** when PDFKit saves or redraws `Lab 3b.pdf`, the copy's
text can no longer be selected or searched (a problem with that file's
fonts). `Lab 3a.pdf` is fine. The export must check that exported reports
still look right and still have their text, and fall back to drawing the
original pages unchanged with the comments added on top.

### Phase 5 status: built and checked (2026-12-03)

**How to export:** File ▸ Export for D2L… (⇧⌘E). Pick the lab, the round
(Lab 2 only), and which students: reports marked done, or every graded
report. Then turn on what you want: the feedback PDFs, the gradebook CSV,
the student workbooks. File ▸ Save Feedback PDF for This Student… saves one
student's PDF.

- **Feedback PDF:** the filled rubric first (scores, section totals, the
  total, and a red note if items aren't scored yet), then the report with
  your comments where they sit on screen. The app has no per-item comments,
  so comments appear on the report pages, not in the rubric.
- **Lab 3b-type files:** each exported report is checked for its text. When
  redrawing loses it (as with `Lab 3b.pdf`), the app keeps the original
  pages byte for byte and adds the rubric and the comments on top, so the
  text stays selectable and searchable.
- **PDF folder** *(changed 2026-12-03, was a ZIP)*: one folder per lab and
  round, such as "Lab 3 - Full Report - Feedback PDFs", with one PDF per
  student. Each file is named with the D2L prefix and D2L's spelling of the
  student's name. Exporting again replaces the files of the same name.
- **Gradebook CSV:** `OrgDefinedId`, `Last Name`, `First Name`, the grade
  columns, and `End-of-Line Indicator`, as in D2L's export. Each group's
  scores go to that group's column (picked for you from the gradebook export
  you imported the class list from; you can change it, or choose a different
  export). Only the written report columns are offered: Introduction Report,
  Lab 1 Report, Lab 2 Report and Resubmit, Lab 3 Report, and Proposal: Final
  Report. Prelab questions, drafts, the comments reflection, the other
  proposal steps, reflective writing, and peer review are left out
  (2026-12-03). "This lab only" or "Every lab". A student's cell in the other
  group's column is left blank.
- **Workbooks:** "Last, First.xlsx" in the folder you pick once for the
  course. The rubric workbook is kept in the course when rubrics are
  imported; for a course whose rubrics were imported before Phase 5, choose
  the workbook in the Export window.
- **Resubmission (Lab 2):** turned on by itself when the gradebook export
  has a Lab 2 Resubmit column, or by hand in Course Settings ▸ Labs. A
  First Round / Resubmission switch appears in the toolbar. Until you change
  anything, the resubmission shows the first round's scores; the first
  change makes the resubmission, starting from them. Its export goes to the
  Resubmit column and to a "Rubric - Lab 2 Resubmit" tab.

**Checked in the app** in a practice course with the anonymized students:
- Gino (Lab 3b, fully scored with one Needs Improvement, one comment) and
  Steve (Lab 3a, partly scored, one comment) exported to a ZIP, CSV, and
  two workbooks.
- The ZIP tested clean. The CSV had each score in the right group's column.
- Both PDFs kept their text and showed the comments where they were placed.
  Gino's opened in Acrobat with no repair prompt.
- Excel opened both workbooks with no repair prompt. The totals
  recalculated (67/68, sections 1, 8, and so on), and the copied "Lab 2
  Resubmit" tab kept its formatting and formulas.
- The Lab 2 resubmission export went to the Resubmit column.
- Checked again after the 2026-12-03 changes: the orange count, the
  column menus (only "Don't export" and the 10 report columns), and the
  PDF folder. The PDF had the rubric first, then the report with its text,
  and a second export replaced it cleanly.

Still to check yourself:
- Uploading a feedback PDF to D2L and viewing it in D2L's viewer.
- Importing the CSV into the real gradebook. It's not yet confirmed whether
  D2L treats a blank cell as "leave unchanged".

- **Rubric panel:** "n items left to score" is orange, like each section's
  "n left" (2026-12-03).

- **Fix (2026-12-03): blank rubric item.** A selected rubric item went
  blank: macOS turned its text white for the blue selection, but the
  item's own gray or white background covered the blue. The text now keeps
  its normal color, and the selected item gets a light accent tint and
  outline. Checked in the app 2026-12-03: selected scored, unscored and
  checkbox items all keep dark, readable text, including after scoring with
  the number keys.

- **Fix (2026-12-03): next rubric item cut off.** Scoring with 1, 2 or 3
  moves to the next item, but the list scrolled only far enough to touch it,
  so it sat partly hidden at the bottom edge. The next item now comes up to
  a quarter of the way down the rubric, in full, with the items after it
  showing below.

Small notes:
- In the Lab 3 tab, "Final Paper Grade" reads "67/68", but the cell is too
  narrow for the big font, so Excel shows "67/". The same happens when the
  score is typed by hand. Widening column F, or a smaller font, fixes it in
  your template.
- While checking, a click on a level button in the resubmission preview
  didn't register once; a second click did. I couldn't make it happen
  again.

## Phase 6: Polish for heavy grading sessions

- Keyboard shortcuts: the left and right arrow keys move between students
  (as ⌘[ and ⌘] do now). No number keys for comments: 1, 2 and 3 stay for
  rubric scoring (decided 2026-12-03).
- A "Favorites" group at the top of the comments sidebar. No "Recently
  used" group: comments are grouped by rubric section, so the ones in use
  at any moment are already close together (decided 2026-12-03).
- Statistics on how often each comment is used, for each lab. This shows
  which mistakes were most common, which helps with teaching.
- Spell-check in comment text.
- Speed tuning for long reports and large classes.

### Phase 6 status: built and checked (2026-12-03)

How to use the new parts:

- **Arrow keys:** ← and → move to the previous and next student from
  anywhere in the course window: the class list, the rubric, or the report.
  While you're typing (a comment, the search field, Needs Improvement
  points) they move the text cursor instead. ⌘[ and ⌘] still work.
- **Favorites:** right-click a comment in the sidebar and choose Add to
  Favorites. Starred comments get a yellow star and are also listed in a
  Favorites group at the top of the comments, with their section's name.
  The Comment Bank has a Favorite switch for each comment too. Undo works.
- **Comment statistics:** Grading ▸ Comment Statistics… (⌥⌘U), or the
  chart button next to Edit above the comments. For the lab you choose (and
  the round, for Lab 2), it lists each comment with the times it was placed
  and how many reports got it, as a number, a percentage, and a bar. Most
  used comes first; click a column heading to sort another way. "Show
  comments not used yet" adds the rest. Comments you wrote yourself are
  counted in the line at the top.
- **Spell-check:** misspelled words in comment text get a red underline as
  you type: your own comments, notes under a comment, and the Comment Bank.
  Right-click a word for suggestions. Nothing is corrected for you, so
  names and scientific terms stay as typed. (This Mac is set to never
  underline misspellings in any app; Lab Grader now allows it for itself
  only. Other apps keep that setting.)
- **Speed:** each score or comment used to make Undo copy the whole
  course. In a made-up class of 60 students, with all 5 labs graded and 25
  comments per report, that took about 1.1 seconds per keypress, and
  1.2 seconds per Undo. Scores, comments, Done, and adding a report now
  keep only that student's report for that lab: under 1 ms, and 14 ms to
  undo. Changes to the whole course (rubrics, the comment bank, favorites,
  the class list) are about 15 times quicker too (60–70 ms). The course
  loads its records a little at a time in the first seconds after it
  opens, so the first of those doesn't wait either. Report totals in the
  class list are also about 6 times quicker.

Checks:

- 112 kit tests pass, and `.test-runs` is empty afterward. New tests cover
  opening a course saved before this phase, Undo for one report (scores,
  a report made by a score, placed comments) mixed with whole-course steps,
  preloading, and the statistics.
- The course file gained one field (the favorite star). A copy of your
  Test section course opened in the new build with every record kept
  (6 students, 6 reports, 176 scores, 11 placed comments, 45 bank
  comments, 5 labs) and saved in the new layout. A course saved by this
  build can't be opened by an older build.
- Checked in the app with a practice course: arrow keys from the class
  list, rubric and report, and not while typing; favorites (sidebar, Comment
  Bank, saved and reopened); the statistics window; red underlines in own
  comments and the Comment Bank; ⌘Return to add; Undo of a score, a
  comment, and typing in the Comment Bank.
- Fixed along the way: the "N comments" count under the report didn't
  change after Undo removed or brought back a comment.

### Changes after Phase 6 (2026-12-03)

- **Deleting a comment in the Comment Bank** now takes it out of the middle
  column at once. Before, it stayed listed until the Comment Bank was
  closed and opened again (it was taken off the course but not off its
  section's list). Undo puts it back in its section with its labs. The
  Comment Bank also redraws after Undo and Redo now.
- **Export Comment List (CSV)**: a button next to Import Comment List in the
  Comment Bank, and File ▸ Export Comment List (CSV)…. It writes the same
  columns as your QuickMarks file (Section, Title, Comment, Lab Report),
  sections and comments in bank order, labs written like "Lab 1, 2, 3, IP"
  or "all", and opens in Excel. Importing the file into another course gives
  the same comment bank. Favorites aren't in the file.
- Checks: 117 kit tests pass (new: the export layout and quoting, exporting
  your real comment list and importing it again, and Undo of a deleted
  comment), and `.test-runs` is empty afterward. In the app with a practice
  course: a deleted comment left the list at once and the counts dropped;
  the exported file had the 44 remaining comments with the same Lab Report
  column as your original file.
- **Class list status icons** now tell no report from not started: a dash
  for a student with no report, a page for a report that's in but not
  started, an orange ring that fills as rubric items are scored (hover for
  the percent), and the green check when done.
- **Deleting or replacing a student's files** (2026-12-07): right-click a
  student in the class list, or click the "…" that shows on the selected
  or hovered row. For the lab being graded it offers Replace Report…,
  Delete Report… (or Add Report… when there's none), and Delete Other File
  for attachments. Each asks first. Deleting or replacing a report also
  removes the comments placed on it (they point at its text) and keeps the
  rubric scores. Edit ▸ Undo puts everything back. Checked in a practice
  course; 120 kit tests pass.
- **Late penalty** (2026-12-09): a "Late (−5 points)" checkbox at the top
  of the rubric panel. The rubric scores as normal; the total loses 5
  points (never below 0). The penalized total shows in the rubric header
  (in red, with "Rubric 68 − 5" beside the checkbox), the class list, the
  D2L grade CSV, and the feedback PDF (Rubric, Late penalty, and Total
  lines). In the student's Excel rubric workbook, the Final Paper Grade
  formula takes the 5 points off and a "Late: −5 points" note sits beside
  it; exporting again after unchecking puts the plain formula back. Each
  round of a lab is marked separately. Undo and backups keep it, and
  courses saved before this opened unchanged. 126 kit tests pass.
- **Needs Improvement on 1-point items** (2026-12-10): scores are in steps
  of 0.5, so on a 1-point item Needs Improvement is 0.5 and is scored as
  soon as it's clicked (or 2 is pressed), with no points to type. Items
  worth more still ask for the points.
- **Darker lines between rubric items** (2026-12-10): the line under each
  rubric item is a little darker (shade A of three tried), so items are
  easier to tell apart.
- **Under the file name**, the window showed "Untitled Course" because
  that's the course's name until one is typed in Course Settings ▸
  General. That placeholder is no longer shown; a named course still shows
  its name and term.
- **Notes on comments deleted from the comment list** (2026-12-10): a
  comment placed on a paper whose bank comment was deleted keeps its note
  items. Edit Note and Remove Note (and the note field in the editor) now
  show for any comment that has a note, linked or not.
- **Student rubric workbook names** (2026-12-10): each student's workbook
  is named with the student's name followed by the rubric workbook's name,
  for example "Bobcat, Bob 211 - Rubrics 202630.xlsx". The part after the
  name comes from the rubric workbook imported into the course, so it
  follows next term's workbook. A workbook already saved as
  "Bobcat, Bob.xlsx" is renamed on the next export (its filled-in tabs
  kept, no second copy).
- **Data file and research tracker check** (2026-12-10): importing a D2L
  folder or zip now looks through each student's other files for the
  data file and the research tracker.
  - *How it decides:* a spreadsheet or PDF with "tracker" in its name, or
    whose first column is headed "Article link", is the tracker. Another
    spreadsheet with numbers in it, or a PDF that's mostly numbers, is the
    data file. An Excel file wins over a PDF. Anything else is kept as an
    other file, as before. On your real Lab 3 download it found 3 Excel
    data files, 2 Excel trackers, and 1 data file sent as a PDF, and took
    none of the reports for either.
  - *Not kept:* the two files are left out of the course; only "handed
    in", "handed in as a PDF", or "missing" is saved for each student and
    round. A data file sent as a PDF is no longer picked as the report to
    grade.
  - *Import preview:* new Data File and Research Tracker columns show
    Excel, PDF, or Missing. Click one to change it: pick another of the
    student's files, Not Handed In, or Handed In Some Other Way. A file
    switched to neither goes back to Other Files (and can be chosen as the
    report). The summary after Import says how many came without each
    file.
  - *Rubric:* on Import, "Excel File is submitted, clearly labeled, and
    calculations are present" and "Research Tracker is submitted on D2L"
    are scored Proficient when the file is marked handed in and
    Unsatisfactory when it's missing, in labs whose rubric has them. These
    are normal scores (change them as usual; Undo takes them back with the
    import). An item already scored is left alone, and the student still
    shows as not started.
  - *Class list:* "No data" or "No tracker" in orange at the end of a
    student's line (hover for details, including "handed in as a PDF").
    The right-click and "…" menus have Data File Handed In and Research
    Tracker Handed In switches, one undo step each; they change only the
    mark, not the rubric.
  - *Which labs:* Course Settings ▸ Labs has Data file and Tracker
    checkboxes for each lab. To start, every lab expects the data file,
    and a lab expects the tracker when its rubric has the tracker item
    (Lab 2, Lab 3 full, and Proposal). A lab without the checkbox shows no
    column or mark for that file.
  - Checks: 140 kit tests pass (new: spotting the files in Excel, CSV, and
    PDF, your real download's files, the import preview's choices, scoring
    on import, Undo and backups of the marks, and the workbook names), and
    `.test-runs` is empty afterward. Tried in a practice course with an
    anonymized download: the preview found each file, the hand changes
    worked, 8 rubric items were scored, and the class list menus and
    Course Settings checkboxes worked with Undo.
- **Sample Course** (2026-12-10): an invented BIO 211 section in
  `Testing/Sample Course`, for trying the app and for its tests.
  - *Contents:* the 7 practice students (Group A: Steve, Carol, Bob;
    Group B: Gino, Sarah, Angela, Doug, with lab partners); a D2L grade
    export; copies of the rubric workbook and both comment lists; and D2L
    downloads for Lab 1, the Lab 2 draft, the Lab 2 resubmission, and
    Lab 3, one per lab group, each as D2L's zip and as the unzipped folder.
  - *Reports:* PDFs in 12 pt Georgia, double spaced, 1-inch margins, with
    Excel-style charts pasted in as pictures. They follow the layout of
    real Lab 2 and Lab 3 reports but every word, number, and reference is
    made up.
  - *Mistakes and edge cases:* planted to match the comment lists
    (Methods as a list of steps, p-value explanations, graph titles as
    figure titles, no error bars, wrong font, missing citations or AI
    statement). The downloads include a draft uploaded with a final, a
    data file and a tracker sent as PDFs, missing files, a Word-only
    report, late work, and students who didn't resubmit. The folder's
    README lists them as an answer key, with steps for new users.
  - *Data:* each lab group has its own seeded data. Statistics in the
    reports are computed from it (ANOVA, t-tests, Michaelis-Menten and
    Lineweaver-Burk fits), and the Excel files have the formulas.
  - *Remaking it:* `python3 -I Tools/SampleCourse/make_sample_course.py`
    makes the same files every time.
  - *Tests now use it* instead of real student files. The one file kept
    from a real report is a single page that reuses only a Word PDF's
    fonts, with invented text. It loses its text when redrawn, which tests
    adding comments to a student's own pages. 140 kit tests pass.
- **Resubmissions keep the draft's data file and tracker** (2026-12-10):
  a resubmission download often has only the revised report. A data file
  or tracker marked handed in on the first submission (as Excel or as a
  PDF) now counts for the resubmission too. The import preview shows
  "With draft", and its menu has "Handed In with the First Submission" so
  it can be changed. A file in the resubmission download still wins.
  Pairing a row with another student updates the marks to that student's
  draft. Tried in the app with the Sample Course's Lab 2 Group B: Angela's
  and Doug's resubmissions no longer show missing files.
- **Feedback PDFs in a folder per lab group** (2026-12-10): D2L has a
  separate assignment for each lab group in Labs 1–3 (such as
  "SDH - Lab 3 Report - Group A"), so the export puts those labs' feedback PDFs in "Group A"
  and "Group B" folders inside the lab's feedback folder, ready to upload
  to each group's assignment. The Independent Project and the Intro
  report have one assignment for everyone and stay in one folder.
  - *How it decides:* a lab is split when the gradebook has a separate
    column per group for it (and round, so the Lab 2 resubmission too).
    A course without a gradebook goes by the lab's name ("Lab 1"–"Lab 3").
    Nothing is split when the students aren't in more than one group.
  - Students without a group stay in the main folder. A copy left by an
    earlier export (in the main folder or another group's folder) is
    removed, so no one is uploaded twice. The message after export names
    the group folders.

- **Resubmission scores to review** (2026-12-10): a resubmission starts
  with the first submission's rubric scores. A copied score below the
  item's top score is now light orange instead of gray, so the items the
  student lost points on stand out. Copied top scores (Proficient, or full
  points) and checks look like any other score. Setting a score on the
  resubmission, even the same one again, makes it gray. These items don't
  count as left to score, and Mark as Done doesn't warn. Undo keeps the
  mark. Resubmissions started before this update show no orange.
- **Deleting several reports, or a whole lab's** (2026-12-10): Course
  Settings ▸ Labs ▸ Manage Reports… lists the selected lab's students who
  have a report, scores, or comments, for the first submission or the
  resubmission. Check students one by one, Select All, or Select Group,
  then Delete. Each student starts over: the report, rubric scores, placed
  comments, other files, data file and tracker marks, and late mark go.
  The confirmation says how many have scores, comments, or are done. The
  rubric stays, and Edit ▸ Undo brings everything back, reports included.
- **Importing scores from the student workbooks** (2026-12-10): Course
  Settings ▸ Labs ▸ Import Scores… reads each student's rubric workbook
  (the ones Export for D2L fills in) and puts the lab's scores back, for
  when the course file loses them. The gradebook CSV only has totals, so
  the workbooks are what's read. It shows each student's workbook total
  beside the app's, and starts with the students whose totals differ
  checked. Items are found by the same row matching as the export; the
  late penalty and comments aren't in the workbooks, so they aren't
  restored. Undo takes it back.
  - *Checked:* on the Sample Course, outside the app (your copy was
    open): 5 resubmissions each flagged the 14 of 42 items below the top
    score; deleting all 7 drafts left the resubmissions; importing from
    the workbooks restored all 7 totals exactly. 148 kit tests pass.
- **Students who didn't resubmit keep their first grade** (2026-12-10):
  exporting the resubmission round now has a switch, on by default,
  "Students who didn't resubmit (N)". Those students get a resubmission
  with their first-round scores and late mark and no report, so their
  feedback PDF is just the rubric, the gradebook CSV puts their first
  grade in the Resubmit column, and their workbook gets the resubmission
  tab. It's marked done when the first was, and the scores aren't shown
  for review. The PDF's name uses the student's D2L number and the
  group's resubmission assignment number (from the resubmissions that
  came in), so it matches D2L. Undo takes it back.
- **The gradebook is remembered** (2026-12-10): choosing a gradebook
  export, a folder, or the rubric workbook in Export for D2L (or a folder
  in Import Scores) didn't mark the course as edited, so closing the
  course lost it and the next export asked again. They're now saved like
  any other change. The Gradebook CSV switch starts off until the course
  has its gradebook's columns, so it never holds up an export.
  - *Checked:* in a separate test copy of the app on the Sample Course's
    Lab 2: the gradebook choice survived closing and reopening, and the
    resubmission export gave Gino and Sarah (who didn't resubmit)
    rubric-only PDFs, 41.5 in the Group B Resubmit column, and
    resubmission tabs. 149 kit tests pass.
- **Reports keep their place** (2026-12-10): clicking to another
  student and back opens their report where you left it, at the same
  line, instead of at the top. Each window remembers the spot for every
  report you've looked at until the course is closed. The page number
  under the report also no longer shows the last report's page for a
  moment after switching.
  - *Checked:* in a separate test copy of the app on the Sample Course:
    Angela's report scrolled to page 3, then Carol's, then back to
    Angela's at the same text on page 3; Carol's opened at the top.
- **Text selection no longer gets stuck** (2026-12-10): after going from
  a long report to a shorter one, PDFKit could keep the long report's
  page number, a page the shorter report doesn't have. Its zoom could
  stay from the old report too. Text then couldn't be highlighted
  (scrolling still worked) until the app was restarted. It happened most
  when the switch was made while Lab Grader wasn't the front app. Each
  report now starts PDFKit on its own first page (or on the page you
  left it at), and a click on the report puts a stuck page number right
  first, without moving the report.
  - *Checked:* found in the user's course (a 9-page report with PDFKit on
    page 12), and made to happen in a test copy on the Sample Course by
    going from Angela's 7-page report, scrolled to the end, to Bob's
    shorter one. With the fix PDFKit is on Bob's page 1.

- **Faster switching between reports** (2026-12-11): going to the next
  or previous student now takes about 100–125 ms, down from 240–300 ms.
  Timings on a practice course (28 students, 9–14 page reports, 12
  comments each, a 43-item rubric) showed most of the time went to
  redrawing the window, not to opening the PDF. Opening the PDF took
  under 1 ms; laying out comments took 1 ms.
  - The rubric panel was rebuilt from scratch for every student (about
    90 ms). It's now kept and only its scores change. It still starts at
    the top with nothing selected and no half-typed points.
  - Reading every line of the report to find its text column took 10–25
    ms. That's now done once per report, and the students just before
    and after are read in the background ahead of time.
  - The sidebar searched the rubric for every student's row to see which
    files the lab expects; that's now done once. Sorting students reads
    each name once instead of at every comparison.
  - Before → after (ms): from the command to the new report 37–57 → 26–35;
    reading the report's lines 11–25 → 0; redrawing 165–196 → 63–81;
    total 238–302 → 100–125.
  - *Checked:* in a separate test copy of the app (Release build) on that
    practice course: the rubric panel goes back to the top with nothing
    selected for each student, reports still reopen where you left them,
    and text can still be selected and commented. 149 kit tests pass.

- **Compare a resubmission with its draft** (2026-12-11): in the
  Resubmission round, the bar under the report has two new buttons.
  - **Changes** (View ▸ Show Changes Since Draft, ⌥⌘J): added words are
    underlined with a faint coral tint, a red marker sits where words
    were deleted (pointing at it shows the deleted words), and a thin
    bar in the left margin marks each changed line. Up and down buttons
    (⌥⌘↑ / ⌥⌘↓) step through the changes, with "Change 3 of 55".
  - **Draft Comments** (⌥⌘D): a dashed gray outline shows where each
    draft comment was. Pointing at one shows the comment and whether its
    text was unchanged, revised or removed. The outline goes away once
    that comment is copied.
  - **Copy one student's draft comments**: Grading ▸ Copy Draft Comments
    to Resubmission, or the student's "…" menu. Unchanged text gets the
    comment on the same words, revised text on the new wording, removed
    text as a pin at the deletion marker. The text, note and comment-bank
    link are kept. A copy remembers its draft comment, so nothing is
    copied twice. One Undo takes it back.
  - **Copy for the whole lab**: Course Settings ▸ Labs ▸ Copy Draft
    Comments… lists the students with their draft comment and copied
    counts. Students who resubmitted and have comments left to copy start
    checked; students who didn't resubmit can't be checked. Afterward a
    summary such as "Copied 30 comments for 4 students: 23 on the same
    words, 6 on revised text, 1 as a pin where the text was removed."
    The whole copy is one Undo step.
  - Comment Statistics has a **Copied Forward** column (Times Used is
    still the total), and the summary line splits hand-placed comments
    from copies.
  - Scanned reports, with no text to compare, get a short note instead
    of marks. The toolbar was too full for the two buttons, so they sit
    in the bar under the report, and Show Changes uses ⌥⌘J because ⌥⌘C
    is the Mac's Copy Style shortcut.
  - The comparison runs in the background and takes 15–90 ms per
    student on the Sample Course's Lab 2 reports.
  - *Checked:* 168 kit tests pass (19 new: the Sample Course drafts and
    finals, hyphenated words, a moved paragraph, a full rewrite, a
    scanned PDF, an 18-page comparison, copying each kind, copying
    twice, Undo, statistics, and older course files opening). In a
    separate test copy of the app on a practice course with 7 Lab 2
    students: the marks, outlines and both tips; stepping through
    changes; copying for one student (Steve: 10 on the same words;
    Carol: 7 the same, 3 revised) and Undo; the lab-wide sheet (Carol
    shown as all copied, Gino and Sarah as didn't resubmit, 4 checked),
    its summary and its single Undo; and Comment Statistics.

### Jumps, find, reset and shorter folder names (2026-12-14)

- **"Items left to score" takes you to them.** Clicking "N items left to
  score" selects the next item without a score and scrolls to it, going
  round to the top. Each section's "N left" does the same within its
  section. Check-only items are skipped.
- **Find in the report.** Edit ▸ Find in Report… (⌘F) opens a find bar
  over the report. Matches are highlighted, the current one in orange,
  with "3 of 12" and next and previous buttons (⌘G and ⇧⌘G). Return
  goes to the next match; Escape or Done closes it.
  - Searching ignores case, accents, curly quotes, line breaks and
    hyphens at line ends, so a phrase that wraps is still found.
  - The bar stays open when you move to another student, and searches
    their report. The sidebar's comment search is unchanged.
- **Reset Scores…** in the student's "…" menu and the Grading menu,
  after a confirmation. It clears every score and check, the late mark
  and the done mark; comments stay. In the Resubmission round the report
  goes back to the first round's scores, shown for review again. One
  Undo puts it all back. It only appears when there's something to
  reset.
- **Mark Unscored Items Unsatisfactory** in each section's ⋯ menu,
  below the Proficient option. Unscored items get 0 points; scored
  items and check-only boxes are left alone. Greyed out when nothing is
  left to score. One Undo step.
- **Shorter feedback folder names**: Intro, Lab 1, Draft and Final (Lab
  2), Lab 3 and Proposal.
  - Course Settings ▸ Labs has a folder box for each lab (two for a lab
    with a resubmission). Left blank, it uses the suggested name shown
    in grey; a typed name replaces it. Changes can be undone.
  - If two labs are given the same name, the sheet shows a warning and
    export keeps them apart by adding the short name, such as
    "Lab 1 (Intro)". The same name for both rounds of one lab gets
    "(resubmission)" on the second.
  - The Group A and B folders, the gradebook CSV's name and earlier
    exports are unchanged.
- **Mark as Done.** Still allowed once every scored item has a level;
  check-only boxes stay optional, since an unchecked box can be a real
  answer. One gap was closed: carrying a grade forward for a student
  who didn't resubmit no longer marks the resubmission done if it
  already had unfinished scores of its own. The sidebar only shows the
  status, and ⌥⌘D goes through the same check as the button.
- *Checked:* 180 kit tests pass (12 new: finding text with line breaks,
  hyphens, quotes, accents and ligatures; Unsatisfactory and its Undo;
  reset in both rounds and its Undo; the done mark carried forward;
  folder names, clashes and Undo). In a separate test copy on a practice
  course: the jumps, find with next and "1 of 15", Reset Scores with its
  confirmation and Undo, and the folder boxes. The Unsatisfactory menu
  item was checked by the tests only, since the ⋯ menu can't be opened
  in the background.

### Memory and safety review (2026-12-15)

A review for memory leaks and security problems. Apple's leaks tool found
no leaks in a test copy, through switching students, rounds, Find and
Show Changes. These were fixed:

- **Undo no longer loads every report.** Undoing a change to the whole
  course (starring a comment, editing the comment bank or rubric,
  settings, imports) used to copy every report and handed-in file in the
  course into memory on the first such change, and keep them until the
  window closed. Undo now only keeps track of them, and copies a report
  just before it's replaced or deleted. Undo goes back up to 100 steps.
- **Checking for a report doesn't load it.** The 10-minute backup, the
  sidebar's "No report" labels and several menus read the whole PDF just
  to see whether there was one. They now use the report's ID.
- **Copy Draft Comments** for a whole lab reads each student's two PDFs
  only while comparing them, instead of all at once.
- **Opening a student's other files is safer.** Copies are marked as
  downloaded, so macOS checks them before anything in them can run.
  Only documents, spreadsheets, slides, text and pictures open directly;
  anything else (an app inside a zip, a link file, a script) is shown in
  Finder instead. Invisible characters that can disguise a file's real
  extension are removed from names. Copies older than a day are removed.
- **Damaged or crafted files give an error instead of crashing.**
  Spreadsheets with impossible cell addresses, "zip bombs" that expand
  to gigabytes, and PDFs with impossible numbers in them (for the
  feedback PDF's add-on pages) are refused. The course is saved before
  an export and before reading a D2L download, in case a file stops it.
- **Backups** can be read only by your account. Names in the gradebook
  CSV can't be taken as Excel formulas.
- *Checked:* 192 kit tests pass (12 new: undo without loading reports,
  replaced and deleted reports coming back after saving, the undo limit,
  crafted spreadsheets, zip and PDF stream bombs, ten kinds of damaged
  PDF, file names with direction marks, copies marked and cleaned up,
  CSV names, backup permissions). The test copy opened a practice
  course with 0 leaks.

## For the next update

Nothing planned yet.


## Later ideas (optional)

- Accept Word (.docx) submissions by converting them to PDF on import.
- **Side-by-side draft and resubmission** (maybe later; build only when
  asked). Another way to see the draft comments while grading a
  resubmission, beside the single view's dashed outlines. It would use
  the comparison engine from "Compare a resubmission with its draft".
  - The draft shows on the left with your draft comments beside it, as
    in the first round. Each comment has a mark for what happened to
    its words: **Unchanged** (gray), **Revised** (coral) or **Removed**
    (red). An unchanged mark hints the student may have skipped that
    comment.
  - Clicking a draft comment outlines the matching passage on the
    resubmission (right) in blue and scrolls to it. If the passage was
    removed, it scrolls to the deletion marker.
  - New comments are placed on the right only, the same way as now.
  - Nothing from this view goes into the feedback PDFs.

Dropped on 2026-12-03: comparing a student's Lab 1 and Lab 3 feedback.

---

## Decisions log

Settled on 2026-12-02:

- **Rubrics:** read from one Excel workbook that holds the rubrics for all
  labs. The layout will be read from the file once you add it.
- **Comment placement:** as close to the text as possible.
- **Gradebook export:** a CSV that matches your example files.
- **LMS:** D2L, for both collecting and returning work.
- **Submissions:** always typed PDFs, never scanned.
- **Other users:** each instructor runs a separate copy with their own
  students.
- **Comments and scores:** placing a comment never changes a score.
- **Exported file names:** keep the D2L `number-number` prefix, for both
  the commented PDF and the rubric.
- **Non-PDF reports:** rare exceptions. You convert them yourself.

- **Matching students:** by name between the file names and the gradebook,
  using the `Alternating Lab Groups` column to pick the grade column.

- **Two files from one student:** warn, show both, and you choose.
- **Technology:** a native Mac app (Swift, SwiftUI, PDFKit, SwiftData) with
  a polished, standard Mac look.
- **Xcode:** installed at `/Volumes/AI Files/Xcode.app`, where other apps can
  use it too.
- **Rubric scoring:** each item is Unsatisfactory (0 points), Needs
  Improvement (points you type in), or Proficient (full points). Totals
  recalculate automatically.
- **Sample files:** the gradebook, `D2L Names.xlsx`, and the submissions
  download are separate examples of each format. They aren't meant to match
  each other, for example in names or groups. Tests use them only to check
  that each format is read correctly.

All the Phase 0 files are in, and Xcode 26.6 is installed on the `AI Files`
drive (set up 2026-12-02). Phases 1 to 6 are built (Phases 5 and 6 on
2026-12-03), so every planned phase is done. The only idea left is the
optional Word (.docx) import above.
