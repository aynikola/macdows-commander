#!/usr/bin/env python3
"""Turns Resources/<lang>.lproj/Manual.txt into a help page with clips.

The same page is used in the app (Option+F1) and on GitHub Pages:
  "# " and "## " lines are headings, "keys | meaning" lines form tables,
  "@video name" places videos/<lang>/name.mp4 with its poster name.jpg.

  make-help.py <lang> <manual.txt> <out.html> <video base> [--other <link to the other language>]
"""
import html
import re
import sys

CLIPS = {
    "en": {
        "panels": "Moving, marking, info and preview in the other panel",
        "marking": "Marking by mask, inverting, same extension",
        "tabs": "Folder tabs",
        "multi-rename": "Multi-rename with a live list",
        "sync": "Synchronizing two folders",
        "split": "Splitting a file into parts",
        "viewer": "Picture viewer",
        "pdf": "Selecting text in a PDF",
        "ai-chat": "AI chat about the file at the cursor",
    },
    "tr": {
        "panels": "Gezinme, işaretleme, diğer panelde bilgi ve önizleme",
        "marking": "Kalıpla işaretleme, ters çevirme, aynı uzantı",
        "tabs": "Klasör sekmeleri",
        "multi-rename": "Canlı listeyle çoklu ad değiştirme",
        "sync": "İki klasörü eşitleme",
        "split": "Dosyayı parçalara bölme",
        "viewer": "Resim görüntüleyici",
        "pdf": "PDF'te metin seçme",
        "ai-chat": "İmleçteki dosya hakkında yapay zekâ sohbeti",
    },
}

TEXT = {
    "en": {"title": "Macdows Commander Help", "search": "Search the help…", "contents": "Contents", "other": "Türkçe", "none": "Nothing found.", "keys": "Shortcuts only", "full": "With videos"},
    "tr": {"title": "Macdows Commander Yardım", "search": "Yardımda ara…", "contents": "İçindekiler", "other": "English", "none": "Bir şey bulunamadı.", "keys": "Yalnız kısayollar", "full": "Videolu"},
}

LINK = re.compile(r"(https?://[^\s)]+)")


def inline(text):
    escaped = html.escape(text, quote=False)
    return LINK.sub(r'<a href="\1">\1</a>', escaped)


def slug(text, used):
    base = re.sub(r"[^\w]+", "-", text.lower(), flags=re.UNICODE).strip("-") or "section"
    name, number = base, 2
    while name in used:
        name, number = f"{base}-{number}", number + 1
    used.add(name)
    return name


def build(lang, manual, video_base, other_link):
    text = TEXT[lang]
    out, toc, used = [], [], set()
    table = []
    section_open = False

    def flush_table():
        if table:
            out.append('<table class="keys">' + "".join(table) + "</table>")
            table.clear()

    for raw in manual.splitlines():
        line = raw.rstrip()
        if line.startswith("# "):
            flush_table()
            if section_open:
                out.append("</section>")
            section_open = False
            anchor = slug(line[2:], used)
            out.append(f'<h1 id="{anchor}">{inline(line[2:])}</h1>')
            toc.append((1, anchor, line[2:]))
        elif line.startswith("## "):
            flush_table()
            if section_open:
                out.append("</section>")
            anchor = slug(line[3:], used)
            out.append(f'<section class="topic"><h2 id="{anchor}">{inline(line[3:])}</h2>')
            section_open = True
            toc.append((2, anchor, line[3:]))
        elif line.startswith("@video "):
            flush_table()
            name = line.split(maxsplit=1)[1].strip()
            caption = CLIPS[lang].get(name, name)
            src = f"{video_base}{name}"
            out.append(
                f'<figure class="clip"><video muted loop playsinline preload="none" poster="{src}.jpg" '
                f'aria-label="{html.escape(caption)}"><source src="{src}.mp4" type="video/mp4"></video>'
                f"<figcaption>▶ {html.escape(caption)}</figcaption></figure>"
            )
        elif " | " in line:
            keys, meaning = line.split(" | ", 1)
            table.append(f"<tr><th>{inline(keys)}</th><td>{inline(meaning)}</td></tr>")
        elif line.strip():
            flush_table()
            out.append(f"<p>{inline(line)}</p>")
    flush_table()
    if section_open:
        out.append("</section>")

    nav = "".join(
        f'<a class="level{level}" href="#{anchor}">{html.escape(title)}</a>' for level, anchor, title in toc
    )
    other = f'<a class="other" href="{other_link}">{text["other"]}</a>' if other_link else ""
    return PAGE.format(
        lang=lang,
        title=text["title"],
        search=text["search"],
        contents=text["contents"],
        none=text["none"],
        keys=text["keys"],
        full=text["full"],
        nav=nav,
        other=other,
        body="\n".join(out),
    )


PAGE = """<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
:root {{ --bg:#ffffff; --panel:#f5f5f7; --text:#1d1d1f; --muted:#6e6e73; --line:#e3e3e8; --accent:#0a63d6; --key:#f2f2f5; }}
@media (prefers-color-scheme: dark) {{
  :root {{ --bg:#1f1f1f; --panel:#262626; --text:#f2f2f2; --muted:#a1a1a6; --line:#3a3a3c; --accent:#4c9dff; --key:#2e2e30; }}
}}
* {{ box-sizing:border-box; }}
html {{ scroll-behavior:smooth; }}
body {{ margin:0; background:var(--bg); color:var(--text); font:15px/1.55 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }}
header {{ position:sticky; top:0; z-index:5; display:flex; gap:12px; align-items:center; padding:10px 20px; background:color-mix(in srgb, var(--bg) 88%, transparent); backdrop-filter:blur(12px); border-bottom:1px solid var(--line); }}
header strong {{ font-size:16px; white-space:nowrap; }}
header input {{ flex:1; max-width:420px; padding:7px 12px; border-radius:8px; border:1px solid var(--line); background:var(--panel); color:var(--text); font:inherit; }}
header button {{ padding:6px 12px; border-radius:8px; border:1px solid var(--line); background:var(--panel); color:var(--text); font:inherit; font-size:13px; cursor:pointer; white-space:nowrap; }}
header button[aria-pressed="true"] {{ background:var(--accent); border-color:var(--accent); color:#fff; }}
/* Shortcuts only: the tables, tight, with no clips or prose; also how the page prints. */
body.keys-only figure, body.keys-only main > p, body.keys-only section.topic > p, body.keys-only section.topic:not(:has(table)) {{ display:none; }}
body.keys-only h2 {{ margin:18px 0 4px; font-size:16px; }}
body.keys-only table.keys th, body.keys-only table.keys td {{ padding:3px 12px 3px 0; }}
@media print {{
  header, nav {{ display:none; }} .layout {{ display:block; }}
  figure, main > p, section.topic > p {{ display:none; }}
  table.keys tr {{ break-inside:avoid; }}
}}
header .other {{ margin-left:auto; color:var(--accent); text-decoration:none; white-space:nowrap; }}
.layout {{ display:grid; grid-template-columns:240px minmax(0, 1fr); max-width:1180px; margin:0 auto; }}
nav {{ position:sticky; top:56px; align-self:start; max-height:calc(100vh - 56px); overflow:auto; padding:18px 10px 40px 20px; font-size:13px; }}
nav b {{ display:block; color:var(--muted); font-size:11px; text-transform:uppercase; letter-spacing:.06em; margin-bottom:6px; }}
nav a {{ display:block; color:var(--text); text-decoration:none; padding:3px 8px; border-radius:6px; }}
nav a.level1 {{ font-weight:600; margin-top:12px; }}
nav a:hover {{ background:var(--panel); }}
main {{ padding:8px 28px 80px; min-width:0; }}
h1 {{ font-size:28px; margin:34px 0 6px; }}
h2 {{ font-size:19px; margin:30px 0 10px; padding-top:6px; }}
p {{ margin:8px 0; color:var(--text); }}
a {{ color:var(--accent); }}
table.keys {{ width:100%; border-collapse:collapse; margin:8px 0 14px; }}
table.keys th {{ width:34%; text-align:left; vertical-align:top; font:600 13px/1.5 ui-monospace, "SF Mono", Menlo, monospace; color:var(--accent); padding:6px 12px 6px 0; }}
table.keys td {{ padding:6px 0; }}
table.keys tr + tr {{ border-top:1px solid var(--line); }}
figure.clip {{ margin:14px 0 20px; }}
figure.clip video {{ display:block; width:100%; max-width:860px; border-radius:10px; border:1px solid var(--line); background:#111; cursor:pointer; aspect-ratio:16/10; object-fit:contain; }}
figure.clip figcaption {{ color:var(--muted); font-size:13px; margin-top:6px; }}
.hidden {{ display:none !important; }}
#none {{ color:var(--muted); padding:40px 0; }}
mark {{ background:#ffd54a; color:#000; border-radius:3px; }}
@media (max-width: 820px) {{
  header {{ flex-wrap:wrap; padding:10px 16px; }}
  header input {{ order:3; flex-basis:100%; max-width:none; }}
  .layout {{ grid-template-columns:1fr; }}
  nav {{ display:none; }}
  main {{ padding:8px 16px 60px; }}
  table.keys th {{ width:42%; }}
}}
</style>
</head>
<body>
<header><strong>{title}</strong><input id="q" type="search" placeholder="{search}" autocomplete="off"><button id="mode" type="button" data-keys="{keys}" data-full="{full}">{keys}</button>{other}</header>
<div class="layout">
<nav><b>{contents}</b>{nav}</nav>
<main>
{body}
<p id="none" class="hidden">{none}</p>
</main>
</div>
<script>
// Clips play while they are on screen and stop when scrolled away; a click pauses or plays.
const videos = [...document.querySelectorAll("video")];
const watcher = new IntersectionObserver(entries => {{
  for (const entry of entries) {{
    const video = entry.target;
    if (entry.isIntersecting) {{ video.preload = "auto"; video.play().catch(() => {{}}); }} else {{ video.pause(); }}
  }}
}}, {{ threshold: 0.5 }});
videos.forEach(video => {{
  watcher.observe(video);
  video.addEventListener("click", () => video.paused ? video.play() : video.pause());
}});

// Shortcuts only: one click shows just the key tables, remembered for the next visit.
const mode = document.getElementById("mode");
function setKeysOnly(on) {{
  document.body.classList.toggle("keys-only", on);
  mode.setAttribute("aria-pressed", on ? "true" : "false");
  mode.textContent = on ? mode.dataset.full : mode.dataset.keys;
  videos.forEach(video => on ? video.pause() : null);
  try {{ localStorage.setItem("help.keysOnly", on ? "1" : ""); }} catch (e) {{}}
}}
mode.addEventListener("click", () => setKeysOnly(!document.body.classList.contains("keys-only")));
try {{ if (localStorage.getItem("help.keysOnly") || location.hash === "#keys") setKeysOnly(true); }} catch (e) {{}}

// The search box hides the rows and topics that do not contain the words.
const box = document.getElementById("q");
const topics = [...document.querySelectorAll("section.topic")];
box.addEventListener("input", () => {{
  const words = box.value.toLocaleLowerCase().split(/\\s+/).filter(Boolean);
  let shown = 0;
  for (const topic of topics) {{
    const title = topic.querySelector("h2").textContent.toLocaleLowerCase();
    const titleHit = words.every(word => title.includes(word));
    let rowsShown = 0;
    for (const row of topic.querySelectorAll("tr, p")) {{
      const hit = !words.length || titleHit || words.every(word => row.textContent.toLocaleLowerCase().includes(word));
      row.classList.toggle("hidden", !hit);
      if (hit) rowsShown++;
    }}
    // A clip stays when the row right before or after it still shows.
    const shows = row => row && !row.classList.contains("hidden");
    const near = (element, last) => element && element.matches("table") ? element.rows[last ? element.rows.length - 1 : 0] : null;
    topic.querySelectorAll("figure").forEach(figure => {{
      const captionHit = words.length && words.every(word => figure.textContent.toLocaleLowerCase().includes(word));
      if (captionHit) rowsShown++;
      const keep = !words.length || titleHit || captionHit || shows(near(figure.previousElementSibling, true)) || shows(near(figure.nextElementSibling, false));
      figure.classList.toggle("hidden", !keep);
    }});
    const visible = !words.length || titleHit || rowsShown > 0;
    topic.classList.toggle("hidden", !visible);
    if (visible) shown++;
  }}
  document.querySelectorAll("h1, main > p:not(#none)").forEach(h => h.classList.toggle("hidden", words.length > 0));
  document.getElementById("none").classList.toggle("hidden", shown > 0);
}});
</script>
</body>
</html>
"""


def main():
    args = sys.argv[1:]
    other = None
    if "--other" in args:
        index = args.index("--other")
        other = args[index + 1]
        del args[index:index + 2]
    lang, manual_path, out_path, video_base = args
    with open(manual_path, encoding="utf-8") as handle:
        manual = handle.read()
    with open(out_path, "w", encoding="utf-8") as handle:
        handle.write(build(lang, manual, video_base, other))


if __name__ == "__main__":
    main()
