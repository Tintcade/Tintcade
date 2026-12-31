#!/usr/bin/env python3
"""Lists every text of Tintcade that can be translated.

    python3 tool/l10n/extract.py             writes assets/lang/template.json
    python3 tool/l10n/extract.py --check tr  what a language lacks or has too much

Texts are the string literals of lib/ that end up on the screen, and those the
game overlay draws. What the app puts into a text becomes a numbered hole:
'Freed ${size}.' is "Freed {0}.". An English plural such as
${count == 1 ? '' : 's'} becomes {s}, which is not in a translation.
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LANG = ROOT / 'assets/lang'

# Named arguments and functions whose texts are shown.
SHOWN = re.compile(
    r"""(?:\b(?:CssText|LinkText|SteamHint|NoteRow|PlatformExceptionText|tr|heading|
        CssTip|_section|_title|_note|_hint)\(\s*$)
      | (?:\b(?:label|title|detail|details|body|message|hint|hintText|description|
        semanticLabel|semanticsLabel|tooltip|text|empty|name|says|note|action|close|
        heading|about|error|status|subtitle|question|placeholder)\s*:\s*$)
      | (?:[?:]\s*$) | (?:=>\s*$) | (?:\breturn\s+$) | (?:=\s*$) | (?:[\[(,]\s*$)
      | (?:\?\?\s*$)""",
    re.X,
)

# What looks like a text but is none.
NOT_SHOWN = re.compile(
    r"""^(?:https?://|package:|dart:|assets/|\.{0,2}/|--|[\w-]+/[\w.-]+$)
      | ^[\w.$-]*[_/.#:][\w.$/#-]*$          # names of files, methods and keys
      | ^[a-z][\w-]*$                         # ids
      | ^\W*$""",
    re.X,
)


# Codes, names in Steam's files, and names that are the same in every language.
NAMES = re.compile(
    r"""^(?:(?!(?:DLC|HDR|VR|RPG|AI|MMO|RIGHT|MIDDLE|BACK|FORWARD)$)[A-Z]{2,16}
      | [A-Z][a-z]+(?:[A-Z][a-z]*)+\d*(?:\(x86\))? | (?:Steam|Epic)-[a-z]+
      | HEVC|AV1|Roboto|Rp|T.rk.e|T.rkiye|Espa.ol|Fran.ais|Deutsch|English|Portugu.s.*
      | User-Agent|Accept-Language|Counter-Strike|Exec=.*|AAAAA-.*|FF\{0\}
      | \{0\}T\{1\}.*)$""",
    re.X,
)

# Scripts, files, addresses and what other programs are told.
CODE = re.compile(
    r"""SteamClient\.|^\s*return\ |HTTP/1|^The\ user\ is\ playing|\#!/|<img|\[Desktop\ Entry\]|\ --verb|=>|\{\ |
        /Application\ Support|/steamapps/|controller_action|mouse_wheel|^call\ |
        ^(?:Authorization|Bearer\ .*|Timestamp|Software|Valve|RIGHT|MIDDLE|BACK|FORWARD|
           Gruvbox|steam\ collections|steam\ favourites|epic\ games|no\ Steam\ job)$""",
    re.X,
)

# Files with examples and nothing that is shown to users.
NO_TEXTS = {'sample_games.dart'}

# Steam's own words for a profile, which it always gets in English.
PROFILE_WORDS = [
    'Currently Online', 'Currently Offline', 'Currently In-Game', 'Online', 'Offline',
    'In-Game', 'This profile is private.', 'Badges', 'Games', 'Inventory', 'Screenshots',
    'Videos', 'Workshop Items', 'Reviews', 'Guides', 'Artwork', 'Groups', 'Friends',
    'Recent Activity', 'Favorite Game', 'Favorite Group', 'Game Collector',
    'Achievement Showcase', 'Rarest Achievement Showcase', 'Screenshot Showcase',
    'Artwork Showcase', 'Featured Artwork Showcase', 'Items Up For Trade',
    'Item Showcase', 'Badge Collector', 'Review Showcase', 'Workshop Showcase',
    'Hours played', 'Achievements', 'Perfect Games', 'Avg. Game Completion Rate',
    'Games Owned', 'DLC Owned', 'Wishlisted', '{0} Members', '{0} XP',
    '{0} hours past 2 weeks', '{0} hrs on record',
]


class Literal:
    def __init__(self, start, end, parts, raw):
        self.start, self.end, self.parts, self.raw = start, end, parts, raw


ESCAPES = {'n': '\n', 't': '\t', 'r': '\r'}


def read_literal(code, at):
    """The string that starts at [at], as a list of texts and expressions."""
    raw = code[at] == 'r'
    begin = at
    if raw:
        at += 1
    quote = code[at : at + 3] if code[at : at + 3] in ("'''", '"""') else code[at]
    at += len(quote)
    parts, text = [], []
    while not code.startswith(quote, at):
        char = code[at]
        if raw:
            text.append(char)
            at += 1
        elif char == '\\':
            follow = code[at + 1]
            if follow == 'u':
                match = re.match(r'\{([0-9a-fA-F]+)\}|([0-9a-fA-F]{4})', code[at + 2 :])
                text.append(chr(int(match[1] or match[2], 16)))
                at += 2 + match.end()
            elif follow == 'x':
                text.append(chr(int(code[at + 2 : at + 4], 16)))
                at += 4
            else:
                text.append(ESCAPES.get(follow, follow))
                at += 2
        elif char == '$' and code[at + 1] == '{':
            end = skip_block(code, at + 1)
            parts += [''.join(text), (code[at + 2 : end - 1],)]
            text = []
            at = end
        elif char == '$' and re.match(r'[A-Za-z_]', code[at + 1]):
            match = re.match(r'\w+', code[at + 1 :])
            parts += [''.join(text), (match[0],)]
            text = []
            at += 1 + match.end()
        else:
            text.append(char)
            at += 1
    parts.append(''.join(text))
    return Literal(begin, at + len(quote), parts, raw)


def skip_block(code, at):
    """The place after the bracket that closes the one at [at]."""
    depth = 0
    while True:
        char = code[at]
        if char in '\'"':
            at = read_literal(code, at).end
            continue
        if char in '{[(':
            depth += 1
        elif char in '}])':
            depth -= 1
            if depth == 0:
                return at + 1
        at += 1


def literals(code):
    """Every string of a Dart file; those next to each other are one."""
    at, found = 0, []
    while at < len(code):
        if code.startswith('//', at):
            at = code.find('\n', at)
            if at < 0:
                break
        elif code.startswith('/*', at):
            at = code.index('*/', at) + 2
        elif code[at] in '\'"' or (
            code[at] == 'r'
            and code[at + 1 : at + 2] in ("'", '"')
            and not re.match(r'\w', code[at - 1])
        ):
            literal = read_literal(code, at)
            before = found[-1] if found else None
            if before and not code[before.end : literal.start].strip():
                before.parts = (
                    before.parts[:-1]
                    + [before.parts[-1] + literal.parts[0]]
                    + literal.parts[1:]
                )
                before.end = literal.end
            else:
                found.append(literal)
            at = literal.end
        else:
            at += 1
    # Texts inside of holes are texts too.
    for literal in list(found):
        for part in literal.parts:
            if isinstance(part, tuple) and re.search(r"['\"]", part[0]):
                for inner in literals(part[0]):
                    inner.start = inner.end = literal.start
                    inner.inside = True
                    found.append(inner)
    return found


CHOICE = re.compile(r"^[^?]*\?\s*'([^'$\\]*)'\s*:\s*'([^'$\\]*)'\s*$", re.S)


def keys_of(literal):
    """The texts a literal can be, with holes."""
    texts = ['']
    number = 0
    for part in literal.parts:
        if isinstance(part, str):
            texts = [text + part for text in texts]
            continue
        choice = CHOICE.match(part[0])
        if choice and {choice[1], choice[2]} == {'', 's'}:
            texts = [text + '{s}' for text in texts]
        elif choice and len(texts) <= 4:
            texts = [text + word for text in texts for word in (choice[1], choice[2])]
        else:
            texts = [text + '{%d}' % number for text in texts]
            number += 1
    return texts


def is_text(text):
    words = re.sub(r'\{(?:\d+|s)\}', '', text)
    if len(re.findall(r'[A-Za-z]', words)) < 2 or NOT_SHOWN.search(text):
        return False
    return ' ' in words.strip() or words.strip()[:1].isupper()


def dart_texts():
    found = {}
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        if path.parts[-2] in ('l10n', 'css') or path.name in NO_TEXTS:
            continue
        code = path.read_text()
        for literal in literals(code):
            inside = getattr(literal, 'inside', False)
            before = code[max(0, literal.start - 60) : literal.start]
            after = code[literal.end : literal.end + 12].lstrip()
            line_start = code.rfind('\n', 0, literal.start) + 1
            line = code[line_start : literal.start]
            if literal.raw or re.match(r'\s*(?:import|export|part)\b', line):
                continue
            # Compared or looked up, and not shown.
            if not inside and (
                re.search(r'(?:[=!]=\s*|\[\s*|\bcase\s+)$', before)
                and after[:1] in (')', ']', '&', '|', '?', ':')
                or re.search(r'(?:RegExp|contains|startsWith|endsWith|split|indexOf|Key|'
                             r'MethodChannel|logOverlay|File|Directory|CssBox|CssPart|'
                             r'debugLabel:|FormatException)\(?\s*$', before)
                or not SHOWN.search(before) and after[:1] not in (',', ')')
            ):
                continue
            number = code.count('\n', 0, literal.start) + 1
            for text in keys_of(literal):
                if is_text(text) and not NAMES.match(text) and not CODE.search(text):
                    place = f'{path.relative_to(ROOT)}:{number}'
                    found.setdefault(text, []).append(place)
    for text in PROFILE_WORDS:
        found.setdefault(text, []).append("Steam's profile page")
    return found


CPP_STRING = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
COMMENT = re.compile(r'(?m)^((?:[^"/\n]|/(?!/)|"(?:[^"\\\n]|\\.)*")*)(//.*)$')
CPP_NEXT = re.compile(r'\s*"((?:[^"\\\n]|\\.)*)"')

# Parts of files and names other programs know.
CPP_NAMES = re.compile(
    r"""^(?:GIF8.a|IHDR|PLTE|IDAT|IEND|RGBA|User-Agent|PlayPause|SteamAppId|
        SteamGameId|X-Tintcade-Original|Terminal|Exec|Session\ |Clip\ |ListNames|GetAll|
        Set|SetPosition|Control|Alt|Shift|Ctrl|This\ game|Recent|Game|Google\ Sans|
        Roboto|Noto\ Sans|blur\ (?:on|off)|no\ encoder|every\ program\ needs.*|
        screenshot:.*|.*\ !\ .*|queue\ .*)$""",
    re.X,
)

# Calls whose strings are no texts, or are for other programs.
CPP_NOT = re.compile(
    r"""(?:g_(?:warning|message|print|signal_connect\w*|object_\w+|getenv|variant_\w+)|
        str(?:n?cmp|str)|find|rfind|compare|json_\w+|fprintf|snprintf|sscanf|tell|log|
        set_name|add_class|set_class|icon_new|row_icon|variant_\w+|has_prefix|
        overlay_log|ui_send|ui_load|date_text|time_format|power_call|mark)\(\s*[^;()]{0,60}$
      | [=!]=\s*$""",
    re.X,
)


def overlay_texts():
    """The texts of the overlay and of the recorder, which has it say them.

    A sentence with values in it is a call of fill() with holes in it already.
    """
    found = {}
    files = sorted((ROOT / 'linux/runner').glob('overlay_*.cc'))
    # Has the names of parts of pictures, and nothing to read.
    files.remove(ROOT / 'linux/runner/overlay_animation.cc')
    for path in [*files, ROOT / 'linux/runner/recorder.cc']:
        code = COMMENT.sub(lambda m: m[1] + ' ' * len(m[2]), path.read_text())
        at = 0
        while match := CPP_STRING.search(code, at):
            text, end = match[1], match.end()
            while more := CPP_NEXT.match(code, end):
                text, end = text + more[1], more.end()
            at = end
            line = code[code.rfind('\n', 0, match.start()) + 1 : match.start()]
            before = code[max(0, match.start() - 90) : match.start()]
            if re.match(r'\s*#', line) or CPP_NOT.search(before):
                continue
            # The recorder tells the overlay in lines.
            text = re.sub(r'^failed ', '', text) if path.name == 'recorder.cc' else text
            text = text.replace(r'\n', '\n').replace(r'\"', '"').replace(r'\\', '\\')
            plain = re.sub(r'\{(?:\d+|s)\}', '', text)
            if CPP_NAMES.match(text):
                continue
            shown = is_text(text) or '{0}' in text and before.rstrip().endswith('fill(')
            if not shown or re.search(r'[{};<>]|\bpx\b|%[sdx.]|^- ', plain):
                continue
            number = code.count('\n', 0, match.start()) + 1
            place = f'{path.relative_to(ROOT)}:{number}'
            found.setdefault(text, []).append(place)
    return found


def check(language, app, overlay):
    words = json.loads((LANG / f'{language}.json').read_text())
    for part, texts in (('app', app), ('overlay', overlay)):
        have = words.get(part, {})
        lacks = [text for text in texts if not have.get(text)]
        old = [text for text in have if text not in texts]
        print(f'{part}: {len(have) - len(old)} of {len(texts)} are there')
        for text in lacks:
            print('  missing:', json.dumps(text, ensure_ascii=False))
        for text in old:
            print('  not used:', json.dumps(text, ensure_ascii=False))
    return 0


def main():
    app, overlay = dart_texts(), overlay_texts()
    if sys.argv[1:2] == ['--check'] and len(sys.argv) == 3:
        return check(sys.argv[2], app, overlay)
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else LANG / 'template.json'
    out.write_text(
        json.dumps(
            {'app': app, 'overlay': overlay}, ensure_ascii=False, indent=1
        )
        + '\n'
    )
    print(f'{len(app)} texts of the app and {len(overlay)} of the overlay: {out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
