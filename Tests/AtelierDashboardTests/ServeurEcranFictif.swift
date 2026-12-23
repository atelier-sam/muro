import AppKit
import Foundation
import XCTest

// Un écran distant FICTIF sur cette machine (127.0.0.1) : une page, un WebSocket, et le journal de ce qu'il a reçu. Le
// certificat est fabriqué pour l'épreuve (auto-signé, comme la passerelle du labo) par `openssl`, puis jeté.
// Rien ne sort de la machine et rien n'entre au trousseau.

struct CertificatFictif {
    let certificat, cle: URL
    /// L'empreinte telle qu'`openssl` l'écrit (majuscules et « : ») : calculée par un autre que le code éprouvé.
    let empreinte: String

    static func fabriquer(dans dossier: URL, nom: String) throws -> CertificatFictif {
        let certificat = dossier.appendingPathComponent("\(nom).pem")
        let cle = dossier.appendingPathComponent("\(nom).cle")
        _ = try Self.openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=\(nom)",
                              "-keyout", cle.path, "-out", certificat.path])
        let ligne = try Self.openssl(["x509", "-noout", "-fingerprint", "-sha256", "-in", certificat.path])
        let empreinte = try XCTUnwrap(ligne.split(separator: "=").last).trimmingCharacters(in: .whitespacesAndNewlines)
        return CertificatFictif(certificat: certificat, cle: cle, empreinte: empreinte)
    }

    private static func openssl(_ arguments: [String]) throws -> String {
        let p = Process(), sortie = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        p.arguments = arguments
        p.standardOutput = sortie
        p.standardError = FileHandle.nullDevice
        try p.run()
        let lu = sortie.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "openssl \(arguments.first ?? "")")
        return String(decoding: lu, as: UTF8.self)
    }
}

final class ServeurEcranFictif: @unchecked Sendable {
    private let processus = Process()
    private let verrou = NSLock()
    private var texte = ""
    private(set) var port = 0
    private let chiffre: Bool

    var adresse: URL { URL(string: "\(chiffre ? "https" : "http")://127.0.0.1:\(port)/")! }

    /// Ce que le serveur a reçu, une ligne par évènement.
    var journal: [String] { verrou.withLock { texte.split(separator: "\n").map(String.init) } }

    /// `certificat` nil : en clair. `port` 0 : un port libre. `page` : le HTML servi à « / ». `nue` : celui servi à
    /// « /embed.html » (nil : 404).
    init(certificat: CertificatFictif?, port voulu: Int = 0, page: String = ServeurEcranFictif.page,
         nue: String? = nil) throws {
        chiffre = certificat != nil
        let sortie = Pipe()
        processus.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        processus.arguments = ["-I", "-u", "-c", Self.script, String(voulu), certificat?.certificat.path ?? "",
                               certificat?.cle.path ?? "", page, nue ?? ""]
        processus.standardOutput = sortie
        processus.standardError = FileHandle.nullDevice
        sortie.fileHandleForReading.readabilityHandler = { [weak self] poignee in
            let lu = poignee.availableData
            // Fin du canal (le serveur s'est arrêté) : sans retirer le lecteur, il est rappelé en boucle et prend un cœur
            // entier par serveur. Six cœurs pris le 23/12, et les essais web qui expiraient.
            guard let self, !lu.isEmpty else { poignee.readabilityHandler = nil; return }
            self.verrou.withLock { self.texte += String(decoding: lu, as: UTF8.self) }
        }
        try processus.run()
        let limite = Date().addingTimeInterval(20)
        while Date() < limite {
            if let ligne = journal.first(where: { $0.hasPrefix("port ") }), let p = Int(ligne.dropFirst(5)) {
                self.port = p
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        arreter()
        throw NSError(domain: "ServeurEcranFictif", code: 1, userInfo: [NSLocalizedDescriptionKey: "pas de port"])
    }

    func arreter() {
        guard processus.isRunning else { return }
        processus.terminate()
        processus.waitUntilExit()
    }

    deinit { arreter() }

    /// La page d'un « écran » : un WebSocket ouvert, un champ de saisie, et ce que la souris et le clavier lui font.
    static let page = """
    <!doctype html><meta charset="utf-8"><title>écran fictif</title>
    <style>html,body{margin:0;height:100%;background:#16324a;color:#fff;font:20px sans-serif}
    #champ{position:absolute;left:40px;top:40px;width:300px;height:40px}
    #zone{position:absolute;left:0;right:0;bottom:0;top:120px}</style>
    <input id="champ" autocomplete="off"><div id="zone">écran fictif</div>
    <script>
      window.vu = {appuis: [], leves: [], molettes: 0, touches: []};
      addEventListener('mousedown', e => vu.appuis.push([e.clientX, e.clientY]));
      addEventListener('mouseup', e => vu.leves.push([e.clientX, e.clientY]));
      addEventListener('wheel', () => vu.molettes++, {passive: true});
      addEventListener('keydown', e => vu.touches.push(e.key));
      window.lien = new WebSocket(location.origin.replace('http', 'ws') + '/direct');
    </script>
    """

    private static let script = """
    import base64, hashlib, http.server, socketserver, ssl, sys, time

    voulu, certificat, cle, page, nue = int(sys.argv[1]), *sys.argv[2:6]

    class Poignee(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def repondre(self, statut, corps=b"", entetes=()):
            self.send_response(statut)
            for nom, valeur in entetes:
                self.send_header(nom, valeur)
            self.send_header("Content-Length", str(len(corps)))
            self.end_headers()
            self.wfile.write(corps)

        # Le service de l'iPhone : mêmes exigences que le vrai (origine, type), et un texte qu'il refuse.
        def do_POST(self):
            corps = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
            admis = (self.path == "/geste" and self.headers.get("Origin") == "http://" + self.headers["Host"]
                     and self.headers.get("Content-Type") == "application/json" and "refus" not in corps)
            print("GESTE " + corps, flush=True)
            # « bail » : refusé une fois comme si personne ne l'avait réservé.
            if "bail" in corps and "bail" not in Poignee.refuses:
                Poignee.refuses.add("bail")
                return self.repondre(403)
            self.repondre(204 if admis else 503)

        def do_GET(self):
            if self.headers.get("Upgrade", "").lower() == "websocket":
                return self.websocket()
            print("GET " + self.path, flush=True)
            if self.headers.get("Cookie"):
                print("COOKIE " + self.headers["Cookie"], flush=True)
            if self.path == "/" or self.path.startswith("/devices/"):
                self.repondre(200, page.encode(), [("Content-Type", "text/html; charset=utf-8")])
            elif self.path.startswith("/embed.html?") and nue:
                self.repondre(200, nue.encode(), [("Content-Type", "text/html; charset=utf-8")])
            elif self.path.startswith("/redirige?"):
                self.repondre(302, entetes=[("Location", self.path.split("?", 1)[1])])
            elif self.path == "/pose":
                self.repondre(200, entetes=[("Set-Cookie", "second=fictif; Path=/; Secure; HttpOnly; SameSite=Strict")])
            elif self.path == "/protege":
                self.repondre(401, b"non", [("WWW-Authenticate", 'Basic realm="labo"')])
            elif self.path == "/fichier":
                self.repondre(200, b"contenu", [("Content-Type", "application/octet-stream"),
                                                ("Content-Disposition", 'attachment; filename="a.bin"')])
            elif self.path == "/ecran.png":
                self.repondre(200, b"\\x89PNG\\r\\n\\x1a\\nfictif", [("Content-Type", "image/png")])
            elif self.path.startswith("/flux.mjpeg?ips="):
                self.flux(int(self.path.split("=")[1]))
            else:
                self.repondre(404)

        # Comme le labo : chaque nouveau débit est d'abord refusé, l'ancien spectateur n'étant pas encore vu parti.
        refuses = set()

        def flux(self, ips):
            if ips not in Poignee.refuses:
                Poignee.refuses.add(ips)
                return self.repondre(503, b"trop de spectateurs")
            image = base64.b64decode("/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAEKADAAQAAAABAAAAIAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAIAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMABAQEBAQEBgQEBgkGBgYJDAkJCQkMDwwMDAwMDxIPDw8PDw8SEhISEhISEhUVFRUVFRkZGRkZHBwcHBwcHBwcHP/bAEMBBAUFBwcHDAcHDB0UEBQdHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHR0dHf/dAAQAAf/aAAwDAQACEQMRAD8A8Xooor8pP7+P/9Dxeiiivyk/v4//2Q==")
            self.close_connection = True
            self.send_response(200)
            self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=b")
            self.end_headers()
            try:
                while True:
                    self.wfile.write(b"--b\\r\\nContent-Type: image/jpeg\\r\\nContent-Length: %d\\r\\n\\r\\n" % len(image) + image + b"\\r\\n")
                    self.wfile.flush()
                    time.sleep(1 / ips)
            except OSError:
                pass

        def websocket(self):
            cle_client = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            accord = base64.b64encode(hashlib.sha1(cle_client.encode()).digest()).decode()
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accord)
            self.end_headers()
            self.wfile.flush()
            if self.headers.get("Cookie"):
                print("WS-COOKIE " + self.headers["Cookie"], flush=True)
            print("ws-ouvert", flush=True)
            try:
                # Un flux d'appareil parle le premier : une « image » d'un octet.
                if self.path.startswith("/devices/"):
                    self.wfile.write(bytes([0x82, 1, 0]))
                    self.wfile.flush()
                # Jusqu'à la trame de fermeture ou la coupure ; chaque texte reçu est noté.
                while True:
                    tete = self.rfile.read(2)
                    if len(tete) < 2 or tete[0] & 0x0F == 8:
                        break
                    taille = tete[1] & 0x7F
                    if taille >= 126:
                        taille = int.from_bytes(self.rfile.read(2 if taille == 126 else 8), "big")
                    masque = self.rfile.read(4)
                    charge = bytes(o ^ masque[i % 4] for i, o in enumerate(self.rfile.read(taille)))
                    if tete[0] & 0x0F == 1:
                        print("WS-RECU " + charge.decode(), flush=True)
            except OSError:
                pass
            print("ws-ferme", flush=True)
            self.close_connection = True

    class Serveur(socketserver.ThreadingMixIn, http.server.HTTPServer):
        daemon_threads = True

        def handle_error(self, requete, adresse):
            print("erreur-tls", flush=True)

    serveur = Serveur(("127.0.0.1", voulu), Poignee)
    if certificat:
        contexte = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        contexte.load_cert_chain(certificat, cle)
        serveur.socket = contexte.wrap_socket(serveur.socket, server_side=True, do_handshake_on_connect=False)
    print("port %d" % serveur.server_address[1], flush=True)
    serveur.serve_forever()
    """
}
