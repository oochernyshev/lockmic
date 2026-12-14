# Website localization

The English page `website/public/index.html` is the source. Translatable text carries
`data-i18n="id"` (inner HTML) or `data-i18n-attrs="attr:id"` (aria-label / alt / title).
`js-strings.json` holds the strings used by `main.js`.

- `en.txt` is generated; copy its lines into `<lang>.txt` (`id = translation`). Ids whose English
  text is identical to another id may be omitted. Keep HTML tags and attributes exactly as in English.
- `python3 website/i18n/build.py build` regenerates `public/<lang>/index.html`, the hreflang block,
  the language switcher and the sitemap entries. `check` validates without writing.
- After editing English copy or adding a `data-i18n` marker, rebuild and commit the generated files.
- Languages mirror `Resources/Localization/*.lproj` (folder `zh-hans` for `zh-Hans`).
- Not translated: `privacy.html` and the "LockMic Review" press box (third-party quotes).
