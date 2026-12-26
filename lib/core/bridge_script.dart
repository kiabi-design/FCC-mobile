/// Runs in Termux next to Claude Code; the app copies it there as a command.
const bridgeScript = r'''
import base64, json, os, queue, re, shutil, signal, subprocess, sys, tempfile, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ.get("ANTHROPIC_AUTH_TOKEN", "")
CLAUDE = os.environ.get("CLAUDE_BIN") or shutil.which("claude")
PORT = int(os.environ.get("FCC_BRIDGE_PORT", "8083"))
BUSY = threading.Lock()


def command(mode, session, model):
    args = [CLAUDE, "-p", "--output-format", "stream-json", "--verbose",
            "--include-partial-messages"]
    if mode == "full":
        args += ["--permission-mode", "acceptEdits",
                 "--allowedTools", "Bash,Read,Edit,Write,Glob,Grep"]
    else:
        args += ["--permission-mode", "dontAsk", "--strict-mcp-config",
                 "--settings", '{"disableAllHooks":true}',
                 "--disallowedTools", "Bash,Edit,Write,NotebookEdit"]
    if re.fullmatch(r"[0-9a-fA-F-]{8,64}", session or ""):
        args += ["--resume", session]
    if re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_./:@+-]{0,200}", model or ""):
        args += ["--model", model]
    return args


def save_files(files):
    folder = os.path.join(os.getcwd(), "uploads")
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
        if self.path != "/chat":
            return self.send_error(404)
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        if not BUSY.acquire(blocking=False):
            return self.send_error(409)
        try:
            self.run(body)
        finally:
            BUSY.release()

    def run(self, body):
        self.send_response(200)
        self.send_header("content-type", "application/x-ndjson")
        self.end_headers()
        prompt = body["prompt"]
        if body.get("files"):
            paths = save_files(body["files"])
            prompt += "\n\nПрикреплённые файлы (открой инструментом Read):\n"
            prompt += "\n".join(paths)
            self.send({"type": "files", "count": len(paths)})
        errors = tempfile.TemporaryFile()
        process = subprocess.Popen(
            command(body.get("mode"), body.get("session"), body.get("model")),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errors,
            start_new_session=True)
        lines = queue.Queue()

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
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
            errors.close()


if not TOKEN:
    sys.exit("Нет ANTHROPIC_AUTH_TOKEN: выполните шаг настройки из приложения")
if not CLAUDE:
    sys.exit("Команда claude не найдена")
print("Мост работает. Папка проекта:", os.getcwd(), flush=True)
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
''';
