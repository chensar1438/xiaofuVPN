import http.server
import threading
import json
import pathlib
import secrets
import socket
import subprocess
import tempfile
import time
import urllib.request

root = pathlib.Path(__file__).resolve().parent
with tempfile.TemporaryDirectory() as directory:
    test = pathlib.Path(directory)
    subprocess.run(["swiftc", "-parse-as-library", str(root / "Nodes.swift"), str(root / "WireGuard.swift"),
                    str(root / "SubscriptionStore.swift"), str(root / "TrafficMonitor.swift"),
                    str(root / "UpdateChecker.swift"), str(root / "LatencyProbe.swift"),
                    str(root / "IntegrationCheck.swift"), "-o", str(test / "check")], check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        inbound = sock.getsockname()[1]
    class TestPage(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            time.sleep(0.03)
            self.send_response(204)
            self.end_headers()
        do_HEAD = do_GET
    page = http.server.HTTPServer(("127.0.0.1", 0), TestPage)
    threading.Thread(target=page.serve_forever, daemon=True).start()
    secret = secrets.token_hex(32)
    config = {
        "external-controller": f"127.0.0.1:{port}", "secret": secret,
        "mode": "rule", "allow-lan": False,
        "tun": {"enable": False, "stack": "mixed", "auto-route": True,
                "auto-detect-interface": True, "dns-hijack": ["any:53", "tcp://any:53"]},
        "dns": {"enable": True, "enhanced-mode": "fake-ip", "nameserver": ["1.1.1.1"]},
        "proxies": [
            {"name": f"line{i}", "type": "trojan", "server": "127.0.0.1",
             "port": 1, "password": "synthetic"} for i in range(2)
        ],
        "proxy-groups": [{"name": "selected", "type": "select", "proxies": ["line0", "line1"]}],
        "listeners": [{"name": "test-in", "type": "vless", "allow-insecure": True, "listen": "127.0.0.1", "port": inbound,
                       "users": [{"username":"test","uuid":"12345678-1234-4234-8234-123456789abc"}]}],
        "rules": ["IP-CIDR,127.0.0.1/32,DIRECT,no-resolve", "MATCH,REJECT"]
    }
    core = subprocess.Popen([str(root / "build/mihomo"), "-d", directory, "-f", "/dev/stdin"],
                            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        core.stdin.write(json.dumps(config).encode())
        core.stdin.close()
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        request = urllib.request.Request(f"http://127.0.0.1:{port}/version",
                                         headers={"Authorization": f"Bearer {secret}"})
        for _ in range(50):
            try:
                with opener.open(request, timeout=1):
                    break
            except OSError:
                if core.poll() is not None:
                    raise RuntimeError("Local core exited")
                time.sleep(0.1)
        else:
            raise RuntimeError("Local controller did not start")
        subprocess.run([str(test / "check"), str(port), secret, str(test / "synthetic.json"),
                        str(root / "build/mihomo"), str(inbound), str(page.server_port)], check=True, timeout=35)
        def read_controller(path):
            req = urllib.request.Request(f"http://127.0.0.1:{port}/{path}", headers=request.headers)
            with opener.open(req, timeout=2) as response:
                return json.load(response)
        tun = read_controller("configs")["tun"]
        assert not tun["enable"] and tun["auto-route"] and tun["dns-hijack"] == config["tun"]["dns-hijack"]
        assert read_controller("proxies/selected")["now"] == "line1"
        subprocess.run([str(root / "build/mihomo"), "-d", directory, "-f", str(test / "synthetic.json"), "-t"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        geoip = root / "build/geoip.dat"
        geosite = root / "build/geosite.dat"
        if geoip.is_file() and geosite.is_file():
            import shutil
            shutil.copy2(geoip, test / "geoip.dat")
            shutil.copy2(geosite, test / "geosite.dat")
            geo_cfg = {
                "mode": "rule", "allow-lan": False,
                "geodata-mode": True, "geodata-loader": "memconservative", "geo-auto-update": False,
                "proxies": [{"name": "line0", "type": "trojan", "server": "127.0.0.1", "port": 1, "password": "synthetic"}],
                "proxy-groups": [
                    {"name": "selected", "type": "select", "proxies": ["line0"]},
                    {"name": "GLOBAL", "type": "select", "proxies": ["selected", "line0"]}
                ],
                "rules": ["IP-CIDR,127.0.0.0/8,DIRECT,no-resolve", "DOMAIN-SUFFIX,cn,DIRECT",
                          "GEOSITE,cn,DIRECT", "GEOIP,CN,DIRECT,no-resolve", "MATCH,selected"]
            }
            (test / "geo.json").write_text(json.dumps(geo_cfg))
            subprocess.run([str(root / "build/mihomo"), "-d", directory, "-f", str(test / "geo.json"), "-t"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
            print("China GeoIP/GeoSite rules core validation passed")
        print("Synthetic Reality and WireGuard core configuration validation passed")
    finally:
        page.shutdown()
        page.server_close()
        core.terminate()
        try:
            core.wait(timeout=5)
        except subprocess.TimeoutExpired:
            core.kill()
            core.wait()
