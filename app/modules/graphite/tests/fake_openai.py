"""A pretend OpenAI for tests. It signs real ID tokens and checks every rule from the sign-in docs.
Run: python3 fake_openai.py PORT [HOST]. Change its behaviour with GET /mode?name=value.
HOST is the name the app reaches it by: the Android emulator reaches this Mac as 10.0.2.2."""
import base64, hashlib, http.server, json, subprocess, sys, tempfile, time, urllib.parse as U, uuid

PORT = int(sys.argv[1])
BASE = f"http://{sys.argv[2] if len(sys.argv) > 2 else '127.0.0.1'}:{PORT}"
KEY = tempfile.NamedTemporaryFile(suffix=".pem").name
subprocess.run(["openssl", "genrsa", "-out", KEY, "2048"], check=True, capture_output=True)
N = bytes.fromhex(subprocess.run(["openssl", "rsa", "-in", KEY, "-noout", "-modulus"], check=True, capture_output=True, text=True).stdout.split("=")[1].strip())
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
FULL = "chatgpt.tokens.use.direct email offline_access openid profile resource.invoke"
mode, codes, log = {}, {}, []
live = {"access": None, "refresh": None}


def id_token(client, nonce):
    claims = {"iss": mode.get("iss", BASE), "aud": client, "sub": mode.get("sub", "user-1"), "email": "test@example.com",
              "nonce": mode.get("nonce", nonce), "exp": int(time.time()) + int(mode.get("exp", 3600)), "iat": int(time.time())}
    text = b64(json.dumps({"alg": "RS256", "kid": "k1", "typ": "JWT"}).encode()) + "." + b64(json.dumps(claims).encode())
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY], input=text.encode(), check=True, capture_output=True).stdout
    if mode.get("badsig"): sig = bytes([sig[0] ^ 1]) + sig[1:]
    return text + "." + b64(sig)


def tokens(scope):
    live["access"], live["refresh"] = "at-" + uuid.uuid4().hex, "rt-" + uuid.uuid4().hex
    return {"access_token": live["access"], "refresh_token": live["refresh"], "token_type": "Bearer",
            "expires_in": int(mode.get("expires", 3600)), "scope": scope}


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def out(self, status, body, kind="application/json", extra={}):
        d = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        for k, v in {"Content-Type": kind, "Content-Length": str(len(d)), **extra}.items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(d)

    def do_GET(self):
        u = U.urlparse(self.path); q = dict(U.parse_qsl(u.query)); log.append(u.path)
        if u.path == "/mode":
            mode.clear(); mode.update(q); log.clear(); return self.out(200, {})
        if u.path == "/log": return self.out(200, log)
        # A speech model's file, for the downloads.
        if u.path.startswith("/speech/"): return self.out(200, (b"damaged" if u.path.endswith(mode.get("damage") or "/") else b"") + u.path.encode() * 5000)
        if u.path == "/jwks": return self.out(200, {"keys": [{"kty": "RSA", "kid": "k1", "alg": "RS256", "n": b64(N), "e": "AQAB"}]})
        if u.path == "/v1/models":
            if self.headers["Authorization"] != f"Bearer {live['access']}": return self.out(401, {"detail": "no"})
            return self.out(200, {"models": [{"slug": "hidden", "visibility": "hide"}, {"slug": "gpt-test", "visibility": "list", "display_name": "Test"}]})
        if u.path == "/auth/authorize":
            new = q.get("client_id") == "dynamic_agent_client"
            need = ["client_id", "ext_agent_host_id", "redirect_uri", "state", "nonce", "code_challenge"] + (["agent_name_hint"] if new else [])
            ok = all(q.get(k) for k in need) and q["response_type"] == "code" and q["resource"] == f"{BASE}/v1" and q["code_challenge_method"] == "S256" \
                and set(q["scope"].split()) == set(FULL.split()) and q["redirect_uri"].startswith("http://127.0.0.1:") and q["redirect_uri"].endswith("/auth/callback") \
                and q["ext_agent_host_id"].startswith("urn:uuid:") and (new or ("agent_name_hint" not in q and q["client_id"] == "oaiapp_1"))
            if not ok: return self.out(400, {"error": "bad request", "got": q})
            # An ID belongs to one account. Anyone else gets an error page.
            if mode.get("other") and not new: return self.out(400, {"error": "3p_login_workspace_scope_denied"})
            if mode.get("prompt") and q.get("prompt") != mode["prompt"]: return self.out(400, {"error": "no prompt"})
            back = {"state": mode.get("state", q["state"])}
            if mode.get("deny"): back["error"] = "access_denied"
            else:
                code = "c d+" + uuid.uuid4().hex; codes[code] = q
                back.update(code=code, scope=FULL)
                if new: back["client_id"] = "oaiapp_1"
            return self.out(302, b"", extra={"Location": q["redirect_uri"] + "?" + U.urlencode(back)})
        self.out(404, {})

    def do_POST(self):
        raw = self.rfile.read(int(self.headers["Content-Length"])); log.append(self.path)
        if self.path == "/auth/oauth/token":
            f = dict(U.parse_qsl(raw.decode()))
            if f["grant_type"] == "refresh_token":
                time.sleep(.2)
                if mode.get("refresh") == "down": return self.out(503, {"detail": "later"})
                if mode.get("refresh") == "over" or f["refresh_token"] != live["refresh"] or f["client_id"] != "oaiapp_1":
                    return self.out(400, {"error": "invalid_grant"})
                return self.out(200, tokens(FULL))
            q = codes.pop(f.get("code"), None)
            if mode.get("swap") == "no" or (mode.get("swap") == "first" and q and q["client_id"] == "dynamic_agent_client") or not q or f["client_id"] != "oaiapp_1" or f["redirect_uri"] != q["redirect_uri"] or f["resource"] != f"{BASE}/v1" \
                    or b64(hashlib.sha256(f["code_verifier"].encode()).digest()) != q["code_challenge"]:
                return self.out(400, {"error": "invalid_grant"})
            return self.out(200, {**tokens("openid email profile offline_access" if mode.get("noplan") else FULL), "id_token": id_token("oaiapp_1", q["nonce"])})
        if self.path == "/auth/oauth/revoke":
            live.update(access=None, refresh=None); return self.out(200, b"")
        if self.path == "/v1/responses":
            b = json.loads(raw)
            if mode.get("expire"): mode.pop("expire"); live["access"] = "gone"
            if self.headers["Authorization"] != f"Bearer {live['access']}": return self.out(401, {"detail": "no"})
            keys = {"model", "instructions", "input", "store", "stream"} | ({"tools", "include"} if "tools" in b else set())
            assert b["store"] is False and b["stream"] is True and b["model"] == "gpt-test" and set(b) == keys, b
            if mode.get("status"): return self.out(int(mode["status"]), {"error": {"code": mode.get("code")}} if mode.get("code") else {"detail": "x"})
            self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Connection", "close"); self.end_headers()
            say = lambda e: (self.wfile.write(f"event: {e['type']}\ndata: {json.dumps(e, ensure_ascii=False)}\n\n".encode()), self.wfile.flush())
            say({"type": "response.created"})
            # The connection is lost before ChatGPT says anything, this many times.
            if int(mode.get("mute", 0)) > 0: mode["mute"] = int(mode["mute"]) - 1; return
            if "tools" in b: return self.tools(b, say)
            last = b['input'][-1]['content']
            if isinstance(last, list):
                last = " ".join(p["text"] for p in last if p["type"] == "input_text") + f" +{sum(p['type'] == 'input_image' for p in last)} image"
            for w in f"You said: {last} ✓ ({len(b['input'])})".split(" "):
                say({"type": "response.output_text.delta", "delta": w + " "}); time.sleep(float(mode.get("slow", 0.01)))
            if mode.get("cut"): return
            if mode.get("failed"): return say({"type": "response.failed", "response": {"error": {"code": mode["failed"]}}})
            say({"type": "response.completed"}); return
        self.out(404, {})

    def tools(self, b, say):
        """Plays a Telegram request: find the person, prepare the message, then answer with what the phone said."""
        assert b["include"] == ["reasoning.encrypted_content"] and "Telegram" in b["instructions"], b
        assert {t["name"] for t in b["tools"]} == {"find_telegram_chat", "prepare_telegram_message"}, b["tools"]
        user = [i for i in b["input"] if i.get("role") == "user"][-1]["content"]
        words = user if isinstance(user, str) else " ".join(p["text"] for p in user if p["type"] == "input_text")
        images = 0 if isinstance(user, str) else sum(p["type"] == "input_image" for p in user)
        outs = [i for i in b["input"] if i.get("type") == "function_call_output"]
        item = lambda i: say({"type": "response.output_item.done", "item": i})
        def call(name, args):
            item({"type": "function_call", "id": "fc_" + uuid.uuid4().hex[:6], "call_id": "call_" + uuid.uuid4().hex[:6], "name": name, "arguments": json.dumps(args), "status": "completed"})
            say({"type": "response.completed"})
        if mode.get("loop"): return call("find_telegram_chat", {"query": "x"})
        if not outs:
            item({"type": "reasoning", "id": "rs_1", "summary": [], "encrypted_content": "secret-notes"})
            say({"type": "response.output_text.delta", "delta": "Looking."})
            return call("find_telegram_chat", {"query": words.split(" to ")[-1].split(" ")[0] if " to " in words else "Sara"})
        # ChatGPT's own notes must come back with the tool results.
        assert any(i.get("type") == "reasoning" and i.get("encrypted_content") == "secret-notes" for i in b["input"]), b["input"]
        found = json.loads(outs[0]["output"])
        if len(outs) == 1 and found.get("chats"):
            return call("prepare_telegram_message", {"chat_id": found["chats"][0]["chat_id"], "text": words.split("saying ")[-1], "attach": images > 0})
        for w in f"Done: {outs[-1]['output']}".split(" "):
            say({"type": "response.output_text.delta", "delta": w + " "})
        say({"type": "response.completed"})


class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, request, address):
        # A test that stops an answer closes the connection early.
        if not isinstance(sys.exc_info()[1], (BrokenPipeError, ConnectionResetError)): super().handle_error(request, address)


Server(("127.0.0.1", PORT), H).serve_forever()
