"""Lab 2, Photosynthesis (the Hill reaction): a draft and a resubmitted
final for each student who resubmits, with data files and research trackers."""

from __future__ import annotations

import random

import numpy as np
import openpyxl
from openpyxl.chart import BarChart, Reference
from openpyxl.styles import Font

from common import (workbook_bytes, BLUE, Chart, Look, Ref, Report, Student, STUDENTS, anova_p, draw_chart, fmt, p_text, partners,
                    slope, table_pdf, tracker_xlsx, vary)

TIMES = [0, 60, 120, 180]
INTENSITIES = ["4500-5500", "10500-11500", "14500-15500"]
COLORS = ["Red 11000", "Green 11000", "Blue 11000"]
CONDITIONS = INTENSITIES + COLORS + ["Dark"]
TRUE_RATE = {"4500-5500": 0.0011, "10500-11500": 0.0018, "14500-15500": 0.0021,
             "Red 11000": 0.0017, "Green 11000": 0.0007, "Blue 11000": 0.0015, "Dark": 0.00015}

REFS = [
    Ref("Marsh & Okafor, 2018", "Marsh, P. L., & Okafor, R. N.", 2018,
        "Light intensity sets the pace of photosystem II electron transport in isolated spinach thylakoids",
        "Journal of Plant Cell Studies", "41", "212–220", "10.5555/jpcs.2018.0412",
        "Measured DCIP reduction by spinach thylakoids across a range of light intensities.",
        "DCIP reduction rose with light intensity and leveled off above about 12,000 lx, where electron "
        "transport rather than light became limiting.", "Figure 3"),
    Ref("Lindqvist et al., 2020", "Lindqvist, A., Huang, M., & Teller, S. J.", 2020,
        "Action spectra of the Hill reaction in chloroplasts exposed to narrow-band light",
        "Photosynthesis Research Letters", "12", "45–57", "10.5555/prl.2020.0127",
        "Compared Hill reaction rates under red, green, and blue light of equal intensity.",
        "Red and blue light drove DCIP reduction three to four times faster than green light, matching "
        "the absorption peaks of chlorophyll a and b.", "Figure 2 and Table 1"),
    Ref("Barrow & Feld, 2016", "Barrow, K. E., & Feld, T.", 2016,
        "Artificial electron acceptors as probes of the photosynthetic electron transport chain",
        "Biochemical Methods in Botany", "8", "101–115", "10.5555/bmb.2016.0081",
        "Reviewed how DCIP and ferricyanide accept electrons from photosystem II and how their color changes are measured.",
        "Oxidized DCIP absorbs strongly at 600 nm and turns colorless when reduced, so the fall in A600 "
        "tracks electron flow out of photosystem II.", "Introduction and Figure 1", "Pisum sativum"),
    Ref("Ostrowski et al., 2019", "Ostrowski, J., Bell, C. D., & Ramírez, L.", 2019,
        "DCMU blocks plastoquinone binding and halts DCIP photoreduction in spinach chloroplasts",
        "Journal of Plant Cell Studies", "42", "330–339", "10.5555/jpcs.2019.0423",
        "Tested how the herbicide DCMU affects the Hill reaction.",
        "Chloroplasts treated with 10 µM DCMU reduced almost no DCIP in light, showing that electrons "
        "reach DCIP through photosystem II.", "Figure 4"),
    Ref("Nakamura & Ellis, 2021", "Nakamura, H., & Ellis, G. R.", 2021,
        "Photosynthetic capacity of crop leaves under fluctuating field light",
        "Global Plant Physiology", "77", "1021–1033", "10.5555/gpp.2021.0771",
        "Measured how much light leaves of crop plants use before photosynthesis saturates.",
        "Photosynthesis in spinach leaves saturated near one third of full sunlight, so extra light "
        "beyond that point did not raise the rate.", "Results, Figure 1"),
]
LAB_MANUAL = "Department of Biology. (2026). <i>BIO 211 Cell Biology Laboratory Manual</i>. Photosynthesis, pp. 21–30."


# ------------------------------------------------------------------- data

def make_data(section: str) -> dict:
    """Three benches of A600 readings for one section, and what they add up to."""
    rng = np.random.default_rng(211 if section == "A" else 212)
    noise = 0.18 if section == "A" else 0.45     # section B's benches disagree more
    benches = {}
    for b in (1, 2, 3):
        bench = {}
        bench_speed = rng.normal(1, 0.12)
        for cond in CONDITIONS:
            a0 = rng.uniform(1.05, 1.6)
            rate = TRUE_RATE[cond] * bench_speed * max(0.2, rng.normal(1, noise))
            readings = [round(a0 - rate * t + rng.normal(0, 0.015), 3) for t in TIMES]
            if cond == "Dark":
                readings = [readings[0], None, None, readings[3]]
            bench[cond] = readings
        benches[f"{b}{section}"] = bench
    rates = {}
    for name, bench in benches.items():
        dark = abs(bench["Dark"][3] - bench["Dark"][0]) / 180
        rates[name] = {c: abs(slope(TIMES, bench[c])) - dark for c in INTENSITIES + COLORS}
    mean = {c: float(np.mean([rates[b][c] for b in rates])) for c in INTENSITIES + COLORS}
    sd = {c: float(np.std([rates[b][c] for b in rates], ddof=1)) for c in INTENSITIES + COLORS}
    _, p_int = anova_p([[rates[b][c] for b in rates] for c in INTENSITIES])
    _, p_col = anova_p([[rates[b][c] for b in rates] for c in COLORS])
    chlorophyll = {name: round(float(rng.uniform(0.9, 1.4)), 2) for name in benches}   # mg/mL
    return dict(section=section, benches=benches, rates=rates, mean=mean, sd=sd, p_int=p_int, p_col=p_col,
                chlorophyll=chlorophyll)


def data_xlsx(data: dict, s: Student, labeled: bool = True, calculations: bool = True) -> bytes:
    """The Excel file: each bench's readings, slopes, normalized rates,
    averages and SD, and a chart, laid out like the example."""
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Sheet1" if not labeled else "Hill reaction data"
    row = 1
    first_rows = {}
    for bench, readings in data["benches"].items():
        if labeled:
            ws.cell(row, 1, f"Group {bench}").font = Font(bold=True)
        row += 2 if labeled else 1
        if labeled:
            for col, h in enumerate(["Condition", "0 s", "60 s", "120 s", "180 s"], 1):
                ws.cell(row, col, h).font = Font(bold=True)
        row += 1
        first_rows[bench] = row
        for cond in CONDITIONS:
            ws.cell(row, 1, cond if labeled else cond.split()[0])
            for col, v in enumerate(readings[cond], 2):
                if v is not None:
                    ws.cell(row, col, v)
            row += 1
        row += 1
    if calculations:
        for col, t in enumerate(TIMES, 9):
            ws.cell(2, col, t)
        ws.cell(1, 9, "Time (s)" if labeled else None)
        top = 4
        ws.cell(top, 9, "Rate, |slope| (∆A600/s)").font = Font(bold=True)
        ws.cell(top + 1, 9, "Group")
        for j, cond in enumerate(INTENSITIES + COLORS):
            ws.cell(top + 1, 10 + j, cond)
        ws.cell(top + 1, 16, "Dark rate")
        for i, (bench, first) in enumerate(first_rows.items()):
            r = top + 2 + i
            ws.cell(r, 9, bench)
            for j, cond in enumerate(INTENSITIES + COLORS):
                src = first + CONDITIONS.index(cond)
                ws.cell(r, 10 + j, f"=ABS(SLOPE(B{src}:E{src},$I$2:$L$2))")
            dark = first + CONDITIONS.index("Dark")
            ws.cell(r, 16, f"=ABS(E{dark}-B{dark})/180")
        norm = top + 6
        ws.cell(norm, 9, "V0 normalized (∆A600/s) = rate − dark rate").font = Font(bold=True)
        for i in range(3):
            r = norm + 1 + i
            ws.cell(r, 9, list(first_rows)[i])
            for j in range(6):
                col = chr(74 + j)
                ws.cell(r, 10 + j, f"={col}{top + 2 + i}-$P{top + 2 + i}")
        avg = norm + 5
        ws.cell(avg, 9, "Average").font = Font(bold=True)
        ws.cell(avg + 1, 9, "STDEV").font = Font(bold=True)
        for j in range(6):
            col = chr(74 + j)
            ws.cell(avg, 10 + j, f"=AVERAGE({col}{norm + 1}:{col}{norm + 3})")
            ws.cell(avg + 1, 10 + j, f"=STDEV({col}{norm + 1}:{col}{norm + 3})")
        for j, cond in enumerate(INTENSITIES + COLORS):   # values, so the chart has numbers to show
            ws.cell(avg + 3, 10 + j, round(data["mean"][cond], 6))
            ws.cell(avg + 4, 10 + j, round(data["sd"][cond], 6))
        ws.cell(avg + 3, 9, "Average (values)")
        ws.cell(avg + 4, 9, "STDEV (values)")
        ws.cell(avg + 6, 9, "ANOVA light intensity, p =")
        ws.cell(avg + 6, 10, round(data["p_int"], 4))
        ws.cell(avg + 7, 9, "ANOVA light color, p =")
        ws.cell(avg + 7, 10, round(data["p_col"], 4))
        chart = BarChart()
        chart.title = None
        chart.y_axis.title = "Rate of photosynthesis (∆A600/s)"
        chart.x_axis.title = "Light intensity (lx)"
        chart.add_data(Reference(ws, min_col=10, max_col=12, min_row=avg + 3), from_rows=True, titles_from_data=False)
        chart.set_categories(Reference(ws, min_col=10, max_col=12, min_row=top + 1))
        chart.legend = None
        ws.add_chart(chart, "R4")
    ws.column_dimensions["A"].width = 14
    ws.column_dimensions["I"].width = 30
    return workbook_bytes(wb)


# ----------------------------------------------------------------- figures

def figures(c: dict, style: str) -> list[tuple[str, bytes, str]]:
    """Figure 1 (intensity) and Figure 2 (color), drawn and with legends.
    style: "good", "no_n", "graph_title", "no_error_bars", "no_legend"."""
    d = c["data"]
    out = []
    specs = [
        ("1", INTENSITIES, ["4500-5500 lx", "10500-11500 lx", "14500-15500 lx"], "Light Intensity (lx)", d["p_int"],
         "intensity"),
        ("2", COLORS, ["Red", "Green", "Blue"], "Light Color (11,000 lx)", d["p_col"], "color"),
    ]
    for num, conds, labels, xlab, p, what in specs:
        means = [d["mean"][x] for x in conds]
        sds = [d["sd"][x] for x in conds]
        chart = Chart("bar", labels, [dict(name="Average rate", values=means, errors=sds, color=BLUE)],
                      xlab, "Rate of Photosynthesis (∆A600/sec)")
        if style in ("no_error_bars", "no_legend"):
            chart.error_bars = False
        if style in ("graph_title", "no_legend"):
            chart.title = f"Rate vs Light {'Intensity' if what == 'intensity' else 'Color'}"
            chart.show_legend = True
        if style == "no_legend":
            chart.x_label = ""
        png = draw_chart(chart)
        sig = p < 0.05
        values = "; ".join(f"{lab}, {fmt(m, 5)} ± {fmt(s, 5)} ∆A<sub>600</sub>/s" for lab, m, s in zip(labels, means, sds))
        if what == "intensity":
            head = ("Higher light intensity increased the rate of photosynthesis." if sig else
                    "Light intensity did not significantly change the rate of photosynthesis.")
        else:
            head = ("Green light produced a lower rate of photosynthesis than red or blue light." if sig else
                    "Light color did not significantly change the rate of photosynthesis.")
        if style == "good":
            legend = (f"<b>Figure {num}. {head}</b> Chloroplasts were exposed to {'three light intensities' if what == 'intensity' else 'red, green, or blue light at 11,000 ± 500 lx'} "
                      f"and the rate of DCIP reduction was measured at 600 nm. Mean ± SD: {values}. "
                      f"A one-way ANOVA was used to test for differences ({p_text(p)}). n = 3. Error bars = SD.")
        elif style == "no_n":
            legend = (f"<b>Figure {num}. {head}</b> Average rates were {values}. "
                      f"One-way ANOVA, {p_text(p)}. Error bars represent standard deviation.")
        elif style in ("graph_title", "no_error_bars"):
            legend = (f"<b>Figure {num}. The rate of photosynthesis at different light "
                      f"{'intensities' if what == 'intensity' else 'colors'}.</b> This graph shows the average rate for each "
                      f"{'intensity' if what == 'intensity' else 'color'}. The p-value was {p:.3f}"
                      f"{' which is less than 0.05 so the results are significant' if sig else ' which is greater than 0.05 so we fail to reject the null hypothesis'}.")
        else:
            legend = ""
        out.append((f"Figure {num}", png, legend))
    return out


# -------------------------------------------------------------- the writing

def title(level: str) -> str:
    return {
        "good": "Light Intensity and Light Color Change the Rate of DCIP Reduction by Isolated "
                "<i>Spinacia oleracea</i> Chloroplasts",
        "ok": "The Effects of Light Intensity and Light Color on Photosynthesis",
        "weak": "Lab 2 Photosynthesis Report",
    }[level]


def intro(level: str, c: dict, rng: random.Random) -> str:
    if level == "good":
        return vary("""
{Photosynthesis supplies nearly all of the chemical energy that enters food webs on Earth|Nearly all of the energy in
food webs on Earth enters through photosynthesis}, and its light reactions are the step that turns light into a
flow of electrons (Nakamura & Ellis, 2021). In the thylakoid membranes of the chloroplast, light absorbed by
chlorophyll drives electrons from water through photosystem II and photosystem I to NADP<super>+</super>. {Because
this electron flow cannot be watched directly|Because the electrons themselves cannot be seen}, it can be followed with an
artificial electron acceptor such as 2,6-dichlorophenolindophenol (DCIP), which is blue when oxidized and colorless
when reduced. The loss of absorbance at 600 nm therefore measures how fast photosystem II passes electrons
along, a process known as the Hill reaction (Barrow & Feld, 2016).

The rate of the light reactions depends on how much light reaches the chlorophyll and on which wavelengths it
contains. {Rates rise with light intensity until electron transport becomes limiting|As light intensity rises,
the rate increases until the electron transport chain cannot keep up} (Marsh & Okafor, 2018). Chlorophyll a and b
absorb red and blue light strongly but reflect most green light, and red and blue light drive the Hill reaction
faster than green light of the same intensity (Lindqvist et al., 2020). {Knowing how these two factors limit the
light reactions helps explain how crops respond to shade and to changing field light|These limits matter for how
plants grow under shade and in fields where light changes through the day} (Nakamura & Ellis, 2021).

This study asked how light intensity and light color affect the rate of photosynthesis in chloroplasts isolated
from <i>Spinacia oleracea</i>. {It was hypothesized|The hypothesis was} that the rate of DCIP reduction would
increase with light intensity and would be lower in green light than in red or blue light.""", rng)
    if level == "ok":
        return vary("""
Photosynthesis is {one of the most important processes on the planet|a very important process for all life}
because plants use it to make sugar from light, water, and carbon dioxide. It happens in the chloroplast and has
two stages, the light reactions and the Calvin cycle. In the Calvin cycle, the enzyme RuBisCO attaches carbon
dioxide to ribulose bisphosphate, and the products are reduced using ATP and NADPH to make
glyceraldehyde-3-phosphate, which can be used to build glucose, sucrose, and starch. The Calvin cycle turns
three times to make one G3P molecule.

The light reactions use light energy to move electrons from water to NADP<super>+</super>. In this lab DCIP was
used in place of NADP<super>+</super> {because it changes color|since it turns from blue to clear} when it
gets reduced. Chlorophyll absorbs red and blue light and reflects green light, which is why leaves look green
(Lindqvist et al., 2020).

The purpose of this experiment was to see how light intensity and light color affect the rate of photosynthesis.""",
                    rng)
    return vary("""
Photosynthesis is how plants make food. {Plants need light to do photosynthesis|Light is needed for photosynthesis}
and it takes place in the chloroplasts. In this lab we used spinach chloroplasts and a blue dye called DCIP to
see how fast photosynthesis happens under different kinds of light.""", rng)


def methods(level: str, c: dict, rng: random.Random) -> list[tuple[str, str]]:
    chl = c["chl"]
    if level == "good":
        return [
            ("Chloroplast Isolation", vary("""
Chloroplasts were isolated from fresh <i>Spinacia oleracea</i> leaves. Leaves without midribs (10 g) were
homogenized in 40 mL of ice-cold chloroplast isolation buffer (CIB; 0.35 M sucrose, 25 mM HEPES-KOH, pH 7.6,
2 mM EDTA) and filtered through four layers of cheesecloth. {The filtrate was centrifuged|Debris was removed by
centrifuging the filtrate} at 200 × g for 2 min, and chloroplasts were collected from the supernatant by
centrifugation at 1,000 × g for 7 min. The pellet was resuspended in 5 mL of CIB. All steps were done at 4 °C.""",
                                           rng)),
            ("Chlorophyll Concentration", vary("""
Chlorophyll concentration was measured by diluting 0.1 mL of the chloroplast suspension in 9.9 mL of 80% acetone,
removing the precipitate by centrifugation, and reading the absorbance at 652 nm. Concentration was calculated as
A<sub>652</sub> × 100/36, which gave §CHL§ mg chlorophyll/mL. {Each reaction received chloroplasts containing
20 µg of chlorophyll|Chloroplasts were added to every reaction at 20 µg of chlorophyll}.""".replace('§CHL§', f'{chl:.2f}'), rng)),
            ("Hill Reaction", vary("""
Each 3 mL reaction contained 0.1 M sodium phosphate buffer (pH 6.5), 40 µM DCIP, and chloroplasts (20 µg
chlorophyll). Chloroplasts were added last, immediately before the first reading. To test light intensity,
reactions were placed under a halogen lamp at distances giving 5,000, 11,000, or 15,000 ± 500 lx, measured with a
light meter. To test light color, reactions at 11,000 ± 500 lx were covered with red, green, or blue filters. A
reaction kept in the dark was used to measure DCIP reduction without light, and its rate was subtracted from
every light reaction. {Absorbance at 600 nm was read|The absorbance of each reaction was read at 600 nm} at 0,
60, 120, and 180 s with a spectrophotometer blanked with a reaction lacking DCIP. Each condition was run once by
each of three bench groups (n = 3).""".replace('§CHL§', f'{chl:.2f}'), rng)),
            ("Data Analysis", vary("""
The rate of each reaction was calculated in Excel as the absolute value of the slope of A<sub>600</sub> against
time (∆A<sub>600</sub>/s) and normalized by subtracting the rate of the dark reaction. Means and standard
deviations were calculated for each condition. A one-way ANOVA (α = 0.05) was used to compare the three light
intensities and, separately, the three light colors.""".replace('§CHL§', f'{chl:.2f}'), rng)),
        ]
    if level == "list":
        return [
            ("Chloroplast Isolation", vary("""
First we got spinach leaves and took out the stems. Then we put 10 g of leaves in a blender with 40 mL of CIB and
blended it for 10 seconds three times. Next we poured it through cheesecloth into a beaker. Then we put it in two
centrifuge tubes and balanced them and spun them for 2 minutes. After that we poured the liquid into new tubes and
spun them again for 7 minutes. Then we poured off the liquid and kept the pellet and added 5 mL of CIB to it and
mixed it with a pipette.""".replace('§CHL§', f'{chl:.2f}'), rng)),
            ("Hill Reaction", vary("""
We set up tubes as shown in Table 1. Tube 1 was the blank and had 2.5 mL of buffer and 0.5 mL of water. Tubes 2-8
had 2.5 mL of buffer, 0.4 mL of DCIP, and 0.1 mL of chloroplasts. {Then we put the tubes under the lamp|The tubes
were then put in front of the light}. Tube 8 was wrapped in foil. For the colors we used colored plastic. We put
the tube in the spectrophotometer and wrote down the number every minute for 3 minutes. Our chlorophyll was
§CHL§ mg/mL.""".replace('§CHL§', f'{chl:.2f}'), rng)),
        ]
    # "gaps": mostly fine, but missing the details graders ask for
    return [
        ("Chloroplast Isolation", vary("""
Chloroplasts were isolated from spinach leaves by grinding the leaves in chloroplast isolation buffer and
filtering the mixture through cheesecloth. {Using a P1000 micropipette set to 1000 µL, the filtrate was transferred
into 1.5 mL tubes, making sure to press to the first stop|The filtrate was carefully transferred with a P1000
pipette, pressing to the first stop and then the second stop to get all of the liquid out}. The tubes were
centrifuged and the chloroplasts were collected and resuspended in buffer.""".replace('§CHL§', f'{chl:.2f}'), rng)),
        ("Hill Reaction", vary("""
Reactions were made with phosphate buffer, DCIP, and chloroplasts. The class decided to use three light
intensities and three colors of light, and one tube was kept in the dark. The absorbance was measured every 60
seconds for 3 minutes. Our group's spectrophotometer was number 4, and it had to be blanked twice because the
first blank was smudged.""".replace('§CHL§', f'{chl:.2f}'), rng)),
        ("Data Analysis", vary("""
The slope of the absorbance over time was found in Excel and averaged for each condition.""".replace('§CHL§', f'{chl:.2f}'), rng)),
    ]


def results(level: str, c: dict, rng: random.Random) -> list[tuple[str, str]]:
    d = c["data"]
    m, s = d["mean"], d["sd"]
    int_sig, col_sig = d["p_int"] < 0.05, d["p_col"] < 0.05
    lo, mid, hi = (m[x] for x in INTENSITIES)
    red, green, blue = (m[x] for x in COLORS)
    if level == "good":
        if int_sig:
            a = (f"To test whether light intensity affects the light reactions, DCIP reduction was measured at three "
                 f"intensities. The rate rose from {fmt(lo, 5)} ± {fmt(s[INTENSITIES[0]], 5)} ∆A<sub>600</sub>/s at "
                 f"5,000 lx to {fmt(hi, 5)} ± {fmt(s[INTENSITIES[2]], 5)} ∆A<sub>600</sub>/s at 15,000 lx, and the "
                 f"rates differed among intensities ({p_text(d['p_int'])}; Figure 1).")
        else:
            a = (f"To test whether light intensity affects the light reactions, DCIP reduction was measured at three "
                 f"intensities. Mean rates ranged from {fmt(min(lo, mid, hi), 5)} to {fmt(max(lo, mid, hi), 5)} "
                 f"∆A<sub>600</sub>/s, but the bench groups varied widely and the rates did not differ among "
                 f"intensities ({p_text(d['p_int'])}; Figure 1).")
        if col_sig:
            b = (f"Light color also changed the rate. At 11,000 lx, green light gave the slowest rate, "
                 f"{fmt(green, 5)} ± {fmt(s['Green 11000'], 5)} ∆A<sub>600</sub>/s, compared with {fmt(red, 5)} "
                 f"∆A<sub>600</sub>/s in red light and {fmt(blue, 5)} ∆A<sub>600</sub>/s in blue light "
                 f"({p_text(d['p_col'])}; Figure 2).")
        else:
            b = (f"At 11,000 lx, green light gave a mean rate of {fmt(green, 5)} ∆A<sub>600</sub>/s compared with "
                 f"{fmt(red, 5)} in red and {fmt(blue, 5)} ∆A<sub>600</sub>/s in blue light, but light color did not "
                 f"significantly change the rate ({p_text(d['p_col'])}; Figure 2).")
        return [("Effect of Light Intensity on Photosynthesis", vary(a, rng)),
                ("Effect of Light Color on Photosynthesis", vary(b, rng))]
    if level == "pvalue":
        a = (f"Figure 1 shows the results for light intensity. The 15,000 lx light had the highest rate at "
             f"{fmt(hi, 6)} and the 5,000 lx light had the lowest rate at {fmt(lo, 6)}, and the 11,000 lx was in the "
             f"middle at {fmt(mid, 6)}. An ANOVA was done and the p-value was {d['p_int']:.4f}. A p-value tells you "
             f"the probability that the results happened by chance, and if it is less than 0.05 you reject the null "
             f"hypothesis. {'Since the p-value was less than 0.05 the results were significant.' if int_sig else 'Since the p-value was more than 0.05 the results were not significant, but 15,000 lx was still higher than 11,000 lx.'}")
        b = (f"Figure 2 shows the results for light color. Red was {fmt(red, 6)}, green was {fmt(green, 6)} and blue "
             f"was {fmt(blue, 6)}. The p-value was {d['p_col']:.4f}, "
             f"{'which means there was a significant difference.' if col_sig else 'so it was not significant even though red was a little higher than blue.'} "
             f"The error bars were big which could be because of human error when timing the readings.")
        return [("Light Intensity", vary(a, rng)), ("Light Color", vary(b, rng))]
    return [("", vary(
        f"5000 lx: {fmt(lo, 6)}. 11000 lx: {fmt(mid, 6)}. 15000 lx: {fmt(hi, 6)}. Red: {fmt(red, 6)}. Green: "
        f"{fmt(green, 6)}. Blue: {fmt(blue, 6)}. The highest was {'15000 lx' if hi >= max(lo, mid) else '11000 lx'} "
        f"and the lowest was green.", rng))]


QUESTIONS = [
    "Why was DCIP used in this experiment, and what does a decrease in absorbance at 600 nm show?",
    "What was the purpose of the reaction kept in the dark?",
    "Explain why the rate of photosynthesis changes with light intensity, and what limits the rate at high intensity.",
    "Why is the rate of DCIP reduction lower in green light?",
    "Predict how the herbicide DCMU, which blocks electron transport out of photosystem II, would affect the Hill reaction.",
]


def answers(level: str, rng: random.Random) -> list[str]:
    full = [
        "DCIP accepts electrons from the electron transport chain in place of NADP<super>+</super>. Oxidized DCIP "
        "is blue and absorbs light at 600 nm, and it turns colorless when it is reduced, so a falling A<sub>600</sub> "
        "shows that electrons are leaving photosystem II (Barrow & Feld, 2016).",
        "The dark reaction measured any DCIP reduction that happened without light, such as reduction by other "
        "molecules in the chloroplast suspension. Subtracting its rate left only the light-driven rate "
        "(Barrow & Feld, 2016).",
        "More light excites more chlorophyll molecules, so more electrons enter the chain each second. At high "
        "intensity the chain itself becomes the bottleneck and the rate levels off (Marsh & Okafor, 2018).",
        "Chlorophyll a and b absorb little green light and reflect most of it, so less of the energy in green light "
        "is captured to drive electron flow (Lindqvist et al., 2020).",
        "DCMU would block electrons from reaching plastoquinone, so DCIP would not be reduced and A<sub>600</sub> "
        "would stay high even in bright light (Ostrowski et al., 2019).",
    ]
    brief = [
        "DCIP changes from blue to clear when it gets electrons, so the absorbance goes down.",
        "The dark tube was a control.",
        "More light means more photosynthesis until it maxes out.",
        "Plants reflect green light which is why they look green.",
        "DCMU would stop photosynthesis so the DCIP would stay blue.",
    ]
    if level == "full":
        return [vary(a, rng) for a in full]
    if level == "mixed":
        return [vary(a, rng) for a in full[:3]] + [brief[3], vary(full[4].replace(" (Ostrowski et al., 2019)", ""), rng)]
    return brief


def citations(level: str) -> list[str]:
    if level == "good":
        return [f"{r.cite()}<br/>{r.finding}" for r in [REFS[2], REFS[1], REFS[0], REFS[3], REFS[4]]]
    if level == "format":
        return [REFS[0].cite_missing_parts(), REFS[1].cite_missing_parts(),
                f"{REFS[2].title}. {REFS[2].journal}. https://doi.org/{REFS[2].doi}"]
    return [LAB_MANUAL, REFS[1].cite_missing_parts()]


def reflection(level: str, final: bool, ai: str, rng: random.Random) -> str:
    ai_text = {
        "none": "AI statement: I did not use generative AI for any part of this report.",
        "prompts": "AI statement: I used ChatGPT to check my grammar in the Methods. Prompts used: \"Check this "
                   "paragraph for grammar errors without changing the meaning\" and \"Is this sentence in past tense?\"",
        "vague": "AI statement: I used AI a little bit to help with wording.",
        "missing": "",
    }[ai]
    if level == "good":
        body = vary(f"""
{'For this final version I started from the comments on my draft.' if final else 'I started this report by outlining each section from the rubric.'}
{'The biggest change was rewriting the Methods so they read as paragraphs organized by experiment, with final concentrations instead of volumes.' if final else 'The hardest part was the Methods, because I kept wanting to write the steps in order instead of explaining the design.'}
I {'also' if final else ''} read two of my sources fully before writing the Introduction so I could connect them to our question. {{Next time I will|In the future I plan to}} start the figure legends earlier, since writing the title as a result took me several tries.""",
                    rng)
    elif level == "ok":
        body = vary(f"""
I wrote this report over two days. {'I fixed the things that were marked on my draft.' if final else 'I used the rubric to check that I had all the sections.'} The results section was the
easiest because I just had to look at the graphs. Next time I will leave more time for proofreading.""", rng)
    else:
        body = "I did the report and checked it over before turning it in."
    return body + ("\n\n" + ai_text if ai_text else "")


# ----------------------------------------------------------------- profiles

# Each student's draft and (if they resubmitted) final. Levels pick the
# writing; the rest are the mistakes or edge cases in that version.
PROFILES = {
    "Steve": dict(
        draft=dict(title="good", intro="good", methods="good", results="good", answers="full", cites="good",
                   figs="no_n", refl="good", ai="none", file="Lab 2 Photosynthesis Report - Spider.pdf",
                   data="Spider Hill reaction data.xlsx", tracker="Research Tracker.xlsx", when=(9, 28, 21, 14)),
        final=dict(title="good", intro="good", methods="good", results="good", answers="full", cites="good",
                   figs="good", refl="good", ai="prompts", file="Lab 2 Photosynthesis FINAL - Spider.pdf",
                   when=(10, 18, 19, 2))),
    "Carol": dict(
        draft=dict(title="ok", intro="ok", methods="list", results="good", answers="mixed", cites="good",
                   figs="graph_title", refl="ok", ai="vague", file="Photosynthesis lab report.pdf",
                   data="Photosynthesis data Carol.xlsx", tracker="research tracker lab 2.xlsx", when=(9, 28, 23, 41)),
        final=dict(title="good", intro="ok", methods="good", results="good", answers="full", cites="good",
                   figs="good", refl="good", ai="prompts", file="Photosynthesis lab report revised.pdf",
                   data="Photosynthesis data Carol.xlsx", when=(10, 19, 22, 57))),
    "Bob": dict(
        draft=dict(title="weak", intro="weak", methods="gaps", results="list", answers="brief", cites="manual",
                   figs="no_legend", refl="weak", ai="missing", file="lab2.pdf", data="Book1.xlsx",
                   data_style="raw", tracker=None, names="solo", look=Look(font="Times", spacing=1.15),
                   when=(9, 28, 23, 58)),
        final=dict(title="ok", intro="ok", methods="list", results="good", answers="mixed", cites="format",
                   figs="no_error_bars", refl="ok", ai="vague", file="lab2 final.pdf",
                   tracker="Research Tracker.xlsx", look=Look(font="Times", spacing=2), when=(10, 19, 23, 49))),
    "Gino": dict(
        draft=dict(title="good", intro="good", methods="good", extra_detail=True, results="good", answers="full",
                   cites="good", figs="good", refl="good", ai="none",
                   file="Ocotpus_Lab2_Hill Reaction.pdf", data="Ocotpus_Lab2_data.xlsx",
                   tracker="Ocotpus research tracker.xlsx", when=(9, 27, 16, 30)),
        final=None),
    "Sarah": dict(
        draft=dict(title="ok", intro="ok", methods="good", results="pvalue", answers="mixed", cites="format",
                   figs="no_n", refl="ok", ai="none", file="Snake Lab 2.pdf", data="Lab 2 data.xlsx",
                   tracker="Tracker.xlsx", when=(9, 28, 22, 5)),
        final=None),
    "Angela": dict(
        draft=dict(title="ok", intro="weak", methods="good", results="good", answers="full", cites="good",
                   figs="graph_title", refl="good", ai="none", file="Anaconda - Lab 2 Hill Reaction.pdf",
                   data="Anaconda - Lab 2 data.xlsx", tracker="Anaconda - Research Tracker.xlsx", when=(9, 26, 20, 12)),
        final=dict(title="good", intro="good", methods="good", results="good", answers="full", cites="good",
                   figs="good", refl="good", ai="prompts", file="Anaconda - Lab 2 Hill Reaction (final).pdf",
                   when=(10, 17, 14, 45))),
    "Doug": dict(
        draft=dict(title="weak", intro="weak", methods="list", results="list", answers="brief", cites="manual",
                   figs="no_error_bars", figs_inline=True, refl="weak", ai="missing", file="Doug Dog lab 2.pdf",
                   data=None, tracker="research tracker.xlsx", when=(9, 29, 0, 41)),
        final=dict(title="ok", intro="ok", methods="list", results="pvalue", answers="mixed", cites="format",
                   figs="graph_title", refl="ok", ai="vague", file="Doug Dog lab 2 resubmit.pdf",
                   data="lab 2 data.xlsx", when=(10, 19, 23, 12))),
}


def build_report(s: Student, version: dict, data: dict, final: bool) -> bytes:
    rng = random.Random(f"{s.name}-lab2-{final}")
    look = version.get("look", Look())
    r = Report(look)
    names = s.name if version.get("names") == "solo" else ", ".join([s.name] + [p.name for p in partners(s)])
    r.title_block(title(version["title"]), names)
    c = dict(data=data, chl=data["chlorophyll"][s.bench])
    r.h("Introduction")
    r.p(intro(version["intro"], c, rng))
    r.h("Methods")
    for heading, text in methods(version["methods"], c, rng):
        r.sub(heading) if look.font == "Georgia" else r.h(heading)
        r.p(text)
        if version.get("extra_detail") and heading == "Chloroplast Isolation":
            r.p("The blender was pulsed three times for 10 seconds each, with 30 seconds of rest between pulses so the "
                "motor would not heat the sample, and the cheesecloth was folded into four layers and squeezed gently "
                "by hand with gloves on so that the filtrate dripped into a 50 mL beaker sitting in an ice bucket.")
    r.h("Results")
    figs = figures(c, version["figs"])
    for i, (heading, text) in enumerate(results(version["results"], c, rng)):
        if heading:
            r.sub(heading) if look.font == "Georgia" else r.h(heading)
        r.p(text)
        if version.get("figs_inline") and i < len(figs):
            label, png, legend = figs[i]
            r.figure(label, png, legend, width_in=4.5)
    r.h("Discussion Questions")
    for i, (q, a) in enumerate(zip(QUESTIONS, answers(version["answers"], rng)), 1):
        r.p(f"<b>{i}.</b> {q}", plain=True)
        r.p(a, plain=True)
    r.h("Citations")
    for cite in citations(version["cites"]):
        r.ref(cite)
    if not version.get("figs_inline"):
        r.page_break()
        for label, png, legend in figs:
            r.figure(label, png, legend)
            r.space(18)
    r.h("Writing Reflection")
    r.p(reflection(version["refl"], final, version["ai"], rng))
    return r.pdf(title=f"Lab 2 {s.last}", author=s.name)


def tracker_for(s: Student, version: dict) -> bytes:
    refs = {"good": [REFS[2], REFS[1], REFS[0], REFS[3], REFS[4]],
            "format": [REFS[0], REFS[1], REFS[2]], "manual": [REFS[1]]}[version["cites"]]
    uses = [f"Used in {where}" for where in ["Introduction and Discussion Question 1", "Discussion Question 4",
                                              "Introduction and Discussion Question 3", "Discussion Question 5",
                                              "Introduction"]][:len(refs)]
    return tracker_xlsx(refs, uses)


def uploads(final: bool):
    """(student, version, files) for the draft or final round."""
    from datetime import datetime
    data = {sec: make_data(sec) for sec in "AB"}
    out = []
    for s in STUDENTS:
        prof = PROFILES[s.first]
        version = prof["final"] if final else prof["draft"]
        if version is None:
            continue
        merged = dict(prof["draft"], **version) if final else version
        if final:   # what the student uploads again: the report, plus what they list
            merged["data"] = version.get("data")
            merged["tracker"] = version.get("tracker")
        files = [(merged["file"], build_report(s, merged, data[s.group], final))]
        if merged.get("data"):
            raw = merged.get("data_style") == "raw"
            files.append((merged["data"], data_xlsx(data[s.group], s, labeled=not raw, calculations=not raw)))
        if merged.get("tracker"):
            files.append((merged["tracker"], tracker_for(s, merged)))
        month, day, hour, minute = merged["when"]
        out.append((s, datetime(2026, month, day, hour, minute), files))
    return out, data
