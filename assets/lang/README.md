# Languages

One file for each language: `tr.json`, `de.json`, `es.json`, `fr.json`,
`pt-BR.json` and `ru.json`. A language without a file is English, and so is
every text a file does not have.

`python3 tool/l10n/extract.py` writes `template.json` with every text and where
it is; `python3 tool/l10n/extract.py --check tr` tells what a language lacks.
`flutter test test/l10n_test.dart` finds broken placeholders.

```json
{
 "app": {
  "Settings": "Ayarlar",
  "Freed {0}.": "{0} boşaltıldı.",
  "{0} game{s}": {"one": "{0} Spiel", "other": "{0} Spiele"}
 },
 "overlay": {"Friends": "Arkadaşlar", "Playing {0}": "{0} oynuyor"}
}
```

- `{0}`, `{1}` are what the app puts in. They may change places, and each has to
  be in the translation. `{0!}` is translated as well.
- `{s}` is the plural of English and is left out. Forms are `one`, `few`, `many`
  and `other`, by the first number in the text.
