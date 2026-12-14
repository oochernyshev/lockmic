# Website localization

The English page `website/public/index.html` is the source. Translatable text carries
`data-i18n="id"` (inner HTML) or `data-i18n-attrs="attr:id"` (aria-label / alt / title).
`js-strings.json` holds the strings used by `main.js`.

- `en.txt` is generated; copy its lines into `<lang>.txt` (`id = translation`). Ids whose English
  text is identical to another id may be omitted. Keep HTML tags and attributes exactly as in English.
- `python3 website/i18n/build.py build` regenerates `public/<lang>/index.html`, the hreflang block,
  the language switcher and the sitemap entries. `check` validates without writing.
- After editing English copy or adding a `data-i18n` marker, rebuild and commit the generated files.
- The first 22 languages mirror `Resources/Localization/*.lproj`; `hi th id ar zh-Hant` are site-only (the app does not ship them yet). Folder `zh-hans`/`zh-hant` for `zh-Hans`/`zh-Hant`.
- Right-to-left languages are listed in `RTL` in `build.py` (adds `dir="rtl"`); mirrored rules are at the end of `styles.css`.
- Not translated: `privacy.html` and the "LockMic Review" press box (third-party quotes).
