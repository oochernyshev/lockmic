#!/usr/bin/env python3
"""LockMic website localization generator (stdlib only).

Source of truth: website/public/index.html (English).
Translatable text is marked with data-i18n="id" (element inner HTML) and
data-i18n-attrs="attr:id,attr:id" (attributes such as aria-label / alt / title).
Translations live in website/i18n/<lang>.json as {"id": "text"}; en.json is
generated from the English page.

Commands
  build.py tag       one-off: add data-i18n markers to index.html (idempotent)
  build.py build     regenerate en.json, public/<lang>/index.html, hreflang
                     blocks, language switcher and sitemap entries
  build.py check     like build, but write nothing and fail on any problem
"""
import html
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PUBLIC = ROOT.parent / "public"
SOURCE = PUBLIC / "index.html"
SITE = "https://lockmic.com"

# code -> (folder, endonym, og:locale). Matches Resources/Localization/*.lproj.
LANGS = {
    "cs": ("cs", "Čeština", "cs_CZ"),
    "da": ("da", "Dansk", "da_DK"),
    "de": ("de", "Deutsch", "de_DE"),
    "el": ("el", "Ελληνικά", "el_GR"),
    "es": ("es", "Español", "es_ES"),
    "fi": ("fi", "Suomi", "fi_FI"),
    "fr": ("fr", "Français", "fr_FR"),
    "hu": ("hu", "Magyar", "hu_HU"),
    "it": ("it", "Italiano", "it_IT"),
    "ja": ("ja", "日本語", "ja_JP"),
    "ko": ("ko", "한국어", "ko_KR"),
    "nb": ("nb", "Norsk bokmål", "nb_NO"),
    "nl": ("nl", "Nederlands", "nl_NL"),
    "pl": ("pl", "Polski", "pl_PL"),
    "pt": ("pt", "Português (Portugal)", "pt_PT"),
    "pt-BR": ("pt-br", "Português (Brasil)", "pt_BR"),
    "ro": ("ro", "Română", "ro_RO"),
    "ru": ("ru", "Русский", "ru_RU"),
    "sr": ("sr", "Srpski", "sr_RS"),
    "sv": ("sv", "Svenska", "sv_SE"),
    "tr": ("tr", "Türkçe", "tr_TR"),
    "uk": ("uk", "Українська", "uk_UA"),
    "zh-Hans": ("zh-hans", "简体中文", "zh_CN"),
    # Added for site visitors; the macOS app itself does not ship these yet.
    "hi": ("hi", "हिन्दी", "hi_IN"),
    "th": ("th", "ไทย", "th_TH"),
    "id": ("id", "Bahasa Indonesia", "id_ID"),
    "ar": ("ar", "العربية", "ar_AE"),
    "zh-Hant": ("zh-hant", "繁體中文", "zh_HK"),
}
RTL = {"ar"}
EN_NAME = "English"

VOID = {"img", "br", "hr", "input", "source", "meta", "link", "wbr", "path", "circle", "rect", "line", "use"}
SKIP_TAGS = {"script", "style", "svg", "pre", "video", "head"}
BLOCKISH = {"div", "section", "ul", "ol", "li", "p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote",
            "header", "footer", "nav", "main", "details", "figure", "dl", "dt", "dd", "table", "pre"}
ATTRS = ("aria-label", "alt", "title")
# Text that is never translated.
KEEP_TEXT = {"LockMic", "GitHub", "Homebrew", "WIXEE.AI", "MIT License", "Product Hunt", "FAQ"}
SKIP_CLASSES = {"press-mentions", "press-badges"}
KEYCAP = re.compile(r"^[A-Z0-9⌘⇧⌥⌃]{1,3}$")
HAS_LETTER = re.compile(r"[A-Za-z]")


def ws(s):
    return re.sub(r"\s+", " ", s).strip()


class Node:
    def __init__(self, tag, attrs, start, inner_start, parent):
        self.tag, self.attrs, self.start, self.inner_start = tag, dict(attrs), start, inner_start
        self.inner_end = None
        self.end = None
        self.parent = parent
        self.children = []
        self.text_parts = []  # direct text nodes


class Tree(HTMLParser):
    def __init__(self, src):
        super().__init__(convert_charrefs=False)
        self.src = src
        self.lines = [0]
        for m in re.finditer("\n", src):
            self.lines.append(m.end())
        self.root = Node("#root", [], 0, 0, None)
        self.cur = self.root
        self.feed(src)

    def off(self):
        line, col = self.getpos()
        return self.lines[line - 1] + col

    def handle_starttag(self, tag, attrs):
        start = self.off()
        raw = self.get_starttag_text()
        n = Node(tag, attrs, start, start + len(raw), self.cur)
        self.cur.children.append(n)
        if tag in VOID or raw.endswith("/>"):
            n.inner_end = n.end = n.inner_start
        else:
            self.cur = n

    def handle_startendtag(self, tag, attrs):
        start = self.off()
        raw = self.get_starttag_text()
        n = Node(tag, attrs, start, start + len(raw), self.cur)
        n.inner_end = n.end = n.inner_start
        self.cur.children.append(n)

    def handle_endtag(self, tag):
        n = self.cur
        while n is not self.root and n.tag != tag:
            n = n.parent
        if n is self.root:
            return
        n.inner_end = self.off()
        n.end = n.inner_end + len(f"</{tag}>")
        self.cur = n.parent

    def handle_data(self, data):
        self.cur.text_parts.append(data)

    def handle_entityref(self, name):
        self.cur.text_parts.append(f"&{name};")

    def handle_charref(self, name):
        self.cur.text_parts.append(f"&#{name};")


def has_block_desc(n):
    return any(c.tag in BLOCKISH or has_block_desc(c) for c in n.children)


def skipped(n):
    p = n
    while p is not None:
        if p.tag in SKIP_TAGS:
            return True
        if set(p.attrs.get("class", "").split()) & SKIP_CLASSES:
            return True
        if p.attrs.get("data-i18n-skip") is not None:
            return True
        p = p.parent
    return False


def direct_text(n):
    return ws("".join(n.text_parts))


def unit_text_ok(text):
    t = ws(re.sub(r"<[^>]+>", " ", html.unescape(text)))
    if not HAS_LETTER.search(t) or t in KEEP_TEXT or KEYCAP.match(t):
        return False
    return True


def walk(n):
    yield n
    for c in n.children:
        yield from walk(c)


def find_units(tree):
    """Return (units, attrs): units are nodes whose inner HTML is translatable."""
    body = next(n for n in walk(tree.root) if n.tag == "body")
    units, attr_nodes = [], []

    def visit(n):
        if skipped(n):
            return
        if n.tag != "body" and direct_text(n) and not has_block_desc(n) and n.tag != "html":
            inner = tree.src[n.inner_start:n.inner_end]
            if unit_text_ok(inner):
                units.append(n)
                if any(a in n.attrs for a in ATTRS):
                    attr_nodes.append(n)
                return
        if any(a in n.attrs for a in ATTRS):
            attr_nodes.append(n)
        for c in n.children:
            visit(c)

    visit(body)
    return units, attr_nodes


def tag_source():
    src = SOURCE.read_text()
    tree = Tree(src)
    units, attr_nodes = find_units(tree)
    used = set(re.findall(r'data-i18n="([^"]+)"', src))
    used |= set(re.findall(r'data-i18n-attrs="[^"]*?:([^",]+)', src))
    counter = {}

    def sect(n):
        p = n
        while p is not None:
            if p.attrs.get("id") and p.tag in ("section", "header", "footer", "main"):
                return p.attrs["id"]
            if p.tag in ("header", "footer"):
                return p.tag
            p = p.parent
        return "page"

    def new_id(n):
        s = re.sub(r"[^a-z0-9]", "", sect(n).lower()) or "page"
        counter[s] = counter.get(s, 0) + 1
        i = f"{s}.{counter[s]}"
        while i in used:
            counter[s] += 1
            i = f"{s}.{counter[s]}"
        used.add(i)
        return i

    edits = []  # (offset, text)
    for n in units:
        if "data-i18n" in n.attrs:
            continue
        i = new_id(n)
        raw = src[n.start:n.inner_start]
        pos = n.start + len(raw) - (2 if raw.endswith("/>") else 1)
        edits.append((pos, f' data-i18n="{i}"'))
    for n in attr_nodes:
        if "data-i18n-attrs" in n.attrs:
            continue
        pairs = []
        for a in ATTRS:
            if a in n.attrs and unit_text_ok(n.attrs[a]) and n.attrs[a] not in KEEP_TEXT:
                pairs.append(f"{a}:{new_id(n)}")
        if pairs:
            raw = src[n.start:n.inner_start]
            pos = n.start + len(raw) - (2 if raw.endswith("/>") else 1)
            edits.append((pos, f' data-i18n-attrs="{",".join(pairs)}"'))
    # one element can carry both kinds; merge insertions at the same offset
    out = src
    for pos, text in sorted(edits, key=lambda e: -e[0]):
        out = out[:pos] + text + out[pos:]
    SOURCE.write_text(out)
    print(f"tagged {len(edits)} elements")


# --------------------------------------------------------------------------
def extract(src):
    """id -> English inner HTML / attribute text, plus meta/js strings."""
    tree = Tree(src)
    strings = {}
    for n in walk(tree.root):
        if "data-i18n" in n.attrs:
            strings[n.attrs["data-i18n"]] = ws(src[n.inner_start:n.inner_end])
        if "data-i18n-attrs" in n.attrs:
            for pair in n.attrs["data-i18n-attrs"].split(","):
                a, i = pair.split(":", 1)
                strings[i] = html.unescape(n.attrs[a])
    meta = {}
    meta["meta.title"] = html.unescape(re.search(r"<title>(.*?)</title>", src, re.S).group(1))
    for key, pat in META_FIELDS.items():
        m = re.search(pat, src, re.S)
        if m:
            meta[key] = html.unescape(ws(m.group(1)))
    strings.update(meta)
    strings.update(json.loads((ROOT / "js-strings.json").read_text()))
    return strings


META_FIELDS = {
    "meta.description": r'<meta name="description"\s+content="([^"]*)"',
    "meta.ogtitle": r'<meta property="og:title" content="([^"]*)"',
    "meta.ogdescription": r'<meta property="og:description"\s+content="([^"]*)"',
    "meta.twtitle": r'<meta name="twitter:title" content="([^"]*)"',
    "meta.twdescription": r'<meta name="twitter:description"\s+content="([^"]*)"',
    "meta.imagealt": r'<meta property="og:image:alt" content="([^"]*)"',
}


INVARIANT = {"macOS 14–27", "Mac App Store", "Product Hunt"}


def load_translation(path, en):
    """`id = text` lines; ids sharing identical English text may be omitted."""
    tr = {}
    for ln, line in enumerate(path.read_text().splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if " = " not in line:
            raise SystemExit(f"{path.name}:{ln}: expected 'id = text'")
        k, v = line.split(" = ", 1)
        tr[k.strip()] = v.strip()
    by_text = {en[k]: v for k, v in tr.items() if k in en}
    for k, v in en.items():
        if k not in tr:
            if v in INVARIANT:
                tr[k] = v
            elif v in by_text:
                tr[k] = by_text[v]
    return tr


def signature(s):
    """Tags (with attributes) in order: translations must keep markup intact."""
    return sorted(re.findall(r"<[^>]+>", s))


def url_for(code):
    return f"{SITE}/" if code == "en" else f"{SITE}/{LANGS[code][0]}"


def alternates_block():
    lines = ["  <!-- i18n:alternates -->"]
    lines.append(f'  <link rel="alternate" hreflang="en" href="{SITE}/" />')
    for code in LANGS:
        lines.append(f'  <link rel="alternate" hreflang="{code}" href="{url_for(code)}" />')
    lines.append(f'  <link rel="alternate" hreflang="x-default" href="{SITE}/" />')
    lines.append("  <!-- /i18n:alternates -->")
    return "\n".join(lines)


def switcher_block(current):
    items = []
    entries = [("en", EN_NAME)] + [(c, v[1]) for c, v in LANGS.items()]
    for code, name in entries:
        href = "/" if code == "en" else "/" + LANGS[code][0]
        cur = ' aria-current="true"' if code == current else ""
        hl = "" if code == "en" else f' hreflang="{code}" lang="{code}"'
        items.append(f'<a href="{href}"{hl}{cur}>{html.escape(name)}</a>')
    return ('<!-- i18n:switcher -->\n      <nav class="lang-switcher" aria-label="Language">\n        '
            + "\n        ".join(items) + "\n      </nav>\n      <!-- /i18n:switcher -->")


def langmenu_block(current):
    entries = [("en", EN_NAME)] + [(c, v[1]) for c, v in LANGS.items()]
    names = dict(entries)
    items = []
    for code, name in entries:
        href = "/" if code == "en" else "/" + LANGS[code][0]
        cur = ' aria-current="true"' if code == current else ""
        hl = "" if code == "en" else f' hreflang="{code}" lang="{code}"'
        items.append(f'<a href="{href}"{hl}{cur}>{html.escape(name)}</a>')
    globe = ('<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.7" '
             'stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3z"/></svg>')
    return ('<!-- i18n:langmenu -->\n      <details class="lang-menu" id="langMenu">\n        <summary aria-label="'
            + html.escape(names[current], quote=True) + '">' + globe + '<span>' + html.escape(current.upper()) + '</span></summary>\n'
            '        <div class="lang-menu-panel">\n          ' + "\n          ".join(items)
            + '\n        </div>\n      </details>\n      <!-- /i18n:langmenu -->')


def replace_block(text, name, new):
    pat = re.compile(rf"[ \t]*<!-- i18n:{name} -->.*?<!-- /i18n:{name} -->", re.S)
    if not pat.search(text):
        raise SystemExit(f"marker i18n:{name} missing")
    return pat.sub(lambda m: new if name != "alternates" else new, text, count=1)


def set_attr_text(src, node_attrs_re, new):
    return node_attrs_re.sub(lambda m: m.group(1) + html.escape(new, quote=True) + m.group(3), src, count=1)


def render(src, code, tr, en):
    """Build the page for language `code` from English source `src`."""
    errors = []
    tree = Tree(src)
    edits = []  # (start, end, replacement) on src
    for n in walk(tree.root):
        if "data-i18n" in n.attrs:
            i = n.attrs["data-i18n"]
            if i not in tr:
                errors.append(f"{code}: missing {i}")
                continue
            if signature(tr[i]) != signature(en[i]):
                errors.append(f"{code}: markup mismatch in {i}")
                continue
            edits.append((n.inner_start, n.inner_end, tr[i]))
        if "data-i18n-attrs" in n.attrs:
            start_tag = src[n.start:n.inner_start]
            new_tag = start_tag
            for pair in n.attrs["data-i18n-attrs"].split(","):
                a, i = pair.split(":", 1)
                if i not in tr:
                    errors.append(f"{code}: missing {i}")
                    continue
                new_tag = re.sub(rf'(\s{a}=")[^"]*(")',
                                 lambda m: m.group(1) + html.escape(tr[i], quote=True) + m.group(2),
                                 new_tag, count=1)
            edits.append((n.start, n.inner_start, new_tag))
    # attribute edits and inner edits never overlap on the same range except
    # when one element has both: apply inner first (later offsets), then tag.
    out = src
    for s, e, r in sorted(edits, key=lambda x: (-x[0], -x[1])):
        out = out[:s] + r + out[e:]

    L = LANGS[code]
    out = out.replace('<html lang="en">', f'<html lang="{code}"' + (' dir="rtl"' if code in RTL else '') + '>', 1)
    out = out.replace('content="en_US"', f'content="{L[2]}"', 1)

    if "meta.title" in tr:
        out = re.sub(r"<title>.*?</title>", lambda m: f"<title>{html.escape(tr['meta.title'], quote=False)}</title>", out, count=1, flags=re.S)
    for key, pat in META_FIELDS.items():
        if key not in tr:
            errors.append(f"{code}: missing {key}")
            continue
        m = re.search(pat, out, re.S)
        if not m:
            errors.append(f"pattern for {key} not found")
            continue
        out = out[:m.start(1)] + html.escape(tr[key], quote=True) + out[m.end(1):]
    if "meta.imagealt" in tr:
        out = re.sub(r'(<meta name="twitter:image:alt" content=")[^"]*(")',
                     lambda m: m.group(1) + html.escape(tr["meta.imagealt"], quote=True) + m.group(2), out, count=1)

    canon = url_for(code)
    out = re.sub(r'(<link rel="canonical" href=")[^"]*(")', lambda m: m.group(1) + canon + m.group(2), out, count=1)
    out = re.sub(r'(<meta property="og:url" content=")[^"]*(")', lambda m: m.group(1) + canon + m.group(2), out, count=1)

    def localize_webpage(match):
        page = json.loads(match.group(1))
        page.update(name=tr["meta.title"], description=tr["meta.description"],
                    url=canon, inLanguage=code)
        page["@id"] = canon + "#webpage"
        data = json.dumps(page, ensure_ascii=False, indent=2).replace("<", r"\u003c")
        return "\n".join(f"  {line}" for line in data.splitlines()) + "\n  "

    webpage_schema = r'(?<=<script type="application/ld\+json">\n)(\s*\{\s*"@context": "[^"]+",\s*"@type": "WebPage",.*?\})\s*(?=</script>)'
    if "meta.title" in tr and "meta.description" in tr:
        out, count = re.subn(webpage_schema, localize_webpage, out, flags=re.S)
        if count != 1:
            errors.append(f"{code}: expected one WebPage structured data block")

    # SoftwareApplication description follows the page language; @id stays shared across languages
    if "meta.description" in tr:
        def localize_app(match):
            app = json.loads(match.group(1))
            app["description"] = tr["meta.description"]
            app["mainEntityOfPage"] = {"@id": canon + "#webpage"}
            data = json.dumps(app, ensure_ascii=False, indent=2).replace("<", r"\u003c")
            return "\n".join(f"  {line}" for line in data.splitlines()) + "\n  "

        app_schema = r'(?<=<script type="application/ld\+json">\n)(\s*\{\s*"@context": "[^"]+",\s*"@type": "SoftwareApplication",.*?\n  \})\s*(?=</script>)'
        out, count = re.subn(app_schema, localize_app, out, count=1, flags=re.S)
        if count != 1:
            errors.append(f"{code}: expected one SoftwareApplication structured data block")

    # root-relative resources (the page lives one directory deeper)
    out = re.sub(r'((?:href|src|poster)=")(?!https?:|mailto:|#|/|data:|tel:)([^"]*)(")',
                 lambda m: m.group(1) + "/" + m.group(2) + m.group(3), out)
    # FAQ structured data is English-only: drop it from translated pages
    out = re.sub(r"\s*<!-- Structured data: FAQPage -->\s*<script type=\"application/ld\+json\">.*?</script>", "", out, count=1, flags=re.S)
    # home / language links
    out = out.replace('<a class="brand" href="https://lockmic.com/"', f'<a class="brand" href="/{L[0]}"', 1)
    out = out.replace('<a href="https://lockmic.com/" data-i18n="footer.2"', f'<a href="/{L[0]}" data-i18n="footer.2"', 1)

    out = replace_block(out, "switcher", "      " + switcher_block(code))
    out = replace_block(out, "langmenu", "      " + langmenu_block(code))
    # JS strings
    js = {k: v for k, v in tr.items() if k.startswith("js.")}
    inject = "<script>window.LOCKMIC_I18N = " + json.dumps(js, ensure_ascii=False) + ";</script>\n  "
    out = out.replace('<script src="/main.js', inject + '<script src="/main.js', 1)
    return out, errors


def build(write=True):
    src = SOURCE.read_text()
    # keep English page's own marker blocks fresh
    src2 = replace_block(src, "alternates", alternates_block())
    src2 = replace_block(src2, "switcher", "      " + switcher_block("en"))
    src2 = replace_block(src2, "langmenu", "      " + langmenu_block("en"))
    en = extract(src2)
    problems = []
    if write:
        (ROOT / "en.txt").write_text("# English source (generated by build.py). Copy to <lang>.txt and translate the text after ' = '.\n"
                                     + "".join(f"{k} = {v}\n" for k, v in en.items()))
        if src2 != src:
            SOURCE.write_text(src2)
    for code, L in LANGS.items():
        p = ROOT / f"{code}.txt"
        if not p.exists():
            problems.append(f"{code}: translation file missing")
            continue
        tr = load_translation(p, en)
        extra = set(tr) - set(en)
        if extra:
            problems.append(f"{code}: unknown ids {sorted(extra)[:5]}")
        page, errs = render(src2, code, tr, en)
        problems += errs
        if write and not errs:
            d = PUBLIC / L[0]
            d.mkdir(exist_ok=True)
            (d / "index.html").write_text(page)
    if write:
        urls = [url_for(code) for code in ("en", *LANGS)] + [f"{SITE}/privacy"]
        import datetime, subprocess

        def lastmod(path):
            """Last commit date of the page; today if it has uncommitted changes."""
            rel = str(path.relative_to(PUBLIC.parent.parent))
            cwd = PUBLIC.parent.parent
            dirty = subprocess.run(["git", "status", "--porcelain", "--", rel], cwd=cwd, capture_output=True, text=True).stdout.strip()
            day = "" if dirty else subprocess.run(["git", "log", "-1", "--format=%cs", "--", rel], cwd=cwd, capture_output=True, text=True).stdout.strip()
            return day or datetime.date.today().isoformat()

        pages = [PUBLIC / "index.html"] + [PUBLIC / L[0] / "index.html" for L in (LANGS[c] for c in LANGS)] + [PUBLIC / "privacy.html"]
        entries = [f"  <url>\n    <loc>{url}</loc>\n    <lastmod>{lastmod(pg)}</lastmod>\n  </url>\n" for url, pg in zip(urls, pages)]
        (PUBLIC / "sitemap.xml").write_text(
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
            + "".join(entries) + "</urlset>\n"
        )
    for p in problems:
        print("PROBLEM:", p)
    print(f"{len(en)} strings, {len(LANGS)} languages, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "build"
    if cmd == "tag":
        tag_source()
    elif cmd == "build":
        sys.exit(build(True))
    elif cmd == "check":
        sys.exit(build(False))
    else:
        sys.exit(__doc__)
