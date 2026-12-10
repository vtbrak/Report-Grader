"""Makes the Sample Course: a complete, invented BIO 211 section for trying
Lab Grader and for its tests.

    python3 -I Tools/SampleCourse/make_sample_course.py

Writes "Testing/Sample Course" in the project folder (replacing it). The
same files come out every time.
"""

from __future__ import annotations

import csv
import io
import json
import shutil
import sys
import zipfile
from datetime import datetime
from pathlib import Path

sys.dont_write_bytecode = True     # leave no __pycache__ next to the scripts
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import lab1  # noqa: E402
import lab2  # noqa: E402
import lab3  # noqa: E402
from common import STUDENTS, Upload, d2l_zip  # noqa: E402

PROJECT = HERE.parent.parent
OUT = PROJECT / "Testing" / "Sample Course"

ASSIGNMENTS = [
    # folder, D2L assignment name, id per group, downloaded, module, round
    ("Lab 1", "Fractionation - Lab 1 Report", {"A": 4017901, "B": 4017902}, datetime(2026, 9, 15, 8, 15), lab1, None),
    ("Lab 2 Draft", "Photosynthesis - Lab 2 Report", {"A": 4017944, "B": 4017945}, datetime(2026, 9, 29, 9, 2), lab2, False),
    ("Lab 2 Final", "Photosynthesis - Lab 2 Resubmit", {"A": 4017950, "B": 4017951}, datetime(2026, 10, 20, 7, 45), lab2, True),
    ("Lab 3", "SDH - Lab 3 Report", {"A": 4017958, "B": 4017959}, datetime(2026, 11, 19, 8, 30), lab3, None),
]

INSTRUCTOR_FILES = ["211 - Rubrics 202630.xlsx", "211 - Hill QuickMarks.csv", "211 - Turnitin F23 Comments.csv"]


def write_downloads(root: Path) -> list[str]:
    made = []
    for folder, assignment, ids, downloaded, module, final in ASSIGNMENTS:
        target = root / "D2L Downloads" / folder
        target.mkdir(parents=True)
        result, _ = module.uploads(final) if final is not None else module.uploads()
        for group in "AB":
            ups = [Upload(s, when, files) for s, when, files in result if s.group == group]
            name, data = d2l_zip(f"{assignment} - Group {group}", ids[group], downloaded, ups)
            (target / f"{name}.zip").write_bytes(data)
            # Opening the zip in Finder makes a folder of the same name.
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                z.extractall(target / name)
            made.append(f"{folder}/{name}")
    return made


def write_gradebook(root: Path):
    columns = json.loads((HERE / "gradebook_columns.json").read_text())
    intro = {"Steve": "14", "Carol": "11", "Bob": "8.5", "Gino": "15", "Sarah": "12", "Angela": "13.5", "Doug": "Exempt"}
    method_draft = {"Steve": "9", "Carol": "7", "Bob": "", "Gino": "9", "Sarah": "8", "Angela": "9", "Doug": "6"}
    folder = root / "Gradebook"
    folder.mkdir()
    path = folder / "Sample BIO211L-00 Cell Biology Lab_GradesExport_2026-12-10-12-00.csv"
    with path.open("w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(columns)
        for s in sorted(STUDENTS, key=lambda s: s.org_id):
            row = {c: "" for c in columns}
            row["OrgDefinedId"], row["Last Name"], row["First Name"] = s.org_id, s.last, s.first
            row["Alternating Lab Groups"] = f"Group {s.group}"
            for c in columns:
                if c.startswith("Introduction Report Points Grade"):
                    row[c] = intro[s.first]
                elif c.startswith("Lab 1 Draft Method Points Grade"):
                    row[c] = method_draft[s.first]
                elif "Prelab Questions - Group " + s.group in c:
                    row[c] = "2" if s.first != "Bob" else "1"
            row["End-of-Line Indicator"] = "#"
            w.writerow([row[c] for c in columns])


def copy_instructor_files(root: Path, previous: Path | None):
    folder = root / "Rubrics and Comments"
    folder.mkdir()
    for name in INSTRUCTOR_FILES:
        for source in [PROJECT / name, previous / "Rubrics and Comments" / name if previous else None]:
            if source and source.exists():
                shutil.copy2(source, folder / name)
                break
        else:
            print(f"Missing {name}: put it in the project folder and run again.")


def main():
    staging = OUT.with_name("Sample Course (new)")
    shutil.rmtree(staging, ignore_errors=True)
    staging.mkdir(parents=True)
    old = OUT if OUT.exists() else None
    downloads = write_downloads(staging)
    write_gradebook(staging)
    copy_instructor_files(staging, old)
    shutil.copy2(HERE / "README.md", staging / "README.md")
    # A one-page report in a Word PDF's fonts whose text is lost when redrawn,
    # for the test of adding comments to the student's own pages.
    (staging / "For Tests").mkdir()
    shutil.copy2(HERE / "Word PDF that loses text when redrawn.pdf", staging / "For Tests")
    if old:
        shutil.rmtree(old)
    staging.rename(OUT)
    print(f"Made {OUT}")
    for d in downloads:
        print("  ", d)


if __name__ == "__main__":
    main()
