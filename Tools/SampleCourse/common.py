"""Shared pieces for the sample course: students, wording variety, statistics,
Excel-style charts, report PDFs, spreadsheets, Word files, and D2L downloads.

Everything here is invented. The students are the app's practice names, the
data come from a seeded random generator, and the references are fictional
(their DOIs use the 10.5555 prefix, which is reserved for examples).
"""

from __future__ import annotations

import io
import math
import random
import re
import zipfile
from dataclasses import dataclass, field
from datetime import datetime
from xml.sax.saxutils import escape

import numpy as np
from PIL import Image as PILImage, ImageDraw, ImageFont
from reportlab.lib.enums import TA_CENTER
from reportlab.lib.pagesizes import letter
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.units import inch
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import (BaseDocTemplate, Frame, Image, KeepTogether, PageBreak, PageTemplate,
                                Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle)

FONTS = "/System/Library/Fonts/Supplemental"

# ---------------------------------------------------------------- students


@dataclass
class Student:
    first: str
    last: str
    org_id: str          # D2L OrgDefinedId
    user_number: int     # first half of D2L's file prefix; the same in every download
    group: str           # "A" or "B"
    bench: str           # lab partners share a bench and its data
    profile: dict = field(default_factory=dict)

    @property
    def name(self) -> str:
        return f"{self.first} {self.last}"


STUDENTS = [
    Student("Steve", "Spider", "#0000002", 3304417, "A", "1A"),
    Student("Carol", "Cake", "#0000004", 3311862, "A", "1A"),
    Student("Bob", "Bobcat", "#0000006", 3329054, "A", "1A"),
    Student("Gino", "Ocotpus", "#0000001", 3287730, "B", "1B"),
    Student("Sarah", "Snake", "#0000003", 3296118, "B", "1B"),
    Student("Angela", "Anaconda", "#0000005", 3318845, "B", "2B"),
    Student("Doug", "Dog", "#0000007", 3340261, "B", "2B"),
]


def student(first: str) -> Student:
    return next(s for s in STUDENTS if s.first == first)


def partners(s: Student) -> list[Student]:
    return [o for o in STUDENTS if o.bench == s.bench and o is not s]


# ---------------------------------------------------------- wording variety

_ALT = re.compile(r"\{([^{}]*\|[^{}]*)\}")


def vary(text: str, rng: random.Random) -> str:
    """Picks one choice from each {a|b|c} so students who share a paragraph
    don't share every sentence."""
    while True:
        new = _ALT.sub(lambda m: rng.choice(m.group(1).split("|")), text)
        if new == text:
            return new
        text = new


def fmt(x: float, places: int = 4) -> str:
    return f"{x:.{places}f}"


def sci(x: float) -> str:
    """0.0012 → "1.2 × 10<super>-3</super>" for report text."""
    exponent = int(math.floor(math.log10(abs(x))))
    return f"{x / 10 ** exponent:.2f} × 10<super>{exponent}</super>"


def p_text(p: float) -> str:
    return "p < 0.001" if p < 0.001 else f"p = {p:.3f}"


# --------------------------------------------------------------- statistics

def _betacf(a: float, b: float, x: float) -> float:
    qab, qap, qam = a + b, a + 1, a - 1
    c, d = 1.0, 1 - qab * x / qap
    d = 1 / (d if abs(d) > 1e-30 else 1e-30)
    h = d
    for m in range(1, 300):
        m2 = 2 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1 + aa * d
        d = 1 / (d if abs(d) > 1e-30 else 1e-30)
        c = 1 + aa / c if abs(1 + aa / c) > 1e-30 else 1e-30
        h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1 + aa * d
        d = 1 / (d if abs(d) > 1e-30 else 1e-30)
        c = 1 + aa / c if abs(1 + aa / c) > 1e-30 else 1e-30
        delta = d * c
        h *= delta
        if abs(delta - 1) < 1e-12:
            break
    return h


def betai(a: float, b: float, x: float) -> float:
    """Regularized incomplete beta function."""
    if x <= 0:
        return 0.0
    if x >= 1:
        return 1.0
    front = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log(1 - x))
    if x < (a + 1) / (a + b + 2):
        return front * _betacf(a, b, x) / a
    return 1 - front * _betacf(b, a, 1 - x) / b


def anova_p(groups: list[list[float]]) -> tuple[float, float]:
    """One-way ANOVA: (F, p)."""
    k = len(groups)
    n = sum(len(g) for g in groups)
    grand = np.mean([v for g in groups for v in g])
    ssb = sum(len(g) * (np.mean(g) - grand) ** 2 for g in groups)
    ssw = sum(sum((v - np.mean(g)) ** 2 for v in g) for g in groups)
    df1, df2 = k - 1, n - k
    f = (ssb / df1) / (ssw / df2)
    return f, betai(df2 / 2, df1 / 2, df2 / (df2 + df1 * f))


def ttest_p(a: list[float], b: list[float]) -> tuple[float, float]:
    """Two-tailed unpaired t-test with equal variances: (t, p)."""
    na, nb = len(a), len(b)
    sp = ((na - 1) * np.var(a, ddof=1) + (nb - 1) * np.var(b, ddof=1)) / (na + nb - 2)
    t = (np.mean(a) - np.mean(b)) / math.sqrt(sp * (1 / na + 1 / nb))
    df = na + nb - 2
    return t, betai(df / 2, 0.5, df / (df + t * t))


def slope(xs, ys) -> float:
    return float(np.polyfit(xs, ys, 1)[0])


# ------------------------------------------------------------------ charts

BLUE = (21, 96, 130)        # Excel's default first series
ORANGE = (233, 113, 50)
GREEN = (25, 107, 36)
GRAY_TEXT = (89, 89, 89)
GRID = (217, 217, 217)


def _font(size: int, bold: bool = False):
    return ImageFont.truetype(f"{FONTS}/Arial{' Bold' if bold else ''}.ttf", size)


@dataclass
class Chart:
    """An Excel-looking chart, drawn as a picture the way students paste
    charts into Word. Flags turn on the mistakes students make."""
    kind: str                         # "bar", "scatter"
    categories: list[str] = field(default_factory=list)
    series: list[dict] = field(default_factory=list)   # {name, values, errors, color, xs, line}
    x_label: str = ""
    y_label: str = ""
    title: str = ""                   # a chart title inside the picture (a mistake in a report)
    show_legend: bool = False
    error_bars: bool = True
    y_min: float | None = None
    y_max: float | None = None
    x_max: float | None = None
    trendline: tuple | None = None    # (slope, intercept, label)
    curve: object = None              # f(x) drawn as a smooth line
    width: int = 1500
    height: int = 900


def _nice_step(span: float) -> float:
    raw = span / 6
    mag = 10 ** math.floor(math.log10(raw))
    for m in (1, 2, 2.5, 5, 10):
        if raw <= m * mag:
            return m * mag
    return 10 * mag


def _tick_text(v: float, step: float) -> str:
    if abs(v) < step / 1000:
        return "0"
    places = max(0, -int(math.floor(math.log10(step))) + (1 if step / 10 ** math.floor(math.log10(step)) == 2.5 else 0))
    return f"{v:.{places}f}"


def draw_chart(c: Chart) -> bytes:
    img = PILImage.new("RGB", (c.width, c.height), "white")
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, c.width - 1, c.height - 1], outline=GRID, width=2)
    tick_font, label_font = _font(30), _font(34)
    left, right, top, bottom = 200, c.width - 60, 70, c.height - 170
    if c.title:
        tw = d.textlength(c.title, font=_font(44))
        d.text(((c.width - tw) / 2, 22), c.title, fill=GRAY_TEXT, font=_font(44))
        top = 110
    if c.show_legend:
        right -= 260

    # value range
    values = []
    for s in c.series:
        for i, v in enumerate(s["values"]):
            e = s.get("errors", [0] * len(s["values"]))[i] if c.error_bars else 0
            values += [v + e, v - e]
    lo = min(0, min(values)) if c.y_min is None else c.y_min
    hi = max(values) * 1.08 if c.y_max is None else c.y_max
    step = _nice_step(hi - lo)
    lo = math.floor(lo / step) * step
    hi = math.ceil(hi / step) * step

    def y_of(v):
        return bottom - (v - lo) / (hi - lo) * (bottom - top)

    # gridlines and y ticks
    v = lo
    while v <= hi + step / 2:
        y = y_of(v)
        d.line([left, y, right, y], fill=GRID, width=2)
        t = _tick_text(v, step)
        d.text((left - 14 - d.textlength(t, font=tick_font), y - 17), t, fill=GRAY_TEXT, font=tick_font)
        v += step
    zero = y_of(0) if lo <= 0 <= hi else bottom

    if c.kind == "bar":
        n_cat = len(c.categories)
        slot = (right - left) / n_cat
        n_ser = len(c.series)
        bar_w = slot * 0.55 / n_ser
        for ci, cat in enumerate(c.categories):
            x0 = left + ci * slot + (slot - bar_w * n_ser) / 2
            for si, s in enumerate(c.series):
                val = s["values"][ci]
                x = x0 + si * bar_w
                d.rectangle([x, min(y_of(val), zero), x + bar_w - 4, max(y_of(val), zero)], fill=s.get("color", BLUE))
                if c.error_bars and s.get("errors"):
                    e = s["errors"][ci]
                    cx = x + bar_w / 2 - 2
                    d.line([cx, y_of(val - e), cx, y_of(val + e)], fill=(64, 64, 64), width=3)
                    for yy in (y_of(val - e), y_of(val + e)):
                        d.line([cx - 14, yy, cx + 14, yy], fill=(64, 64, 64), width=3)
            tw = d.textlength(cat, font=tick_font)
            d.text((left + ci * slot + slot / 2 - tw / 2, zero + 10 if zero < bottom - 20 else bottom + 10), cat,
                   fill=GRAY_TEXT, font=tick_font)
    else:  # scatter
        x_hi = c.x_max or max(max(s["xs"]) for s in c.series) * 1.1
        xstep = _nice_step(x_hi)
        x_hi = math.ceil(x_hi / xstep) * xstep

        def x_of(xv):
            return left + xv / x_hi * (right - left)

        xv = 0.0
        while xv <= x_hi + xstep / 2:
            t = _tick_text(xv, xstep)
            d.text((x_of(xv) - d.textlength(t, font=tick_font) / 2, bottom + 10), t, fill=GRAY_TEXT, font=tick_font)
            xv += xstep
        if c.curve:
            pts = [(x_of(x), y_of(c.curve(x))) for x in np.linspace(x_hi / 400, x_hi * 0.97, 300)]
            pts = [p for p in pts if top <= p[1] <= bottom]
            d.line(pts, fill=BLUE, width=5)
        if c.trendline:
            m, b, label = c.trendline
            xa, xb = 0, x_hi * 0.97
            d.line([x_of(xa), y_of(m * xa + b), x_of(xb), y_of(m * xb + b)], fill=(120, 120, 120), width=3)
            if label:
                d.text((x_of(x_hi * 0.55), y_of(m * x_hi * 0.75 + b) - 80), label, fill=GRAY_TEXT, font=tick_font)
        for s in c.series:
            for i, (xv, yv) in enumerate(zip(s["xs"], s["values"])):
                if c.error_bars and s.get("errors"):
                    e = s["errors"][i]
                    d.line([x_of(xv), y_of(yv - e), x_of(xv), y_of(yv + e)], fill=(64, 64, 64), width=3)
                    for yy in (y_of(yv - e), y_of(yv + e)):
                        d.line([x_of(xv) - 12, yy, x_of(xv) + 12, yy], fill=(64, 64, 64), width=3)
                r = 13
                d.ellipse([x_of(xv) - r, y_of(yv) - r, x_of(xv) + r, y_of(yv) + r], fill=s.get("color", ORANGE))

    # axes labels
    if c.x_label:
        tw = d.textlength(c.x_label, font=label_font)
        d.text(((left + right) / 2 - tw / 2, c.height - 80), c.x_label, fill=GRAY_TEXT, font=label_font)
    if c.y_label:
        lw = int(d.textlength(c.y_label, font=label_font)) + 10
        label = PILImage.new("RGBA", (lw, 50), (255, 255, 255, 0))
        ImageDraw.Draw(label).text((0, 0), c.y_label, fill=GRAY_TEXT, font=label_font)
        label = label.rotate(90, expand=True)
        img.paste(label, (40, int((top + bottom) / 2 - lw / 2)), label)
    if c.show_legend:
        ly = top + 20
        for s in c.series:
            d.rectangle([right + 40, ly + 6, right + 66, ly + 32], fill=s.get("color", BLUE))
            d.text((right + 78, ly), s["name"], fill=GRAY_TEXT, font=tick_font)
            ly += 50
    out = io.BytesIO()
    img.save(out, "PNG", optimize=True)
    return out.getvalue()


def combine_panels(panels: list[bytes], labels: list[str]) -> bytes:
    """Side-by-side panels with A, B labels (a multi-panel figure)."""
    images = [PILImage.open(io.BytesIO(p)) for p in panels]
    w = sum(i.width for i in images) + 40 * (len(images) - 1)
    h = max(i.height for i in images)
    out = PILImage.new("RGB", (w, h), "white")
    x = 0
    for img, label in zip(images, labels):
        out.paste(img, (x, 0))
        ImageDraw.Draw(out).text((x + 20, 12), label, fill=(0, 0, 0), font=_font(60, bold=True))
        x += img.width + 40
    buf = io.BytesIO()
    out.save(buf, "PNG", optimize=True)
    return buf.getvalue()


# ------------------------------------------------------------- report PDFs

_registered = False


def register_fonts():
    global _registered
    if _registered:
        return
    from reportlab import rl_config
    rl_config.invariant = 1          # no creation time in the PDF, so runs match
    for family, file in [("Georgia", "Georgia"), ("Times", "Times New Roman"), ("Calibri", "Arial")]:
        pdfmetrics.registerFont(TTFont(family, f"{FONTS}/{file}.ttf"))
        pdfmetrics.registerFont(TTFont(f"{family}-Bold", f"{FONTS}/{file} Bold.ttf"))
        pdfmetrics.registerFont(TTFont(f"{family}-Italic", f"{FONTS}/{file} Italic.ttf"))
        pdfmetrics.registerFont(TTFont(f"{family}-BoldItalic", f"{FONTS}/{file} Bold Italic.ttf"))
        pdfmetrics.registerFontFamily(family, normal=family, bold=f"{family}-Bold",
                                      italic=f"{family}-Italic", boldItalic=f"{family}-BoldItalic")
    _registered = True


@dataclass
class Look:
    """How a student formats a report (the rubric checks font, spacing, margins)."""
    font: str = "Georgia"
    size: float = 12
    spacing: float = 2.0     # 2 = double spaced
    margin: float = 1.0      # inches
    indent: bool = True


class Report:
    """Builds a report the way it would come out of Word as a PDF: selectable
    text, headings in bold, charts pasted in as pictures."""

    def __init__(self, look: Look = Look()):
        register_fonts()
        self.look = look
        lead = look.size * 1.2 * look.spacing
        self.body = ParagraphStyle("body", fontName=look.font, fontSize=look.size, leading=lead,
                                   firstLineIndent=0.5 * inch if look.indent else 0)
        self.plain = ParagraphStyle("plain", parent=self.body, firstLineIndent=0)
        self.heading = ParagraphStyle("heading", parent=self.plain, fontName=f"{look.font}-Bold")
        self.title = ParagraphStyle("title", parent=self.heading, alignment=TA_CENTER)
        self.center = ParagraphStyle("center", parent=self.plain, alignment=TA_CENTER)
        self.hanging = ParagraphStyle("hanging", parent=self.plain, leftIndent=0.5 * inch, firstLineIndent=-0.5 * inch)
        self.story = []

    def title_block(self, title: str, names: str, extra: str = ""):
        self.story.append(Paragraph(title, self.title))
        self.story.append(Paragraph(names, self.center))
        if extra:
            self.story.append(Paragraph(extra, self.center))

    def h(self, text: str):
        self.story.append(Paragraph(text, self.heading))

    def sub(self, text: str):
        self.story.append(Paragraph(f"<i>{text}</i>", self.heading))

    def p(self, text: str, plain: bool = False):
        for para in [t for t in text.split("\n\n") if t.strip()]:
            self.story.append(Paragraph(" ".join(para.split()), self.plain if plain else self.body))

    def ref(self, text: str):
        self.story.append(Paragraph(" ".join(text.split()), self.hanging))

    def figure(self, label: str, png: bytes, legend: str, width_in: float = 6.0):
        img = PILImage.open(io.BytesIO(png))
        h = width_in * img.height / img.width
        self.story.append(KeepTogether([
            Paragraph(f"<b>{label}</b>", self.plain),
            Image(io.BytesIO(png), width=width_in * inch, height=h * inch),
            Paragraph(" ".join(legend.split()), self.plain),
        ]))

    def page_break(self):
        self.story.append(PageBreak())

    def space(self, points: float = 12):
        self.story.append(Spacer(1, points))

    def pdf(self, title: str, author: str) -> bytes:
        out = io.BytesIO()
        m = self.look.margin * inch
        doc = BaseDocTemplate(out, pagesize=letter, leftMargin=m, rightMargin=m, topMargin=m, bottomMargin=m,
                              title=title, author=author, creator="Microsoft Word")
        # No padding inside the frame, so the margins are exactly what the student set.
        frame = Frame(m, m, letter[0] - 2 * m, letter[1] - 2 * m, leftPadding=0, rightPadding=0, topPadding=0,
                      bottomPadding=0)
        doc.addPageTemplates([PageTemplate(id="page", frames=[frame])])
        doc.build(self.story)
        return out.getvalue()


def table_pdf(title: str, header: list[str], rows: list[list], landscape_cols: int = 0) -> bytes:
    """A spreadsheet printed or saved to PDF: a grid of cells."""
    register_fonts()
    out = io.BytesIO()
    doc = SimpleDocTemplate(out, pagesize=letter, leftMargin=36, rightMargin=36, topMargin=36, bottomMargin=36,
                            title=title, creator="Microsoft Excel")
    small = ParagraphStyle("cell", fontName="Calibri", fontSize=8, leading=10)
    data = [[Paragraph(escape(str(h)), small) for h in header]]
    for r in rows:
        data.append([Paragraph(escape("" if v is None else str(v)), small) for v in r])
    t = Table(data, repeatRows=1)
    t.setStyle(TableStyle([("GRID", (0, 0), (-1, -1), 0.25, (0.75, 0.75, 0.75)),
                           ("VALIGN", (0, 0), (-1, -1), "TOP")]))
    doc.build([t])
    return out.getvalue()


# ------------------------------------------------------------- Word files

def docx(paragraphs: list[str], title: str = "") -> bytes:
    """A minimal Word document with these paragraphs (headings start with #)."""
    body = []
    for para in paragraphs:
        bold = para.startswith("#")
        text = escape(para.lstrip("# "))
        run_pr = "<w:rPr><w:b/></w:rPr>" if bold else ""
        body.append(f'<w:p><w:r>{run_pr}<w:t xml:space="preserve">{text}</w:t></w:r></w:p>')
    document = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
                f'<w:body>{"".join(body)}</w:body></w:document>')
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(zipfile.ZipInfo("[Content_Types].xml", date_time=(2026, 9, 1, 12, 0, 0)),
                   '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                   '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                   '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                   '<Default Extension="xml" ContentType="application/xml"/>'
                   '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
                   '</Types>')
        z.writestr(zipfile.ZipInfo("_rels/.rels", date_time=(2026, 9, 1, 12, 0, 0)),
                   '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                   '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                   '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
                   '</Relationships>')
        z.writestr(zipfile.ZipInfo("word/document.xml", date_time=(2026, 9, 1, 12, 0, 0)), document)
    return out.getvalue()


# ----------------------------------------------------------- spreadsheets

def workbook_bytes(wb) -> bytes:
    """Saves a workbook with fixed times inside, so every run makes the same file."""
    wb.properties.created = datetime(2026, 9, 1, 12, 0)
    saved = io.BytesIO()
    wb.save(saved)
    out = io.BytesIO()
    with zipfile.ZipFile(saved) as src, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as dst:
        for item in src.infolist():
            data = src.read(item.filename)
            if item.filename == "docProps/core.xml":
                data = re.sub(rb"(<dcterms:modified[^>]*>)[^<]*", rb"\g<1>2026-09-01T12:00:00Z", data)
            dst.writestr(zipfile.ZipInfo(item.filename, date_time=(2026, 9, 1, 12, 0, 0)), data,
                         compress_type=zipfile.ZIP_DEFLATED)
    return out.getvalue()


TRACKER_HEADER = ["Article Link", "Article Title", "DOI", "Journal", "Authors", "Year",
                  "What was the purpose of the paper", "What information are  you using for your paper?",
                  "where is this information in the paper?", "What model system did the paper use?", "Other notes"]


def tracker_rows(refs: list["Ref"], uses: list[str]) -> list[list]:
    rows = []
    for ref, use in zip(refs, uses):
        rows.append([f"https://doi.org/{ref.doi}", ref.title, ref.doi, ref.journal, ref.authors, ref.year,
                     ref.purpose, use, ref.where, ref.model, ""])
    return rows


def tracker_xlsx(refs: list["Ref"], uses: list[str]) -> bytes:
    import openpyxl
    from openpyxl.styles import Alignment, Font
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.append(TRACKER_HEADER)
    for c in ws[1]:
        c.font = Font(bold=True)
    for row in tracker_rows(refs, uses):
        ws.append(row)
    widths = [34, 40, 22, 30, 30, 8, 40, 44, 26, 26, 20]
    for i, w in enumerate(widths):
        ws.column_dimensions[chr(65 + i)].width = w
    for row in ws.iter_rows(min_row=2):
        for c in row:
            c.alignment = Alignment(wrap_text=True, vertical="top")
    return workbook_bytes(wb)


# -------------------------------------------------------------- references

@dataclass
class Ref:
    """A fictional journal article."""
    key: str           # in-text form, e.g. "Marsh et al., 2018"
    authors: str
    year: int
    title: str
    journal: str
    volume: str
    pages: str
    doi: str
    purpose: str
    finding: str       # the annotation sentence
    where: str = "Results, Figure 2"
    model: str = "Spinacia oleracea"

    def cite(self) -> str:
        return (f"{self.authors} ({self.year}). {self.title}. <i>{self.journal}</i>, <i>{self.volume}</i>, "
                f"{self.pages}. https://doi.org/{self.doi}")

    def cite_missing_parts(self) -> str:
        """A citation with the volume, pages, and DOI left off."""
        return f"{self.authors.split(',')[0]} et al. {self.title}. {self.journal}. {self.year}"


# ------------------------------------------------------------ D2L downloads

def d2l_date(dt: datetime) -> str:
    """D2L writes "Sep 28, 2026 1131 PM" in file names."""
    hour = dt.hour % 12 or 12
    return f"{dt:%b} {dt.day}, {dt.year} {hour}{dt:%M} {'AM' if dt.hour < 12 else 'PM'}"


@dataclass
class Upload:
    student: Student
    when: datetime
    files: list[tuple[str, bytes]]     # (name the student gave it, contents)


def d2l_zip(assignment: str, assignment_id: int, downloaded: datetime, uploads: list[Upload]) -> tuple[str, bytes]:
    """A download the way D2L makes it: every file named
    "<user>-<assignment> - <Name> - <date> - <file name>", plus D2L's index.html."""
    name = f"{assignment} Download {d2l_date(downloaded)}"
    out = io.BytesIO()
    rows = []
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for up in uploads:
            prefix = f"{up.student.user_number}-{assignment_id}"
            rows.append(f"<tr bgcolor=#AAAAAA><td colspan=2><font color=white><b>{escape(up.student.last)}, "
                        f"{escape(up.student.first)}</b></td></tr>")
            for file_name, data in up.files:
                entry = f"{prefix} - {up.student.name} - {d2l_date(up.when)} - {file_name}"
                info = zipfile.ZipInfo(entry, date_time=up.when.timetuple()[:6])
                info.compress_type = zipfile.ZIP_DEFLATED
                z.writestr(info, data)
                rows.append(f"<tr bgcolor=white><td width=80% valign=top>{escape(file_name)}"
                            f"<p style='margin-top:3px;'><b>Comments:</b><br></td><td valign=top>"
                            f"<b>Submitted</b><br>{up.when:%b %-d, %Y %-I:%M %p}</td></tr>")
        html = ("﻿<html>\n<body bgcolor=white>\n<table width=440 cellpadding=1 cellspacing=0 border=0>\n"
                "<tr><td bgcolor=black>\n<table WIDTH=100% cellpadding=3 cellspacing=0 border=0 bgcolor=white>\n"
                + "".join(rows) + "</table></td></tr></table></body></html>")
        info = zipfile.ZipInfo("index.html", date_time=downloaded.timetuple()[:6])
        z.writestr(info, html.encode("utf-8"))
    return name, out.getvalue()
