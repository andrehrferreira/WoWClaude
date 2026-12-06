"""
Recupera os dados antigos do ClaudeChat (caminhos aprendidos, veios minerados, posicao das janelas)
de um SavedVariables no formato antigo, que o jogo nao consegue mais carregar (mais de 262.144
constantes Lua), e grava ClaudeChat/NavImport.lua no formato compacto que o Extras.lua importa.

Uso: dois cliques em recuperar_caminhos.bat (ou: python bridge\\recuperar_nav.py).
So le a pasta do jogo; so grava dentro de E:\\WoWClaude.
"""

import re
import shutil
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SV_DIR = Path(r"E:\Jogos\World of Warcraft\_forever_\WTF\Account\73363181#1\SavedVariables")
BACKUP = ROOT / "bridge" / "sv_backup_ClaudeChat.lua"   # copia de seguranca do melhor arquivo achado
OUT = ROOT / "ClaudeChat" / "NavImport.lua"
CHUNK = 200          # celulas por bloco de texto (igual ao NAV_CHUNK do Extras.lua)
MIN_CELLS = 1000     # menos que isso nao vale recuperar

OPEN = re.compile(r'^\[(?:"(.*?)"|(-?\d+(?:\.\d+)?))\] = \{$')
KEYVAL = re.compile(r'^\[(?:"(.*?)"|(-?\d+(?:\.\d+)?))\] = (.+)$')


def num(s):
    return int(s) if re.fullmatch(r"-?\d+", s) else float(s)


def value(s):
    s = s.strip()
    if s.startswith('"'):
        return s[1:s.rfind('"')]
    s = s.split("--")[0].strip().rstrip(",").strip()
    if s == "true":
        return True
    if s == "false":
        return False
    if s == "nil":
        return None
    try:
        return num(s)
    except ValueError:
        return s


def parse_sv(text):
    """Le o formato que o WoW grava: um item por linha, tabelas aninhadas, itens posicionais."""
    root = None
    stack = []   # pilha de [tabela, quantos itens posicionais ja vieram]
    for raw in text.split("\n"):
        line = raw.strip()
        if not line:
            continue
        if root is None:
            if line.startswith("ClaudeChatDB = {"):
                root = {}
                stack = [[root, 0]]
            continue
        if not stack:
            break
        top = stack[-1]
        if line.startswith("}"):
            stack.pop()
            continue
        m = OPEN.match(line)
        if m:
            key = m.group(1) if m.group(1) is not None else num(m.group(2))
            table = {}
            top[0][key] = table
            stack.append([table, 0])
            continue
        if line == "{":
            top[1] += 1
            table = {}
            top[0][top[1]] = table
            stack.append([table, 0])
            continue
        m = KEYVAL.match(line)
        if m:
            key = m.group(1) if m.group(1) is not None else num(m.group(2))
            top[0][key] = value(m.group(3))
            continue
        top[1] += 1
        top[0][top[1]] = value(line)
    return root or {}


def count_cells(db):
    total = 0
    nav = db.get("nav")
    if isinstance(nav, dict):
        for inst in nav.values():
            if isinstance(inst, dict) and isinstance(inst.get("cells"), dict):
                total += len(inst["cells"])
    return total


def load(path):
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None, 0
    db = parse_sv(text)
    return db, count_cells(db)


def pack_nav(inst):
    cells = inst.get("cells") or {}
    edges = inst.get("edges") or {}
    chunks, buf = [], []
    for key, c in cells.items():
        if not isinstance(key, int) or not isinstance(c, dict):
            continue
        x, y, n = c.get(1), c.get(2), c.get(3)
        if not isinstance(x, (int, float)) or not isinstance(y, (int, float)):
            continue
        tos = edges.get(key)
        tos = [str(t) for t in tos if isinstance(t, int)] if isinstance(tos, dict) else []
        buf.append("%d:%d:%d:%d:%s;" % (key, round(x * 10), round(y * 10), int(n or 1), ",".join(tos)))
        if len(buf) >= CHUNK:
            chunks.append("".join(buf))
            buf = []
    if buf:
        chunks.append("".join(buf))
    return chunks


def lua_pos(t):
    if not isinstance(t, dict):
        return None
    a, b, x, y = t.get(1), t.get(2), t.get(3), t.get(4)
    if not (isinstance(a, str) and isinstance(b, str) and a.isalpha() and b.isalpha()):
        return None
    if not (isinstance(x, (int, float)) and isinstance(y, (int, float))):
        return None
    return '{"%s","%s",%.2f,%.2f}' % (a, b, x, y)


def main():
    candidates = [SV_DIR / "ClaudeChat.lua", SV_DIR / "ClaudeChat.lua.bak", BACKUP]
    best, best_db, best_cells = None, None, 0
    for path in candidates:
        if not path.exists():
            continue
        db, cells = load(path)
        print("  %s: %d trechos de caminho" % (path.name, cells))
        if cells > best_cells:
            best, best_db, best_cells = path, db, cells
    if best is None or best_cells < MIN_CELLS:
        print("Nao achei nenhum arquivo com caminhos antigos pra recuperar (o backup ja foi sobrescrito).")
        return 1
    if best != BACKUP:
        shutil.copyfile(best, BACKUP)
        print("Copia de seguranca: %s" % BACKUP)

    out = [
        "-- Gerado por bridge/recuperar_nav.py em %s a partir de %s." % (time.strftime("%d/%m/%Y %H:%M"), best.name),
        "-- Dados antigos do ClaudeChat (caminhos, veios, janelas). O Extras.lua importa uma vez so",
        "-- (ClaudeChatDB.navImportDone = stamp); depois disso este arquivo pode voltar a ficar vazio.",
        "ClaudeChat = ClaudeChat or {}",
        "ClaudeChat.NavImport = {",
        'stamp = "%s",' % time.strftime("%Y%m%d-%H%M%S"),
        "nav = {",
    ]
    total = 0
    for inst_id, inst in best_db["nav"].items():
        if not isinstance(inst_id, int) or not isinstance(inst, dict):
            continue
        chunks = pack_nav(inst)
        if not chunks:
            continue
        total += len(inst.get("cells") or {})
        out.append("[%d] = {" % inst_id)
        out.extend('"%s",' % c for c in chunks)
        out.append("},")
    out.append("},")

    out.append("nodes = {")
    veins = 0
    nodes = best_db.get("nodes")
    if isinstance(nodes, dict):
        for map_id, lst in nodes.items():
            if not isinstance(map_id, int) or not isinstance(lst, dict):
                continue
            parts = []
            for node in lst.values():
                if isinstance(node, dict) and all(isinstance(node.get(i), (int, float)) for i in (1, 2, 3)):
                    parts.append("%d:%.5f:%.5f;" % (node[1], node[2], node[3]))
            if parts:
                veins += len(parts)
                out.append('[%d] = "%s",' % (map_id, "".join(parts)))
    out.append("},")

    out.append("pos = {")
    for key in ("questsPos", "arrowPos", "gearPos", "buttonsPos"):
        pos = lua_pos(best_db.get(key))
        if pos:
            out.append("%s = %s," % (key, pos))
    out.append("},")
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")

    print("")
    print("Pronto: %d trechos de caminho e %d veios gravados em %s" % (total, veins, OUT))
    print("Eles voltam sozinhos na proxima vez que voce ABRIR o jogo (fechar e abrir de novo).")
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Exception as e:  # noqa: BLE001
        print("ERRO: %r" % (e,))
        code = 2
    sys.exit(code)
