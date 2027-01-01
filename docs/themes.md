# Themes and custom CSS

Tintcade uses Material You (Material 3). Its look has dark and light themes,
rounded shapes and tonal surfaces. There are no shadows.

Most of the look lives in settings. For deeper changes there is a small CSS
engine that styles parts of the app by name.

## Colors and accents

Under **Settings → Appearance** you can choose:

- **Theme**: `Light`, `Dark` or `System`. `System` follows the desktop.
- **Accent**: where the main color comes from:
  - `Tintcade` — the default purple seed (`#d3bcfd`).
  - `Desktop wallpaper` — a palette drawn from your desktop picture. Tintcade
    reads the wallpaper from the desktop's own settings. If it cannot, you can
    pick a picture yourself.
  - `Game art` — a palette drawn from the art of the game you are looking at.
  - `Custom color` — pick one color and Tintcade builds the rest of the palette
    from it.
- **Game background**: `Card`, `Full window` or `Half-height banner`.
- **Logo on the right** for the header.

The palette has paired color roles, such as `primary` for the accent and
`on-primary` for the text on it, and `surface` for the background with
`on-surface` for text. A pair is always used together so text stays readable.

## Sizes and access

- **Interface size**: 80, 90, 100, 110, 125 or 150 percent.
- **Couch size**: a separate interface size for couch mode.
- **Text size**: 90, 100, 110, 120 or 130 percent, on top of the interface size.
- **High contrast**: stronger differences between text and background.
- **Reduced motion**: turns most movement off. The system can ask for this too.

## Custom CSS

For deeper changes, write CSS in `~/.config/Tintcade/style.css`, or paste it in
settings. Tintcade reads the file again when it changes.

The file is not plain web CSS for a browser. It runs in Tintcade's own small CSS
engine for Flutter. It knows:

- colors, sizes, borders, backgrounds, gradients and shadows,
- `border-radius`, `padding`, `margin`, `width`, `height`,
- `transform`, `opacity`, `transition`, `backdrop-filter`, `display`,
- text styles: `font-family`, `font-size`, `font-weight`, `letter-spacing`,
  `line-height`, `text-align`, `text-transform`, `text-shadow`,
- variables with `--name: value` and `var(--name)`,
- the states `:hover`, `:active`, `:focus`, `:disabled` and `:checked`.

Rules match the names that parts of the app carry, like `page#home`,
`game-card`, `button.filled`, `search-field` or `dialog`. There are no arbitrary
classes from a web page.

### Variables

`:root { }` changes the theme tokens. The names come from `lib/tokens.dart`:

```
:root {
  --primary: #fabd2f;
  --on-primary: #282828;
  --surface: #1d2021;
  --on-surface: #ebdbb2;
  --radius-m: 0;
  --font-family: "Noto Sans";
  --font-scale: 1.1;
  --keep-pages: none;   /* reuse fewer pages, less memory */
  --picture-cache: 8;   /* MB of kept pictures */
}
```

The full list is in `lib/css/example.dart`. The editor in settings starts with
that example: every color token, every size token, and the common parts of the
app and the overlay.

### App and overlay

Rules apply to the app and to the game overlay. To keep a rule to one of them,
put it in a block:

```
@media app {
  window { background: linear-gradient(160deg, #1b1030, #0b0a0f) }
  button { border-radius: 8px }
  game-card:hover { transform: scale(1.03) }
}

@media overlay {
  .scrim { background-color: rgba(0, 0, 0, .4) }
  .panel { border-radius: 12px; border: 1px solid #4a4458 }
}
```

The overlay uses its own small CSS engine and is always dark. A plugin's style
file uses the same names. The user's own CSS goes over it. Plugin styles do not
reach the overlay.

### Hide parts you do not need

`display: none` hides a part. Hidden parts are not built at all, so they load
nothing and cost no memory. Pages you hide also leave the bar below.

```
@media app {
  page#stores, sidebar, wallet { display: none }
}
```

### A full example

`lib/css/gruvbox.dart` is a complete theme: Gruvbox dark colors with yellow in
front and no round corners. Use it as a base for your own.

### If a style breaks the app

Start Tintcade with `TINTCADE_NO_CSS=1`. It then skips your CSS file so you can
fix it:

```
TINTCADE_NO_CSS=1 tintcade
```

## Share a theme

The easy way to share a theme is a `style` plugin. It holds a CSS file and can
be installed as a folder, a `.zip` or a `.tar.gz`. See [Plugins](plugins.md) for
the manifest and the safety rules.
