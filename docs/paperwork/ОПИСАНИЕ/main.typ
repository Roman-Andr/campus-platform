#import "../data.typ": data

#set document(title: "Описание программного проекта", author: data.student_name)
#set page(
  paper: "a4",
  margin: (left: 30mm, right: 15mm, top: 20mm, bottom: 20mm),
  numbering: "1",
  number-align: center,
)
#set text(lang: "ru", size: 12pt, font: "STIX Two Text", hyphenate: true)
#set par(first-line-indent: (amount: 1.25cm, all: true), spacing: 0.9em, leading: 0.65em, justify: true)
#set heading(numbering: none)
#show heading: set block(above: 1.2em, below: 0.8em)
#show heading.where(level: 1): set text(size: 14pt)
#show heading.where(level: 2): set text(size: 12pt)
#set enum(indent: 1.25cm)
#set list(indent: 1.25cm)
#show table: set par(justify: false, first-line-indent: 0pt)
#show table: set text(size: 10.5pt)
#show figure.where(kind: table): set block(breakable: true)
#set table(inset: 5pt)


#align(center)[
  #text(size: 14pt, weight: "bold")[Описание программного проекта]

  #data.project_name \
  (#data.project_name_english)

  Исполнитель: #data.student_name, студент группы #data.student_group \
  Руководитель: Е. Ю. Песоцкая, к. э. н., доцент НИУ ВШЭ
]

#include "sections/01-plans.typ"
#include "sections/02-stack.typ"
#include "sections/03-criteria.typ"
#include "sections/04-notes.typ"
#include "sections/05-ai.typ"
