/// Runs in Termux next to Claude Code; the app copies it there as a command.
const bridgeScript = r'''
import base64, json, os, queue, re, shlex, shutil, signal, subprocess, sys, tempfile, threading
import urllib.request, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ.get("ANTHROPIC_AUTH_TOKEN", "")
CLAUDE = os.environ.get("CLAUDE_BIN") or shutil.which("claude")
PORT = int(os.environ.get("FCC_BRIDGE_PORT", "8083"))
BUSY = threading.Lock()
BASE = os.getcwd()
# Other devices can connect only after: touch ~/fcc-bridge.lan
HOST = ("0.0.0.0" if os.path.exists(os.path.expanduser("~/fcc-bridge.lan"))
        else "127.0.0.1")
ASKS = {}  # id -> [event, allowed]
CURRENT = None  # output queue of the reply being streamed


def hook():
    """Run by Claude Code before a tool: asks the app and waits."""
    allow = False
    try:
        request = urllib.request.Request(
            "http://127.0.0.1:%d/ask" % PORT, sys.stdin.buffer.read(),
            {"authorization": "Bearer " + TOKEN})
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        with opener.open(request, timeout=570) as answer:
            allow = json.load(answer)["allow"] is True
    except Exception:
        pass  # No answer means no.
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "allow" if allow else "deny",
        "permissionDecisionReason": "Ответ пользователя в приложении"}}))


def asking():
    """Settings that send every changing tool call to hook()."""
    run = "%s %s --hook" % (shlex.quote(sys.executable),
                            shlex.quote(os.path.abspath(__file__)))
    return json.dumps({"hooks": {"PreToolUse": [{
        "matcher": "Bash|Edit|Write|NotebookEdit|WebFetch",
        "hooks": [{"type": "command", "command": run, "timeout": 600}]}]}})


def projects():
    return sorted(n for n in os.listdir(BASE)
                  if os.path.isdir(os.path.join(BASE, n))
                  and not n.startswith(".") and n != "uploads")


def about(device, address):
    """Tells Claude which device the user holds, so it controls that one."""
    control = ("Управление через curl с заголовком Authorization: Bearer "
               "$ANTHROPIC_AUTH_TOKEN, сначала GET /help. ")
    if device != "tv":
        return ("Пользователь пишет с телефона, на котором ты запущен. "
                + control + "Телефон: http://127.0.0.1:8084.")
    if address == "127.0.0.1":
        return ("Пользователь пишет с телевизора, на котором ты запущен. "
                + control + "Телевизор: http://127.0.0.1:8084.")
    return ("Пользователь пишет с телевизора. «Экран», «это устройство», "
            "«телевизор» означают телевизор. " + control
            + "Телевизор: http://%s:8084. " % address
            + "Телефон, на котором ты запущен: http://127.0.0.1:8084, "
            "управляй им, только если пользователь прямо просит про телефон.")


def command(mode, session, model):
    args = [CLAUDE, "-p", "--output-format", "stream-json", "--verbose",
            "--include-partial-messages"]
    if mode == "full":
        args += ["--permission-mode", "acceptEdits",
                 "--allowedTools", "Bash,Read,Edit,Write,Glob,Grep"]
    elif mode == "ask":
        # Whatever the hook does not allow, dontAsk refuses.
        args += ["--permission-mode", "dontAsk", "--strict-mcp-config",
                 "--settings", asking()]
    else:
        args += ["--permission-mode", "dontAsk", "--strict-mcp-config",
                 "--settings", '{"disableAllHooks":true}',
                 "--disallowedTools", "Bash,Edit,Write,NotebookEdit"]
    if re.fullmatch(r"[0-9a-fA-F-]{8,64}", session or ""):
        args += ["--resume", session]
    if re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_./:@+-]{0,200}", model or ""):
        args += ["--model", model]
    return args


def save_files(files, cwd):
    folder = os.path.join(cwd, "uploads")
    paths = []
    for item in files:
        os.makedirs(folder, exist_ok=True)
        name = re.sub(r"[^\w.-]", "_", os.path.basename(item["name"]))[-80:]
        handle, path = tempfile.mkstemp(dir=folder, suffix="-" + name)
        with os.fdopen(handle, "wb") as out:
            out.write(base64.b64decode(item["data"]))
        paths.append(path)
    return paths


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, obj):
        self.wfile.write((json.dumps(obj) + "\n").encode())
        self.wfile.flush()

    def do_POST(self):
        if self.headers.get("authorization") != "Bearer " + TOKEN:
            return self.send_error(401)
        if self.path not in ("/chat", "/ask", "/allow", "/projects"):
            return self.send_error(404)
        size = int(self.headers.get("content-length") or 0)
        body = json.loads(self.rfile.read(size) or b"{}")
        if self.path == "/projects":
            return self.reply({"projects": projects()})
        if self.path == "/ask":
            if self.client_address[0] != "127.0.0.1":
                return self.send_error(403)
            return self.ask(body)
        if self.path == "/allow":
            waiting = ASKS.get(body.get("id"))
            if waiting:
                waiting[1] = body.get("allow") is True
                waiting[0].set()
            return self.reply({"ok": bool(waiting)})
        if not BUSY.acquire(blocking=False):
            return self.send_error(409)
        try:
            self.run(body)
        finally:
            BUSY.release()

    def reply(self, obj):
        data = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def ask(self, call):
        out = CURRENT
        if out is None:
            return self.reply({"allow": False})
        key = uuid.uuid4().hex
        waiting = ASKS[key] = [threading.Event(), False]
        out.put((json.dumps({
            "type": "permission", "id": key, "tool": call.get("tool_name"),
            "input": call.get("tool_input")}) + "\n").encode())
        waiting[0].wait(540)
        del ASKS[key]
        self.reply({"allow": waiting[1]})

    def run(self, body):
        global CURRENT
        cwd = BASE
        if body.get("project") in projects():
            cwd = os.path.join(BASE, body["project"])
        self.send_response(200)
        self.send_header("content-type", "application/x-ndjson")
        self.end_headers()
        prompt = body["prompt"]
        if body.get("files"):
            paths = save_files(body["files"], cwd)
            prompt += "\n\nПрикреплённые файлы (открой инструментом Read):\n"
            prompt += "\n".join(paths)
            self.send({"type": "files", "count": len(paths)})
        errors = tempfile.TemporaryFile()
        process = subprocess.Popen(
            command(body.get("mode"), body.get("session"), body.get("model"))
            + ["--append-system-prompt",
               about(body.get("device"), self.client_address[0])],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errors,
            start_new_session=True, cwd=cwd)
        lines = CURRENT = queue.Queue()

        def read():
            for line in process.stdout:
                lines.put(line)
            lines.put(None)

        threading.Thread(target=read, daemon=True).start()
        try:
            process.stdin.write(prompt.encode())
            process.stdin.close()
            while True:
                try:
                    line = lines.get(timeout=2)
                except queue.Empty:
                    self.send({"type": "ping"})
                    continue
                if line is None:
                    break
                self.wfile.write(line)
                self.wfile.flush()
            if process.wait() != 0:
                errors.seek(0)
                text = errors.read().decode(errors="replace")[-1500:]
                self.send({"type": "bridge_error", "message": text})
        except OSError:
            pass  # The app pressed "stop" or went away.
        finally:
            CURRENT = None
            for waiting in list(ASKS.values()):
                waiting[0].set()
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
            errors.close()


if "--hook" in sys.argv:
    hook()
    sys.exit(0)
if not TOKEN:
    sys.exit("Нет ANTHROPIC_AUTH_TOKEN: выполните шаг настройки из приложения")
if not CLAUDE:
    sys.exit("Команда claude не найдена")
print("Мост работает. Папка проекта:", os.getcwd(), flush=True)
ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
''';
