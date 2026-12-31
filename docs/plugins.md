# Plugins

A plugin is a folder with a `manifest.json` and, unless it only is a style, a
program in any language. It can add a store to the library, a card to game
pages, commands to the quick search, or change how Tintcade looks.

## What it may do

**A plugin runs with your rights.** There is no sandbox: its program can read
and change every file you can, and use the network. What the manifest says under
`uses` is shown to you before you turn it on, but it is only the word of whoever
wrote it. Turn on nothing you do not trust.

What Tintcade does do:

- A new plugin is off until you turn it on under Settings → Startup → Plugins.
- Every file of an allowed plugin is remembered by its checksum. When one
  changes, the plugin is off until you allow it again. That is looked at before
  each start, so a plugin must not write into its own folder. Programs it starts
  from elsewhere, like `python3`, are not covered.
- It is a process of its own. It starts when something is needed, and ends a few
  seconds after the last answer. A crash, silence or too much output ends in an
  error text on the plugins page, not in the app.
- Archives with links, or with names that lead out of the folder, are refused.

## The folder

`~/.local/share/tintcade/plugins/<id>/`, or `$XDG_DATA_HOME/tintcade/plugins`.
The name of the folder is the id. The plugins page installs from a folder, a
`.zip` or a `.tar.gz` (64 MB and 2000 files at most).

```json
{
  "id": "my-store",
  "name": "My store",
  "version": "1.0",
  "api": 1,
  "author": "You",
  "description": "One sentence about it.",
  "run": "plugin.py",
  "provides": ["library", "card", "command", "style"],
  "uses": ["network: example.com", "reads ~/Games"],
  "store": "My store",
  "commands": [{"id": "random", "title": "Pick a game", "detail": "From my store"}],
  "style": "style.css"
}
```

| Field | |
| --- | --- |
| `id` | Small letters, digits, `.`, `_` and `-` |
| `api` | `1` |
| `provides` | What it is; only list what it does |
| `run` | The program, inside the folder and executable. Not needed for a style |
| `uses` | Shown to the user in your words |
| `store` | The store its games are listed under. Not Steam, Epic or Local |
| `commands` | For `command`. Listed without starting the plugin |
| `style` | For `style`: a CSS file with the same names as Custom CSS. The user's own CSS goes over it. It does not reach the game overlay |

## Talking

Tintcade writes one JSON object on each line of the program's standard input,
and reads answers the same way from its standard output. Flush after each line.
When the input ends, exit.

```
→ {"id": 1, "method": "games", "params": {}}
← {"id": 1, "result": {"games": []}}
← {"id": 1, "error": "What went wrong, for the user"}
```

Several questions can be open at once; answer them in any order. Lines that are
not JSON are ignored. The last line on standard error is shown when the program
ends before it answered. One line may have 4 MB, and one run of the program
64 MB.

The program runs in its own folder. `TINTCADE_PLUGIN_DATA` is a folder it may
keep things in, and `TINTCADE_API` is `1`.

### `library`

| Method | Params | Result | Time |
| --- | --- | --- | --- |
| `games` | | `{"games": [game, …]}` | 30 s |
| `launch` | `id` | see below | 60 s |
| `install` | `id`, `folder` | `{"folder": "/where/it/is"}` | 5 min without a word |
| `uninstall` | `id` | `{}` | 5 min |

A game:

```json
{
  "id": "42",
  "name": "A game",
  "installed": true,
  "folder": "/home/you/Games/a-game",
  "canInstall": true,
  "canUninstall": true,
  "cover": "https://example.com/cover.png",
  "wide": "/a/file/on/this/computer.png",
  "description": "", "genres": [],
  "playtime": 90, "lastPlayed": 1700000000, "size": 1048576
}
```

Only `id` and `name` are needed. Pictures (`cover`, `wide`, `background`,
`logo`, `icon`) are https addresses or absolute paths. `playtime` is in minutes,
`lastPlayed` in seconds since 1970, `size` in bytes. The last list is kept, so
the games are there before the plugin answers.

`launch` says how to start the game, and Tintcade starts it with its overlay:

```json
{"command": ["/path/to/game", "--fullscreen"], "folder": "/path/to", "environment": {}}
```

When the plugin opened the game by itself, it answers `{"opened": true}`.
Tintcade cannot follow such a game.

While it installs, the plugin tells how far it is, from 0 to 1:

```
← {"id": 3, "progress": 0.4, "text": "Downloading"}
```

`folder` in the params is where the user wants games; make one of your own in
it. When the user pauses or cancels, the program is ended. Another `install` for
the same game should go on from there.

### `card`

`card` gets `{"game": {"name", "store", "installed", "steamAppId", "id"}}`,
where `id` only is there for games of the same plugin. It has 10 seconds.
Without anything to say, answer `null`.

```json
{
  "title": "Speedruns",
  "text": "Any text.",
  "rows": [{"label": "Record", "value": "12:34"}],
  "links": [{"label": "All runs", "url": "https://example.com"}]
}
```

### `command`

`command` gets the `id` from the manifest and has 30 seconds. The answer may
have a `message` to show and an https address to `open`; both can be left out.

## Example

[`plugins/itch-local`](plugins/itch-local) lists and starts games that the itch
app has installed, without a login.
