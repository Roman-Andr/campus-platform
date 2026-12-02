#!/usr/bin/env python3
"""Render the static design review plates, without loading the Flutter app."""

import argparse
import base64
from dataclasses import dataclass, field, replace
from functools import cache
from html import escape
from io import BytesIO
import json
from pathlib import Path
import re

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent
TOKEN_FILE = ROOT / "tokens.json"
FILES = ("families.txt", "surfaces.txt", "variants.txt")
GITHUB = "https://github.com/Roman-Andr/campus-platform/issues"
TONES = {"error": "!", "wait": "", "ok": "", "info": "i", "gate": "", "load": "", "empty": ""}
KINDS = set("intro row text link field focus tag grid radio check checked rating avatar photo tile time bubble mine notice qr camera".split())
NAV = (
    ("H01", "home", "Главная"), ("M01", "tasks", "Мои дела"),
    ("create", "add", "Создать"), ("C01", "chat", "Чаты"), ("P01", "profile", "Профиль"),
)
SHEETS = {"H04", "H04-headman", "H02-filters", "E01-dirty", "M02-cancel", "X02"}
RETAINED = {
    "Кэш и обновление", "Часть данных недоступна", "Ошибка следующей страницы",
    "Офлайн-кэш", "Конфликт правки", "Конфликт версии", "Частичный сбой",
    "Сохранённые данные", "Меняющееся состояние", "Кэш", "Сохранённый список",
    "Переподключение", "Подгрузка истории", "Частичная загрузка", "Следующая страница",
    "Ошибка и повтор",
}
GATES = {"A01", "A07", "A08", "S284"}
REDACTED = {
    ("L01", "Скрыто"): "Объявление",
    ("C03", "Доступ к переписке ограничен"): "Диалог",
    ("S286", "Вне доступа"): "Спор",
}


@dataclass(frozen=True)
class Screen:
    id: str
    title: str
    action: str = ""
    secondary: str = ""
    issue: str = ""
    blocks: list = field(default_factory=list)
    states: list = field(default_factory=list)


def read_screens(catalog):
    screens = {}
    for name in FILES:
        current = None
        for number, line in enumerate((ROOT / name).read_text().splitlines(), start=1):
            if not line.strip():
                continue
            mark, data = line.split(" ", maxsplit=1)
            fields = [value.strip() for value in data.split("|")]
            error = f"{name}:{number} {line}"
            if mark == "@":
                assert 2 <= len(fields) <= 5 and fields[0] not in screens, error
                current = Screen(*fields)
                if current.id in catalog:
                    assert not current.issue, error
                    current = replace(current, issue=str(catalog[current.id]["issue"]))
                assert not current.issue or current.issue.isdecimal(), error
                screens[current.id] = current
            elif mark == "+":
                assert current and 2 <= len(fields) <= 3 and fields[0] in KINDS, error
                current.blocks.append(tuple(fields + [""] * (3 - len(fields))))
            elif mark == "!":
                assert current and 4 <= len(fields) <= 5 and fields[1] in TONES, error
                assert all(state[0] != fields[0] for state in current.states), error
                current.states.append(tuple(fields + [""] * (5 - len(fields))))
            else:
                raise ValueError(error)
    assert all(item.blocks for item in screens.values())
    assert set(catalog) == {key for key in screens if re.fullmatch(r"[A-Z]\d\d", key) and key[0] not in {"S", "X"}}
    for key, item in catalog.items():
        expected = item["specialStates"].count(";") + 1
        assert len(screens[key].states) >= expected, f"{key}: missing named state fixture"
    gap_issues = set(re.findall(r"\| #(\d+) \|", (ROOT.parent / "future-and-gaps.md").read_text()))
    assert {item.issue for key, item in screens.items() if re.fullmatch(r"S\d+", key)} == gap_issues
    assert all(not item.issue or item.issue in gap_issues or 384 <= int(item.issue) <= 407 for item in screens.values())
    return screens


def color_variables(tokens, theme):
    values = tokens["palettes"][theme].copy()
    brightness = theme.rsplit("-", 1)[-1]
    for tone, (background, foreground) in tokens["status"][brightness].items():
        values[f"{tone}-bg"] = background
        values[f"{tone}-fg"] = foreground
    return "; ".join(f"--{key}: {value}" for key, value in values.items())


def text_block(title, detail):
    extra = f'<p class="detail">{escape(detail)}</p>' if detail else ""
    return f"<h3>{escape(title)}</h3>{extra}"


def notice(tone, heading, detail):
    style = ""
    if tone not in {"empty", "load"}:
        style = f' style="--notice-bg:var(--{tone}-bg);--notice-fg:var(--{tone}-fg)"'
    return (
        f'<div class="notice"{style}><span class="symbol {tone}" aria-hidden="true">{TONES[tone]}</span>'
        f'<div><h3>{escape(heading)}</h3><p>{escape(detail)}</p></div></div>'
    )


def qr_sample():
    # Deliberately non-decodable graphic. No three functional finder patterns.
    return '<div class="qr-grid" aria-hidden="true">' + "".join(
        "<b></b>" if (x * y + 3 * x + y * y) % 7 < 3 else "<span></span>"
        for y in range(13) for x in range(13)
    ) + "</div>"


def block(spec):
    kind, title, detail = spec
    label = escape(title)
    value = escape(detail)
    if kind in {"field", "focus"}:
        return f'<div class="field {kind}"><small>{label}</small><p>{value}</p></div>'
    if kind == "intro":
        return f'<div class="hero">{text_block(title, detail)}</div>'
    if kind == "avatar":
        initials = "".join(word[0] for word in title.split()[:2])
        return f'<div class="avatar"><span class="portrait">{escape(initials)}</span><div>{text_block(title, detail)}</div></div>'
    if kind == "grid":
        cards = "".join(
            f'<div><h3>{escape(option)}</h3></div>'
            for option in title.split(" / ")
        )
        return f'<div class="cards">{cards}</div>'
    if kind in {"check", "checked", "radio"}:
        return "".join(
            f'<div class="option"><span aria-hidden="true" class="mark {kind}{" checked" if kind == "radio" and index == 0 else ""}"></span>'
            f'<div>{text_block(option, detail)}</div></div>'
            for index, option in enumerate(title.split(" / "))
        )
    if kind == "rating":
        stars = "".join('<span class="star" aria-hidden="true"></span>' for _ in range(5))
        return f'<div class="row"><small>{label} · {value}</small><div class="stars">{stars}</div></div>'
    if kind == "qr":
        return f'<div class="qr">{qr_sample()}<small>{label}</small></div>'
    if kind == "camera":
        return f'<div class="camera"><i aria-hidden="true"></i><small>{label}</small></div>'
    if kind == "notice":
        return notice("gate", title, detail)
    if kind == "photo":
        return f'<div class="photo" aria-label="{label}" role="img"></div>'
    if kind == "tile":
        return f'<div class="tile"><div class="tile-photo"></div><div>{text_block(title, detail)}</div></div>'
    if kind in {"tag", "link"}:
        return f'<div class="{kind}">{label}</div>'
    return f'<div class="{kind}">{text_block(title, detail)}</div>'


def actions(primary, secondary=""):
    if not primary and not secondary:
        return ""
    main = f'<div class="action">{escape(primary)}</div>' if primary else ""
    sub = f'<div class="action secondary">{escape(secondary)}</div>' if secondary else ""
    return f'<div class="actions">{main}{sub}</div>'


def nav(active, wide=False, limited=False):
    return '<div class="nav' + (" rail" if wide else "") + '">' + "".join(
        f'<div class="{("on " if destination == active else "") + ("create" if destination == "create" else "")}">'
        f'<i class="{icon}" aria-hidden="true">{"+" if icon == "add" else ""}</i><small>{label}</small></div>'
        for destination, icon, label in NAV if not (limited and destination == "create")
    ) + "</div>"


def keyboard(locale):
    rows = ("1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM") if locale == "en" else (
        "ЙЦУКЕНГШЩЗХ", "ФЫВАПРОЛДЖЭ", "ЯЧСМИТЬБЮ",
    )
    return '<div class="ime" aria-label="System keyboard">' + "".join(
        "<div>" + "".join(f"<span>{letter}</span>" for letter in row) + "</div>" for row in rows
    ) + "</div>"


def frame(screen, tokens, theme="lavender-light", state=None, mode="", locale="ru"):
    shell = screen.id in {"H01", "M01", "C01", "P01", "X04"}
    wide = mode == "wide"
    sheet = screen.id in SHEETS
    state_content = ""
    primary, secondary = screen.action, screen.secondary
    heading = screen.title
    blocks = screen.blocks
    if state:
        label, tone, title, detail, primary = state
        heading = REDACTED.get((screen.id, label), heading)
        secondary = ""
        keep = label in RETAINED or (mode == "theme" and tone == "error")
        blocks = [spec for spec in blocks if spec[0] in {"field", "focus", "row", "tile", "time"}][:2] if keep else []
        if mode == "theme" and keep:
            blocks = screen.blocks
        if screen.id.startswith("E") and tone == "load":
            blocks = screen.blocks[:1]
        state_content = notice(tone, title, detail)
        if tone == "load":
            state_content += '<div class="skeleton" aria-hidden="true"><span></span><span></span></div>'
    styles = color_variables(tokens, theme)
    classes = ["frame", mode]
    if state and not mode:
        classes.append("fragment")
    if sheet:
        classes.append("sheet")
    if screen.id == "L01" and state and state[0] == "Без фотографии":
        blocks = [spec for spec in screen.blocks if spec[0] != "photo"]
    insets = keyboard(locale) if mode == "keyboard" else ""
    show_bar = not sheet and screen.id not in GATES and not (
        state and screen.id == "X04" and state[0] == "Гость"
    )
    back = "" if shell else '<span class="back" aria-hidden="true">‹</span>'
    chrome_label = "Campus" if locale == "en" else "Кампус"
    bar = f'<div class="bar">{back}<strong>{chrome_label}</strong></div>' if show_bar else ""
    selected = "C01" if wide else screen.id
    rail = nav(selected, True) if wide else ""
    master = ""
    if wide:
        previews = (("Анна Морозова", "Настольная лампа · 1 новое"), ("Михаил Орлов", "Занятие по Python"))
        master = '<aside class="master"><h3>Чаты</h3>' + "".join(
            block(("row", title, detail)) for title, detail in previews
        ) + "</aside>"
    bottom_nav = nav("M01" if screen.id == "X04" else screen.id, limited=screen.id == "X04") if shell and show_bar and not wide and mode != "large" else ""
    if sheet and not state:
        bar = '<div class="bar sheet-backdrop" aria-hidden="true"><strong>Кампус</strong></div>'
    body = "".join(block(spec) for spec in blocks)
    state_below = state and state[0] in {"Ошибка следующей страницы", "Следующая страница"}
    body = body + state_content if state_below else state_content + body
    return (
        f'<article class="{" ".join(classes)}" style="{styles}" lang="{locale}">{bar}'
        f'<div class="layout">{rail}{master}<div class="content"><div class="body">'
        f'<h2>{escape(heading)}</h2>{body}</div>{actions(primary, secondary)}</div></div>'
        f'{bottom_nav}{insets}</article>'
    )


def figure(label, markup):
    return f"<figure><figcaption>{escape(label)}</figcaption>{markup}</figure>"


def plate(title, note, figures, grid=""):
    return (
        f'<main class="plate"><h1>{escape(title)}</h1><p>{escape(note)}</p>'
        f'<div class="grid {grid}">{"".join(figures)}</div></main>'
    )


def state_figure(item, index, tokens):
    state = item.states[index]
    return figure(state[0], frame(item, tokens, state=state))


def default_plates(screens, tokens):
    for item in screens.values():
        frames = [figure("Основная композиция · 360 × 744", frame(item, tokens))]
        frames.extend(state_figure(item, index, tokens) for index in range(len(item.states)))
        issue = f"Задача #{item.issue} · " if item.issue else ""
        note = issue + ("Слева сверху — полный экран. Остальные кадры — варианты состояния." if item.states else "Композиция экрана.")
        yield item.id.lower(), plate(f"{item.id} · {item.title}", note, frames)


def review_plates(screens, tokens):
    journey = (
        ("01 · Автор, вход", "H01"), ("02 · Автор, формат", "H04"), ("03 · Автор, ввод", "E01"),
        ("04 · Автор, предпросмотр", "E01-preview"), ("05 · Участник, карточка", "L01"),
        ("06 · Участник, заявка", "M02-request"),
        ("07 · Автор, принимает бронь", "M02-accepted"), ("08 · Участник, дело", "M02"),
        ("09 · Предложение встречи", "M03"), ("10 · Место и время приняты", "M02-meeting"),
        ("11 · Автор показывает код", "Q01"), ("12 · Участник сканирует", "Q02"),
        ("13 · Сервер принял результат", "M02-completed"), ("14 · Участник, отзыв", "R01"),
    )
    for index, start in enumerate(range(0, len(journey), 3), start=1):
        group = journey[start:start + 3]
        figures = [figure(label, frame(screens[key], tokens)) for label, key in group]
        yield f"journey-{index}", plate("Передача настольной лампы", group[0][0] + " → " + group[-1][0], figures)

    names = {"lavender": "Лаванда", "sage": "Шалфей", "sky": "Небо", "peach": "Персик"}
    for palette, label in names.items():
        renders = [
            figure(caption, frame(screens["E05"], tokens, f"{palette}-{brightness}", screens["E05"].states[1], mode="theme"))
            for brightness, caption in (("light", "Светлая"), ("dark", "Тёмная"))
        ]
        yield f"theme-{palette}", plate(f"{label} · светлая и тёмная", "Конфликт в редакторе события · введённые данные остаются доступны.", renders, "pair")

    large = replace(
        screens["M03"], title="Место и время", action="Предложить место и время",
        blocks=[
            ("row", "Настольная лампа для рабочего места", ""),
            ("field", "Место", "Вход со стороны библиотеки"),
            ("field", "Время", "Пятница, 18:30 · Минск"),
        ],
    )
    large_en = replace(large, title="Plan a meeting", action="Propose this meeting time", blocks=[
        ("row", "Adjustable desk lamp for a shared workspace", ""),
        ("field", "Meeting location", "Accessible entrance on the university library side"),
        ("field", "Meeting time", "Friday at 18:30 · Minsk local time"),
    ])
    en_keyboard = Screen("E03-en", "Request for help", "Publish request", blocks=[
        ("focus", "What kind of help do you need?", "Carry two boxes of textbooks to the accessible library entrance"),
        ("field", "When do you need help?", "Before the university library closes on Friday"),
        ("field", "Category", "Everyday assistance"),
    ])
    yield "adaptive-compact", plate("Длинный текст и клавиатура", "Основное действие находится в отдельной нижней области.", [
        figure("Русский · 320 × 720 · 200%", frame(large, tokens, mode="large")),
        figure("English · 320 × 720 · 200%", frame(large_en, tokens, mode="large", locale="en")),
        figure("English · 360 × 744 · focus + IME", frame(en_keyboard, tokens, mode="keyboard", locale="en")),
    ])
    yield "adaptive-wide", plate("Чат на широком контейнере", "1040 × 640 · те же ветки, список и активный диалог.", [
        figure("Русский · 1040 × 640", frame(screens["C03-reply"], tokens, mode="wide")),
    ], "single")


def relative_luminance(color):
    components = [int(color[index:index + 2], 16) / 255 for index in (1, 3, 5)]
    red, green, blue = [value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4 for value in components]
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue


def contrast(first, second):
    low, high = sorted([relative_luminance(first), relative_luminance(second)])
    return (high + 0.05) / (low + 0.05)


@cache
def embedded_photo():
    return base64.b64encode((ROOT.parent / "concept-02.webp").read_bytes()).decode()


def markup(template, tokens):
    photo = embedded_photo()
    measures = "\n".join(
        f"--{key}:{value}px;" for section in ("geometry", "typography") for key, value in tokens[section].items()
    )
    css = (ROOT / "plates.css").read_text()
    return (
        '<!doctype html><html lang="ru"><head><meta charset="utf-8">'
        f'<style>:root{{{measures}--photo:url(data:image/webp;base64,{photo});}}{css}</style>'
        f"</head><body>{template}</body></html>"
    )


def render(plates, tokens, check_only):
    output = ROOT / "plates"
    output.mkdir(exist_ok=True)
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        page = browser.new_page(viewport={"width": 1440, "height": 1040}, device_scale_factor=1)
        for name, source in plates.items():
            page.set_content(markup(source, tokens))
            page.evaluate("document.fonts.ready")
            errors = page.evaluate("""() => [...document.querySelectorAll('.frame')].flatMap((frame) => {
                const body = frame.querySelector('.body');
                const footer = frame.querySelector('.actions');
                const keyboard = frame.querySelector('.ime');
                const actionOutside = footer && footer.getBoundingClientRect().bottom >
                    (keyboard ?? frame).getBoundingClientRect()[keyboard ? 'top' : 'bottom'] + 1;
                return [
                    body.scrollWidth > body.clientWidth + 1 ? 'horizontal overflow' : '',
                    body.clientHeight < 100 ? 'scroll area collapsed' : '',
                    actionOutside ? 'action obscured' : '',
                    [...frame.querySelectorAll('.action, .field, .option')]
                        .some(node => node.offsetHeight < 48) ? 'undersized target' : '',
                ].filter(Boolean);
            })""")
            assert not errors, f"{name}: {errors}"
            png = page.locator(".plate").screenshot(animations="disabled")
            image = Image.open(BytesIO(png)).convert("RGB")
            target = output / f"{name}.webp"
            encoded = BytesIO()
            image.save(encoded, format="WEBP", quality=88, method=4)
            if check_only:
                assert target.read_bytes() == encoded.getvalue(), f"{target.name}: stale plate"
            else:
                target.write_bytes(encoded.getvalue())
        assert {image.stem for image in output.glob("*.webp")} == set(plates)


def gallery(screens, catalog):
    lines = [
        "# Галерея экранов и состояний", "",
        "Откройте лист для просмотра в натуральном размере. Под основным экраном",
        "и справа от него показаны состояния. Исходные правила доступа,",
        "состав компонентов и маршруты приведены в [реестре](../screens.md).", "",
        "## Семейства реестра", "",
        "| ID | Макет | Состояния на листе | Задача |",
        "| --- | --- | --- | --- |",
    ]
    last_group = ""
    for item in screens.values():
        if item.id not in catalog:
            group = "Поверхности Среза 1" if re.fullmatch(r"S\d+", item.id) else "Варианты и служебные состояния"
            if last_group != group:
                lines.extend(["", f"## {group}", "", "| ID | Макет | Состояния на листе | Задача |", "| --- | --- | --- | --- |"])
                last_group = group
        states = " · ".join(state[0] for state in item.states) or "Основная композиция"
        issue = f"[#{item.issue}]({GITHUB}/{item.issue})" if item.issue else "Общий паттерн"
        ident = item.id.lower()
        lines.append(f"| {item.id} | [{item.title}](plates/{ident}.webp) | {states} | {issue} |")
    return "\n".join(lines) + "\n"


def verify_contrast(tokens):
    rows = []
    for name, palette in tokens["palettes"].items():
        brightness = name.rsplit("-", 1)[-1]
        readable = ("canvas", "surface", "tint", "alt")
        text = [contrast(palette[fg], palette[bg]) for fg in ("ink", "muted", "brand") for bg in readable]
        text.append(contrast(palette["on-brand"], palette["brand"]))
        text.extend(contrast(foreground, background) for background, foreground in tokens["status"][brightness].values())
        text.append(contrast("#18141d", "#ffffff"))
        boundary = [contrast(palette["line"], palette[bg]) for bg in ("canvas", "surface")]
        focus = [contrast(palette["brand"], palette[bg]) for bg in ("canvas", "surface", "tint", "alt")]
        assert min(text) >= 4.5 and min(boundary + focus) >= 3, (name, text, boundary, focus)
        rows.append(f"| {name} | {min(text):.2f}:1 | {min(boundary):.2f}:1 | {min(focus):.2f}:1 |")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify committed images and gallery against their source")
    options = parser.parse_args()
    tokens = json.loads(TOKEN_FILE.read_text())
    catalog = {item["id"]: item for item in json.loads((ROOT.parent / "screen-catalog.json").read_text())["screens"]}
    screens = read_screens(catalog)
    rows = "\n".join(verify_contrast(tokens))
    print(rows, flush=True)
    plates = dict(default_plates(screens, tokens))
    plates.update(review_plates(screens, tokens))
    gallery_source = gallery(screens, catalog)
    if options.check:
        assert (ROOT / "gallery.md").read_text() == gallery_source, "Gallery is stale"
        assert rows in (ROOT / "README.md").read_text(), "Contrast table is stale"
    render(plates, tokens, options.check)
    if not options.check:
        (ROOT / "gallery.md").write_text(gallery_source)
    surface_count = sum(bool(re.fullmatch(r"S\d+", key)) for key in screens)
    print(f"{len(catalog)} catalog families, {surface_count} Slice 1 surfaces, "
          f"{sum(len(item.states) for item in screens.values())} named states, {len(plates)} plates.")


if __name__ == "__main__":
    main()
