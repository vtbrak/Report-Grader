# Sample Course for Lab Grader

This folder is a complete practice section of BIO 211 Cell Biology Lab. Use it
to try every part of Lab Grader without real student work.

**Everything here is made up:**
- The students are invented.
- The data come from a random number generator.
- The journal articles cited in the reports don't exist. Their DOIs start
  with 10.5555, a prefix reserved for examples.
- The Discussion Questions were written for this sample, not taken from the
  lab manual.

The only real files are the instructor's rubric workbook and comment lists,
in **Rubrics and Comments**.

## What's here

| Folder | What it is |
|---|---|
| Gradebook | A D2L grade export for the 7 students, with their lab groups. Import it as the class list, and use it again when exporting grades. |
| Rubrics and Comments | The rubric workbook (one tab per lab) and two comment lists to import into the Comment Bank. |
| D2L Downloads | One download per assignment and lab group, laid out the way D2L gives them to you. Each comes as the `.zip` from D2L and as the folder Finder makes when you open the zip. Lab Grader takes either one. |

The downloads:

| Folder | D2L assignment | Round |
|---|---|---|
| Lab 1 | Fractionation - Lab 1 Report - Group A / Group B | First |
| Lab 2 Draft | Photosynthesis - Lab 2 Report - Group A / Group B | First (draft) |
| Lab 2 Final | Photosynthesis - Lab 2 Resubmit - Group A / Group B | Resubmission |
| Lab 3 | SDH - Lab 3 Report - Group A / Group B | First |

## The students

| Student | Lab group | Partners (same bench, same data) |
|---|---|---|
| Steve Spider | Group A | Carol Cake, Bob Bobcat |
| Carol Cake | Group A | Steve Spider, Bob Bobcat |
| Bob Bobcat | Group A | Steve Spider, Carol Cake |
| Gino Ocotpus | Group B | Sarah Snake |
| Sarah Snake | Group B | Gino Ocotpus |
| Angela Anaconda | Group B | Doug Dog |
| Doug Dog | Group B | Angela Anaconda |

The two lab groups did their experiments on different days, so their data
and results differ:
- In Lab 2, Group A found a clear effect of light. Group B's results were not
  significant.
- In Lab 3, both groups found the expected kinetics.

## Trying the app

1. **File ▸ New Course.** Name it in Course Settings.
2. **File ▸ Import ▸ Rubrics from Excel…:** choose the rubric workbook and
   pick the Lab 1, Lab 2, and Lab 3 full tabs. In Course Settings ▸ Labs,
   turn on Resubmission for Lab 2.
3. **File ▸ Import ▸ Class List (CSV)…:** choose the file in **Gradebook**.
4. **File ▸ Import ▸ Comment List (CSV)…:** choose one or both comment lists.
5. **File ▸ Import ▸ Submissions from D2L (Folder or ZIP)…:** choose a
   download from **D2L Downloads**.
   - The preview shows each student's report, data file, and research
     tracker. Missing files are marked, and the "submitted" rubric items are
     scored for you.
   - A **Lab 2 Final** download goes in as the resubmission round, because
     its name says "Resubmit".
6. Grade: highlight text, add comments from the Comment Bank, and score the
   rubric.
7. **File ▸ Export:** make the feedback PDFs, the grade CSV for D2L, and the
   students' rubric workbooks.

## Answer key: what was planted

Each report was written with problems that match comments in the comment
lists, so there is something to find.

### Edge cases in the downloads

| Lab | Student | What happens |
|---|---|---|
| Lab 1 | Carol | Handed in a second PDF, her pre-AI Methods draft. The app picks the bigger PDF (her report) and lets you choose. |
| Lab 1 | Doug | Handed in his report as a Word file only, so there is no PDF to grade. |
| Lab 1 | Bob | No pre-AI Methods draft. His data file has no labels or calculations. |
| Lab 2 Draft | Bob | No research tracker. He listed no partners. |
| Lab 2 Draft | Doug | No data file. Handed in 41 minutes after the deadline. |
| Lab 2 Final | Gino, Sarah | Did not resubmit. |
| Lab 2 Final | Bob | Added his research tracker. |
| Lab 3 | Gino | Uploaded an early draft along with his final report. |
| Lab 3 | Carol | Handed in her data file as a PDF. |
| Lab 3 | Doug | Handed in his research tracker as a PDF. |
| Lab 3 | Bob | No research tracker. |
| Lab 3 | Sarah | Handed in two days late. Try the Late checkbox. |

### Writing, by student

- **Steve Spider:** a strong writer.
  - Lab 2 draft: Figure 1's legend has no n.
  - Lab 2 final: fixes that and lists the AI prompts he used.
  - Lab 3: a model report with grouped multi-panel figures.
- **Carol Cake:** average.
  - Methods read like a list of steps, with tube numbers and volumes instead
    of final concentrations.
  - Lab 2 draft: figure titles describe the graph instead of the result.
  - Lab 2 final: rewrites the Methods.
  - Lab 3: splits the multi-panel figures across pages.
- **Bob Bobcat:** weak.
  - Formatting: Times New Roman, not double spaced.
  - Lab 2 draft: title doesn't explain the study, and the Introduction is
    short and has no citations.
  - Results are a list of numbers. Answers are one line with no citations.
  - Citations: he cites the lab manual.
  - Figures: no legends, chart titles inside the graphs, no error bars.
  - No AI statement.
  - Lab 3: every error bar is the same size.
- **Gino Ocotpus:** strong.
  - Lab 1 and Lab 2 Methods include too much detail about equipment.
- **Sarah Snake:** average.
  - Results explain what a p-value means and point out differences that
    aren't significant.
  - Citations are missing parts.
  - Figure legends have no n.
- **Angela Anaconda:** good.
  - Lab 2 draft: short Introduction, and graph titles used as figure titles.
  - Lab 2 final: fixes both.
  - Lab 3: Discussion blames error instead of comparing with the literature.
- **Doug Dog:** weak.
  - Writes as a student ("our group", "the class decided").
  - Lab 2 draft: figures sit inside the Results instead of at the end, with
    no error bars.
  - No AI statement.
  - Lab 3: figures inside the Results again.

## Making it again

The folder is made by a script in the app's project:

```
python3 -I Tools/SampleCourse/make_sample_course.py
```

It writes the same files every time. It replaces this folder, so keep any
practice course you made somewhere else.
