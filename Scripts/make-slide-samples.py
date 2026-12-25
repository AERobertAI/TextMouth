#!/usr/bin/env python3
"""make-slide-samples.py: writes the slide deck samples the slide readers' tests read.

Usage: python3 -I -B Scripts/make-slide-samples.py [--check]

Writes, under TestData/format-samples, one made-up deck ("Harbour Pilot
Briefing") in three forms:

  pptx/harbour.pptx   a PowerPoint package (FMT33)
  odp/harbour.odp     an OpenDocument presentation package (FMT36)
  fodp/harbour.fodp   the same presentation as one flat XML document

Every word in them is made up for the tests (CC0-1.0). The files are written
by hand from the formats' specifications (ECMA-376 and OpenDocument 1.3) and
were not opened in PowerPoint, Keynote, or LibreOffice: they hold what the
readers must read and must pass over, not everything a program would write.
Each run on one computer writes the same bytes (fixed entry order and dates;
the compressed bytes can differ with another zlib), so `--check` says whether
the samples in the tree are the ones this script writes here; it exits 1 when
one differs or is missing, and writes nothing.

What the PowerPoint deck exercises:
  - slide order from presentation.xml's sldIdLst through its relationships:
    the parts are named against the order (slide3.xml is shown first);
  - a title placeholder that is not first in the shape tree, with a line break;
  - the date, footer, and slide-number placeholders, which are not read;
  - a body placeholder's bullets at two levels, a text box, a numbered list;
  - a picture with alternative text, a decorative picture, a hidden shape;
  - a hidden slide (show="0"), and a slide with no title;
  - a table with a merged row and an empty cell, in a frame with alternative text;
  - a group of two text boxes;
  - a diagram (SmartArt) whose words are in its own data part;
  - mc:AlternateContent, whose fallback must not be read as well;
  - a notes slide with its slide picture and number placeholders;
  - a relationship that climbs out of the package, which names no part.

The OpenDocument deck holds the same slides in that format's terms: the title
and outline frames, nested lists, a table with covered cells, a picture with
svg:desc, a group, a hidden page (a drawing-page style), footer and
page-number frames, an empty placeholder, a comment, and presentation:notes.
"""
import sys
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True

SAMPLES = Path(__file__).resolve().parent.parent / "TestData" / "format-samples"

# The date every entry carries, so each run writes the same bytes.
ENTRY_DATE = (2026, 11, 28, 0, 0, 0)

XML_HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'


def archive(entries, stored=()):
    """The bytes of a ZIP archive of `entries` (path, text), in that order; paths in `stored` are not compressed."""
    import io

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as package:
        for path, text in entries:
            info = zipfile.ZipInfo(path, ENTRY_DATE)
            info.compress_type = zipfile.ZIP_STORED if path in stored else zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            package.writestr(info, text.encode("utf-8"))
    return buffer.getvalue()


# ---------------------------------------------------------------------------
# PowerPoint
# ---------------------------------------------------------------------------

PML = (
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"'
)
REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def run(text):
    """A text run."""
    return f'<a:r><a:rPr lang="en-GB"/><a:t>{text}</a:t></a:r>'


def para(content, properties=""):
    """A paragraph of `content` (runs), with `properties` as its a:pPr element."""
    return f"<a:p>{properties}{content}</a:p>"


def shape(shape_id, name, body, placeholder=None, attributes=""):
    """A text shape: `placeholder` is its p:ph element, or None for a text box."""
    non_visual = f"<p:nvPr>{placeholder}</p:nvPr>" if placeholder else "<p:nvPr/>"
    box = "" if placeholder else ' txBox="1"'
    return (
        f'<p:sp><p:nvSpPr><p:cNvPr id="{shape_id}" name="{name}"{attributes}/><p:cNvSpPr{box}/>{non_visual}</p:nvSpPr>'
        f"<p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>{body}</p:txBody></p:sp>"
    )


def picture(shape_id, name, description, decorative=False):
    """A picture with alternative text, marked as decoration when `decorative`."""
    extension = ""
    if decorative:
        extension = (
            '<a:extLst><a:ext uri="{C183D7F6-B498-43B3-948B-1728B52AA6E4}">'
            '<adec:decorative xmlns:adec="http://schemas.microsoft.com/office/drawing/2017/decorative" val="1"/>'
            "</a:ext></a:extLst>"
        )
    return (
        f'<p:pic><p:nvPicPr><p:cNvPr id="{shape_id}" name="{name}" descr="{description}">{extension}</p:cNvPr>'
        "<p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill/><p:spPr/></p:pic>"
    )


def slide(shapes, hidden=False):
    """A slide part holding `shapes` in its shape tree."""
    show = ' show="0"' if hidden else ""
    return (
        f"{XML_HEAD}<p:sld {PML}{show}><p:cSld><p:spTree>"
        '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
        f"{shapes}</p:spTree></p:cSld></p:sld>"
    )


def relationships(entries):
    """A relationships part of `entries`: (id, type's last word, target[, mode])."""
    rows = ""
    for entry in entries:
        mode = f' TargetMode="{entry[3]}"' if len(entry) > 3 else ""
        rows += f'<Relationship Id="{entry[0]}" Type="{REL}/{entry[1]}" Target="{entry[2]}"{mode}/>'
    return (
        f'{XML_HEAD}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">{rows}'
        "</Relationships>"
    )


def cell(text, attributes=""):
    """A table cell holding `text`."""
    return f"<a:tc{attributes}><a:txBody><a:bodyPr/><a:lstStyle/>{para(run(text) if text else '')}</a:txBody><a:tcPr/></a:tc>"


def pptx():
    """The PowerPoint sample's bytes."""
    title_slide = slide(
        shape(2, "Subtitle 1", para(run("Morning tide, berth nine")), '<p:ph type="subTitle" idx="1"/>')
        + shape(3, "Title 2", para(run("Harbour Pilot") + "<a:br/>" + run("Briefing")), '<p:ph type="ctrTitle"/>')
        + shape(4, "Date 3", para(run("1 March")), '<p:ph type="dt" sz="half" idx="10"/>')
        + shape(5, "Footer 4", para(run("Port Authority")), '<p:ph type="ftr" sz="quarter" idx="11"/>')
        + shape(
            6, "Number 5", para('<a:fld id="{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}" type="slidenum"><a:t>1</a:t></a:fld>'),
            '<p:ph type="sldNum" sz="quarter" idx="12"/>',
        )
    )
    tides = slide(
        shape(2, "Title 1", para(run("Tide Windows")), '<p:ph type="title"/>')
        + shape(
            3, "Content 2",
            para(run("High water at 06:40"))
            + para(run("Slack lasts twenty minutes"), '<a:pPr lvl="1"/>')
            + para(run("Low water at 12:55"))
            + para(""),
            '<p:ph idx="1"/>',
        )
        + shape(4, "TextBox 3", para(run("Check the gauge ") + run("before leaving the quay.")))
        + picture(5, "Picture 4", "Chart of the channel with the dredged lane marked")
        + picture(6, "Picture 5", "Ribbon", decorative=True)
        + shape(7, "TextBox 6", para(run("Draft only")), attributes=' hidden="1"')
    )
    old = slide(
        shape(2, "Title 1", para(run("Old Schedule")), '<p:ph type="title"/>')
        + shape(3, "Content 2", para(run("Do not read this slide.")), '<p:ph idx="1"/>'),
        hidden=True,
    )
    # A row of one cell across three columns: the cell that spans, then the two it covers.
    spanning = ' gridSpan="3"'
    merged = ' hMerge="1"'
    table = (
        '<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="3" name="Table 2" descr="Berth table"/>'
        "<p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm/>"
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr/><a:tblGrid/>'
        f'<a:tr h="1">{cell("Berth")}{cell("Depth")}{cell("Crane")}</a:tr>'
        f'<a:tr h="1">{cell("Nine")}{cell("11 metres")}{cell("Yes")}</a:tr>'
        f'<a:tr h="1">{cell("Twelve")}{cell("8 metres")}{cell("")}</a:tr>'
        f'<a:tr h="1">{cell("Closed for dredging", spanning)}{cell("", merged)}{cell("", merged)}</a:tr>'
        "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
    )
    group = (
        '<p:grpSp><p:nvGrpSpPr><p:cNvPr id="4" name="Group 3"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
        + shape(5, "TextBox 4", para(run("North quay")))
        + shape(6, "TextBox 5", para(run("South quay")))
        + "</p:grpSp>"
    )
    diagram = (
        '<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="7" name="Diagram 6"/><p:cNvGraphicFramePr/><p:nvPr/>'
        "</p:nvGraphicFramePr><p:xfrm/>"
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/diagram">'
        '<dgm:relIds xmlns:dgm="http://schemas.openxmlformats.org/drawingml/2006/diagram" r:dm="rId2" r:lo="rId3"/>'
        "</a:graphicData></a:graphic></p:graphicFrame>"
    )
    alternate = (
        '<mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006">'
        '<mc:Choice xmlns:a14="http://schemas.microsoft.com/office/drawing/2010/main" Requires="a14">'
        + shape(8, "TextBox 7", para(run("Wind limit: 25 knots")))
        + "</mc:Choice><mc:Fallback>"
        + picture(8, "Picture 7", "Fallback picture of the wind limit")
        + "</mc:Fallback></mc:AlternateContent>"
    )
    berths = slide(shape(2, "Title 1", para(run("Berths")), '<p:ph type="title"/>') + table + group + diagram + alternate)
    questions = slide(
        shape(2, "TextBox 1", para(run("Questions for the harbour master")))
        + shape(
            3, "TextBox 2",
            para(run("Radio channel"), '<a:pPr><a:buAutoNum type="arabicPeriod"/></a:pPr>')
            + para(run("Pilot ladder side"), '<a:pPr><a:buAutoNum type="arabicPeriod"/></a:pPr>'),
        )
    )
    notes = (
        f"{XML_HEAD}<p:notes {PML}><p:cSld><p:spTree>"
        '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
        '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image 1"/><p:cNvSpPr/><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr>'
        "<p:spPr/></p:sp>"
        + shape(3, "Notes 2", para(run("Remind the crew that the gauge reads in metres.")), '<p:ph type="body" idx="1"/>')
        + shape(
            4, "Number 3", para('<a:fld id="{B6F15528-21DE-4FAA-801E-634DDDAF4B2C}" type="slidenum"><a:t>2</a:t></a:fld>'),
            '<p:ph type="sldNum" sz="quarter" idx="10"/>',
        )
        + "</p:spTree></p:cSld></p:notes>"
    )
    point = '<dgm:pt modelId="{0}"><dgm:prSet/><dgm:spPr/><dgm:t><a:bodyPr/><a:lstStyle/>{1}</dgm:t></dgm:pt>'
    diagram_data = (
        f'{XML_HEAD}<dgm:dataModel xmlns:dgm="http://schemas.openxmlformats.org/drawingml/2006/diagram" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><dgm:ptLst>'
        '<dgm:pt modelId="0" type="doc"><dgm:prSet/><dgm:spPr/><dgm:t><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr/></a:p></dgm:t></dgm:pt>'
        + point.format(1, para(run("Signal")))
        + point.format(2, para(run("Approach")))
        + '<dgm:pt modelId="9" type="sibTrans"><dgm:prSet/><dgm:spPr/><dgm:t><a:bodyPr/><a:lstStyle/>'
        + para(run("A transition's own text"))
        + "</dgm:t></dgm:pt>"
        + point.format(3, para(run("Moor")))
        + "</dgm:ptLst><dgm:cxnLst/></dgm:dataModel>"
    )
    # The content slides' layout, and the master whose body style gives their
    # paragraphs bullets.
    empty_tree = '<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>'
    layout = f"{XML_HEAD}<p:sldLayout {PML}>{empty_tree}</p:sldLayout>"
    bullets = "".join(f'<a:lvl{level}pPr><a:buChar char="\u2022"/></a:lvl{level}pPr>' for level in range(1, 10))
    master = f"{XML_HEAD}<p:sldMaster {PML}>{empty_tree}<p:txStyles><p:bodyStyle>{bullets}</p:bodyStyle></p:txStyles></p:sldMaster>"
    presentation = (
        f"{XML_HEAD}<p:presentation {PML}>"
        '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId9"/></p:sldMasterIdLst>'
        "<p:sldIdLst>"
        '<p:sldId id="256" r:id="rId3"/><p:sldId id="257" r:id="rId1"/><p:sldId id="258" r:id="rId4"/>'
        '<p:sldId id="259" r:id="rId2"/><p:sldId id="260" r:id="rId5"/>'
        '</p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>'
    )
    content_types = (
        f'{XML_HEAD}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/ppt/presentation.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
        + "".join(
            f'<Override PartName="/ppt/slides/slide{n}.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>'
            for n in range(1, 6)
        )
        + '<Override PartName="/ppt/notesSlides/notesSlide1.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml"/>'
        '<Override PartName="/ppt/diagrams/data1.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.drawingml.diagramData+xml"/>'
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        "</Types>"
    )
    core = (
        f'{XML_HEAD}<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Harbour Pilot Briefing</dc:title>'
        "<dc:creator>A. Sample</dc:creator></cp:coreProperties>"
    )
    return archive([
        ("[Content_Types].xml", content_types),
        ("_rels/.rels", relationships([
            ("rId1", "officeDocument", "ppt/presentation.xml"),
            ("rId2", "metadata/core-properties", "docProps/core.xml"),
        ])),
        ("docProps/core.xml", core),
        ("ppt/presentation.xml", presentation),
        ("ppt/_rels/presentation.xml.rels", relationships([
            ("rId1", "slide", "slides/slide1.xml"),
            ("rId2", "slide", "slides/slide2.xml"),
            ("rId3", "slide", "slides/slide3.xml"),
            ("rId4", "slide", "slides/slide4.xml"),
            ("rId5", "slide", "/ppt/slides/slide5.xml"),
            ("rId9", "slideMaster", "slideMasters/slideMaster1.xml"),
        ])),
        ("ppt/slides/slide1.xml", tides),
        ("ppt/slides/_rels/slide1.xml.rels", relationships([
            ("rId1", "notesSlide", "../notesSlides/notesSlide1.xml"),
            ("rId2", "hyperlink", "https://example.org/tides", "External"),
            ("rId3", "slideLayout", "../slideLayouts/slideLayout2.xml"),
        ])),
        ("ppt/slides/slide2.xml", berths),
        ("ppt/slides/_rels/slide2.xml.rels", relationships([
            ("rId1", "slideLayout", "../slideLayouts/slideLayout2.xml"),
            ("rId2", "diagramData", "../diagrams/data1.xml"),
            ("rId3", "diagramLayout", "../../../outside/layout1.xml"),
        ])),
        ("ppt/slides/slide3.xml", title_slide),
        ("ppt/slides/slide4.xml", old),
        ("ppt/slides/slide5.xml", questions),
        ("ppt/notesSlides/notesSlide1.xml", notes),
        ("ppt/diagrams/data1.xml", diagram_data),
        ("ppt/slideLayouts/slideLayout2.xml", layout),
        ("ppt/slideLayouts/_rels/slideLayout2.xml.rels", relationships([
            ("rId1", "slideMaster", "../slideMasters/slideMaster1.xml"),
        ])),
        ("ppt/slideMasters/slideMaster1.xml", master),
    ])


# ---------------------------------------------------------------------------
# OpenDocument
# ---------------------------------------------------------------------------

ODF = (
    'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
    'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
    'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
    'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
    'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
    'xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" '
    'xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" '
    'xmlns:xlink="http://www.w3.org/1999/xlink" '
    'xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" office:version="1.3"'
)
ODP_TYPE = "application/vnd.oasis.opendocument.presentation"

ODF_META = (
    "<office:meta><dc:title>Harbour Pilot Briefing</dc:title><meta:initial-creator>A. Sample</meta:initial-creator>"
    "</office:meta>"
)

ODF_AUTOMATIC_STYLES = (
    "<office:automatic-styles>"
    '<style:style style:name="dp1" style:family="drawing-page"><style:drawing-page-properties '
    'presentation:display-footer="true"/></style:style>'
    '<style:style style:name="dp2" style:family="drawing-page"><style:drawing-page-properties '
    'presentation:visibility="hidden"/></style:style>'
    "</office:automatic-styles>"
)


def frame(presentation_class, content, extra=""):
    """A frame of `presentation_class` (or none) holding a text box of `content`."""
    named = f' presentation:class="{presentation_class}"' if presentation_class else ""
    return f"<draw:frame{named}{extra}><draw:text-box>{content}</draw:text-box></draw:frame>"


def text_p(text):
    """A paragraph."""
    return f"<text:p>{text}</text:p>"


def odf_cell(text, attributes=""):
    """A table cell holding `text`."""
    return f"<table:table-cell{attributes}>{text_p(text) if text else ''}</table:table-cell>"


def odf_body():
    """The presentation's body, the same in the package and the flat document."""
    title_page = (
        '<draw:page draw:name="page1" draw:style-name="dp1">'
        + frame("subtitle", text_p("Morning tide, berth nine"))
        + frame("title", text_p("Harbour Pilot<text:line-break/>Briefing"))
        + frame("date-time", text_p("1 March"))
        + frame("footer", text_p("Port Authority"))
        + frame("page-number", text_p("<text:page-number>1</text:page-number>"))
        + "</draw:page>"
    )
    outline = (
        "<text:list><text:list-item>" + text_p("High water at 06:40")
        + "<text:list><text:list-item>" + text_p("Slack lasts twenty minutes") + "</text:list-item></text:list>"
        + "</text:list-item><text:list-item>" + text_p("Low water at 12:55") + "</text:list-item></text:list>"
    )
    tides_page = (
        '<draw:page draw:name="page2" draw:style-name="dp1">'
        + frame("title", text_p("Tide Windows"))
        + frame("outline", outline)
        + frame("", text_p(
            'Check the gauge<office:annotation><dc:creator>A. Sample</dc:creator>'
            + text_p("A comment that is not read") + "</office:annotation><text:s text:c=\"2\"/>"
            "<text:span>before leaving</text:span><text:tab/>the quay."
        ))
        + '<draw:frame><draw:image xlink:href="Pictures/chart.png"/><svg:title>Chart</svg:title>'
        "<svg:desc>Chart of the channel with the dredged lane marked</svg:desc></draw:frame>"
        + frame("object", text_p("Click to add an object"), ' presentation:placeholder="true"')
        + '<presentation:notes draw:style-name="dp1"><draw:page-thumbnail draw:page-number="2"/>'
        + frame("notes", text_p("Remind the crew that the gauge reads in metres."))
        + "</presentation:notes></draw:page>"
    )
    hidden_page = (
        '<draw:page draw:name="page3" draw:style-name="dp2">'
        + frame("title", text_p("Old Schedule"))
        + frame("outline", text_p("Do not read this slide."))
        + "</draw:page>"
    )
    table = (
        "<draw:frame><svg:desc>Berth table</svg:desc><table:table>"
        '<table:table-column table:number-columns-repeated="3"/>'
        f'<table:table-row>{odf_cell("Berth")}{odf_cell("Depth")}{odf_cell("Crane")}</table:table-row>'
        f'<table:table-row>{odf_cell("Nine")}{odf_cell("11 metres")}{odf_cell("Yes")}</table:table-row>'
        f'<table:table-row>{odf_cell("Twelve")}{odf_cell("8 metres")}{odf_cell("")}</table:table-row>'
        '<table:table-row><table:table-cell table:number-columns-spanned="3"><text:p>Closed for dredging</text:p>'
        "</table:table-cell><table:covered-table-cell/><table:covered-table-cell/></table:table-row>"
        "</table:table></draw:frame>"
    )
    berths_page = (
        '<draw:page draw:name="page4" draw:style-name="dp1">'
        + frame("title", text_p("Berths"))
        + table
        + "<draw:g>" + frame("", text_p("North quay"))
        + "<draw:custom-shape>" + text_p("South quay") + "</draw:custom-shape></draw:g>"
        + "</draw:page>"
    )
    questions_page = (
        '<draw:page draw:name="page5" draw:style-name="dp1">'
        + frame("", text_p("Questions for the harbour master"))
        + frame("", "<text:list><text:list-item>" + text_p("Radio channel") + "</text:list-item><text:list-item>"
                + text_p("Pilot ladder side") + "</text:list-item></text:list>")
        + "</draw:page>"
    )
    return (
        "<office:body><office:presentation>"
        + title_page + tides_page + hidden_page + berths_page + questions_page
        + "</office:presentation></office:body>"
    )


def odp():
    """The OpenDocument package's bytes."""
    content = f"{XML_HEAD}<office:document-content {ODF}>{ODF_AUTOMATIC_STYLES}{odf_body()}</office:document-content>"
    meta = f"{XML_HEAD}<office:document-meta {ODF}>{ODF_META}</office:document-meta>"
    manifest = (
        f'{XML_HEAD}<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" '
        'manifest:version="1.3">'
        f'<manifest:file-entry manifest:full-path="/" manifest:version="1.3" manifest:media-type="{ODP_TYPE}"/>'
        '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>'
        '<manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>'
        "</manifest:manifest>"
    )
    return archive(
        [("mimetype", ODP_TYPE), ("content.xml", content), ("meta.xml", meta), ("META-INF/manifest.xml", manifest)],
        stored=("mimetype",),
    )


def fodp():
    """The flat OpenDocument presentation's bytes."""
    document = (
        f'{XML_HEAD}<office:document {ODF} office:mimetype="{ODP_TYPE}">'
        f"{ODF_META}{ODF_AUTOMATIC_STYLES}{odf_body()}</office:document>\n"
    )
    return document.encode("utf-8")


def main():
    """Writes the samples, or with --check says whether the tree's are current."""
    samples = {"pptx/harbour.pptx": pptx(), "odp/harbour.odp": odp(), "fodp/harbour.fodp": fodp()}
    checking = "--check" in sys.argv[1:]
    stale = []
    for relative, data in samples.items():
        path = SAMPLES / relative
        if checking:
            if not path.is_file() or path.read_bytes() != data:
                stale.append(relative)
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        print(f"wrote {relative} ({len(data)} bytes)")
    if stale:
        print("not what this script writes: " + ", ".join(stale))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
