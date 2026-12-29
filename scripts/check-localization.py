#!/usr/bin/env python3
"""Acusa texto do app sem inglês. Uso: python3 scripts/check-localization.py [pasta do projeto]

Lê Sources/**/*.swift e Resources/en.lproj/Localizable.strings e acusa:
(a) texto fixo na tela ou em String(localized:) sem chave no inglês;
(b) texto montado com "+", "??" ou misturado com uma String, que nunca é traduzido;
(c) texto fixo no Registro (AppLog) fora de String(localized:);
(d) chave repetida no .strings.
Sai com 0 e "OK", ou com 1 e uma linha "arquivo:linha texto" por falha.
"""
import re
import sys
from pathlib import Path

HOLE = "\x01"  # no lugar de cada interpolação ou formato (%lld, %@)

# Chamadas em que o primeiro argumento sem rótulo, se for um literal, é traduzido.
VIEWS = {"Text", "Button", "Label", "Toggle", "Picker", "Section", "Menu", "LabeledContent", "TextField",
         "SecureField", "Link", "DisclosureGroup", "GroupBox", "ControlGroup", "Stepper", "DatePicker",
         "ColorPicker", "NavigationLink", "TableColumn", "ContentUnavailableView", "ProgressView", "Tab",
         "CommandMenu", "Window", "WindowGroup", "MenuBarExtra", "Gauge", "SectionTitle",
         "LocalizedStringKey", "LocalizedStringResource"}
MODIFIERS = {"help", "accessibilityLabel", "accessibilityValue", "accessibilityHint", "navigationTitle",
             "alert", "confirmationDialog", "badge"}
# Argumentos com rótulo que também são traduzidos.
LABELED = {"searchable": {"prompt"}, "accessibilityAction": {"named"}}


class Str:
    def __init__(self, text, interps, line):
        self.text = text        # já sem escapes, com HOLE nas interpolações
        self.interps = interps  # tokens de cada interpolação
        self.line = line


class Tok:
    def __init__(self, kind, value, line, spaced):
        self.kind, self.value, self.line, self.spaced = kind, value, line, spaced


def unescape(raw, hashes=""):
    simple = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}

    def one(m):
        e = m.group(1)
        if e[0] in "uU" and len(e) > 1:
            return chr(int(e[1:].strip("{}"), 16))
        return simple.get(e, e)
    return re.sub(r"\\" + hashes + r"(u\{[0-9a-fA-F]+\}|U[0-9a-fA-F]{4}|.)", one, raw, flags=re.S)


class Lexer:
    OPS = ["...", "..<", "??", "==", "!=", "&&", "||", "->", "+=", "-=", "<=", ">="]

    def __init__(self, source):
        self.s, self.i, self.line = source, 0, 1

    def step(self, n=1):
        self.line += self.s.count("\n", self.i, self.i + n)
        self.i += n

    def code(self, inside=False):
        """Tokens até o fim; dentro de uma interpolação, até o ")" que a fecha."""
        s, out, depth, spaced = self.s, [], 0, False
        while self.i < len(s):
            c = s[self.i]
            if c.isspace():
                self.step()
                spaced = True
                continue
            if s.startswith("//", self.i):
                end = s.find("\n", self.i)
                self.step((len(s) if end < 0 else end) - self.i)
                continue
            if s.startswith("/*", self.i):
                level = 0
                while self.i < len(s):
                    if s.startswith("/*", self.i):
                        level += 1
                        self.step(2)
                    elif s.startswith("*/", self.i):
                        level -= 1
                        self.step(2)
                        if not level:
                            break
                    else:
                        self.step()
                continue
            line = self.line
            m = re.compile(r'(#*)("""|")').match(s, self.i)
            if m:
                out.append(Tok("str", self.string(m.group(1), m.group(2)), line, spaced))
                spaced = False
                continue
            m = re.compile(r"[#@$]?\w+|`\w+`").match(s, self.i)
            if m:
                out.append(Tok("id", m.group().strip("`"), line, spaced))
                self.step(len(m.group()))
                spaced = False
                continue
            op = next((o for o in self.OPS if s.startswith(o, self.i)), c)
            if op == "?" and not spaced and s.startswith(".", self.i + 1):
                self.step()  # encadeamento opcional "?.": fica só o ponto
                continue
            if inside:
                if op == "(":
                    depth += 1
                elif op == ")":
                    if not depth:
                        self.step()
                        return out
                    depth -= 1
            out.append(Tok("op", op, line, spaced))
            self.step(len(op))
            spaced = False
        return out

    def string(self, hashes, quote):
        s, line = self.s, self.line
        self.step(len(hashes) + len(quote))
        raw, interps, close, escape = [], [], quote + hashes, "\\" + hashes
        while self.i < len(s) and not s.startswith(close, self.i):
            if s.startswith(escape + "(", self.i):
                self.step(len(escape) + 1)
                interps.append(self.code(inside=True))
                raw.append(HOLE)
            elif s.startswith(escape, self.i):
                n = len(escape) + 1
                raw.append(s[self.i:self.i + n])
                self.step(n)
            else:
                raw.append(s[self.i])
                self.step()
        self.step(len(close))
        text = "".join(raw)
        if quote == '"""':
            lines = text.split("\n")
            indent = len(lines[-1])
            text = "\n".join(l[indent:] for l in lines[1:-1])
            text = re.sub(r"(?<!\\)((?:\\\\)*)\\" + hashes + r"[ \t]*\n", r"\1", text)
        return Str(unescape(text, hashes), interps, line)


def normalize(text):
    text = text.replace("%%", "\x02")
    text = re.sub(r"%(\d+\$)?[-+#0]*\d*(\.\d+)?(hh|h|ll|l|q|z)?[@dioxXufFeEgGcs]", HOLE, text)
    return text.replace("\x02", "%")


def has_words(text):
    return any(c.isalpha() for c in normalize(text))


def shown(text):
    return '"' + normalize(text).replace(HOLE, "…").replace("\n", "\\n") + '"'


def strings_keys(path):
    """(chave, linha) de cada entrada do .strings, ignorando comentários."""
    source = path.read_text(encoding="utf-8")
    entry = re.compile(r'/\*.*?\*/|//[^\n]*|"((?:[^"\\]|\\.)*)"\s*=\s*"(?:[^"\\]|\\.)*"\s*;', re.S)
    for m in entry.finditer(source):
        if m.group(1) is not None:
            yield unescape(m.group(1)), source.count("\n", 0, m.start()) + 1


def closing(toks, i):
    """Índice do fecho do "(", "[" ou "{" em i."""
    depth = 0
    for j in range(i, len(toks)):
        if toks[j].kind == "op" and toks[j].value in "([{":
            depth += 1
        elif toks[j].kind == "op" and toks[j].value in ")]}":
            depth -= 1
            if not depth:
                return j
    return len(toks) - 1


def arguments(toks, i):
    """Argumentos da chamada cujo "(" está em i: lista de (rótulo, tokens)."""
    end, out, start, j = closing(toks, i), [], i + 1, i + 1
    while j <= end:
        t = toks[j]
        if j == end or (t.kind == "op" and t.value == ","):
            arg = toks[start:j]
            if len(arg) > 1 and arg[0].kind == "id" and arg[1].value == ":":
                out.append((arg[0].value, arg[2:]))
            elif arg:
                out.append((None, arg))
            start = j + 1
        elif t.kind == "op" and t.value in "([{":
            j = closing(toks, j)
        j += 1
    return out


def top_level(toks, values):
    """Posições dos operadores `values` fora de parênteses, colchetes e chaves."""
    found, j = [], 0
    while j < len(toks):
        t = toks[j]
        if t.kind == "op" and t.value in "([{":
            j = closing(toks, j)
        elif t.kind == "op" and t.value in values and (t.value != "?" or t.spaced):
            found.append(j)
        j += 1
    return found


def split(toks, cuts):
    edges = [-1] + cuts + [len(toks)]
    return [toks[a + 1:b] for a, b in zip(edges, edges[1:])]


def values(toks, how=frozenset()):
    """Os valores que a expressão pode ter: (tipo, token, como foi montado)."""
    while len(toks) > 1 and toks[0].value == "(" and closing(toks, 0) == len(toks) - 1:
        toks = toks[1:-1]
    if not toks:
        return []
    ternary = top_level(toks, {"?", ":"})
    if any(toks[j].value == "?" for j in ternary):
        parts = split(toks, ternary)
        # É valor o trecho seguido de ":" e o último; o que vem antes de "?" é condição.
        branches = [p for p, j in zip(parts, ternary) if toks[j].value == ":"] + [parts[-1]]
        return [v for p in branches for v in values(p, how)]
    for op in ("??", "+"):
        cuts = top_level(toks, {op})
        if cuts:
            return [v for p in split(toks, cuts) for v in values(p, how | {op})]
    if len(toks) == 1 and toks[0].kind == "str":
        return [("literal", toks[0], how)]
    head = [t.value for t in toks[:4] if t.kind != "str"]
    if head[:3] == ["String", "(", "localized"]:
        return [("localized", toks[0], how)]
    if head[:3] == ["String", "(", "format"] and len(toks) > 4 and toks[4].kind == "str":
        return [("format", toks[4], how), ("other", toks[0], how)]
    return [("other", toks[0], how)]


class Checker:
    def __init__(self, keys):
        self.keys = keys
        self.name = ""
        self.found = set()

    def report(self, line, message):
        self.found.add((self.name, line, message))

    def inner(self, s):
        """Literal solto dentro de uma interpolação ("\\(n == 1 ? "novo" : "novos")") não é traduzido."""
        for toks in s.interps:
            for i, t in enumerate(toks):
                if t.kind != "str":
                    continue
                before = toks[i - 1].value if i else ""
                label = before == ":" and i > 2 and toks[i - 2].kind == "id" and toks[i - 3].value in ("(", ",")
                if before in ("?", "??", ":") and not label and has_words(t.value.text):
                    self.report(t.line, "dentro de interpolação, sem tradução: " + shown(t.value.text))
                self.inner(t.value)

    def translated(self, arg):
        """Argumento que o SwiftUI (ou String(localized:)) traduz."""
        found = values(arg)
        mixed = any(kind != "literal" for kind, _, _ in found)
        for kind, tok, how in found:
            if kind == "format" and re.search(r"[^\W\d_]{2}", normalize(tok.value.text)):
                self.report(tok.line, "String(format:) sem String(localized:): " + shown(tok.value.text))
            if kind != "literal":
                continue
            text = tok.value.text
            self.inner(tok.value)
            if not has_words(text):
                continue
            if how:
                self.report(tok.line, "montado com %s, nunca é traduzido: %s" % (" e ".join(sorted(how)), shown(text)))
            elif mixed:
                self.report(tok.line, "misturado com uma String, não é traduzido: " + shown(text))
            elif normalize(text) not in self.keys:
                self.report(tok.line, "sem inglês: " + shown(text))

    def log(self, toks):
        """No Registro, todo texto com palavras tem de estar em String(localized:)."""
        i = 0
        while i < len(toks):
            t = toks[i]
            if [x.value for x in toks[i:i + 3] if x.kind != "str"] == ["String", "(", "localized"]:
                i = closing(toks, i + 1)
            elif t.kind == "str":
                compared = any(0 <= j < len(toks) and toks[j].value in ("==", "!=") for j in (i - 1, i + 1))
                if not compared and has_words(t.value.text):
                    self.report(t.line, "Registro sem String(localized:): " + shown(t.value.text))
                for part in t.value.interps:
                    self.log(part)
            i += 1

    def scan(self, toks, functions, types):
        for i, t in enumerate(toks):
            if t.kind == "str":
                for part in t.value.interps:
                    self.scan(part, functions, types)
                continue
            if t.kind != "id" or i + 1 >= len(toks) or toks[i + 1].value != "(":
                continue
            name = t.value
            before = [x.value for x in toks[max(0, i - 4):i] if x.kind != "str"]
            member = before[-1:] == ["."]
            if before[-1:] == ["func"]:
                continue
            args = arguments(toks, i + 1)
            positional = [a for label, a in args if label is None]
            labeled = {label: a for label, a in args if label}
            if (name == "add" and before[-4:] == ["AppLog", ".", "shared", "."]) or \
                    (name == "record" and before[-2:] == ["AppLog", "."]):
                if len(positional) > 1:
                    self.log(positional[1])
            elif name == "String" and args and args[0][0] == "localized":
                self.translated(args[0][1])
            elif (name in VIEWS and (not member or before[-2:-1] == ["SwiftUI"])) or \
                    (name in MODIFIERS and member) or (name in functions and not member):
                if args and args[0][0] is None:
                    self.translated(args[0][1])
            for label in LABELED.get(name, set()) | types.get(name, set()):
                if label in labeled:
                    self.translated(labeled[label])


def custom_functions(toks):
    """Funções do arquivo cujo primeiro parâmetro é LocalizedStringKey."""
    v = [t.value if t.kind != "str" else None for t in toks]
    return {v[i + 1] for i in range(len(v) - 6)
            if v[i] == "func" and v[i + 2] == "(" and v[i + 3] == "_" and v[i + 5] == ":"
            and v[i + 6] == "LocalizedStringKey"}


def custom_types(toks):
    """Structs com propriedade LocalizedStringKey: o argumento de mesmo nome é traduzido."""
    found, v = {}, [t.value if t.kind != "str" else None for t in toks]
    for i, value in enumerate(v):
        if value == "struct" and "{" in v[i:]:
            start = v.index("{", i)
            for j in range(start, closing(toks, start) - 3):
                if v[j] in ("let", "var") and v[j + 2] == ":" and v[j + 3] == "LocalizedStringKey":
                    found.setdefault(v[i + 1], set()).add(v[j + 1])
    return found


def main(root):
    strings = root / "Resources/en.lproj/Localizable.strings"
    keys, seen, repeated = set(), set(), []
    for key, line in strings_keys(strings):
        if key in seen:
            repeated.append("%s:%d chave repetida: %s" % (strings.relative_to(root), line, shown(key)))
        seen.add(key)
        keys.add(normalize(key))

    files, types = [], {}
    for path in sorted((root / "Sources").rglob("*.swift")):
        toks = Lexer(path.read_text(encoding="utf-8")).code()
        files.append((path.relative_to(root), toks))
        types.update(custom_types(toks))
    if not files:
        sys.exit("Nenhum .swift em %s" % (root / "Sources"))

    checker = Checker(keys)
    for name, toks in files:
        checker.name = str(name)
        checker.scan(toks, custom_functions(toks), types)

    failures = ["%s:%d %s" % f for f in sorted(checker.found)] + repeated
    print("\n".join(failures) if failures else "OK")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent))
