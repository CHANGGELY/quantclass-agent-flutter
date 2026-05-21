from __future__ import annotations

import re
from pathlib import Path

from docx import Document
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs" / "creative_proposal.md"
OUTPUT_DIR = ROOT / "output" / "doc"
OUTPUT = OUTPUT_DIR / "量化培训大师手机App创意方案.docx"


def set_run_font(run, east_asia: str = "微软雅黑", ascii_font: str = "Calibri", size: int | None = None) -> None:
    run.font.name = ascii_font
    run._element.rPr.rFonts.set(qn("w:eastAsia"), east_asia)
    if size is not None:
        run.font.size = Pt(size)


def set_paragraph_spacing(paragraph, before: float = 0, after: float = 6, line: float = 1.25) -> None:
    fmt = paragraph.paragraph_format
    fmt.space_before = Pt(before)
    fmt.space_after = Pt(after)
    fmt.line_spacing = line


def set_cell_shading(paragraph, fill: str) -> None:
    p_pr = paragraph._p.get_or_add_pPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:fill"), fill)
    p_pr.append(shd)


def configure_document(document: Document) -> None:
    section = document.sections[0]
    section.top_margin = Cm(2.2)
    section.bottom_margin = Cm(2.0)
    section.left_margin = Cm(2.2)
    section.right_margin = Cm(2.2)

    styles = document.styles
    normal = styles["Normal"]
    normal.font.name = "Calibri"
    normal._element.rPr.rFonts.set(qn("w:eastAsia"), "微软雅黑")
    normal.font.size = Pt(10.5)

    for style_name, size, color in [
        ("Title", 22, "163A3A"),
        ("Heading 1", 16, "163A3A"),
        ("Heading 2", 13, "1F4F46"),
        ("Heading 3", 11, "25635B"),
    ]:
        style = styles[style_name]
        style.font.name = "Calibri"
        style._element.rPr.rFonts.set(qn("w:eastAsia"), "微软雅黑")
        style.font.size = Pt(size)
        style.font.bold = True
        style.font.color.rgb = RGBColor.from_string(color)


def add_title(document: Document, text: str) -> None:
    paragraph = document.add_paragraph()
    paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
    set_paragraph_spacing(paragraph, before=0, after=18, line=1.2)
    run = paragraph.add_run(text)
    set_run_font(run, size=22)
    run.bold = True
    run.font.color.rgb = RGBColor(22, 58, 58)


def add_body_paragraph(document: Document, text: str) -> None:
    paragraph = document.add_paragraph()
    paragraph.paragraph_format.first_line_indent = Cm(0.74)
    set_paragraph_spacing(paragraph, after=7, line=1.35)
    add_inline_runs(paragraph, text)


def add_list_item(document: Document, text: str) -> None:
    paragraph = document.add_paragraph(style="List Bullet")
    paragraph.paragraph_format.left_indent = Cm(0.55)
    paragraph.paragraph_format.first_line_indent = Cm(-0.25)
    set_paragraph_spacing(paragraph, after=5, line=1.25)
    add_inline_runs(paragraph, text)


def add_code_block(document: Document, lines: list[str]) -> None:
    for line in lines:
        paragraph = document.add_paragraph()
        paragraph.paragraph_format.left_indent = Cm(0.45)
        set_paragraph_spacing(paragraph, after=0, line=1.05)
        set_cell_shading(paragraph, "F3F6F4")
        run = paragraph.add_run(line if line else " ")
        set_run_font(run, east_asia="等线", ascii_font="Consolas", size=9)
        run.font.color.rgb = RGBColor(51, 65, 85)


def add_inline_runs(paragraph, text: str) -> None:
    parts = re.split(r"(`[^`]+`)", text)
    for part in parts:
        if not part:
            continue
        if part.startswith("`") and part.endswith("`"):
            run = paragraph.add_run(part[1:-1])
            set_run_font(run, east_asia="等线", ascii_font="Consolas", size=9)
            run.font.color.rgb = RGBColor(15, 118, 110)
        else:
            run = paragraph.add_run(part)
            set_run_font(run, size=10)


def convert_markdown_to_docx(markdown: str, output: Path) -> None:
    document = Document()
    configure_document(document)

    in_code = False
    code_lines: list[str] = []
    first_heading = True

    for raw_line in markdown.splitlines():
        line = raw_line.rstrip()
        stripped = line.strip()

        if stripped.startswith("```"):
            if in_code:
                add_code_block(document, code_lines)
                code_lines = []
                in_code = False
            else:
                in_code = True
            continue

        if in_code:
            code_lines.append(line)
            continue

        if not stripped:
            continue

        if stripped.startswith("# "):
            title = stripped[2:].strip()
            if first_heading:
                add_title(document, title)
                first_heading = False
            else:
                document.add_heading(title, level=1)
            continue

        if stripped.startswith("## "):
            paragraph = document.add_heading(stripped[3:].strip(), level=1)
            set_paragraph_spacing(paragraph, before=12, after=8, line=1.2)
            continue

        if stripped.startswith("### "):
            paragraph = document.add_heading(stripped[4:].strip(), level=2)
            set_paragraph_spacing(paragraph, before=8, after=6, line=1.2)
            continue

        if stripped.startswith("- "):
            add_list_item(document, stripped[2:].strip())
            continue

        add_body_paragraph(document, stripped)

    if code_lines:
        add_code_block(document, code_lines)

    output.parent.mkdir(parents=True, exist_ok=True)
    document.save(output)


def main() -> None:
    markdown = SOURCE.read_text(encoding="utf-8")
    convert_markdown_to_docx(markdown, OUTPUT)
    print(str(OUTPUT))


if __name__ == "__main__":
    main()
