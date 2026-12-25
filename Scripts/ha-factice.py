#!/usr/bin/env python3
"""Un Home Assistant FICTIF : le temps réel (V1.7 bis, `BancTempsReelMaisonTests`), et la maison entière du plugin d'exemple
(`BoiteReelleTests`), par HTTP sur le même port.

Il parle le seul bout du protocole WebSocket de Home Assistant que le Dashboard utilise (`auth`, `subscribe_entities`,
`ping`) sur une vraie socket de loopback, dans un PROCESSUS À PART : les réveils et le processeur que mesure le banc sont
ceux du client seul, pas ceux d'un serveur qui tournerait dans le même processus. Bibliothèque standard seulement
(RFC 6455 écrit à la main), aucun jeton réel, aucun autre réseau n'est joint.

Par HTTP, il répond comme le vrai (vérifié dans les sources de Home Assistant, `components/api/__init__.py`) :
    POST /api/template              la maison et ses pièces, en texte ; 401 à un compte non administrateur
    GET  /api/states                les états, sans les pièces
    POST /api/services/<d>/<s>      applique le geste à la maison en mémoire, et le pousse à qui écoute
La maison est celle de `plugin-sdk/exemples/home-assistant/essai`. Le modèle reçu n'est PAS exécuté : la réponse est celle
qu'il a rendue sur ces états. Un mauvais jeton reçoit 401 partout.

    --jeton X       le seul jeton accepté (sans cette option : n'importe lequel)
    --sans-admin    le compte n'est pas administrateur

Parle sur stdin / stdout :
    stdout  PORT <n>                  au démarrage (écoute 127.0.0.1, port choisi par le système)
    stdin   push <entite> <etat> <n>  pousse un changement (état, luminosité n) ; répond  SENT <ns>  (horloge murale,
                                      pris juste AVANT l'écriture sur la socket)
    stdin   burst <pause_ms> <e1> ... pousse un changement par entité, séparés de pause_ms ; répond SENT <ns du premier> <ns du
                                      dernier>
    stdin   stats                     répond  STATS {"recus": {...}, "octets": n} ; une requête HTTP y compte sous sa ligne
                                      (`POST /api/template`), suivie de son statut
    stdin   quit                      s'arrête
"""
import argparse
import base64
import hashlib
import json
import os
import socket
import struct
import sys
import threading
import time

GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

verrou = threading.Lock()
recus = {}
octets_recus = 0
connexion = None        # (socket, id de l'abonnement) de la connexion courante
etat = {}               # entité -> (état, luminosité)
options = argparse.Namespace(jeton=None, sans_admin=False)

ESSAI = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "plugin-sdk", "exemples", "home-assistant", "essai")
maison = {}             # entité -> état complet (la forme de /api/states), lu à la première requête HTTP


def charger_la_maison():
    """Les états de la maison d'essai ; relue une fois, puis tenue en mémoire (les gestes la changent). Sous `verrou`."""
    if not maison:
        with open(os.path.join(ESSAI, "states.json"), encoding="utf-8") as f:
            maison.update((e["entity_id"], e) for e in json.load(f))


def sortie(ligne):
    sys.stdout.write(ligne + "\n")
    sys.stdout.flush()


def envoyer(sock, obj):
    donnees = json.dumps(obj, separators=(",", ":")).encode()
    n = len(donnees)
    if n < 126:
        entete = struct.pack("!BB", 0x81, n)
    elif n < 65536:
        entete = struct.pack("!BBH", 0x81, 126, n)
    else:
        entete = struct.pack("!BBQ", 0x81, 127, n)
    sock.sendall(entete + donnees)


def lire_exactement(sock, n):
    tampon = b""
    while len(tampon) < n:
        morceau = sock.recv(n - len(tampon))
        if not morceau:
            raise ConnectionError("fermée")
        tampon += morceau
    return tampon


def lire_trame(sock):
    global octets_recus
    h = lire_exactement(sock, 2)
    opcode = h[0] & 0x0F
    masque = h[1] & 0x80
    n = h[1] & 0x7F
    if n == 126:
        n = struct.unpack("!H", lire_exactement(sock, 2))[0]
    elif n == 127:
        n = struct.unpack("!Q", lire_exactement(sock, 8))[0]
    cle = lire_exactement(sock, 4) if masque else b""
    charge = lire_exactement(sock, n) if n else b""
    if masque:
        charge = bytes(b ^ cle[i % 4] for i, b in enumerate(charge))
    with verrou:
        octets_recus += n + 2
    return opcode, charge


def lire_requete(sock):
    """La ligne de demande, les en-têtes (noms en minuscules) et ce qui a déjà été lu du corps."""
    requete = b""
    while b"\r\n\r\n" not in requete:
        morceau = sock.recv(4096)
        if not morceau:
            raise ConnectionError("poignée")
        requete += morceau
    tete, _, reste = requete.partition(b"\r\n\r\n")
    lignes = tete.decode("latin-1").split("\r\n")
    entetes = {n.strip().lower(): v.strip() for n, _, v in (l.partition(":") for l in lignes[1:])}
    return lignes[0], entetes, reste


def jeton_accepte(jeton):
    return bool(jeton) and options.jeton in (None, jeton)


def appliquer(domaine, service, corps):
    """L'effet d'un service sur la maison en mémoire ; rend les états changés. Sous `verrou`."""
    entite = corps.get("entity_id")
    e = maison.get(entite)
    # Un service ne touche que sa famille, comme le vrai ; `homeassistant.toggle`, lui, vaut pour toutes.
    if e is None or domaine not in ("homeassistant", entite.split(".")[0]):
        return []
    a, famille = e["attributes"], entite.split(".")[0]
    if service == "toggle":
        paire = ("open", "closed") if famille == "cover" else ("on", "off")
        e["state"] = paire[1] if e["state"] == paire[0] else paire[0]
        if famille == "cover" and "current_position" in a:
            a["current_position"] = 100 if e["state"] == "open" else 0
    elif service == "turn_on" and famille == "light":
        niveau = corps.get("brightness_pct", 100)
        e["state"] = "on" if niveau else "off"
        a["brightness"] = round(niveau * 255 / 100) or None
    elif service == "set_cover_position":
        a["current_position"] = corps["position"]
        e["state"] = "open" if corps["position"] else "closed"
    elif service == "set_temperature":
        a["temperature"] = corps["temperature"]
    elif service == "media_play_pause":
        e["state"] = "paused" if e["state"] == "playing" else "playing"
    elif service in ("lock", "unlock"):
        e["state"] = service + "ed"
    elif service == "turn_on" and famille == "scene":
        e["state"] = time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime())
    else:
        return []
    return [e]


def rendre_le_modele():
    """La réponse du modèle du manifeste (`essai/home.json`), à l'état présent de la maison. Sous `verrou`."""
    with open(os.path.join(ESSAI, "home.json"), encoding="utf-8") as f:
        rendu = json.load(f)
    for ligne in rendu["entities"]:
        e = maison[ligne["entity_id"]]
        ligne["state"] = e["state"]
        ligne["attributes"] = {k: v for k, v in e["attributes"].items()
                               if v is not None and (k in ligne["attributes"] or k == "brightness")}
    return rendu


def repondre_http(sock, demande, entetes, reste):
    methode, chemin = (demande.split(" ") + ["", ""])[:2]
    corps = reste + lire_exactement(sock, max(0, int(entetes.get("content-length", 0)) - len(reste)))
    morceaux = chemin.strip("/").split("/")
    jeton = entetes.get("authorization", "").removeprefix("Bearer ")
    changes = []
    if not jeton_accepte(jeton) or (chemin == "/api/template" and options.sans_admin):
        statut, rendu = "401 Unauthorized", "401: Unauthorized"
    else:
        with verrou:
            charger_la_maison()
            if (methode, chemin) == ("POST", "/api/template"):
                if isinstance(json.loads(corps or b"null"), dict):
                    statut, rendu = "200 OK", json.dumps(rendre_le_modele(), ensure_ascii=False)
                else:
                    statut, rendu = "400 Bad Request", '{"message":"Template data should be a JSON object."}'
            elif (methode, chemin) == ("GET", "/api/states"):
                statut, rendu = "200 OK", json.dumps(list(maison.values()), ensure_ascii=False)
            elif methode == "POST" and len(morceaux) == 4 and morceaux[:2] == ["api", "services"]:
                changes = appliquer(morceaux[2], morceaux[3], json.loads(corps or b"{}"))
                statut, rendu = "200 OK", json.dumps(changes, ensure_ascii=False)
            else:
                statut, rendu = "404 Not Found", "404: Not Found"
    compter("%s %s %s" % (methode, chemin, statut.split(" ")[0]))
    octets = rendu.encode()
    sock.sendall(("HTTP/1.1 %s\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"
                  % (statut, len(octets))).encode() + octets)
    for e in changes:
        diffuser(e["entity_id"], e["state"], e["attributes"])


def poignee(sock, cle):
    cle = cle.encode()
    accept = base64.b64encode(hashlib.sha1(cle + GUID).digest())
    sock.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                 b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")


def compter(nom):
    with verrou:
        recus[nom] = recus.get(nom, 0) + 1


def servir(sock):
    global connexion
    try:
        demande, entetes, reste = lire_requete(sock)
        if "sec-websocket-key" not in entetes:
            repondre_http(sock, demande, entetes, reste)
            return
        poignee(sock, entetes["sec-websocket-key"])
        envoyer(sock, {"type": "auth_required", "ha_version": "2025.1.0"})
        abonnement = None
        while True:
            opcode, charge = lire_trame(sock)
            if opcode == 8:
                return
            if opcode == 9:                      # ping de trame : pong de trame
                compter("trame-ping")
                sock.sendall(struct.pack("!BB", 0x8A, len(charge)) + charge)
                continue
            if opcode != 1:
                continue
            message = json.loads(charge.decode())
            genre = message.get("type")
            compter(genre or "?")
            if genre == "auth":
                if not jeton_accepte(message.get("access_token")):
                    envoyer(sock, {"type": "auth_invalid", "message": "Invalid access token or password"})
                    return
                envoyer(sock, {"type": "auth_ok", "ha_version": "2025.1.0"})
            elif genre == "subscribe_entities":
                abonnement = message["id"]
                with verrou:
                    connexion = (sock, abonnement)
                    for e in message.get("entity_ids", []):
                        etat.setdefault(e, ("on", 128))
                    # Une entité de la maison d'essai se dit telle qu'elle est ; les autres sont celles du banc.
                    instantane = {e: {"s": maison[e]["state"], "a": maison[e]["attributes"]} if e in maison
                                  else {"s": etat[e][0], "a": {"brightness": etat[e][1]}}
                                  for e in message.get("entity_ids", [])}
                envoyer(sock, {"id": abonnement, "type": "result", "success": True, "result": None})
                envoyer(sock, {"id": abonnement, "type": "event", "event": {"a": instantane}})
            elif genre == "ping":
                envoyer(sock, {"id": message["id"], "type": "pong"})
            elif genre == "unsubscribe_events":
                envoyer(sock, {"id": message["id"], "type": "result", "success": True, "result": None})
    except (ConnectionError, OSError):
        pass
    finally:
        with verrou:
            if connexion and connexion[0] is sock:
                connexion = None
        try:
            sock.close()
        except OSError:
            pass


def pousser(entite, valeur, lum):
    with verrou:
        etat[entite] = (valeur, lum)
    return diffuser(entite, valeur, {"brightness": lum})


def diffuser(entite, valeur, attributs):
    """Pousse un changement à l'abonné courant ; rend l'heure du départ, `None` sans abonné."""
    with verrou:
        c = connexion
    if c is None:
        return None
    sock, abonnement = c
    t = time.time_ns()
    envoyer(sock, {"id": abonnement, "type": "event",
                   "event": {"c": {entite: {"+": {"s": valeur, "a": attributs}}}}})
    return t


def commandes():
    for ligne in sys.stdin:
        mots = ligne.split()
        if not mots:
            continue
        if mots[0] == "push" and len(mots) >= 4:
            t = pousser(mots[1], mots[2], int(mots[3]))
            sortie("SENT %d" % t if t else "SENT -")
        elif mots[0] == "burst" and len(mots) >= 3:
            pause, entites = int(mots[1]) / 1000.0, mots[2:]
            premier = dernier = None
            graine = int(time.time()) % 200
            for i, e in enumerate(entites):
                t = pousser(e, "on", 1 + (graine + 17 * i) % 250)
                premier = premier or t
                dernier = t or dernier
                time.sleep(pause)
            sortie("SENT %d %d" % (premier, dernier) if premier else "SENT -")
        elif mots[0] == "stats":
            with verrou:
                sortie("STATS " + json.dumps({"recus": recus, "octets": octets_recus}))
        elif mots[0] == "quit":
            break
    sys.stdout.flush()
    os._exit(0)


def main():
    global options
    analyseur = argparse.ArgumentParser(description="Un Home Assistant fictif, en boucle locale.")
    analyseur.add_argument("--jeton", help="le seul jeton accepté (défaut : n'importe lequel)")
    analyseur.add_argument("--sans-admin", action="store_true", help="le compte n'est pas administrateur")
    options = analyseur.parse_args()
    ecoute = socket.socket()
    ecoute.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    ecoute.bind(("127.0.0.1", 0))
    ecoute.listen(4)
    sortie("PORT %d" % ecoute.getsockname()[1])
    threading.Thread(target=commandes, daemon=True).start()
    while True:
        sock, _ = ecoute.accept()
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        threading.Thread(target=servir, args=(sock,), daemon=True).start()


if __name__ == "__main__":
    main()
