#!/usr/bin/env python3
"""Petit serveur de test pour recevoir les trajets de l'app Conduite.

Lancement :  python serveur_test.py            (port 8080)
             python serveur_test.py 9000 maclé (port 9000 + clé d'accès X-Api-Key)

Dans l'app : Bilan > Réglages > Serveur local > http://<IP de ce PC>:8080
Chaque trajet reçu est enregistré dans le dossier ./trips/<id>.json
"""
import json
import socket
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# La console Windows (cp1252) ne sait pas afficher tous les caractères : on force l'UTF-8.
for flux in (sys.stdout, sys.stderr):
    if hasattr(flux, "reconfigure"):
        flux.reconfigure(encoding="utf-8", errors="replace")

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
API_KEY = sys.argv[2] if len(sys.argv) > 2 else ""
DOSSIER = Path(__file__).parent / "trips"
DOSSIER.mkdir(exist_ok=True)


def ip_locale() -> str:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


class Handler(BaseHTTPRequestHandler):
    def _json(self, code: int, payload: dict) -> None:
        corps = json.dumps(payload, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(corps)))
        self.end_headers()
        self.wfile.write(corps)

    def _autorise(self) -> bool:
        return not API_KEY or self.headers.get("X-Api-Key") == API_KEY

    def do_GET(self):
        if self.path == "/health":
            return self._json(200, {"status": "ok"})
        if not self._autorise():
            return self._json(401, {"error": "clé invalide"})
        if self.path == "/api/trips":
            trajets = []
            for f in sorted(DOSSIER.glob("*.json")):
                t = json.loads(f.read_text(encoding="utf-8"))
                trajets.append({k: t.get(k) for k in
                                ("id", "name", "startDate", "distance", "safetyScore", "isDriver")})
            return self._json(200, {"count": len(trajets), "trips": trajets})
        self._json(404, {"error": "introuvable"})

    def do_POST(self):
        if self.path != "/api/trips":
            return self._json(404, {"error": "introuvable"})
        if not self._autorise():
            return self._json(401, {"error": "clé invalide"})
        taille = int(self.headers.get("Content-Length", 0))
        try:
            trajet = json.loads(self.rfile.read(taille))
            identifiant = str(trajet["id"])
        except (ValueError, KeyError):
            return self._json(400, {"error": "JSON invalide"})
        (DOSSIER / f"{identifiant}.json").write_text(
            json.dumps(trajet, ensure_ascii=False, indent=1), encoding="utf-8")
        print(f"✓ trajet reçu : {trajet.get('name') or identifiant} "
              f"({len(trajet.get('points', []))} points, "
              f"{len(trajet.get('events', []))} événements, "
              f"conducteur={trajet.get('isDriver')})")
        self._json(200, {"status": "enregistré", "id": identifiant})


if __name__ == "__main__":
    print(f"Serveur Conduite prêt : http://{ip_locale()}:{PORT}")
    print("(le téléphone et ce PC doivent être sur le même Wi-Fi ; autorisez Python dans le pare-feu)")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
