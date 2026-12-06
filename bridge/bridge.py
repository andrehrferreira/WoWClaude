"""
ClaudeChat bridge — liga o addon do WoW ao Claude Code sem Ctrl+C/Ctrl+V.

  WoW: /cl pergunta + Enter -> o addon pisca uma faixa de pixels no topo da tela
  bridge: lê os pixels da janela do WoW -> `claude -p` -> mostra a resposta numa
          janelinha "sempre por cima" do jogo

Não mexe no jogo: não lê memória, não aperta tecla, não injeta nada. Só olha a tela.
Precisa do WoW em modo janela/"Janela (tela cheia)" pra janelinha aparecer por cima.
Sem dependências externas (Python 3 + ctypes + tkinter no Windows).

  python bridge.py           roda normalmente
  python bridge.py --debug   salva bridge/debug_capture.bmp quando a leitura falhar
"""

import ctypes
import ctypes.wintypes as wt
import os
import queue
import shutil
import struct
import subprocess
import sys
import threading
import time
import winsound
from datetime import datetime
from pathlib import Path

# ---------------------------------------------------------------- config
ROOT = Path(__file__).resolve().parent.parent          # E:\WoWClaude
HERE = Path(__file__).resolve().parent
SYSTEM_PROMPT_FILE = HERE / "system_prompt.md"
SESSION_FILE = HERE / ".session_id"
LOG_FILE = HERE / "bridge.log"
DEBUG_BMP = HERE / "debug_capture.bmp"
MODEL = None            # ex.: "sonnet" pra respostas mais rápidas; None = padrão do Claude Code
ALLOWED_TOOLS = ["Read", "Edit", "Write", "Glob", "Grep", "WebSearch", "WebFetch"]
TIMEOUT_S = 600
SCAN_S = 0.08           # intervalo de leitura da tela
WOW_TITLE = "World of Warcraft"
BLOCK = 3               # tem que bater com BLOCK no Core.lua
HEADER_BLOCKS = 10
DEBUG = "--debug" in sys.argv

# ---------------------------------------------------------------- win32
try:
    ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))  # per-monitor v2
except Exception:  # noqa: BLE001
    ctypes.windll.shcore.SetProcessDpiAwareness(2)

user32 = ctypes.WinDLL("user32", use_last_error=True)
gdi32 = ctypes.WinDLL("gdi32", use_last_error=True)


def _sig(dll, name, args, res):
    fn = getattr(dll, name)
    fn.argtypes, fn.restype = args, res


for _n, _a, _r in (
    ("FindWindowW", [wt.LPCWSTR, wt.LPCWSTR], wt.HWND),
    ("IsWindow", [wt.HWND], wt.BOOL),
    ("IsIconic", [wt.HWND], wt.BOOL),
    ("GetClientRect", [wt.HWND, ctypes.POINTER(wt.RECT)], wt.BOOL),
    ("ClientToScreen", [wt.HWND, ctypes.POINTER(wt.POINT)], wt.BOOL),
    ("GetDC", [wt.HWND], wt.HDC),
    ("ReleaseDC", [wt.HWND, wt.HDC], ctypes.c_int),
    ("GetAncestor", [wt.HWND, wt.UINT], wt.HWND),
    ("GetWindowLongW", [wt.HWND, ctypes.c_int], ctypes.c_long),
    ("SetWindowLongW", [wt.HWND, ctypes.c_int, ctypes.c_long], ctypes.c_long),
    ("ShowWindow", [wt.HWND, ctypes.c_int], wt.BOOL),
    ("SetWindowPos", [wt.HWND, wt.HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, wt.UINT], wt.BOOL),
):
    _sig(user32, _n, _a, _r)
for _n, _a, _r in (
    ("CreateCompatibleDC", [wt.HDC], wt.HDC),
    ("CreateCompatibleBitmap", [wt.HDC, ctypes.c_int, ctypes.c_int], wt.HBITMAP),
    ("SelectObject", [wt.HDC, wt.HGDIOBJ], wt.HGDIOBJ),
    ("BitBlt", [wt.HDC] + [ctypes.c_int] * 4 + [wt.HDC, ctypes.c_int, ctypes.c_int, wt.DWORD], wt.BOOL),
    ("GetDIBits", [wt.HDC, wt.HBITMAP, wt.UINT, wt.UINT, ctypes.c_void_p, ctypes.c_void_p, wt.UINT], ctypes.c_int),
    ("DeleteObject", [wt.HGDIOBJ], wt.BOOL),
    ("DeleteDC", [wt.HDC], wt.BOOL),
):
    _sig(gdi32, _n, _a, _r)


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [("biSize", wt.DWORD), ("biWidth", wt.LONG), ("biHeight", wt.LONG), ("biPlanes", wt.WORD),
                ("biBitCount", wt.WORD), ("biCompression", wt.DWORD), ("biSizeImage", wt.DWORD),
                ("biXPelsPerMeter", wt.LONG), ("biYPelsPerMeter", wt.LONG), ("biClrUsed", wt.DWORD),
                ("biClrImportant", wt.DWORD)]


def log(msg):
    line = f"[{datetime.now():%H:%M:%S}] {msg}"
    print(line, flush=True)
    with LOG_FILE.open("a", encoding="utf-8") as f:
        f.write(line + "\n")


# ---------------------------------------------------------------- leitura da tela
class Capture:
    """Pedaço da tela em BGRA (top-down)."""

    def __init__(self, x, y, w, h):
        self.w, self.h = w, h
        sdc = user32.GetDC(None)
        mdc = gdi32.CreateCompatibleDC(sdc)
        bmp = gdi32.CreateCompatibleBitmap(sdc, w, h)
        old = gdi32.SelectObject(mdc, bmp)
        gdi32.BitBlt(mdc, 0, 0, w, h, sdc, x, y, 0x00CC0020 | 0x40000000)  # SRCCOPY | CAPTUREBLT
        bi = BITMAPINFOHEADER(ctypes.sizeof(BITMAPINFOHEADER), w, -h, 1, 32, 0, 0, 0, 0, 0, 0)
        buf = ctypes.create_string_buffer(w * h * 4)
        gdi32.GetDIBits(mdc, bmp, 0, h, buf, ctypes.byref(bi), 0)
        gdi32.SelectObject(mdc, old)
        gdi32.DeleteObject(bmp)
        gdi32.DeleteDC(mdc)
        user32.ReleaseDC(None, sdc)
        self.data = buf.raw

    def rgb(self, px, py):
        i = (py * self.w + px) * 4
        d = self.data
        return d[i + 2], d[i + 1], d[i]

    def save_bmp(self, path):
        d = self.data
        header = b"BM" + struct.pack("<IHHI", 54 + len(d), 0, 0, 54)
        header += struct.pack("<IiiHHIIiiII", 40, self.w, -self.h, 1, 32, 0, len(d), 0, 0, 0, 0)
        path.write_bytes(header + d)


class StripReader:
    def __init__(self):
        self.hwnd = None
        self.origin = None
        self.client_w = 0
        self.next_lookup = 0

    def _locate(self):
        now = time.time()
        if self.hwnd and user32.IsWindow(self.hwnd) and now < self.next_lookup:
            return True
        self.next_lookup = now + 2
        self.hwnd = user32.FindWindowW(None, WOW_TITLE)
        if not self.hwnd or user32.IsIconic(self.hwnd):
            return False
        r = wt.RECT()
        user32.GetClientRect(self.hwnd, ctypes.byref(r))
        p = wt.POINT(0, 0)
        user32.ClientToScreen(self.hwnd, ctypes.byref(p))
        self.origin, self.client_w = (p.x, p.y), r.right
        return r.right > 0

    def read(self):
        """None = sem faixa na tela; ('erro', seq, cap) = faixa ilegível; (seq, bytes) = mensagem."""
        if not self._locate():
            return None
        ox, oy = self.origin
        head = Capture(ox, oy, HEADER_BLOCKS * BLOCK, BLOCK)
        c = BLOCK // 2
        white, black, magenta, green = (head.rgb(i * BLOCK + c, c) for i in range(4))
        if not (min(white) > 190 and max(black) < 65 and magenta[0] > 190 and magenta[1] < 65
                and magenta[2] > 190 and green[1] > 190 and green[0] < 65 and green[2] < 65):
            return None
        lo, hi = black, white

        def nibbles(cap, px, py):
            r, g, b = cap.rgb(px, py)
            return tuple(max(0, min(15, round((v - l) * 15 / max(1, h - l))))
                         for v, l, h in zip((r, g, b), lo, hi))

        def value(cap, i):
            a, b, d = nibbles(cap, i * BLOCK + c, c)
            return a * 256 + b * 16 + d

        seq, per_row = value(head, 4), value(head, 5)
        length = value(head, 6) * 4096 + value(head, 7)
        s1_ref, s2_ref = value(head, 8), value(head, 9)
        if per_row <= HEADER_BLOCKS or per_row * BLOCK > self.client_w or length > 100_000:
            return ("erro", seq, head)
        total_blocks = HEADER_BLOCKS + (length * 2 + 2) // 3
        rows = -(-total_blocks // per_row)
        cap = Capture(ox, oy, per_row * BLOCK, rows * BLOCK)
        nib = []
        for i in range(HEADER_BLOCKS, total_blocks):
            row, col = divmod(i, per_row)
            nib.extend(nibbles(cap, col * BLOCK + c, row * BLOCK + c))
        data = bytes(nib[k] * 16 + nib[k + 1] for k in range(0, length * 2, 2))
        s1 = s2 = 0
        for byte in data:
            s1 = (s1 + byte) % 4095
            s2 = (s2 + s1) % 4095
        if (s1, s2) != (s1_ref, s2_ref):
            return ("erro", seq, cap)
        return (seq, data)


# ---------------------------------------------------------------- claude
def load_session():
    try:
        return SESSION_FILE.read_text(encoding="utf-8").strip() or None
    except FileNotFoundError:
        return None


def save_session(sid):
    if sid:
        SESSION_FILE.write_text(sid, encoding="utf-8")
    elif SESSION_FILE.exists():
        SESSION_FILE.unlink()


def run_claude(prompt, session_id):
    import json
    exe = shutil.which("claude")
    if not exe:
        raise RuntimeError("comando 'claude' não encontrado no PATH")
    cmd = [exe, "-p", "--output-format", "json",
           "--append-system-prompt-file", str(SYSTEM_PROMPT_FILE),
           "--permission-mode", "acceptEdits",
           "--allowedTools", *ALLOWED_TOOLS, "--"]
    if MODEL:
        cmd[2:2] = ["--model", MODEL]
    if session_id:
        cmd[2:2] = ["--resume", session_id]
    proc = subprocess.run(cmd, input=prompt, capture_output=True, text=True, encoding="utf-8",
                          errors="replace", cwd=ROOT, timeout=TIMEOUT_S,
                          creationflags=subprocess.CREATE_NO_WINDOW)
    out = proc.stdout.strip()
    try:
        data = json.loads(out)
    except json.JSONDecodeError:
        raise RuntimeError(f"saída inesperada (código {proc.returncode}): {(proc.stderr or out)[:400]}")
    if data.get("is_error"):
        raise RuntimeError(str(data.get("result") or data)[:400])
    return data.get("result", ""), data.get("session_id")


def ask(question, context):
    prompt = f"[Mensagem do jogador dentro do WoW]\n{question}\n\n[Contexto do jogo no momento da pergunta]\n{context}"
    session_id = load_session()
    try:
        result, sid = run_claude(prompt, session_id)
    except RuntimeError as e:
        if not session_id:
            raise
        log(f"falha ao retomar sessão ({e}); começando uma nova")
        result, sid = run_claude(prompt, None)
    save_session(sid)
    return result


# ---------------------------------------------------------------- janelinha por cima do jogo
OVERLAY_WIDTH = 460
OVERLAY_POS_FILE = HERE / "overlay_pos.json"
LAST_ANSWER_FILE = HERE / "last_answer.json"
BG, FG, ACCENT, DIM, YOU = "#14141a", "#f0f0f0", "#d97757", "#8a8a8a", "#66c0ff"


class Overlay:
    def __init__(self):
        import tkinter as tk
        import tkinter.font as tkfont
        self.queue = queue.Queue()
        root = self.root = tk.Tk()
        root.title("Claude")
        root.overrideredirect(True)
        root.attributes("-topmost", True)
        root.attributes("-alpha", 0.93)
        root.configure(bg=ACCENT)
        inner = tk.Frame(root, bg=BG)
        inner.pack(fill="both", expand=True, padx=2, pady=2)
        top = tk.Frame(inner, bg=BG)
        top.pack(fill="x", padx=(10, 4), pady=(6, 0))
        self.title = tk.Label(top, text="Claude", fg=ACCENT, bg=BG, font=("Segoe UI", 10, "bold"), anchor="w")
        self.title.pack(side="left", fill="x", expand=True)
        # botão X: a janela só fecha quando a pessoa clica (sem sumir sozinha)
        self.close_btn = tk.Label(top, text=" ✕ ", fg=DIM, bg=BG, font=("Segoe UI", 11, "bold"), cursor="hand2")
        self.close_btn.pack(side="right")
        self.close_btn.bind("<ButtonRelease-1>", lambda e: (self.hide(), "break")[1])
        self.close_btn.bind("<ButtonPress-1>", lambda e: "break")
        self.close_btn.bind("<Enter>", lambda e: self.close_btn.config(fg=ACCENT))
        self.close_btn.bind("<Leave>", lambda e: self.close_btn.config(fg=DIM))
        self.text = tk.Text(inner, wrap="word", bg=BG, fg=FG, font=("Segoe UI", 11), bd=0,
                            highlightthickness=0, padx=10, pady=4, width=1, height=1, cursor="arrow")
        self.text.tag_configure("you", foreground=YOU, font=("Segoe UI", 10, "italic"))
        self.text.pack(fill="both", expand=True)
        self.hint = tk.Label(inner, text="arraste pra mover  ·  ✕ ou botão direito fecha", fg=DIM, bg=BG,
                             font=("Segoe UI", 8), anchor="e")
        self.hint.pack(fill="x", padx=10, pady=(0, 4))
        self.linespace = tkfont.Font(root=root, font=("Segoe UI", 11)).metrics("linespace")
        for w in (root, inner, top, self.title, self.text, self.hint):
            w.bind("<ButtonPress-1>", self._drag_start)
            w.bind("<B1-Motion>", self._drag_move)
            w.bind("<ButtonRelease-1>", self._drag_end)
            w.bind("<Button-3>", lambda e: self.hide())
        self.after_id = None
        self.autohide = False
        self.pos = self._load_pos()
        root.geometry(f"{OVERLAY_WIDTH}x80+{self.pos[0]}+{self.pos[1]}")
        root.update()
        self.hwnd = user32.GetAncestor(root.winfo_id(), 2) or root.winfo_id()  # GA_ROOT
        # WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW: não rouba o foco do jogo nem aparece na barra de tarefas
        ex = user32.GetWindowLongW(self.hwnd, -20)
        user32.SetWindowLongW(self.hwnd, -20, ex | 0x08000000 | 0x00000080)
        self.hide()
        root.after(100, self._pump)
        root.after(300, self._restore_last)

    def _restore_last(self):
        """Depois de reiniciar (ex.: bridge.py mudou), mostra de novo a última resposta recente."""
        import json
        try:
            d = json.loads(LAST_ANSWER_FILE.read_text(encoding="utf-8"))
            if time.time() - float(d.get("t", 0)) < 600 and d.get("body"):
                self.display("Claude", d.get("question", ""), d["body"], autohide=False, save=False)
        except Exception:  # noqa: BLE001
            pass

    def _load_pos(self):
        import json
        try:
            x, y = json.loads(OVERLAY_POS_FILE.read_text(encoding="utf-8"))
            return int(x), int(y)
        except Exception:  # noqa: BLE001
            return self.root.winfo_screenwidth() - OVERLAY_WIDTH - 40, 140

    def _drag_start(self, e):
        self._dx, self._dy = e.x_root - self.root.winfo_x(), e.y_root - self.root.winfo_y()
        return "break"

    def _drag_move(self, e):
        self.root.geometry(f"+{e.x_root - self._dx}+{e.y_root - self._dy}")
        return "break"

    def _drag_end(self, e):
        import json
        self.pos = (self.root.winfo_x(), self.root.winfo_y())
        try:
            OVERLAY_POS_FILE.write_text(json.dumps(self.pos), encoding="utf-8")
        except OSError:
            pass
        return "break"

    def hide(self):
        self._cancel_timer()
        user32.ShowWindow(self.hwnd, 0)  # SW_HIDE

    def _show(self):
        # HWND_TOPMOST, SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE|SWP_SHOWWINDOW
        user32.SetWindowPos(self.hwnd, wt.HWND(-1), 0, 0, 0, 0, 0x0002 | 0x0001 | 0x0010 | 0x0040)

    def _cancel_timer(self):
        if self.after_id:
            self.root.after_cancel(self.after_id)
            self.after_id = None

    def _arm_timer(self, seconds):
        self._cancel_timer()
        self.after_id = self.root.after(int(seconds * 1000), self.hide)

    def display(self, title, question, body, autohide=False, save=True):
        autohide = False  # a pessoa pediu: só fecha clicando (✕ ou botão direito)
        if save and body:
            import json
            try:
                LAST_ANSWER_FILE.write_text(json.dumps({"t": time.time(), "question": question, "body": body},
                                                       ensure_ascii=False), encoding="utf-8")
            except OSError:
                pass
        self.title.config(text=title)
        self.text.config(state="normal")
        self.text.delete("1.0", "end")
        if question:
            self.text.insert("end", "Você: " + question + ("\n\n" if body else ""), "you")
        self.text.insert("end", body)
        self.text.config(state="disabled")
        self.text.yview_moveto(0)
        self._show()
        self.root.update_idletasks()
        lines = self.text.count("1.0", "end", "displaylines")
        lines = (lines[0] if isinstance(lines, tuple) else lines) or 1
        max_h = int(self.root.winfo_screenheight() * 0.6)
        h = min(max_h, lines * self.linespace + 60)
        self.root.geometry(f"{OVERLAY_WIDTH}x{h}+{self.pos[0]}+{self.pos[1]}")
        self.autohide = autohide
        if autohide:
            self._arm_timer(min(180, 25 + len(body) * 0.06))
        else:
            self._cancel_timer()

    def _pump(self):
        try:
            while True:
                kind, question, body = self.queue.get_nowait()
                if kind == "thinking":
                    self.display("Claude está pensando...", question, "", autohide=False)
                else:
                    self.display("Claude", question, body, autohide=True)
        except queue.Empty:
            pass
        self.root.after(100, self._pump)

    def post(self, kind, question, body=""):
        self.queue.put((kind, question, body))

    def run(self):
        self.root.mainloop()


# ---------------------------------------------------------------- loops
def parse(data):
    text = data.decode("utf-8", "replace")
    kind, _, rest = text.partition("\n")
    question, _, context = rest.partition("\n\n[Contexto]\n")
    return kind.strip(), question.strip(), context


def claude_worker(jobs, overlay):
    while True:
        kind, question, context = jobs.get()
        if kind == "reset":
            save_session(None)
            log("nova conversa")
            overlay.post("answer", None, "Beleza, conversa nova começando do zero.")
            continue
        if kind == "erro":
            log(f"ERRO NO ADDON: {question}\n{context}")
            overlay.post("answer", None, "Erro no addon (registrado no bridge.log):\n" + question)
            continue
        log(f"pergunta: {question}")
        overlay.post("thinking", question)
        started = time.time()
        BUSY.set()
        try:
            answer = ask(question, context)
        except Exception as e:  # noqa: BLE001 — qualquer erro aparece na janelinha
            log(f"ERRO: {e}")
            answer = f"[erro na ponte] {e}"
        finally:
            BUSY.clear()
        log(f"resposta ({time.time() - started:.0f}s): {answer[:200]}")
        overlay.post("answer", question, answer)
        winsound.PlaySound("SystemAsterisk", winsound.SND_ALIAS | winsound.SND_ASYNC)


def screen_watcher(jobs, overlay):
    reader = StripReader()
    last_seq = None
    failing = None          # seq que está falhando na leitura
    while True:
        time.sleep(SCAN_S)
        try:
            res = reader.read()
        except Exception as e:  # noqa: BLE001
            log(f"erro lendo a tela: {e}")
            time.sleep(1)
            continue
        if res is None:
            if failing is not None and failing != last_seq:
                log(f"não consegui ler a mensagem #{failing}")
                overlay.post("answer", None, "Não consegui ler sua mensagem na tela. Manda de novo? "
                             "(se repetir, roda o bridge com --debug e me mostra)")
            failing = None
            continue
        if res[0] == "erro":
            _, seq, cap = res
            if seq != last_seq and failing != seq:
                failing = seq
                if DEBUG:
                    cap.save_bmp(DEBUG_BMP)
                    log(f"leitura falhou (#{seq}), captura salva em {DEBUG_BMP}")
            continue
        seq, data = res
        if seq == last_seq:
            continue
        last_seq, failing = seq, None
        winsound.MessageBeep(winsound.MB_OK)
        jobs.put(parse(data))


BUSY = threading.Event()     # Claude respondendo: não reiniciar no meio
EXIT_RESTART, EXIT_DUPLICATE = 3, 4  # códigos lidos pelo iniciar_bridge.bat


def self_watcher():
    """Quando bridge.py muda no disco, sai com código 3 e o .bat abre de novo (com o código novo)."""
    me = Path(__file__).resolve()
    mtime = me.stat().st_mtime
    while True:
        time.sleep(1)
        try:
            changed = me.stat().st_mtime != mtime
        except OSError:
            continue
        if changed and not BUSY.is_set():
            time.sleep(0.5)  # deixa o editor terminar de gravar
            log("bridge.py mudou: reiniciando com o código novo")
            os._exit(EXIT_RESTART)


def single_instance():
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.CreateMutexW.argtypes = [ctypes.c_void_p, wt.BOOL, wt.LPCWSTR]
    kernel32.CreateMutexW.restype = wt.HANDLE
    handle = kernel32.CreateMutexW(None, False, "Local\\ClaudeChatBridge")
    if ctypes.get_last_error() == 183:  # ERROR_ALREADY_EXISTS
        print("Já tem um bridge rodando; saindo.", flush=True)
        sys.exit(EXIT_DUPLICATE)
    return handle


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    _mutex = single_instance()  # noqa: F841 — precisa ficar vivo
    threading.Thread(target=self_watcher, daemon=True).start()
    log(f"ClaudeChat bridge lendo a tela do WoW (projeto: {ROOT})")
    log("No jogo: /cl <pergunta> e Enter. A resposta aparece na janelinha por cima do jogo.")
    overlay = Overlay()
    jobs = queue.Queue()
    threading.Thread(target=claude_worker, args=(jobs, overlay), daemon=True).start()
    threading.Thread(target=screen_watcher, args=(jobs, overlay), daemon=True).start()
    overlay.run()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
