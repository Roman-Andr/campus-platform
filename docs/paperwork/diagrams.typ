// Shared helpers for fletcher diagrams in ТЗ and ПЗ.
#import "@preview/fletcher:0.5.8" as fletcher: diagram, node, edge

#let c-client = rgb("#dbeafe")
#let c-server = rgb("#dcfce7")
#let c-data = rgb("#fef3c7")
#let c-ext = rgb("#f3f4f6")
#let c-ai = rgb("#ede9fe")
#let c-state = rgb("#f8fafc")
#let dashed = (dash: "dashed", thickness: 0.6pt)

// Common settings of the diagrams in Appendix 1: 8 pt is the minimum size.
#let scheme(body) = {
  set text(size: 8pt)
  show raw: set text(size: 8pt)
  set par(justify: false, leading: 0.45em)
  body
}
#let note(body) = align(left, {
  set text(size: 8pt)
  show raw: set text(size: 8pt)
  body
})

// Database schema: a table box. Rows are (tag, text) pairs; text is a
// string, so column names with underscores are not parsed as markup.
#let er(name, rows, plan: false, w: 56mm) = block(width: w, {
  set align(left)
  set block(spacing: 0pt)
  block(
    width: 100%,
    fill: if plan { white } else { c-data },
    inset: (x: 3pt, y: 2.5pt),
    stroke: (bottom: if plan { dashed } else { 0.6pt }),
    if plan or name.contains(" ") { strong(name) } else { strong(raw(name)) },
  )
  if rows.len() > 0 {
    block(inset: (x: 3pt, y: 2.5pt), grid(
      columns: (auto, 1fr),
      column-gutter: 3pt,
      row-gutter: 2.5pt,
      ..rows.map(((tag, body)) => (strong(tag), body)).flatten(),
    ))
  }
})
#let tbl(pos, name, rows, id, plan: false, w: 56mm) = node(
  pos,
  er(name, rows, plan: plan, w: w),
  name: id,
  shape: rect,
  inset: 0pt,
  corner-radius: 0pt,
  stroke: if plan { dashed } else { 0.6pt },
)
#let pk(s) = ("PK", s)
#let fk(col, target) = ("FK", col + " → " + target)
#let uq(s) = ("UQ", s)
#let pu(s, cond) = ("UQ*", s + " при " + cond)
#let ck(s) = ("CK", s)
#let at(s) = ("", s)
#let fkrel(a, b, ..args) = edge(a, b, "-|>", stroke: 0.5pt, ..args)
#let er-legend = note[
  Обозначения: PK -- первичный ключ; FK -- внешний ключ (→ таблица, на которую он ссылается); UQ -- уникальное ограничение; UQ\* -- частичный уникальный индекс с условием после «при»; CK -- проверочное ограничение. Сплошная рамка -- реализованная таблица (настоящее имя), пунктирная -- запланированная сущность. Линии со стрелкой -- внешние ключи между таблицами рисунка; ссылки на `identity_user` и на таблицы других рисунков указаны только в строке FK. У всех таблиц без иного PK первичный ключ -- `id` (UUIDv7).
]

#let er-legend-short = note[
  Обозначения -- как на #ref(<fig-db-users>, supplement: [рис.]): сплошная рамка -- реализованная таблица, пунктирная -- запланированная сущность; UQ\* -- частичный уникальный индекс с условием после «при».
]

// State diagrams.
#let st(pos, body, id, final: false, fill: c-state) = node(
  pos, body, name: id, corner-radius: 4pt, stroke: 0.6pt, fill: fill,
  extrude: if final { (0, 2) } else { (0,) },
)
#let start(pos, id) = node(pos, none, name: id, shape: circle, radius: 3pt, fill: black, stroke: none)
#let tr(a, b, ..args) = edge(a, b, "-|>", ..args)
#let st-legend = note[
  Обозначения: чёрный круг -- начальное состояние; двойная рамка -- конечное состояние; подпись стрелки -- событие или действие и кто его выполняет; переходы, не показанные на схеме, сервер отклоняет.
]

// Sequence diagrams: lifelines at x = 0, 1, 2; messages are horizontal.
#let msg(y, a, b, body, dash: false) = edge(
  (a, y), (b, y), if dash { "--|>" } else { "-|>" }, body,
  label-side: if a < b { left } else { right }, label-sep: 1pt,
)
#let act(y, x, body, fill: c-state) = node((x, y), body, fill: fill, stroke: 0.5pt, inset: 3pt, width: 52mm)
#let lifelines(y1) = (0, 1, 2).map(x => edge((x, 0), (x, y1), stroke: (dash: "dashed", thickness: 0.4pt, paint: gray)))
#let actors = (
  node((0, 0), [*Показывающий*\ (клиент, ключ устройства)], fill: c-client, stroke: 0.6pt, width: 52mm),
  node((1, 0), [*Сканирующий*\ (клиент, авторизован)], fill: c-client, stroke: 0.6pt, width: 52mm),
  node((2, 0), [*Сервер*\ (API, PostgreSQL)], fill: c-server, stroke: 0.6pt, width: 52mm),
)
// A node spanning grid columns a..b of 29 mm (pitch 33 mm). The label is
// placed, so it does not widen the columns; h is the height of the row.
#let wide(a, b, y, h, body, id, ..args) = (
  node((a, y), box(width: 29mm, height: h), stroke: none, fill: none, inset: 0pt, name: label(str(id) + "-l")),
  node((b, y), box(width: 29mm, height: h), stroke: none, fill: none, inset: 0pt, name: label(str(id) + "-r")),
  node(
    enclose: (label(str(id) + "-l"), label(str(id) + "-r")),
    place(center + horizon, block(width: (b - a) * 33mm + 26mm, align(center, body))),
    name: id, snap: false, inset: 1.5mm, ..args,
  ),
)
#let seq(rows, body) = diagram(spacing: (5mm, 4.5mm), edge-stroke: 0.6pt, node-inset: 4pt, ..actors, ..lifelines(rows), ..body)
