"""Render the Android download page from a public GitHub release."""

import base64
import json
import re
import subprocess
import sys
import tempfile
from datetime import date
from html import escape
from pathlib import Path


def render(repository: str, release: dict) -> str:
    if not re.fullmatch(r"[\w.-]+/[\w.-]+", repository, re.ASCII):
        raise ValueError("Invalid GitHub repository")

    releases = f"https://github.com/{repository}/releases"
    ru = "Подписанный APK появится после публикации релиза."
    en = "The signed APK will appear after the release is published."
    compat_ru = ""
    compat_en = ""
    release_link = f"{releases}/latest"
    qr = ""
    assets = {asset["name"]: asset for asset in release.get("assets", [])}
    asset = assets.get("campus.apk")
    if asset is not None:
        tag = release["tag_name"]
        if not re.fullmatch(r"v[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}", tag, re.ASCII):
            raise ValueError("Invalid release tag")
        release_link = f"{releases}/tag/{tag}"
        apk = f"{releases}/download/{tag}/campus.apk"
        published = date.fromisoformat(release["published_at"].split("T", 1)[0])
        size = int(asset["size"]) / (1024**2)
        png = subprocess.check_output(["qrencode", "-t", "PNG", "-o", "-", apk])
        image = base64.b64encode(png).decode("ascii")
        qr = f'<p><img src="data:image/png;base64,{image}" alt="QR — APK" width="196" height="196"></p>'
        ru = f'<a href="{escape(apk)}">Скачать APK {tag}</a> · {size:.1f} МиБ · {published}'
        en = f'<a href="{escape(apk)}">Download APK {tag}</a> · {size:.1f} MiB · {published}'
        # The main APK is built for arm64-v8a, the extra file for 32-bit
        # devices. Older releases have no 32-bit file, so the page works
        # without it.
        compat = assets.get("campus-v7a.apk")
        if compat is not None:
            apk32 = f"{releases}/download/{tag}/campus-v7a.apk"
            size32 = int(compat["size"]) / (1024**2)
            compat_ru = (
                f'32-битным устройствам: <a href="{escape(apk32)}">campus-v7a.apk</a>'
                f" · {size32:.1f} МиБ — если установка основного APK сообщает"
                " о несовместимости."
            )
            compat_en = (
                f'32-bit devices: <a href="{escape(apk32)}">campus-v7a.apk</a>'
                f" · {size32:.1f} MiB — use it when the main APK reports an"
                " incompatibility."
            )
    compat_ru_html = f"<p>{compat_ru}</p>" if compat_ru else ""
    compat_en_html = f"<p>{compat_en}</p>" if compat_en else ""

    return f"""<!doctype html>
<html lang="ru">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Кампус · Android</title>
<style>
body {{margin: 3rem auto; padding: 0 1rem; max-width: 36rem; font: 1rem/1.55 system-ui, sans-serif}}
img {{image-rendering: pixelated}}
</style>
<main>
<h1>Кампус для Android</h1>
<p>{ru}</p>
{compat_ru_html}
{qr}
<p><a href="{escape(release_link)}">Релиз на GitHub</a></p>
<ol>
<li>Скачайте APK на устройство с Android 8.0 или новее.</li>
<li>Откройте файл. Если Android попросит, разрешите этому браузеру или
файловому менеджеру установку неизвестных приложений.</li>
<li>Нажмите «Установить». После установки разрешение можно отключить.</li>
</ol>
<details lang="en">
<summary>Installation instructions in English</summary>
<p>{en}</p>
{compat_en_html}
<p><a href="{escape(release_link)}">Release on GitHub</a></p>
<ol>
<li>Download the APK to a device running Android 8.0 or later.</li>
<li>Open the file. If prompted, allow this browser or file manager to install unknown apps.</li>
<li>Tap Install. You can revoke that permission after installation.</li>
</ol>
</details>
</main>
</html>
"""


def main() -> None:
    repository, data_path, destination = sys.argv[1:]
    data = Path(data_path).read_text()
    page = render(repository, json.loads(data) if data else {})
    directory = Path(destination)
    target = directory / "index.html"
    if target.is_file() and target.read_text(encoding="utf-8") == page:
        return
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=directory, delete=False
    ) as temporary:
        temporary.write(page)
        path = Path(temporary.name)
    try:
        path.chmod(0o644)
        path.replace(target)
    finally:
        path.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
