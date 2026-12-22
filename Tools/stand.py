import base64
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ID = "b831381d-6324-4d53-ad4f-8cda48b30811"
HOST = "http://127.0.0.1:8099"


def text(value):
    return "base64:" + base64.b64encode(value.encode()).decode()


def vmess(name):
    body = {"v": "2", "ps": name, "add": "127.0.0.1", "port": "21004", "id": ID, "aid": 0, "net": "ws", "path": "/live", "tls": ""}
    return "vmess://" + base64.b64encode(json.dumps(body).encode()).decode()


def vless(port, name):
    return f"vless://{ID}@127.0.0.1:{port}?type=xhttp&path=%2Flive&security=none#{name}"


LINES = [
    vless(21001, "🇩🇪 Германия, Франкфурт"),
    "ss://" + base64.b64encode(b"aes-256-gcm:nyrok-test").decode() + "@127.0.0.1:21002#🇳🇱 Нидерланды, Амстердам",
    "trojan://nyrok-test@127.0.0.1:21003?security=none#🇫🇮 Финляндия, Хельсинки",
    vmess("🇺🇸 США, Нью-Йорк"),
    vless(21999, "🇯🇵 Япония, Токио"),
    "tuic://unsupported@127.0.0.1:1#Tuic",
]
META = {
    "profile-title": text("Проба"),
    "subscription-userinfo": "upload=1073741824; download=40802189312; total=107374182400; expire=1830297600",
    "profile-update-interval": "6",
    "announce": text("Тестовое объявление"),
    "support-url": "https://example.com/help",
    "profile-web-page-url": "https://example.com",
}
BIG = "\n".join(f"vless://{ID}@10.0.{n // 250}.{n % 250 + 1}:443?type=ws&path=%2F&security=tls&sni=a.example.com#🇩🇪 Germany {n}" for n in range(3000))
JSON = json.dumps([{"remarks": "🇸🇪 Швеция", "outbounds": [{"tag": "proxy", "protocol": "trojan", "settings": {"servers": [{"address": "127.0.0.1", "port": 21003, "password": "nyrok-test"}]}}]}])
INLINE = "\n".join([f"#{name}: {value}" for name, value in META.items()] + LINES).replace(text("Проба"), "Внутри")
PAGES = {
    "/sub": (200, META, base64.b64encode("\n".join(LINES).encode()).decode()),
    "/inline": (200, {}, INLINE),
    "/json": (200, {"profile-title": "Json"}, JSON),
    "/big": (200, {"profile-title": "Big"}, BIG),
    "/html": (200, {}, "<html><body>Hello</body></html>"),
    "/limit": (200, {"x-hwid-max-devices-reached": "true"}, LINES[0]),
}


class Stand(BaseHTTPRequestHandler):
    def do_GET(self):
        code, head, body = PAGES.get(self.path, (404, {}, "no"))
        data = body.encode()
        self.send_response(code)
        for name, value in head.items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", 8099), Stand).serve_forever()
