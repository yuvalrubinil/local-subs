"""Reading and writing SRT files, and turning cues into plain text for translation."""

import re
from dataclasses import dataclass

_TIMING = re.compile(
    r"^\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3})\s*-->\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3})"
)
_ASS_TAG = re.compile(r"\{\\[^}]*\}")
_HTML_TAG = re.compile(r"</?(?:i|b|u|s|font)\b[^>]*>", re.IGNORECASE)
_ITALIC_LINE = re.compile(r"^\s*<i>.*</i>\s*$", re.IGNORECASE | re.DOTALL)

RTL_LANGS = {"he", "ar", "fa", "ur", "ug"}
_RTL_EMBED = "‫"  # right-to-left embedding: keeps end punctuation on the correct side
_MAX_LINE = 42


@dataclass
class Cue:
    start: str
    end: str
    lines: list[str]


def decode(data: bytes) -> str:
    for encoding in ("utf-8-sig", "cp1252"):
        try:
            return data.decode(encoding)
        except UnicodeDecodeError:
            continue
    return data.decode("utf-8", errors="replace")


def parse(text: str) -> list[Cue]:
    """Parse SRT text. Cues without a timing line are skipped."""
    cues = []
    blocks = re.split(r"\n\s*\n", text.replace("\r\n", "\n").replace("\r", "\n").lstrip("﻿"))
    for block in blocks:
        lines = block.strip("\n").split("\n")
        for i, line in enumerate(lines[:2]):
            match = _TIMING.match(line)
            if match:
                body = [l for l in lines[i + 1 :] if l.strip()]
                cues.append(Cue(match.group(1).replace(".", ","), match.group(2).replace(".", ","), body))
                break
    return cues


def render(cues: list[Cue]) -> str:
    out = []
    for n, cue in enumerate(cues, 1):
        out.append(f"{n}\n{cue.start} --> {cue.end}\n" + "\n".join(cue.lines) + "\n")
    return "\n".join(out)


def _is_dialogue(lines: list[str]) -> bool:
    return len(lines) > 1 and all(l.lstrip().startswith("-") for l in lines)


def source_text(cue: Cue) -> str:
    """The cue's text without formatting. Lines are joined into one sentence,
    except dialogue (each line starts with '-'), which keeps one line per speaker."""
    lines = [_HTML_TAG.sub("", _ASS_TAG.sub("", l)).strip() for l in cue.lines]
    lines = [l for l in lines if l]
    return ("\n" if _is_dialogue(lines) else " ").join(lines)


def _wrap(line: str) -> list[str]:
    """Split a long line in two at the space nearest its middle."""
    if len(line) <= _MAX_LINE or " " not in line:
        return [line]
    middle = len(line) // 2
    spaces = [i for i, ch in enumerate(line) if ch == " "]
    cut = min(spaces, key=lambda i: abs(i - middle))
    return [line[:cut].strip(), line[cut + 1 :].strip()]


def translated_lines(original: Cue, translation: str, target_code: str) -> list[str]:
    """Lay a translated cue out as subtitle lines, keeping italics and dialogue lines."""
    parts = [p.strip() for p in translation.split("\n") if p.strip()]
    if not parts:
        return []
    if _is_dialogue(original.lines) and len(parts) > 1:
        lines = parts
    else:
        lines = _wrap(" ".join(parts))
    if target_code in RTL_LANGS:
        lines = [_RTL_EMBED + l for l in lines]
    italic = bool(original.lines) and (
        bool(_ITALIC_LINE.match("\n".join(original.lines)))
        or all(_ITALIC_LINE.match(l) for l in original.lines)
    )
    if italic:
        lines = [f"<i>{l}</i>" for l in lines]
    return lines
