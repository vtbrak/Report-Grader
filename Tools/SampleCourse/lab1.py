"""Lab 1, Fractionation: Methods, Discussion Questions, and Figures, with
a data file and the pre-AI Methods draft students hand in separately."""

from __future__ import annotations

import io
import random
from datetime import datetime

import numpy as np
import openpyxl
from openpyxl.styles import Font

from common import (workbook_bytes, Chart, Look, Report, Student, STUDENTS, anova_p, docx, draw_chart, fmt, p_text, partners, vary)

BSA = [0.0, 0.175, 0.35, 0.7, 1.4]           # mg/mL standards
FRACTIONS = ["P1", "P2", "P3", "S3"]
FRACTION_NAMES = {"P1": "P1 (1,000 × g)", "P2": "P2 (4,000 × g)", "P3": "P3 (15,000 × g)", "S3": "S3"}
TRUE = {  # protein mg/mL, chlorophyll per mg protein (µg/mg), SDH (∆A600/s per mg protein)
    "P1": (3.1, 18.0, 0.0011), "P2": (2.4, 61.0, 0.0018), "P3": (1.6, 9.0, 0.0062), "S3": (4.2, 1.5, 0.0004)}


def make_data(section: str) -> dict:
    rng = np.random.default_rng(111 if section == "A" else 112)
    standard_slope = rng.uniform(0.62, 0.7)
    benches = {}
    for b in (1, 2, 3):
        bench = {"standards": [round(0.05 + standard_slope * c + rng.normal(0, 0.015), 3) for c in BSA]}
        for f in FRACTIONS:
            protein, chl, sdh = TRUE[f]
            protein *= rng.normal(1, 0.12)
            a595 = 0.05 + standard_slope * protein / 10 + rng.normal(0, 0.01)        # diluted 1:10
            chl_ug = chl * protein * rng.normal(1, 0.2)                              # µg/mL
            a652 = chl_ug / 1000 * 36 / 100 * 1.0                                    # A652 of a 1:100 dilution
            sdh_rate = sdh * protein * 0.05 * rng.normal(1, 0.25)                    # 50 µL of fraction
            bench[f] = dict(a595=round(a595, 3), a652=round(a652 + abs(rng.normal(0, 0.003)), 3),
                            rate=round(abs(sdh_rate), 6))
        benches[f"{b}{section}"] = bench
    # what the students calculate
    calc = {}
    for name, bench in benches.items():
        m, b0 = np.polyfit(BSA, bench["standards"], 1)
        rows = {}
        for f in FRACTIONS:
            protein = (bench[f]["a595"] - b0) / m * 10
            chl = bench[f]["a652"] * 100 / 36 * 1000
            rows[f] = dict(protein=protein, chl_per_mg=chl / protein, sdh_per_mg=bench[f]["rate"] / (protein * 0.05))
        calc[name] = dict(slope=m, intercept=b0, rows=rows,
                          r2=float(np.corrcoef(BSA, bench["standards"])[0, 1] ** 2))
    mean = {k: {f: float(np.mean([calc[b]["rows"][f][k] for b in calc])) for f in FRACTIONS}
            for k in ("protein", "chl_per_mg", "sdh_per_mg")}
    sd = {k: {f: float(np.std([calc[b]["rows"][f][k] for b in calc], ddof=1)) for f in FRACTIONS}
          for k in ("protein", "chl_per_mg", "sdh_per_mg")}
    _, p_chl = anova_p([[calc[b]["rows"][f]["chl_per_mg"] for b in calc] for f in FRACTIONS])
    _, p_sdh = anova_p([[calc[b]["rows"][f]["sdh_per_mg"] for b in calc] for f in FRACTIONS])
    return dict(benches=benches, calc=calc, mean=mean, sd=sd, p_chl=p_chl, p_sdh=p_sdh)


def data_xlsx(d: dict, bench: str, labeled=True) -> bytes:
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Fractionation" if labeled else "Sheet1"
    b = d["benches"][bench]
    bold = Font(bold=True)
    ws["A1"] = "BSA standard curve" if labeled else None
    ws["A1"].font = bold
    ws.append(["BSA (mg/mL)", "A595"] if labeled else [])
    for c, a in zip(BSA, b["standards"]):
        ws.append([c, a])
    ws["D2"], ws["E2"] = ("Slope", "=SLOPE(B3:B7,A3:A7)") if labeled else (None, None)
    ws["D3"], ws["E3"] = ("Intercept", "=INTERCEPT(B3:B7,A3:A7)") if labeled else (None, None)
    ws["D4"], ws["E4"] = ("R²", "=RSQ(B3:B7,A3:A7)") if labeled else (None, None)
    start = 10
    if labeled:
        for col, h in enumerate(["Fraction", "A595 (1:10)", "Protein (mg/mL)", "A652 (1:100)", "Chlorophyll (µg/mL)",
                                 "µg chlorophyll / mg protein", "SDH rate (∆A600/s)", "SDH specific activity"], 1):
            ws.cell(start, col, h).font = bold
    for i, f in enumerate(FRACTIONS, start + 1):
        ws.cell(i, 1, f)
        ws.cell(i, 2, b[f]["a595"])
        ws.cell(i, 4, b[f]["a652"])
        ws.cell(i, 7, b[f]["rate"])
        if labeled:
            ws.cell(i, 3, f"=(B{i}-$E$3)/$E$2*10")
            ws.cell(i, 5, f"=D{i}*100/36*1000")
            ws.cell(i, 6, f"=E{i}/C{i}")
            ws.cell(i, 8, f"=G{i}/(C{i}*0.05)")
    if labeled:
        r = start + 7
        ws.cell(r, 1, "Class means (n = 3)").font = bold
        for col, h in enumerate(["Fraction", "Chl/mg mean", "Chl/mg SD", "SDH/mg mean", "SDH/mg SD"], 1):
            ws.cell(r + 1, col, h).font = bold
        for i, f in enumerate(FRACTIONS, r + 2):
            ws.cell(i, 1, f)
            ws.cell(i, 2, round(d["mean"]["chl_per_mg"][f], 2))
            ws.cell(i, 3, round(d["sd"]["chl_per_mg"][f], 2))
            ws.cell(i, 4, round(d["mean"]["sdh_per_mg"][f], 6))
            ws.cell(i, 5, round(d["sd"]["sdh_per_mg"][f], 6))
        ws.cell(r + 7, 1, "ANOVA chlorophyll p ="), ws.cell(r + 7, 2, round(d["p_chl"], 5))
        ws.cell(r + 8, 1, "ANOVA SDH p ="), ws.cell(r + 8, 2, round(d["p_sdh"], 5))
        ws.column_dimensions["A"].width = 22
    return workbook_bytes(wb)


def figures(d: dict, bench: str, style: str):
    c = d["calc"][bench]
    std = d["benches"][bench]["standards"]
    titled = style == "graph_title"
    f1 = draw_chart(Chart("scatter", series=[dict(name="BSA", xs=BSA, values=std)], x_label="BSA Concentration (mg/mL)",
                          y_label="Absorbance (595 nm)", error_bars=False, x_max=1.5,
                          trendline=(c["slope"], c["intercept"], f"y = {c['slope']:.3f}x + {c['intercept']:.3f}   R² = {c['r2']:.3f}"),
                          title="BSA Standard Curve" if titled else ""))
    labels = [FRACTION_NAMES[f].split(" ")[0] for f in FRACTIONS]
    chl = [d["mean"]["chl_per_mg"][f] for f in FRACTIONS]
    chl_sd = [d["sd"]["chl_per_mg"][f] for f in FRACTIONS]
    sdh = [d["mean"]["sdh_per_mg"][f] for f in FRACTIONS]
    sdh_sd = [d["sd"]["sdh_per_mg"][f] for f in FRACTIONS]
    f2 = draw_chart(Chart("bar", labels, [dict(name="Chlorophyll", values=chl, errors=chl_sd)], "Fraction",
                          "Chlorophyll (µg/mg protein)", error_bars=style != "no_error_bars",
                          title="Chlorophyll in each fraction" if titled else ""))
    f3 = draw_chart(Chart("bar", labels, [dict(name="SDH", values=sdh, errors=sdh_sd)], "Fraction",
                          "SDH Specific Activity (∆A600/s/mg)", error_bars=style != "no_error_bars",
                          title="SDH activity in each fraction" if titled else ""))
    if titled or style == "no_error_bars":
        legends = ["<b>Figure 1. BSA standard curve.</b> The standard curve used to find protein.",
                   "<b>Figure 2. Chlorophyll in each fraction.</b> P2 had the most chlorophyll.",
                   "<b>Figure 3. SDH activity in each fraction.</b> P3 had the most SDH activity."]
    else:
        legends = [
            f"<b>Figure 1. Absorbance at 595 nm increased linearly with BSA concentration.</b> Bradford assay of BSA "
            f"standards (0–1.4 mg/mL) gave A<sub>595</sub> = {c['slope']:.3f}(mg/mL) + {c['intercept']:.3f} "
            f"(R<super>2</super> = {c['r2']:.3f}), which was used to calculate the protein in each fraction.",
            f"<b>Figure 2. Chloroplasts were concentrated in the P2 fraction.</b> Chlorophyll per mg protein was highest "
            f"in P2 ({chl[1]:.1f} ± {chl_sd[1]:.1f} µg/mg) and lowest in S3 ({chl[3]:.1f} ± {chl_sd[3]:.1f} µg/mg). "
            f"One-way ANOVA, {p_text(d['p_chl'])}. n = 3. Error bars = SD.",
            f"<b>Figure 3. Mitochondria were concentrated in the P3 fraction.</b> SDH specific activity, a mitochondrial "
            f"marker, was highest in P3 ({fmt(sdh[2], 4)} ± {fmt(sdh_sd[2], 4)} ∆A<sub>600</sub>/s/mg). One-way ANOVA, "
            f"{p_text(d['p_sdh'])}. n = 3. Error bars = SD."]
    return [("Figure 1", f1, legends[0]), ("Figure 2", f2, legends[1]), ("Figure 3", f3, legends[2])]


def methods(level, rng, extra_detail=False):
    if level == "good":
        out = [
            ("Homogenization and Differential Centrifugation", vary("""
Leaves of <i>Spinacia oleracea</i> (10 g, midribs removed) were homogenized in 40 mL of ice-cold grinding buffer
(0.35 M sucrose, 25 mM HEPES-KOH, pH 7.6, 2 mM EDTA) and filtered through four layers of cheesecloth. {The filtrate was
separated|Organelles were separated} by differential centrifugation at 4 °C: 1,000 × g for 5 min (pellet P1),
4,000 × g for 10 min (P2), and 15,000 × g for 20 min (P3), leaving the final supernatant (S3). Each pellet was
resuspended in 2 mL of grinding buffer.""", rng)),
            ("Protein Concentration", vary("""
Protein in each fraction was measured with the Bradford assay. A standard curve was made from bovine serum albumin
(BSA) at 0, 0.175, 0.35, 0.7, and 1.4 mg/mL, and fractions were diluted 1:10 before reading absorbance at 595 nm.
Protein concentration was calculated from the linear regression of the standard curve.""", rng)),
            ("Chlorophyll and SDH Activity", vary("""
Chloroplasts were tracked by chlorophyll, measured at 652 nm in 80% acetone (1:100 dilution) and calculated as
A<sub>652</sub> × 100/36 mg/mL. Mitochondria were tracked by succinate dehydrogenase (SDH) activity: 50 µL of each
fraction was added to 0.1 M phosphate buffer (pH 7.4) with 10 mM succinate, 1 mM sodium azide, and 50 µM DCIP,
and the decrease in A<sub>600</sub> was followed for 3 min.""", rng)),
            ("Data Analysis", vary("""
Chlorophyll and SDH activity were divided by the protein in each fraction to give values per mg protein. Means and
standard deviations of three bench groups were calculated in Excel, and fractions were compared with one-way
ANOVA (α = 0.05).""", rng)),
        ]
        if extra_detail:
            out[0] = (out[0][0], out[0][1] + " The centrifuge tubes were balanced to within 0.1 g on a top-loading balance "
                      "and labeled on the lid and the side with a fine-tip marker so that they could be found again in "
                      "the rotor, and the rotor lid was screwed on tightly before the run was started.")
        return out
    if level == "nostats":
        return [
            ("Fractionation", vary("""
Spinach leaves were homogenized in grinding buffer and filtered through cheesecloth. The filtrate was centrifuged at
increasing speeds to make pellets P1, P2, and P3 and the supernatant S3.""", rng)),
            ("Assays", vary("""
Protein was measured with the Bradford assay using a BSA standard curve. Chlorophyll was measured at 652 nm, and SDH
activity was measured with DCIP at 600 nm.""", rng)),
        ]
    return [
        ("Procedure", vary("""
First we weighed out 10 g of spinach and took the stems out. Then we put it in the blender with the buffer and
blended it. Next we poured it through cheesecloth. Then we spun it in the centrifuge and poured off the supernatant
into a new tube and spun that again faster, and then again. We kept each pellet. Then we did the Bradford assay by
adding 5 mL of Bradford reagent to each tube and waiting 5 minutes and reading it. Then we did the chlorophyll and the
SDH.""", rng)),
    ]


QUESTIONS = [
    "Which fraction contained the most chloroplasts? How do you know?",
    "Which fraction contained the most mitochondria? How do you know?",
    "Why was the activity of each marker divided by the protein in the fraction?",
    "Why were all steps done on ice or at 4 °C?",
    "Why did larger organelles pellet at lower speeds than smaller organelles?",
]


def answers(level, rng):
    full = [
        "P2 had the most chlorophyll per mg of protein, and chlorophyll is found only in chloroplasts.",
        "P3 had the highest SDH specific activity, and SDH is found only in the inner mitochondrial membrane.",
        "Dividing by protein shows how enriched each fraction is in the marker, instead of how much material it has in total.",
        "Cold slows proteases and keeps enzymes like SDH from losing activity before they are measured.",
        "Larger, denser particles feel more force and sediment faster, so nuclei and chloroplasts pellet before mitochondria.",
    ]
    brief = ["P2.", "P3 because it had SDH.", "To normalize.", "So nothing breaks down.", "Because they are bigger."]
    return [vary(a, rng) for a in full] if level == "full" else brief


PROFILES = {
    "Steve": dict(methods="good", answers="full", figs="good", refl="good", ai="none", file="Spider Lab 1 Fractionation.pdf",
                  data="Spider fractionation data.xlsx", draft=("Spider methods draft (pre-AI).docx", "docx"), when=(9, 14, 21, 3)),
    "Carol": dict(methods="list", answers="full", figs="good", refl="ok", ai="vague", file="Lab 1 report Carol Cake.pdf",
                  data="fractionation data.xlsx", draft=("Methods draft before AI.pdf", "pdf"), when=(9, 14, 23, 20)),
    "Bob": dict(methods="list", answers="brief", figs="no_error_bars", refl="weak", ai="missing", file="lab1.pdf",
                data="Book1.xlsx", raw=True, draft=None, look=Look(font="Times", spacing=1.0), when=(9, 15, 0, 12)),
    "Gino": dict(methods="good", extra=True, answers="full", figs="good", refl="good", ai="none", file="Ocotpus_Lab1.pdf",
                 data="Ocotpus_Lab1_data.xlsx", draft=("Ocotpus_Lab1_methods_preAI.docx", "docx"), when=(9, 13, 15, 40)),
    "Sarah": dict(methods="nostats", answers="full", figs="good", refl="ok", ai="none", file="Snake Lab 1.pdf",
                  data="Lab 1 data.xlsx", draft=("pre-AI methods.docx", "docx"), when=(9, 14, 22, 48)),
    "Angela": dict(methods="good", answers="full", figs="graph_title", refl="good", ai="prompts",
                   file="Anaconda - Lab 1 Fractionation.pdf", data="Anaconda - Lab 1 data.xlsx",
                   draft=("Anaconda - Methods draft.docx", "docx"), when=(9, 12, 19, 55)),
    "Doug": dict(methods="list", answers="brief", figs="graph_title", refl="weak", ai="missing", file="Lab 1 report.docx",
                 word_only=True, data="lab 1.xlsx", draft=None, when=(9, 14, 23, 57)),
}


def reflection(level, ai, rng):
    text = {"good": vary("""This was my first time writing a Methods section, so I {compared my draft|checked my draft} against the rubric one
subheading at a time. I cut most of the steps about handling equipment and kept the concentrations and speeds someone
would need to repeat the experiment. Next time I will start my figures earlier.""", rng),
            "ok": "I wrote the Methods first and then did the figures. The figure legends were confusing at first.",
            "weak": "I did the report."}[level]
    ai_text = {"none": "AI statement: I did not use generative AI.",
               "prompts": "AI statement: I used ChatGPT to check that my Methods were in past tense. Prompt: \"Change any "
                          "present tense verbs in this paragraph to past tense.\"",
               "vague": "AI statement: I used AI to help reword some sentences.", "missing": ""}[ai]
    return text + ("\n\n" + ai_text if ai_text else "")


def build_report(s: Student, v: dict, d: dict) -> tuple[bytes, list[str]]:
    rng = random.Random(f"{s.name}-lab1")
    look = v.get("look", Look())
    r = Report(look)
    title = ("Differential Centrifugation Separates Chloroplasts and Mitochondria from <i>Spinacia oleracea</i> Leaves"
             if v["methods"] == "good" else "Lab 1 Fractionation")
    r.title_block(title, ", ".join([s.name] + [p.name for p in partners(s)]))
    r.h("Methods")
    plain = []
    for heading, text in methods(v["methods"], rng, v.get("extra", False)):
        r.sub(heading) if look.font == "Georgia" else r.h(heading)
        r.p(text)
        plain += [f"# {heading}", text]
    r.h("Discussion Questions")
    for i, (q, a) in enumerate(zip(QUESTIONS, answers(v["answers"], rng)), 1):
        r.p(f"<b>{i}.</b> {q}", plain=True)
        r.p(a, plain=True)
    r.page_break()
    for label, png, legend in figures(d, s.bench if s.bench in d["calc"] else list(d["calc"])[0], v["figs"]):
        r.figure(label, png, legend)
        r.space(18)
    r.h("Writing Reflection")
    r.p(reflection(v["refl"], v["ai"], rng))
    return r.pdf(title=f"Lab 1 {s.last}", author=s.name), plain


def methods_draft(s: Student, kind: str) -> bytes:
    """The first draft of the Methods, written before using AI."""
    text = ["# Methods (draft before AI)",
            "We homogenized spinach leaves and spun them in the centrifuge at different speeds to get P1, P2, P3 and S3.",
            "Then we measured protein with the Bradford assay and chlorophyll and SDH in each fraction."]
    if kind == "docx":
        return docx(text)
    r = Report()
    r.h("Methods (draft before AI)")
    r.p(" ".join(text[1:]))
    return r.pdf(title="Methods draft", author=s.name)


def uploads():
    data = {sec: make_data(sec) for sec in "AB"}
    out = []
    for s in STUDENTS:
        v = PROFILES[s.first]
        d = data[s.group]
        bench = f"1{s.group}" if s.bench not in d["calc"] else s.bench
        pdf, plain = build_report(s, v, d)
        if v.get("word_only"):
            files = [(v["file"], docx([p.replace("<i>", "").replace("</i>", "") for p in plain]))]
        else:
            files = [(v["file"], pdf)]
        if v.get("draft"):
            name, kind = v["draft"]
            files.append((name, methods_draft(s, kind)))
        files.append((v["data"], data_xlsx(d, bench, labeled=not v.get("raw"))))
        month, day, hour, minute = v["when"]
        out.append((s, datetime(2026, month, day, hour, minute), files))
    return out, data
