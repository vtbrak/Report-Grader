"""Lab 3, Succinate dehydrogenase (SDH): a full report with enzyme kinetics
and malonate inhibition, data files, and research trackers."""

from __future__ import annotations

import io
import random
from datetime import datetime

import numpy as np
import openpyxl
from openpyxl.styles import Font

from common import (workbook_bytes, BLUE, ORANGE, Chart, Look, Ref, Report, Student, STUDENTS, anova_p, combine_panels, draw_chart,
                    fmt, p_text, partners, slope, table_pdf, tracker_rows, TRACKER_HEADER, tracker_xlsx, ttest_p, vary)

TIMES = [0, 60, 120, 180]
SUCCINATE = [0.0, 0.33, 1.66, 3.33, 16.6, 33.3]          # mM
MALONATE = 1.67                                           # mM
VMAX, KM, KI = 0.0021, 1.5, 0.40

REFS = [
    Ref("Okonkwo & Price, 2017", "Okonkwo, E. I., & Price, D. W.", 2017,
        "Succinate dehydrogenase links the citric acid cycle to the electron transport chain",
        "Mitochondrial Biochemistry Reviews", "29", "88–104", "10.5555/mbr.2017.0290",
        "Reviewed the structure of complex II and how it passes electrons from succinate to ubiquinone.",
        "SDH oxidizes succinate to fumarate and passes the electrons through FAD and iron-sulfur clusters "
        "to ubiquinone, making it part of both the citric acid cycle and the electron transport chain.",
        "Introduction and Figure 1", "Bos taurus heart mitochondria"),
    Ref("Haddad et al., 2019", "Haddad, R., Lindgren, P., & Osei, K.", 2019,
        "Kinetic constants of succinate dehydrogenase in rodent liver mitochondria",
        "Journal of Enzyme Kinetics", "54", "411–420", "10.5555/jek.2019.0541",
        "Measured the Km and Vmax of SDH in isolated mouse and rat liver mitochondria with a DCIP assay.",
        "SDH from mouse liver had a Km for succinate of 1.3 ± 0.2 mM, and activity was saturated above "
        "about 10 mM succinate.", "Table 2", "Mus musculus liver"),
    Ref("Ferreira & Tan, 2015", "Ferreira, L. M., & Tan, W.", 2015,
        "Malonate is a classic competitive inhibitor of complex II",
        "Biochemical Methods in Botany", "7", "55–63", "10.5555/bmb.2015.0074",
        "Tested how malonate changes SDH activity at low and high succinate concentrations.",
        "Malonate slowed SDH strongly at low succinate but had little effect at high succinate, raising the "
        "apparent Km without changing Vmax, as expected for a competitive inhibitor.", "Figure 3",
        "Sus scrofa heart mitochondria"),
    Ref("Whitcombe et al., 2021", "Whitcombe, A. J., Moreno, S., & Bhatt, N.", 2021,
        "Inherited loss of succinate dehydrogenase and its consequences for cell metabolism",
        "Cell Metabolism Perspectives", "13", "201–219", "10.5555/cmp.2021.0133",
        "Reviewed diseases caused by mutations in the SDH subunits.",
        "Loss of SDH causes succinate to build up, which disrupts oxygen sensing and is linked to "
        "paragangliomas and to Leigh syndrome.", "Discussion", "Human patients and cell lines"),
    Ref("Greaves & Abara, 2018", "Greaves, T., & Abara, U.", 2018,
        "Why Lineweaver-Burk plots distort enzyme kinetic constants",
        "Journal of Enzyme Kinetics", "53", "77–85", "10.5555/jek.2018.0533",
        "Compared kinetic constants estimated by nonlinear fitting and by Lineweaver-Burk plots.",
        "Because the double-reciprocal plot gives the most weight to the slowest reactions, it often "
        "overestimates Km and Vmax compared with fitting the Michaelis-Menten equation directly.", "Figure 2",
        "Purified enzymes (simulation and data sets)"),
]
LAB_MANUAL = "Department of Biology. (2026). <i>BIO 211 Cell Biology Laboratory Manual</i>. Succinate Dehydrogenase, pp. 31–42."


# ------------------------------------------------------------------- data

def mm(s, vmax=VMAX, km=KM):
    return vmax * s / (km + s)


def fit_mm(xs, ys):
    """Least-squares Michaelis-Menten fit: (Vmax, Km)."""
    best = None
    for km in np.linspace(0.05, 15, 3000):
        f = np.array(xs) / (km + np.array(xs))
        vmax = float(np.dot(ys, f) / np.dot(f, f))
        err = float(np.sum((np.array(ys) - vmax * f) ** 2))
        if best is None or err < best[0]:
            best = (err, vmax, float(km))
    return best[1], best[2]


def make_data(section: str) -> dict:
    rng = np.random.default_rng(311 if section == "A" else 312)
    benches = {}
    conditions = [f"{s} mM" for s in SUCCINATE] + ["1.66 mM + malonate", "16.6 mM + malonate"]
    for b in (1, 2, 3):
        speed = rng.normal(1, 0.15)
        bench = {}
        for cond in conditions:
            s = float(cond.split()[0])
            rate = mm(s) if "malonate" not in cond else VMAX * s / (KM * (1 + MALONATE / KI) + s)
            rate = rate * speed * max(0.3, rng.normal(1, 0.2)) + (0.00004 if s == 0 else 0)
            a0 = rng.uniform(1.2, 1.7)
            bench[cond] = [round(a0 - rate * t + rng.normal(0, 0.012), 3) for t in TIMES]
        benches[f"{b}{section}"] = bench
    v0 = {name: {c: abs(slope(TIMES, r)) for c, r in bench.items()} for name, bench in benches.items()}
    mean = {c: float(np.mean([v0[b][c] for b in v0])) for c in conditions}
    sd = {c: float(np.std([v0[b][c] for b in v0], ddof=1)) for c in conditions}
    subs = [f"{s} mM" for s in SUCCINATE]
    _, p_sub = anova_p([[v0[b][c] for b in v0] for c in subs])
    _, p_low = ttest_p([v0[b]["1.66 mM"] for b in v0], [v0[b]["1.66 mM + malonate"] for b in v0])
    _, p_high = ttest_p([v0[b]["16.6 mM"] for b in v0], [v0[b]["16.6 mM + malonate"] for b in v0])
    xs = SUCCINATE[1:]
    ys = [mean[f"{s} mM"] for s in xs]
    vmax, km = fit_mm(xs, ys)
    lb_m, lb_b = np.polyfit([1 / x for x in xs], [1 / y for y in ys], 1)
    return dict(section=section, benches=benches, conditions=conditions, v0=v0, mean=mean, sd=sd, p_sub=p_sub,
                p_low=p_low, p_high=p_high, vmax=vmax, km=km, lb=(float(lb_m), float(lb_b)),
                lb_vmax=float(1 / lb_b), lb_km=float(lb_m / lb_b), protein=round(float(rng.uniform(1.8, 2.6)), 2))


def data_rows(data: dict) -> list[list]:
    rows = []
    for bench, readings in data["benches"].items():
        for cond, values in readings.items():
            rows.append([bench, cond] + values + [round(data["v0"][bench][cond], 6)])
    return rows


def data_xlsx(data: dict, labeled: bool = True) -> bytes:
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "SDH data" if labeled else "Sheet1"
    header = ["Group", "Reaction", "0 s", "60 s", "120 s", "180 s", "V0 (∆A600/s)"]
    ws.append(header if labeled else header[2:6])
    if labeled:
        for c in ws[1]:
            c.font = Font(bold=True)
    for i, row in enumerate(data_rows(data), 2):
        if labeled:
            ws.append(row[:6] + [f"=ABS(SLOPE(C{i}:F{i},$C$30:$F$30))"])
        else:
            ws.append(row[2:6])
    if labeled:
        ws["B30"] = "Time (s)"
        for col, t in zip("CDEF", TIMES):
            ws[f"{col}30"] = t
        ws["I1"], ws["J1"], ws["K1"] = "Reaction", "Mean V0", "SD"
        for j, cond in enumerate(data["conditions"], 2):
            ws.cell(j, 9, cond)
            ws.cell(j, 10, round(data["mean"][cond], 6))
            ws.cell(j, 11, round(data["sd"][cond], 6))
        ws["I12"], ws["J12"] = "Michaelis-Menten fit Vmax", round(data["vmax"], 6)
        ws["I13"], ws["J13"] = "Michaelis-Menten fit Km (mM)", round(data["km"], 3)
        ws["I14"], ws["J14"] = "Lineweaver-Burk Vmax", round(data["lb_vmax"], 6)
        ws["I15"], ws["J15"] = "Lineweaver-Burk Km (mM)", round(data["lb_km"], 3)
        ws["I17"], ws["J17"] = "ANOVA succinate, p =", round(data["p_sub"], 5)
        ws["I18"], ws["J18"] = "t-test 1.66 mM ± malonate, p =", round(data["p_low"], 5)
        ws["I19"], ws["J19"] = "t-test 16.6 mM ± malonate, p =", round(data["p_high"], 5)
        ws.column_dimensions["B"].width = 20
        ws.column_dimensions["I"].width = 32
    return workbook_bytes(wb)


def data_pdf(data: dict) -> bytes:
    """The data file saved as a PDF instead of an Excel file."""
    return table_pdf("SDH data", ["Group", "Reaction", "0 s", "60 s", "120 s", "180 s", "V0 (∆A600/s)"], data_rows(data))


# ----------------------------------------------------------------- figures

def figures(d: dict, style: str) -> list[tuple[str, bytes, str]]:
    """style: good, separate_panels, graph_title, wrong_error_bars, no_n."""
    subs = [f"{s} mM" for s in SUCCINATE]
    means = [d["mean"][c] for c in subs]
    sds = [d["sd"][c] for c in subs]
    if style == "wrong_error_bars":
        sds = [float(np.mean(sds))] * len(sds)          # one value for every bar
    titled = style == "graph_title"
    f1 = draw_chart(Chart("bar", [f"{s:g}" for s in SUCCINATE], [dict(name="V0", values=means, errors=sds)],
                          "Succinate Concentration (mM)", "Initial Reaction Velocity (∆A600/s)",
                          title="SDH activity vs succinate" if titled else ""))
    xs = SUCCINATE[1:]
    ys = [d["mean"][f"{s} mM"] for s in xs]
    f2a = draw_chart(Chart("scatter", series=[dict(name="V0", xs=xs, values=ys, color=ORANGE)],
                           x_label="Succinate Concentration (mM)", y_label="Initial Reaction Velocity (∆A600/s)",
                           curve=lambda x: mm(x, d["vmax"], d["km"]), error_bars=False, x_max=35,
                           title="Michaelis-Menten" if titled else ""))
    m, b = d["lb"]
    inv_x = [1 / x for x in xs]
    f2b = draw_chart(Chart("scatter", series=[dict(name="1/V0", xs=inv_x, values=[1 / y for y in ys], color=ORANGE)],
                           x_label="1/[Succinate] (1/mM)", y_label="1/V0 (s/∆A600)", error_bars=False,
                           trendline=(m, b, f"y = {m:.0f}x + {b:.0f}"), x_max=3.2,
                           title="Lineweaver-Burk" if titled else ""))
    panels3 = []
    for s, label in [("1.66", "1.66"), ("16.6", "16.6")]:
        vals = [d["mean"][f"{s} mM"], d["mean"][f"{s} mM + malonate"]]
        errs = [d["sd"][f"{s} mM"], d["sd"][f"{s} mM + malonate"]]
        panels3.append(draw_chart(Chart("bar", [f"Without malonate", f"With 1.67 mM malonate"],
                                        [dict(name="V0", values=vals, errors=errs)],
                                        f"Succinate {label} mM", "Initial Reaction Velocity (∆A600/s)",
                                        error_bars=style != "wrong_error_bars" or True)))
    sig_sub = d["p_sub"] < 0.05
    n_text = "" if style == "no_n" else " n = 3."
    if style == "graph_title":
        l1 = f"<b>Figure 1. SDH activity at different succinate concentrations.</b> The graph shows V0 for each concentration. p = {d['p_sub']:.4f}."
        l2 = "<b>Figure 2. Michaelis-Menten and Lineweaver-Burk plots.</b> These plots were used to find Vmax and Km."
        l3 = f"<b>Figure 3. Malonate and SDH.</b> V0 with and without malonate at two succinate concentrations. p = {d['p_low']:.4f} and {d['p_high']:.4f}."
    else:
        l1 = (f"<b>Figure 1. {'Increasing succinate concentration increased' if sig_sub else 'Succinate concentration did not significantly change'} "
              f"succinate dehydrogenase activity.</b> Mitochondrial fractions were given 0 to 33.3 mM succinate and the "
              f"initial velocity (V0) of DCIP reduction was measured at 600 nm. V0 rose from {fmt(means[0], 5)} ± "
              f"{fmt(sds[0], 5)} ∆A<sub>600</sub>/s without succinate to {fmt(means[-1], 5)} ± {fmt(sds[-1], 5)} "
              f"∆A<sub>600</sub>/s at 33.3 mM. One-way ANOVA, {p_text(d['p_sub'])}.{n_text} Error bars = SD.")
        l2 = (f"<b>Figure 2. SDH approached saturation above about 10 mM succinate.</b> (A) Mean V0 fitted to the "
              f"Michaelis-Menten equation gave V<sub>max</sub> = {fmt(d['vmax'], 5)} ∆A<sub>600</sub>/s and "
              f"K<sub>m</sub> = {d['km']:.2f} mM. (B) A Lineweaver-Burk plot of the same data gave V<sub>max</sub> = "
              f"{fmt(d['lb_vmax'], 5)} ∆A<sub>600</sub>/s and K<sub>m</sub> = {d['lb_km']:.2f} mM.{n_text}")
        l3 = (f"<b>Figure 3. Malonate slowed SDH more at low succinate than at high succinate.</b> V0 with and without "
              f"1.67 mM malonate at (A) 1.66 mM succinate, {fmt(d['mean']['1.66 mM'], 5)} vs "
              f"{fmt(d['mean']['1.66 mM + malonate'], 5)} ∆A<sub>600</sub>/s ({p_text(d['p_low'])}), and (B) 16.6 mM "
              f"succinate, {fmt(d['mean']['16.6 mM'], 5)} vs {fmt(d['mean']['16.6 mM + malonate'], 5)} "
              f"∆A<sub>600</sub>/s ({p_text(d['p_high'])}). Unpaired two-tailed t-tests.{n_text} Error bars = SD.")
    if style == "separate_panels":
        return [("Figure 1", f1, l1), ("Figure 2A", f2a, l2.split(" (B)")[0]),
                ("Figure 3A", panels3[0], l3.split(" and (B)")[0].rstrip(",") + "."),
                ("Figure 2B", f2b, "<b>Figure 2B. Lineweaver-Burk plot.</b>" + l2.split("(B)")[1]),
                ("Figure 3B", panels3[1], "<b>Figure 3B. Malonate at high succinate.</b> " + l3.split("and (B)")[1])]
    return [("Figure 1", f1, l1), ("Figure 2", combine_panels([f2a, f2b], ["A", "B"]), l2),
            ("Figure 3", combine_panels(panels3, ["A", "B"]), l3)]


# -------------------------------------------------------------- the writing

def title(level):
    return {"good": "Succinate Concentration and Malonate Inhibition Determine Succinate Dehydrogenase Activity in "
                    "<i>Mus musculus</i> Liver Mitochondria",
            "ok": "The Effect of Succinate and Malonate on Succinate Dehydrogenase",
            "weak": "Lab 3 SDH"}[level]


def intro(level, rng):
    if level == "good":
        return vary("""
{Cells capture most of the energy in food through aerobic respiration in the mitochondria|Most of the ATP in animal
cells is made by aerobic respiration in mitochondria}. Succinate dehydrogenase (SDH), also called complex II, holds a
unique place in this process because it is the only enzyme that belongs to both the citric acid cycle and the
electron transport chain (Okonkwo & Price, 2017). SDH oxidizes succinate to fumarate and passes the electrons through
its FAD and iron-sulfur clusters to ubiquinone. When SDH fails, succinate builds up in the cell, and inherited loss of
SDH is linked to tumors called paragangliomas and to Leigh syndrome (Whitcombe et al., 2021).

Like other enzymes, SDH speeds up as its substrate concentration rises until its active sites are saturated. The
Michaelis constant (K<sub>m</sub>) describes how much succinate is needed to reach half of the maximum velocity
(V<sub>max</sub>), and values near 1.3 mM have been reported for mouse liver SDH (Haddad et al., 2019). Malonate
resembles succinate but cannot be oxidized, so it competes for the active site; {its effect should therefore be
largest when succinate is scarce|it should slow the enzyme most when little succinate is present} (Ferreira & Tan,
2015).

This study asked how succinate concentration affects the activity of SDH in mitochondria from <i>Mus musculus</i>
liver, and whether malonate inhibits SDH competitively. It was hypothesized that SDH activity would rise and level off
as succinate increased and that malonate would slow SDH more at low succinate than at high succinate.""", rng)
    if level == "ok":
        return vary("""
Cellular respiration makes ATP for the cell and happens in the mitochondria. It includes glycolysis, the citric acid
cycle, and the electron transport chain. Succinate dehydrogenase is an enzyme in the citric acid cycle that turns
succinate into fumarate (Okonkwo & Price, 2017). It is also complex II of the electron transport chain.

Enzymes can be inhibited by molecules that look like their substrate. Malonate is a competitive inhibitor of SDH.
{In this lab|For this experiment} we measured SDH activity with DCIP, which turns from blue to clear when it gets
electrons from the enzyme.

The purpose of this lab was to find the Km and Vmax of SDH and to see what malonate does to it.""", rng)
    return vary("""
Succinate dehydrogenase is an enzyme. In this lab we tested how fast it works with different amounts of succinate and
with an inhibitor called malonate.""", rng)


def methods(level, c, rng):
    prot = c["protein"]
    if level == "good":
        return [
            ("Homogenization", vary("""
Fresh <i>Mus musculus</i> liver (2 g) was minced and homogenized in 10 mL of ice-cold isolation buffer (0.25 M
sucrose, 10 mM Tris-HCl, pH 7.4, 1 mM EDTA) with a Potter-Elvehjem homogenizer. All steps were done at 4 °C.""", rng)),
            ("Differential Centrifugation", vary("""
Nuclei and unbroken cells were removed by centrifuging the homogenate at 600 × g for 10 min. The supernatant was
centrifuged at 12,000 × g for 15 min to pellet mitochondria, and the pellet was resuspended in 2 mL of isolation
buffer. Protein concentration of the mitochondrial fraction was measured by the Bradford assay against BSA standards
and was §PROT§ mg/mL.""", rng)),
            ("Preparation of SDH Reaction Mixtures", vary("""
Each 3 mL reaction contained 0.1 M sodium phosphate buffer (pH 7.4), 1 mM sodium azide to block complex IV, 50 µM
DCIP, and mitochondrial protein (50 µg). To test the effect of substrate concentration, reactions received 0, 0.33,
1.66, 3.33, 16.6, or 33.3 mM succinate. To test inhibition, reactions with 1.66 mM or 16.6 mM succinate were run with
and without 1.67 mM sodium malonate. Mitochondria were added last to start each reaction.""", rng)),
            ("Spectrophotometric Analysis", vary("""
The reduction of DCIP was followed as the decrease in absorbance at 600 nm, read at 0, 60, 120, and 180 s on a
spectrophotometer blanked with a reaction lacking DCIP. Each reaction was run by three bench groups (n = 3).""", rng)),
            ("Data Analysis", vary("""
Initial velocity (V0) was calculated in Excel as the absolute value of the slope of A<sub>600</sub> against time
(∆A<sub>600</sub>/s). V<sub>max</sub> and K<sub>m</sub> were estimated by fitting mean V0 values to the
Michaelis-Menten equation and from a Lineweaver-Burk plot. A one-way ANOVA compared V0 across succinate
concentrations, and unpaired two-tailed t-tests compared reactions with and without malonate (α = 0.05).""", rng)),
        ]
    if level == "list":
        return [
            ("Mitochondria", vary("""
First the liver was cut up and put in a homogenizer with buffer. Then we pushed the pestle up and down ten times. Next
the homogenate was poured into a centrifuge tube and spun. Then the supernatant was poured into a new tube and spun
again at a higher speed. Then the pellet was resuspended in buffer.""", rng)),
            ("Reactions", vary("""
We made 8 cuvettes. Cuvette 1 had 2.4 mL buffer, 0.3 mL DCIP, 0.1 mL azide and no succinate. Cuvettes 2-6 had 0.1,
0.5, 1, 5, and 10 µL of succinate stock. Cuvettes 7 and 8 also had 0.1 mL of malonate. Then 0.1 mL of mitochondria
was added and the cuvette was put in the spectrophotometer and read every minute. See Table 1 for the volumes.""",
                                rng)),
            ("Analysis", "We found the slope for each cuvette and made graphs in Excel."),
        ]
    return [
        ("Methods", vary("""
Mouse liver was homogenized and the mitochondria were collected by centrifugation. Reactions were made with buffer,
DCIP, azide, and different amounts of succinate, and some had malonate. The absorbance was measured over three
minutes. Our group was the third group to use the centrifuge so we had to wait about 20 minutes.""", rng)),
    ]


def results(level, d, rng):
    m, s = d["mean"], d["sd"]
    low, lowi, high, highi = m["1.66 mM"], m["1.66 mM + malonate"], m["16.6 mM"], m["16.6 mM + malonate"]
    if level == "good":
        a = (f"To test how substrate concentration affects SDH, V0 was measured across six succinate concentrations. "
             f"Activity rose from {fmt(m['0.0 mM'], 5)} ± {fmt(s['0.0 mM'], 5)} ∆A<sub>600</sub>/s without succinate to "
             f"{fmt(m['33.3 mM'], 5)} ± {fmt(s['33.3 mM'], 5)} ∆A<sub>600</sub>/s at 33.3 mM ({p_text(d['p_sub'])}; "
             f"Figure 1) and leveled off above about 10 mM. A Michaelis-Menten fit gave V<sub>max</sub> = "
             f"{fmt(d['vmax'], 5)} ∆A<sub>600</sub>/s and K<sub>m</sub> = {d['km']:.2f} mM, while the Lineweaver-Burk "
             f"plot gave a {'higher' if d['lb_km'] > d['km'] else 'lower'} K<sub>m</sub> of {d['lb_km']:.2f} mM (Figure 2).")
        b = (f"To test whether malonate inhibits SDH competitively, reactions with low and high succinate were run with "
             f"and without malonate. At 1.66 mM succinate, malonate lowered V0 from {fmt(low, 5)} to {fmt(lowi, 5)} "
             f"∆A<sub>600</sub>/s ({p_text(d['p_low'])}; Figure 3A). At 16.6 mM succinate, V0 was {fmt(high, 5)} without "
             f"and {fmt(highi, 5)} ∆A<sub>600</sub>/s with malonate ({p_text(d['p_high'])}; Figure 3B), a "
             f"{100 * (1 - highi / high):.0f}% decrease compared with {100 * (1 - lowi / low):.0f}% at low succinate.")
        return [("Effect of Succinate Concentration on SDH Activity", vary(a, rng)),
                ("Effect of Malonate on SDH Activity", vary(b, rng))]
    if level == "pvalue":
        a = (f"As shown in Figure 1, the V0 went up as the succinate concentration went up. The ANOVA p-value was "
             f"{d['p_sub']:.5f}. If a p-value is less than 0.05 it means the difference is statistically significant "
             f"and the null hypothesis can be rejected, so the results were significant. Figure 2 shows Vmax was "
             f"{fmt(d['vmax'], 6)} and Km was {d['km']:.3f}.")
        b = (f"Figure 3 shows malonate. At low succinate the p-value was {d['p_low']:.4f} and at high succinate the "
             f"p-value was {d['p_high']:.4f}. The high succinate with malonate was a little lower than without "
             f"malonate. Some error could have come from not timing the readings exactly.")
        return [("Succinate", vary(a, rng)), ("Malonate", vary(b, rng))]
    return [("", vary(f"0 mM {fmt(m['0.0 mM'], 6)}, 0.33 mM {fmt(m['0.33 mM'], 6)}, 1.66 mM {fmt(low, 6)}, 3.33 mM "
                      f"{fmt(m['3.33 mM'], 6)}, 16.6 mM {fmt(high, 6)}, 33.3 mM {fmt(m['33.3 mM'], 6)}. With malonate "
                      f"{fmt(lowi, 6)} and {fmt(highi, 6)}. Vmax {fmt(d['vmax'], 6)} Km {d['km']:.3f}.", rng))]


def discussion(level, d, rng):
    if level == "good":
        return vary(f"""
SDH activity in mouse liver mitochondria increased with succinate and approached saturation, as expected for an
enzyme following Michaelis-Menten kinetics. The fitted K<sub>m</sub> of {d['km']:.2f} mM is close to the 1.3 mM
reported for mouse liver SDH (Haddad et al., 2019), suggesting that the mitochondrial fraction kept the enzyme's normal
affinity for succinate. The Lineweaver-Burk plot gave a {'larger' if d['lb_km'] > d['km'] else 'smaller'} K<sub>m</sub>, a reminder that
double-reciprocal plots give too much weight to the slowest reactions and can shift the estimate (Greaves & Abara, 2018).

Malonate reduced activity far more at low succinate than at high succinate. This pattern is the signature of
competitive inhibition: added substrate outcompetes the inhibitor for the active site, as seen in heart mitochondria
(Ferreira & Tan, 2015). Because only two succinate concentrations were tested with malonate, a full set of inhibited
reactions would be needed to show directly that V<sub>max</sub> stays the same while the apparent K<sub>m</sub> rises.

{{Together, these results show|Overall, these results show}} that SDH activity is set by how much succinate is available
and that molecules shaped like succinate can block it. Since SDH joins the citric acid cycle to the electron transport
chain, limits on its activity affect how cells make ATP, and its loss in disease leads to the succinate buildup seen
in some tumors (Whitcombe et al., 2021).""", rng)
    if level == "ok":
        return vary(f"""
The results showed that SDH activity increased when there was more succinate. This makes sense because there is more
substrate for the enzyme. The Km was {d['km']:.2f} mM. Malonate decreased the activity because it is a competitive
inhibitor. There were some sources of error in this experiment. The timing of the readings might have been off, and
some groups may have pipetted the wrong amount. In the future the experiment could be repeated more times to get
better results.""", rng)
    return "Our results showed that more succinate made the enzyme go faster and malonate made it slower. This was our hypothesis."


def citations(level):
    if level == "good":
        return [f"{r.cite()}<br/>{r.finding}" for r in REFS]
    if level == "format":
        return [REFS[0].cite_missing_parts(), REFS[1].cite_missing_parts(), REFS[2].cite_missing_parts(),
                f"{REFS[3].authors} {REFS[3].title}. https://doi.org/{REFS[3].doi}"]
    return [LAB_MANUAL, REFS[0].cite_missing_parts()]


def reflection(level, ai, rng):
    text = {
        "good": vary("""I drafted the Introduction first and then rebuilt it after reading two of my sources more carefully, because my first
version did not connect SDH to the question. {The Discussion was the hardest part|Writing the Discussion took the longest}:
I had to stop listing errors and instead compare our Km with published values. I used the comments from my Lab 2
report to fix my figure legends, especially starting them with the result.""", rng),
        "ok": "I worked on this report over the weekend. I used my Lab 2 comments to fix my Methods. The Discussion was hard because I wasn't sure what to compare our results to.",
        "weak": "I finished the report and turned it in.",
    }[level]
    ai_text = {"none": "AI statement: I did not use generative AI for this report.",
               "prompts": "AI statement: I used ChatGPT to suggest a clearer order for my Methods subheadings. Prompt: "
                          "\"What order should these Methods subheadings go in for an enzyme kinetics report?\"",
               "vague": "AI statement: I used AI for some editing.", "missing": ""}[ai]
    return text + ("\n\n" + ai_text if ai_text else "")


def draft_report(s: Student, d: dict) -> bytes:
    """An early draft a student uploaded by mistake along with the final."""
    r = Report()
    r.title_block("SDH draft", s.name)
    r.h("Introduction")
    r.p("SDH is complex II. Need to add background on malonate and the question.")
    r.h("Methods")
    r.p("Homogenization, centrifugation, reactions (fill in concentrations).")
    r.h("Results")
    r.p("Graphs still to make.")
    return r.pdf(title="SDH draft", author=s.name)


# ----------------------------------------------------------------- profiles

PROFILES = {
    "Steve": dict(title="good", intro="good", methods="good", results="good", disc="good", cites="good", figs="good",
                  refl="good", ai="prompts", file="Spider Lab 3 SDH Final.pdf", data="Spider SDH data.xlsx",
                  tracker="Research Tracker Lab 3.xlsx", when=(11, 16, 20, 47)),
    "Carol": dict(title="ok", intro="ok", methods="list", results="good", disc="ok", cites="good",
                  figs="separate_panels", refl="ok", ai="vague", file="Cake - Lab 3 report.pdf",
                  data="SDH data printout.pdf", data_as_pdf=True, tracker="research tracker.xlsx", when=(11, 16, 23, 30)),
    "Bob": dict(title="weak", intro="weak", methods="gaps", results="list", disc="weak", cites="manual",
                figs="wrong_error_bars", refl="weak", ai="vague", file="lab 3.pdf", data="Book2.xlsx", raw_data=True,
                tracker=None, look=Look(font="Times", spacing=1.5), when=(11, 16, 23, 59)),
    "Gino": dict(title="good", intro="good", methods="good", results="good", disc="good", cites="good", figs="good",
                 refl="good", ai="none", file="Lab 3 SDH final.pdf", draft="Lab 3 SDH draft.pdf",
                 data="Ocotpus_Lab3_data.xlsx", tracker="Ocotpus research tracker lab 3.xlsx", when=(11, 15, 18, 5)),
    "Sarah": dict(title="ok", intro="ok", methods="good", results="pvalue", disc="ok", cites="format", figs="no_n",
                  refl="ok", ai="none", file="Snake Lab 3.pdf", data="Lab 3 data.xlsx", tracker="Tracker lab 3.xlsx",
                  when=(11, 18, 22, 15)),          # two days late
    "Angela": dict(title="good", intro="good", methods="good", results="good", disc="ok", cites="good",
                   figs="graph_title", refl="good", ai="prompts", file="Anaconda - Lab 3 SDH.pdf",
                   data="Anaconda - Lab 3 data.xlsx", tracker="Anaconda - Research Tracker Lab 3.xlsx",
                   when=(11, 14, 13, 20)),
    "Doug": dict(title="weak", intro="ok", methods="list", results="pvalue", disc="weak", cites="format",
                 figs="no_n", figs_inline=True, refl="weak", ai="missing", file="Doug Dog lab 3.pdf",
                 data="lab 3 data.xlsx", tracker="research tracker.pdf", tracker_as_pdf=True, when=(11, 16, 23, 55)),
}


def build_report(s: Student, v: dict, d: dict) -> bytes:
    rng = random.Random(f"{s.name}-lab3")
    look = v.get("look", Look())
    r = Report(look)
    r.title_block(title(v["title"]), ", ".join([s.name] + [p.name for p in partners(s)]))
    r.h("Introduction")
    r.p(intro(v["intro"], rng))
    r.h("Methods")
    for heading, text in methods(v["methods"], d, rng):
        if heading != "Methods":
            r.sub(heading) if look.font == "Georgia" else r.h(heading)
        r.p(text.replace("§PROT§", f"{d['protein']:.2f}"))
    figs = figures(d, v["figs"])
    r.h("Results")
    for i, (heading, text) in enumerate(results(v["results"], d, rng)):
        if heading:
            r.sub(heading) if look.font == "Georgia" else r.h(heading)
        r.p(text)
        if v.get("figs_inline"):
            for label, png, legend in figs[i * 2:(i + 1) * 2]:
                r.figure(label, png, legend, width_in=5)
    r.h("Discussion")
    r.p(discussion(v["disc"], d, rng))
    r.h("Citations")
    for cite in citations(v["cites"]):
        r.ref(cite)
    if not v.get("figs_inline"):
        r.page_break()
        for label, png, legend in figs:
            r.figure(label, png, legend, width_in=6.5 if label in ("Figure 2", "Figure 3") else 6)
            r.space(18)
    r.h("Writing Reflection")
    r.p(reflection(v["refl"], v["ai"], rng))
    return r.pdf(title=f"Lab 3 {s.last}", author=s.name)


def tracker_for(v: dict) -> bytes:
    refs = {"good": REFS, "format": REFS[:4], "manual": REFS[:1]}[v["cites"]]
    uses = ["Introduction", "Introduction and Discussion (Km comparison)", "Discussion (competitive inhibition)",
            "Introduction and Discussion (disease)", "Discussion (Lineweaver-Burk)"][:len(refs)]
    if v.get("tracker_as_pdf"):
        return table_pdf("Research Tracker", TRACKER_HEADER[:9], [r[:9] for r in tracker_rows(refs, uses)])
    return tracker_xlsx(refs, uses)


def uploads():
    data = {sec: make_data(sec) for sec in "AB"}
    out = []
    for s in STUDENTS:
        v = PROFILES[s.first]
        d = data[s.group]
        files = [(v["file"], build_report(s, v, d))]
        if v.get("draft"):
            files.insert(0, (v["draft"], draft_report(s, d)))
        if v.get("data"):
            files.append((v["data"], data_pdf(d) if v.get("data_as_pdf") else data_xlsx(d, labeled=not v.get("raw_data"))))
        if v.get("tracker"):
            files.append((v["tracker"], tracker_for(v)))
        month, day, hour, minute = v["when"]
        out.append((s, datetime(2026, month, day, hour, minute), files))
    return out, data
