// ─────────────────────────────────────────────────────────────────────────────
//  COE ASSIGNMENT & LAB REPORT — TYPST TEMPLATE ENGINE
//  Department of Computer Engineering, Prince of Songkla University
//
//  HOW TO USE:
//    1. Copy `new_report.typ` to your assignment folder as your main file.
//    2. Add `#import "report_template.typ": *` at the top.
//    3. Fill in #show: assignment_report.with(...) with your details.
//    4. Write your content below using headings, callouts, and helpers.
//    5. Run: typst compile your_file.typ
//
//  This file is the PURE ENGINE — do NOT put report content here.
// ─────────────────────────────────────────────────────────────────────────────

// =============================================================================
//  1. TEMPLATE ENGINE & STYLING DEFINITIONS
// =============================================================================

#let assignment_report(
  // ── Cover page ──────────────────────────────────────────────────────────
  title:        "รายงานการทดลอง",
  subtitle:     none,
  assignment_no: none,   // e.g. "1", "2", "การทดลองที่ 1", "ใบงานที่ 2"

  // ── Course info ─────────────────────────────────────────────────────────
  course_code:  none,
  course_name:  none,
  department:   "ภาควิชาวิศวกรรมคอมพิวเตอร์",
  faculty:      "คณะวิศวกรรมศาสตร์",
  university:   "มหาวิทยาลัยสงขลานครินทร์",

  // ── Logo ────────────────────────────────────────────────────────────────
  logo:         "Logo_COE.png",  // path string or `none` to hide
  logo_width:   38%,

  // ── Authors ─────────────────────────────────────────────────────────────
  // Accepts:
  //   • A tuple of dicts:  ((name: "...", id: "...", sec: "01"), ...)
  //   • A single dict:     (name: "...", id: "...")
  //   • A plain string:    "John Doe"
  authors: (),

  // ── Other metadata ──────────────────────────────────────────────────────
  instructor:   none,   // e.g. "ผศ.ดร. ..."
  date:         none,   // e.g. "1 มกราคม 2568"

  // ── Table of contents ───────────────────────────────────────────────────
  toc:          true,
  toc_title:    "สารบัญ (Table of Contents)",
  toc_depth:    3,

  // ── Theme colors ────────────────────────────────────────────────────────
  accent_color:       rgb("#3949ab"),  // indigo — headings, lines, boxes
  header_dark_color:  rgb("#1a1a2e"),  // deep navy — H1, cover title
  secondary_color:    rgb("#16213e"),  // dark blue — H2, H3
  table_header_color: rgb("#e8eaf6"),  // soft lavender — table header bg

  // ── Typography & layout ─────────────────────────────────────────────────
  font_family: ("Times New Roman", "Sarabun", "Arial"),
  font_size:   11pt,
  lang:        "th",
  paper:       "a4",
  margin:      (top: 2.8cm, bottom: 2.5cm, left: 3cm, right: 2.5cm),

  body,
) = {

  // ── Derived values ──────────────────────────────────────────────────────
  let formatted_no = if assignment_no != none {
    let s = str(assignment_no)
    let already_labeled = s.starts-with("Assignment") or s.starts-with("Lab") or s.starts-with("การทดลองที่") or s.starts-with("ใบงานที่")
    if already_labeled { s } else { "Assignment " + s }
  } else { none }

  let doc_title = if formatted_no != none {
    formatted_no + if subtitle != none { " – " + subtitle } else { "" }
  } else { title }

  let author_names = if type(authors) == array {
    authors.map(a => if type(a) == dictionary {
      a.at("name", default: "")
    } else { str(a) }).join(", ")
  } else if type(authors) == dictionary {
    authors.at("name", default: "")
  } else { str(authors) }

  let course_label = if course_code != none and course_name != none {
    course_code + " " + course_name
  } else if course_code != none { course_code
  } else if course_name != none { course_name
  } else { "" }

  // ── Document metadata ───────────────────────────────────────────────────
  set document(title: doc_title, author: author_names)

  // ── Page setup (running header & footer) ────────────────────────────────
  set page(
    paper: paper,
    margin: margin,
    header: context {
      let page_num = counter(page).get().first()
      let min_page = if toc { 3 } else { 2 }
      if page_num >= min_page {
        set text(size: 9pt, fill: rgb("#555555"), font: font_family)
        grid(
          columns: (1fr, auto),
          align(left)[
            #course_label
            #if formatted_no != none [ — #formatted_no]
          ],
          align(right)[
            #if subtitle != none { subtitle } else { title }
          ],
        )
        v(-4pt)
        line(length: 100%, stroke: 0.4pt + rgb("#bbbbbb"))
      }
    },
    footer: context {
      let page_num = counter(page).get().first()
      let min_page = if toc { 3 } else { 2 }
      if page_num >= min_page {
        set text(size: 9pt, fill: rgb("#555555"), font: font_family)
        v(-4pt)
        line(length: 100%, stroke: 0.4pt + rgb("#bbbbbb"))
        v(2pt)

        let author_footer_str = if type(authors) == array and authors.len() > 1 {
          let ids = authors.filter(a => type(a) == dictionary and "id" in a).map(a => a.id)
          if ids.len() > 0 [รหัสนักศึกษา: #ids.join(", ")]
          else [#author_names]
        } else if type(authors) == array and authors.len() == 1 {
          let a = authors.at(0)
          if type(a) == dictionary {
            if "id" in a [รหัสนักศึกษา: #a.id | #a.name]
            else [#a.name]
          } else { str(a) }
        } else if type(authors) == dictionary {
          if "id" in authors [รหัสนักศึกษา: #authors.id | #authors.name]
          else [#authors.name]
        } else { str(authors) }

        grid(
          columns: (1fr, auto),
          align(left)[#author_footer_str],
          align(right)[
            หน้า #counter(page).display("1")
            จาก #counter(page).final().first()
          ],
        )
      }
    },
  )

  // ── Global typography ───────────────────────────────────────────────────
  set text(font: font_family, size: font_size, lang: lang)
  set par(justify: true, leading: 0.8em)
  set heading(numbering: "1.1")
  set table(stroke: 0.5pt + rgb("#cccccc"), inset: 6pt)
  set figure(placement: none)

  // H1 — full-width underline
  show heading.where(level: 1): it => {
    v(1em)
    set text(size: 13pt, weight: "bold", fill: header_dark_color)
    block[
      #it
      #v(-6pt)
      #line(length: 100%, stroke: 1.5pt + accent_color)
    ]
    v(0.4em)
  }

  // H2
  show heading.where(level: 2): it => {
    v(0.6em)
    set text(size: 11.5pt, weight: "bold", fill: secondary_color)
    it
    v(0.1em)
  }

  // H3
  show heading.where(level: 3): it => {
    v(0.4em)
    set text(size: 11pt, weight: "bold", fill: secondary_color)
    it
    v(0.05em)
  }

  // Table header row styling
  show table.cell.where(y: 0): set text(weight: "bold", size: 10pt)
  show table.cell.where(y: 0): set table.cell(fill: table_header_color)

  // Figure captions
  show figure.caption: set text(size: 9.5pt, style: "italic", fill: rgb("#333333"))

  // Inline code
  show raw.where(block: false): it => box(
    fill: rgb("#f0f0f0"),
    stroke: 0.5pt + rgb("#cccccc"),
    inset: (x: 4pt, y: 2pt),
    radius: 3pt,
    it
  )

  // Code blocks
  show raw.where(block: true): code => {
    block(
      fill: rgb("#f8f9fa"),
      stroke: 0.5pt + rgb("#dcdcdc"),
      inset: 12pt,
      radius: 4pt,
      width: 100%,
      code,
    )
  }

  // ── COVER PAGE ──────────────────────────────────────────────────────────
  page(margin: margin, header: none, footer: none)[
    #align(center)[
      #v(0.5cm)

      // Logo
      #if logo != none [
        #if type(logo) == str [
          #image(logo, width: logo_width)
        ] else [
          #logo
        ]
      ]
      #v(1.0cm)

      // Assignment number / main title
      #if formatted_no != none [
        #text(size: 22pt, weight: "bold", fill: header_dark_color)[#formatted_no]
        #v(0.3cm)
        #line(length: 55%, stroke: 2.5pt + accent_color)
        #v(0.3cm)
      ] else [
        #text(size: 22pt, weight: "bold", fill: header_dark_color)[#title]
        #v(0.3cm)
        #line(length: 55%, stroke: 2.5pt + accent_color)
        #v(0.3cm)
      ]

      // Subtitle
      #if subtitle != none [
        #text(size: 14pt, weight: "bold", fill: accent_color)[#subtitle]
        #v(0.2cm)
      ]

      // Main title shown below when assignment_no is set
      #if formatted_no != none and title != "รายงานการทดลอง" [
        #text(size: 10.5pt, fill: rgb("#555555"), style: "italic")[#title]
      ]

      #v(1.2cm)

      // ── Info text (plain, no frame) ──────────────────────────────────
      // No rect/box/stroke/fill — just text. Each field rendered only if not none.
      #align(center)[
        #block(width: 82%)[
          #set align(left)
          #set text(size: 10.5pt)

          #let authors_list = if type(authors) == array { authors } else { (authors,) }
          #let info_cells = ()

          // Author rows
          #for (idx, auth) in authors_list.enumerate() {
            let label = if authors_list.len() > 1 [
              *ชื่อ-สกุล (#(idx + 1)):*
            ] else [
              *ชื่อ-สกุล:*
            ]
            if type(auth) == dictionary {
              let detail = auth.at("name", default: "")
              let extra = ()
              if "id"  in auth { extra.push("รหัส: " + auth.id) }
              if "sec" in auth { extra.push("Sec: " + str(auth.sec)) }
              let extra_str = if extra.len() > 0 {
                " (" + extra.join(", ") + ")"
              } else { "" }
              info_cells.push(label)
              info_cells.push([#detail#extra_str])
            } else {
              info_cells.push(label)
              info_cells.push([#auth])
            }
          }

          // Course
          #if course_label != "" {
            info_cells.push([*รายวิชา:*])
            info_cells.push([#course_label])
          }

          // Optional fields — shown only if provided
          #if instructor != none {
            info_cells.push([*อาจารย์ผู้สอน:*])
            info_cells.push([#instructor])
          }
          #if department != none {
            info_cells.push([*ภาควิชา/สาขา:*])
            info_cells.push([#department])
          }
          #if faculty != none {
            info_cells.push([*คณะ/มหาวิทยาลัย:*])
            info_cells.push([#faculty, #university])
          }
          #if date != none {
            info_cells.push([*วันที่ส่ง:*])
            info_cells.push([#date])
          }

          #grid(
            columns: (auto, 1fr),
            column-gutter: 14pt,
            row-gutter: 9pt,
            ..info_cells,
          )
        ]
      ]
    ]
  ]

  // ── TABLE OF CONTENTS PAGE ──────────────────────────────────────────────
  if toc {
    page(margin: margin, header: none, footer: none)[
      #set text(size: 11pt)
      #align(center)[
        #text(size: 14pt, weight: "bold", fill: header_dark_color)[#toc_title]
        #v(0.3cm)
        #line(length: 55%, stroke: 1.5pt + accent_color)
      ]
      #v(0.8cm)
      #outline(
        title: none,
        indent: 1.5em,
        depth: toc_depth,
      )
    ]
  }

  // ── MAIN BODY ───────────────────────────────────────────────────────────
  body
}


// =============================================================================
//  2. CALLOUT BOXES
// =============================================================================

/// Generic callout box.
/// type: "info" | "note" | "warning" | "tip" | "important"
#let callout(type: "info", title: none, body) = {
  let colors = (
    info:      (border: rgb("#2196f3"), bg: rgb("#e3f2fd"), icon: "ℹ️",  label: "Information"),
    note:      (border: rgb("#3f51b5"), bg: rgb("#e8eaf6"), icon: "📌", label: "Note"),
    warning:   (border: rgb("#ff9800"), bg: rgb("#fff3e0"), icon: "⚠️",  label: "Warning"),
    tip:       (border: rgb("#4caf50"), bg: rgb("#e8f5e9"), icon: "💡", label: "Tip / Best Practice"),
    important: (border: rgb("#f44336"), bg: rgb("#ffebee"), icon: "🚨", label: "Important"),
  )
  let cfg       = colors.at(type, default: colors.info)
  let box_title = if title != none { title } else { cfg.label }

  rect(
    width: 100%,
    stroke: (left: 4pt + cfg.border, rest: 0.5pt + cfg.border.lighten(60%)),
    fill: cfg.bg,
    radius: (right: 4pt),
    inset: 10pt,
  )[
    #grid(
      columns: (auto, 1fr),
      gutter: 8pt,
      align: (left + top, left + top),
      [#text(size: 12pt)[#cfg.icon]],
      [
        #text(weight: "bold", fill: cfg.border.darken(20%))[#box_title]
        #v(2pt)
        #set text(size: 10pt)
        #body
      ],
    )
  ]
}

// Shorthand aliases
#let note_box(title: none, body)      = callout(type: "note",      title: title, body)
#let info_box(title: none, body)      = callout(type: "info",      title: title, body)
#let warning_box(title: none, body)   = callout(type: "warning",   title: title, body)
#let tip_box(title: none, body)       = callout(type: "tip",       title: title, body)
#let important_box(title: none, body) = callout(type: "important", title: title, body)


// =============================================================================
//  3. EQUATION BOX
// =============================================================================

/// Center-aligned equation inside a framed box.
/// Usage: #equation_box($ f = 1/(2 pi R C) $, caption: [Caption text])
#let equation_box(eq, caption: none) = {
  align(center)[
    #rect(
      stroke: 0.8pt + rgb("#3949ab"),
      fill:   rgb("#f4f6fb"),
      radius: 4pt,
      inset:  12pt,
    )[#eq]
    #if caption != none [
      #v(-4pt)
      #text(size: 9pt, style: "italic", fill: rgb("#555555"))[#caption]
    ]
  ]
}


// =============================================================================
//  4. BADGE
// =============================================================================

/// Inline colored badge/label.
/// Usage: #badge("Passed") or #badge("Error", color: red)
#let badge(text_content, color: rgb("#3949ab")) = {
  box(
    fill:   color.lighten(85%),
    stroke: 0.5pt + color,
    inset:  (x: 6pt, y: 3pt),
    radius: 3pt,
    text(size: 8.5pt, weight: "bold", fill: color.darken(20%))[#text_content],
  )
}


// =============================================================================
//  5. LAYOUT HELPERS
// =============================================================================

/// Two-column layout (50/50 by default).
/// Usage: #two_col([Left], [Right])
#let two_col(left, right, gutter: 0.8em, ratio: (1fr, 1fr)) = {
  grid(columns: ratio, gutter: gutter, left, right)
}

/// Three-column layout.
/// Usage: #three_col([A], [B], [C])
#let three_col(a, b, c, gutter: 0.8em) = {
  grid(columns: (1fr, 1fr, 1fr), gutter: gutter, a, b, c)
}

/// Photo/figure grid: lays out an array of content into an n-column grid.
/// Usage:
///   #photo_grid(cols: 3, (
///     figure(image("a.jpg"), caption: [A]),
///     figure(image("b.jpg"), caption: [B]),
///   ))
#let photo_grid(items, cols: 2, gutter: 0.8em) = {
  grid(
    columns: range(cols).map(_ => 1fr),
    gutter: gutter,
    ..items,
  )
}

/// Simple horizontal divider line with optional centered label.
/// Usage: #section_divider() or #section_divider(label: "— ต่อไป —")
#let section_divider(label: none) = {
  v(0.5em)
  if label != none [
    #align(center)[
      #text(size: 9pt, fill: rgb("#888888"), style: "italic")[#label]
    ]
    #v(2pt)
  ]
  line(length: 100%, stroke: 0.4pt + rgb("#cccccc"))
  v(0.5em)
}
