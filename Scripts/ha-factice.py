#!/usr/bin/env python3
"""Un Home Assistant FICTIF pour le banc du temps réel (V1.7 bis, `BancTempsReelMaisonTests`).

Il parle le seul bout du protocole WebSocket de Home Assistant que le Dashboard utilise (`auth`, `subscribe_entities`,
`ping`) sur une vraie socket de loopback, dans un PROCESSUS À PART : les réveils et le processeur que mesure le banc sont
ceux du client seul, pas ceux d'un serveur qui tournerait dans le même processus. Bibliothèque standard seulement
(RFC 6455 écrit à la main), aucun jeton réel : n'importe quel jeton est accepté, aucun autre réseau n'est joint.

Parle sur stdin / stdout :
    stdout  PORT <n>                  au démarrage (écoute 127.0.0.1, port choisi par le système)
    stdin   push <entite> <etat> <n>  pousse un changement (état, luminosité n) ; répond  SENT <ns>  (horloge murale,
                                      pris juste AVANT l'écriture sur la socket)
    stdin   burst <pause_ms> <e1> ... pousse un changement par entité, séparés de pause_ms ; répond SENT <ns du premier> <ns du
                                      dernier>
    stdin   stats                     répond  STATS {"recus": {...}, "octets": n}
    stdin   quit                      s'arrête
"""
import base64
import hashlib
import json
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


def poignee(sock):
    requete = b""
    while b"\r\n\r\n" not in requete:
        morceau = sock.recv(4096)
        if not morceau:
            raise ConnectionError("poignée")
        requete += morceau
    cle = None
    for ligne in requete.split(b"\r\n"):
        if ligne.lower().startswith(b"sec-websocket-key:"):
            cle = ligne.split(b":", 1)[1].strip()
    if cle is None:
        raise ConnectionError("pas de clé")
    accept = base64.b64encode(hashlib.sha1(cle + GUID).digest())
    sock.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                 b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")


def compter(nom):
    with verrou:
        recus[nom] = recus.get(nom, 0) + 1


def servir(sock):
    global connexion
    try:
        poignee(sock)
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
                envoyer(sock, {"type": "auth_ok", "ha_version": "2025.1.0"})
            elif genre == "subscribe_entities":
                abonnement = message["id"]
                with verrou:
                    connexion = (sock, abonnement)
                    for e in message.get("entity_ids", []):
                        etat.setdefault(e, ("on", 128))
                    instantane = {e: {"s": etat[e][0], "a": {"brightness": etat[e][1]}}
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
        c = connexion
        etat[entite] = (valeur, lum)
    if c is None:
        return None
    sock, abonnement = c
    t = time.time_ns()
    envoyer(sock, {"id": abonnement, "type": "event",
                   "event": {"c": {entite: {"+": {"s": valeur, "a": {"brightness": lum}}}}}})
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
    import os
    os._exit(0)


def main():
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
