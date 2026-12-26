#!/usr/bin/env python3
"""Keeps the app's translations honest.

The app is written in Spanish: every text in the code is the Spanish one and
doubles as the key under which App/Localizable.xcstrings holds the other
languages. This script finds the texts in the code and compares them with
the catalogue.

  Scripts/l10n.py list     every text found, with where and how it is used
  Scripts/l10n.py check    fails if a text has no translation, or the
                           catalogue carries one that the code no longer uses
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOGUE = ROOT / "App" / "Localizable.xcstrings"
LANGUAGES = ["en"]

# Calls whose first text SwiftUI looks up in the catalogue by itself.
LOOKED_UP = {
    "Text", "Button", "Label", "Toggle", "LabeledContent", "Section", "TextField", "Picker", "Menu",
    "ProgressView", "NavigationLink", "HUDHeader", "navigationTitle", "accessibilityLabel",
    "accessibilityValue", "accessibilityHint", "confirmationDialog", "alert", "Stepper", "Slider",
    "Link", "ShareLink", "DisclosureGroup", "Tab", "help", "PhotosPicker", "Gauge", "ControlGroup",
    # The app's own helpers that take a text to look up.
    "note",
}
# Texts the code marks for translation explicitly.
MARKED = {"localized", "LocalizedStringResource", "L"}


def literals(source):
    """Yields (line, text, call) for every string literal: `call` is the name
    of the function or modifier whose first argument it is, or None."""
    i, line, n = 0, 1, len(source)
    while i < n:
        c = source[i]
        if c == "\n":
            line += 1
        if source.startswith("//", i):
            while i < n and source[i] != "\n":
                i += 1
            continue
        if source.startswith('"""', i) or source.startswith('#"""', i):
            # Multi-line and raw texts (pages, help) are handled apart.
            end = source.find('"""', i + 4)
            line += source.count("\n", i, end)
            i = end + 3
            continue
        if c == '"':
            start, depth, j, text = i, 0, i + 1, []
            while j < n:
                d = source[j]
                if d == "\\" and j + 1 < n:
                    if source[j + 1] == "(":
                        depth, k = 1, j + 2
                        while k < n and depth:
                            if source[k] == "(":
                                depth += 1
                            elif source[k] == ")":
                                depth -= 1
                            elif source[k] == '"':
                                k = source.index('"', k + 1)
                            k += 1
                        text.append(source[j:k])
                        j = k
                        continue
                    text.append(source[j:j + 2])
                    j += 2
                    continue
                if d == '"':
                    break
                text.append(d)
                j += 1
            before = source[:start].rstrip()
            call = None
            if before.endswith("("):
                match = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*$", before[:-1])
                call = match.group(1) if match else None
            else:
                match = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\(\s*[A-Za-z_]+:\s*$", before)
                if match and re.search(r"\b(localized|defaultValue):\s*$", before):
                    call = "localized"
            yield line, "".join(text), call, start, j + 1
            i = j + 1
            continue
        i += 1


def is_words(text):
    """Whether a text is something a person reads, rather than a key, a
    symbol name or a format."""
    plain = re.sub(r"%lld|%@|%%", "", key_of(text))
    if not re.search(r"[A-Za-zÁÉÍÓÚÑáéíóúñ]{2,}", plain):
        return False
    if re.fullmatch(r"[a-z0-9]+([.\-_][a-z0-9]+)+(\.fill)?", plain):  # SF Symbols, keys
        return False
    if re.fullmatch(r"[a-z][A-Za-z0-9]*", plain) and plain != plain.capitalize():  # identifiers
        return False
    return True


INTEGER = re.compile(r"^(Int\(|min\(|max\().*|.*(\.count|\+ 1|pendingCount|lengthBeats|newYear|outputChannelCount|quiz\.answers|\.transitions)$|^(score|beats|phrases|failures|failed|count|left|place \+ 1)$")


def key_of(text):
    """The key SwiftUI builds for a text: every value put into it becomes a
    format mark, %lld for whole numbers and %@ for everything else."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("\\(", i):
            depth, k = 1, i + 2
            while k < n and depth:
                if text[k] == "(":
                    depth += 1
                elif text[k] == ")":
                    depth -= 1
                k += 1
            inner = text[i + 2:k - 1].strip()
            out.append("%lld" if INTEGER.match(inner) else "%@")
            i = k
        elif text.startswith("\\n", i):
            out.append("\n")
            i += 2
        elif text.startswith("\\\"", i):
            out.append("\"")
            i += 2
        elif text[i] == "%":
            out.append("%%")
            i += 1
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def scan():
    found = {}
    for path in sorted((ROOT / "App").glob("**/*.swift")):
        for line, text, call, _, _ in literals(path.read_text()):
            if not is_words(text) and not (call in MARKED and re.search(r"[A-Za-zÁÉÍÓÚÑáéíóúñ]{2,}", text)):
                continue
            kind = "auto" if call in LOOKED_UP else "marked" if call in MARKED else "plain"
            found.setdefault(text, []).append((path.name, line, kind, call))
    # The packages have no interface of their own: only what they mark is
    # looked up, in the app's catalogue.
    for path in sorted((ROOT / "Packages" / "DJKit" / "Sources").glob("**/*.swift")):
        for line, text, call, _, _ in literals(path.read_text()):
            if call in MARKED and re.search(r"[A-Za-zÁÉÍÓÚÑáéíóúñ]{2,}", text):
                found.setdefault(text, []).append((path.name, line, "marked", call))
    return found


def check_manuals():
    """The manual's files must be complete: a broken one would leave the
    manual empty without anybody noticing."""
    problems = 0
    files = sorted((ROOT / "App" / "Manual").glob("manual.*.json"))
    if not any(path.name == "manual.es.json" for path in files):
        print("falta App/Manual/manual.es.json")
        problems += 1
    for path in files:
        try:
            manual = json.loads(path.read_text())
            assert manual["chapters"] and manual["faq"], "sin capítulos o sin preguntas"
            ids = [chapter["id"] for chapter in manual["chapters"]]
            assert len(ids) == len(set(ids)), "capítulos con el mismo id"
            for chapter in manual["chapters"]:
                for field in ("icon", "title", "summary"):
                    assert isinstance(chapter[field], str) and chapter[field], f"{chapter['id']}: falta {field}"
                assert chapter["topics"], f"{chapter['id']}: sin temas"
                for topic in chapter["topics"]:
                    assert topic["title"] and topic["steps"], f"{chapter['id']}: tema sin título o sin pasos"
                    extra = set(topic) - {"title", "intro", "steps", "example", "tips", "warning"}
                    assert not extra, f"{topic['title']}: campos desconocidos {extra}"
                    assert all(isinstance(step, str) and step for step in topic["steps"]), topic["title"]
            for question in manual["faq"]:
                assert question["q"] and question["a"], "pregunta sin respuesta"
        except (AssertionError, KeyError, TypeError, ValueError) as error:
            print(f"{path.name}: {error!r}")
            problems += 1
    # A translation must follow the Spanish manual chapter by chapter.
    def shape(path):
        manual = json.loads(path.read_text())
        return [(c["id"], c["icon"], [(len(t["steps"]), sorted(t)) for t in c["topics"]]) for c in manual["chapters"]], len(manual["faq"])
    try:
        original = shape(ROOT / "App" / "Manual" / "manual.es.json")
        for path in files:
            if path.name != "manual.es.json" and shape(path) != original:
                print(f"{path.name}: no sigue al manual en español (capítulos, temas, pasos o preguntas distintos)")
                problems += 1
    except (OSError, KeyError, TypeError, ValueError):
        pass
    return problems


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    found = scan()
    if command == "list":
        for text, uses in sorted(found.items()):
            kinds = ",".join(sorted({use[2] for use in uses}))
            print(f"{kinds}\t{uses[0][0]}:{uses[0][1]}\t{uses[0][3]}\t{text}")
        return 0
    catalogue = json.loads(CATALOGUE.read_text())["strings"] if CATALOGUE.exists() else {}
    needed = {}
    for text, uses in found.items():
        if any(use[2] != "plain" for use in uses):
            needed[key_of(text)] = uses[0]
    if command == "keys":
        for key in sorted(needed):
            print(key)
        return 0
    problems = check_manuals()
    for key, use in sorted(needed.items()):
        for language in LANGUAGES:
            unit = catalogue.get(key, {}).get("localizations", {}).get(language, {}).get("stringUnit", {})
            if not unit.get("value"):
                print(f"{use[0]}:{use[1]}: falta en {language}: {key}")
                problems += 1
    for key in sorted(set(catalogue) - set(needed)):
        print(f"sobra en el catálogo (ya no está en el código): {key}")
        problems += 1
    plain = sum(1 for uses in found.values() if all(use[2] == "plain" for use in uses))
    print(f"{len(needed)} textos traducibles, {problems} problemas; {plain} textos más sin preparar todavía")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
