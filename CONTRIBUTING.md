# Contributing

## Translating ZeroTouchWin

Every language is one file in `lang/`. No code changes are needed.

1. Fork the repository and copy `lang/en.json` to a new file named after the language,
   for example `lang/fr.json`, or `lang/pt-BR.json` for a regional variant.
2. Set `language.name` to the name of the language in that language, for example `Français`.
3. Translate the values on the right. Keep the keys on the left unchanged.
4. Open a pull request.

Please note:

- Keep placeholders such as `{0}` and `{1}`. You may move them within the sentence.
- `\n` is a line break. Inside a text, write a straight quotation mark as `\"`.
- Buttons should stay short.
- Save the file as UTF-8.
- You do not have to translate everything. Delete the lines you leave out, English is shown instead.

To try it out, put the file in the `lang` folder and start the program. The language appears in the list at the bottom left.
If it matches the display language of Windows, it is selected automatically.

The tests run on every pull request and check the file name, unknown keys and placeholders.

To improve an existing translation, just edit its file.

## Adding programs or settings

- Programs: add an entry with the winget ID to `config/actions.json` and a description
  `action.<id>.text` to `lang/en.json` and `lang/de.json`. The ID must start with `prog-`.
- Settings also need `action.<id>.title` and the tooltip `action.<id>.tip`.
- Nothing may disable Defender or Windows Update, or remove Edge, WebView2 or the Store.

Run the tests before opening a pull request:

```powershell
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
```
