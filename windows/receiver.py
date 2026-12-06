#!/usr/bin/env python3
"""Récepteur HTTPS local : reçoit les photos/vidéos envoyées par l'app iPhone.
Aucune donnée ne sort de ton réseau local."""
import datetime
import hashlib
import hmac
import http.server
import json
import os
import re
import secrets
import socket
import ssl
import sys
import time
import urllib.parse
from pathlib import Path

BASE = Path(__file__).resolve().parent
CONFIG = BASE / "config.json"
CERT = BASE / "cert.pem"
KEY = BASE / "key.pem"
ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"   # sans caractères ambigus
MAX_FAILS = 5
LOCK_SECONDS = 600

failures = {}  # ip -> (nb_echecs, verrouille_jusqu_a)


def load_config():
    if CONFIG.exists():
        return json.loads(CONFIG.read_text(encoding="utf-8"))
    cfg = {
        "port": 8443,
        "token": "".join(secrets.choice(ALPHABET) for _ in range(10)),
        "save_dir": str(Path.home() / "Pictures" / "iPhone"),
    }
    CONFIG.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    return cfg


def ensure_cert():
    if CERT.exists() and KEY.exists():
        return
    from cryptography import x509
    from cryptography.x509.oid import NameOID
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec

    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "phone-to-pc")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(name).issuer_name(name)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - datetime.timedelta(days=1))
        .not_valid_after(now + datetime.timedelta(days=3650))
        .sign(key, hashes.SHA256())
    )
    KEY.write_bytes(key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption()))
    CERT.write_bytes(cert.public_bytes(serialization.Encoding.PEM))


def fingerprint():
    der = ssl.PEM_cert_to_DER_cert(CERT.read_text())
    return hashlib.sha256(der).hexdigest()


def grouped(s):
    return " ".join(s[i:i + 4] for i in range(0, len(s), 4))


def local_ips():
    ips = []
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))   # aucun paquet n'est envoyé
        ips.append(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for ip in socket.gethostbyname_ex(socket.gethostname())[2]:
            if ip not in ips and not ip.startswith("127."):
                ips.append(ip)
    except OSError:
        pass
    return ips


RESERVED = {"CON", "PRN", "AUX", "NUL", *(f"COM{i}" for i in range(1, 10)),
            *(f"LPT{i}" for i in range(1, 10))}


def sanitize(name):
    name = os.path.basename(name.replace("\\", "/"))
    name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", name).strip(" .")
    if not name or name.split(".")[0].upper() in RESERVED:
        name = "fichier_" + name if name else "fichier"
    return name[:150]


def unique_path(folder, name):
    p = folder / name
    stem, suffix, n = p.stem, p.suffix, 1
    while p.exists():
        p = folder / f"{stem} ({n}){suffix}"
        n += 1
    return p


CFG = load_config()
SAVE_DIR = Path(CFG["save_dir"])


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 120

    def log_message(self, *args):
        pass

    def _reply(self, code, text=""):
        body = text.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _auth(self):
        """Renvoie True si autorisé, sinon répond et renvoie False."""
        ip = self.client_address[0]
        count, until = failures.get(ip, (0, 0))
        if until > time.time():
            self.close_connection = True
            self._reply(429, "locked")
            return False
        given = self.headers.get("X-Token", "")
        if hmac.compare_digest(given.encode(), CFG["token"].encode()):
            failures.pop(ip, None)
            return True
        count += 1
        failures[ip] = (count, time.time() + LOCK_SECONDS if count >= MAX_FAILS else 0)
        print(f"[!] Code d'accès incorrect depuis {ip} ({count}/{MAX_FAILS})")
        self.close_connection = True
        self._reply(401, "unauthorized")
        return False

    def do_GET(self):
        if self.path == "/ping":
            self._reply(200, "ok")
        elif self.path == "/check":
            if self._auth():
                self._reply(200, "ok")
        else:
            self._reply(404)

    def do_POST(self):
        if self.path != "/upload":
            self.close_connection = True
            self._reply(404)
            return
        if not self._auth():
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if length <= 0:
            self.close_connection = True
            self._reply(400, "empty")
            return
        raw = urllib.parse.unquote(self.headers.get("X-Filename", "fichier"))
        SAVE_DIR.mkdir(parents=True, exist_ok=True)
        dest = unique_path(SAVE_DIR, sanitize(raw))
        tmp = dest.with_name(dest.name + ".part")
        remaining = length
        try:
            with open(tmp, "wb") as f:
                while remaining > 0:
                    chunk = self.rfile.read(min(1 << 20, remaining))
                    if not chunk:
                        raise ConnectionError("transfert interrompu")
                    f.write(chunk)
                    remaining -= len(chunk)
            os.replace(tmp, dest)
        except Exception as e:
            try:
                tmp.unlink()
            except OSError:
                pass
            print(f"[x] Échec : {dest.name} ({e})")
            self.close_connection = True
            return
        print(f"[ok] {dest.name}  ({length / 1_048_576:.1f} Mo)")
        self._reply(200, "saved")


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        pass  # ignore les poignées de main TLS ratées / connexions coupées


def main():
    try:
        ensure_cert()
    except ImportError:
        print("Le module 'cryptography' manque. Lance : py -m pip install cryptography")
        sys.exit(1)

    port = int(CFG["port"])
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(CERT, KEY)

    httpd = Server(("0.0.0.0", port), Handler)
    httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True,
                                   do_handshake_on_connect=False)

    ips = local_ips()
    print("=" * 64)
    print("  RÉCEPTEUR iPHONE -> PC  (HTTPS, réseau local uniquement)")
    print("=" * 64)
    print(f"  Adresse IP du PC : {', '.join(ips) if ips else '(introuvable)'}")
    print(f"  Port             : {port}")
    print(f"  Code d'accès     : {CFG['token']}")
    print(f"  Dossier          : {SAVE_DIR}")
    print()
    print("  Empreinte du certificat (à comparer avec l'iPhone) :")
    fp = grouped(fingerprint())
    for i in range(0, len(fp), 40):
        print("    " + fp[i:i + 40].strip())
    print("=" * 64)
    print("  En attente de fichiers... (Ctrl+C pour arrêter)\n")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nArrêt.")


if __name__ == "__main__":
    main()
