// BoiteReelleTests.swift
//
// La boîte de BOUT EN BOUT sur ce Mac (V2 §2.3, preuve) : l'application (`LecteurPlugin.lireApprouve`) → le VRAI hôte
// Rust (`dashboard-plugin-hote`, Pulley) → le VRAI module de l'exemple Home Assistant → sa lecture, jugée et formée par
// l'APPLICATION (site, en-tête nommé, jeton lu après le jugement), vers un faux Home Assistant en boucle locale → la
// réponse décodée comme le widget la lira. Les autres essais isolent chaque surface (faux hôte, faux module) ; celui-ci
// est le seul qui passe par les intervalles entre elles.
//
// À la demande seulement : il lui faut l'hôte et le module construits.
//   cargo build --release --locked -p dashboard-plugin-hote --manifest-path plugin-sdk/Cargo.toml
//   cargo test --offline -p dashboard-plugin-cli --test exemples_wasm --manifest-path plugin-sdk/Cargo.toml
//     (construit `target/tmp/exemples-wasm/home-assistant/home-assistant.wasm`, une copie de l'exemple)
//   BOITE_REELLE=1 swift test --filter BoiteReelleTests
// `BOITE_REELLE_HOTE` et `BOITE_REELLE_MODULE` désignent d'autres binaires. Le serveur est de BOUCLE LOCALE (xctest n'a
// pas le LAN), le jeton est FICTIF, le trousseau est en MÉMOIRE (la preuve se joue donc aussi par ssh).

import Foundation
import Testing
@testable import MonitorEngine

private let RACINE = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
private let ENV = ProcessInfo.processInfo.environment
private let JETON = "jeton-fictif-boite-reelle-5c1e"

private var hoteReel: URL {
    ENV["BOITE_REELLE_HOTE"].map { URL(fileURLWithPath: $0) }
        ?? RACINE.appendingPathComponent("plugin-sdk/target/release/dashboard-plugin-hote")
}

private var moduleReel: URL {
    ENV["BOITE_REELLE_MODULE"].map { URL(fileURLWithPath: $0) }
        ?? RACINE.appendingPathComponent("plugin-sdk/target/tmp/exemples-wasm/home-assistant/home-assistant.wasm")
}

/// L'exemple installé comme l'app l'installe : `plugins/home-assistant/` avec SON manifeste (celui du dépôt, tel quel)
/// et le module construit, découvert, approuvé pour cette empreinte.
private struct ExempleInstalle {
    let banc: BancPlugin
    let decouvert: PluginDecouvert
    let manifeste: ManifestePlugin
    let registre: ApprobationsPlugins

    init() throws {
        try #require(FileManager.default.isExecutableFile(atPath: hoteReel.path), "hôte absent : \(hoteReel.path)")
        try #require(FileManager.default.fileExists(atPath: moduleReel.path), "module absent : \(moduleReel.path)")
        banc = try BancPlugin()
        let dossier = banc.racine.appendingPathComponent("plugins/home-assistant", isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let exemple = RACINE.appendingPathComponent("plugin-sdk/exemples/home-assistant")
        try FileManager.default.copyItem(at: exemple.appendingPathComponent("plugin.json"),
                                         to: dossier.appendingPathComponent("plugin.json"))
        try FileManager.default.copyItem(at: moduleReel, to: dossier.appendingPathComponent("home-assistant.wasm"))
        decouvert = try #require(DecouvertePlugins.decouvrir(dans: banc.racine.appendingPathComponent("plugins")).first)
        manifeste = try #require(decouvert.manifeste, "le manifeste de l'exemple ne se lit pas")
        registre = ApprobationsPlugins(url: banc.racine.appendingPathComponent("registre/approbations.json"),
                                       racineInstantanes: banc.racine.appendingPathComponent("instantanes"))
        let etat = registre.etat(de: decouvert)
        try registre.approuver(id: decouvert.id, empreinte: try #require(etat.empreinte), leEpoch: 1_790_000_000)
    }

    var copiesRestantes: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: banc.racine.appendingPathComponent("instantanes").path)) ?? []
    }

    /// L'exemplaire réglé sur le faux serveur, jeton posé dans un trousseau d'essai.
    func exemplaire(port: UInt16, jetons: JetonsPlugin) throws -> ExemplairePlugin {
        var e = ExemplairePlugin(plugin: decouvert.id, id: "salon")
        e.valeurs["server"] = .texte("127.0.0.1:\(port)")
        try #require(jetons.poser(JETON, nom: "ha_token", de: e, manifeste: manifeste), "trousseau d'essai")
        return e
    }

    func rendre(_ e: ExemplairePlugin, jetons: JetonsPlugin, hote: HoteBoite) async -> Result<ReponsePlugin, EchecLecturePlugin> {
        await LecteurPlugin.lireApprouve(decouvert, exemplaire: e, approbations: registre, home: banc.racine.path,
                                         limiteur: LimiteurExecutions(maximum: 2), echeanceHttp: 5, jetons: jetons,
                                         boite: hote)
    }
}

@Suite("Boîte réelle : app → hôte Rust → module Home Assistant → lecture", .serialized,
       .enabled(if: ENV["BOITE_REELLE"] == "1", "BOITE_REELLE=1 pour la preuve sur ce Mac"))
struct BoiteReelleTests {

    @Test("la maison est lue par le module, puis la lampe TOUCHÉE part dans la commande ; le jeton ne revient jamais")
    func nominal() async throws {
        let ex = try ExempleInstalle(); defer { ex.banc.nettoyer() }
        let maison = try Data(contentsOf: RACINE.appendingPathComponent("plugin-sdk/exemples/home-assistant/essai/home.json"))
        let serveur = try await ServeurLoopback.demarrer(.init(corps: maison)); defer { serveur.arreter() }
        let jetons = TrousseauMemoire().jetons
        let e = try ex.exemplaire(port: serveur.port, jetons: jetons)
        defer { jetons.effacerTout(de: e, manifeste: ex.manifeste) }
        let hote = HoteBoite(executable: hoteReel)

        let r = await ex.rendre(e, jetons: jetons, hote: hote)
        await hote.arreter()

        let reponse = try r.get()
        #expect(reponse.statut == .ok)
        guard case .list(let liste) = reponse.donnees else { Issue.record("attendu : une liste, lu \(reponse.donnees)"); return }
        #expect(liste.titre == "Home")
        #expect(liste.lignes.first?.texte == "Floor lamp")
        #expect(liste.lignes.first?.valeur == "63\u{a0}%", "161/255 de luminosité = 63 %")
        // Les objets pilotables, confrontés aux commandes du manifeste par l'APPLICATION (pas par le plugin).
        #expect(reponse.commandesRiches.count == 14)
        #expect(reponse.commandesRiches.allSatisfy { $0.refus == nil })
        let lampe = try #require(reponse.commandesRiches.first)
        #expect(lampe.entite == "light.living_room_lamp")
        #expect(lampe.basculer == "toggle_light" && lampe.regler == "dim")

        // Le toucher : l'entité de l'élément VU remplit la commande du manifeste.
        let basculer = try #require(ex.manifeste.commandes.first { $0.id == "toggle_light" })
        let requete = try ExecutionCommandePlugin.preparer(basculer, manifeste: ex.manifeste, exemplaire: e, jetons: jetons,
                                                           entite: lampe.entite).get()
        let envoi = await ExecutionCommandePlugin.executer(requete)
        #expect(throws: Never.self) { try envoi.get() }

        // Ce que le faux Home Assistant a vu : UNE lecture, par le POST du manifeste, puis le geste ; le jeton dans l'en-tête.
        let vues = serveur.requetesRecues
        #expect(vues.map { "\($0.methode) \($0.chemin)" } == ["POST /api/template", "POST /api/services/light/toggle"])
        #expect(vues.first?.corps == ex.manifeste.lectures.first?.corpsEnvoye.map { Data($0.utf8) }, "le corps approuvé, à l'octet près")
        #expect(vues.last?.corps == Data(#"{"entity_id":"light.living_room_lamp"}"#.utf8))
        #expect(vues.allSatisfy { $0.entetes["authorization"] == "Bearer \(JETON)" })
        // Le jeton ne revient nulle part dans ce que le widget reçoit.
        #expect(!String(describing: reponse).contains(JETON))
        // La copie privée du module est retirée après le rendu.
        #expect(ex.copiesRestantes.isEmpty, "copies restantes : \(ex.copiesRestantes)")
    }

    /// L'hôte vit tant que le mur relit (une relecture par minute et par exemplaire) : une fuite d'un tube par rendu ou par
    /// lancement épuiserait les descripteurs de l'app en quelques jours. Dix cycles « lancer, rendre deux fois, arrêter » :
    /// une fuite par rendu laisserait 20 descripteurs, une fuite des trois tubes par lancement 30 à 60. Mesuré ici, seul
    /// (suite sérialisée, à la demande) : dans la suite entière, d'autres tests ouvrent des descripteurs en même temps.
    @Test("dix lancements de l'hôte, vingt rendus : aucun descripteur ne reste")
    func aucuneFuite() async throws {
        let ex = try ExempleInstalle(); defer { ex.banc.nettoyer() }
        let maison = try Data(contentsOf: RACINE.appendingPathComponent("plugin-sdk/exemples/home-assistant/essai/home.json"))
        let serveur = try await ServeurLoopback.demarrer(.init(corps: maison)); defer { serveur.arreter() }
        let jetons = TrousseauMemoire().jetons
        let e = try ex.exemplaire(port: serveur.port, jetons: jetons)
        defer { jetons.effacerTout(de: e, manifeste: ex.manifeste) }
        let descripteurs = { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0 }

        // Échauffement : premières allocations du système (session HTTP, files de répartition).
        let chaud = HoteBoite(executable: hoteReel)
        _ = try await ex.rendre(e, jetons: jetons, hote: chaud).get()
        await chaud.arreter()
        try await Task.sleep(for: .milliseconds(500))
        let avant = descripteurs()

        for _ in 0..<10 {
            let hote = HoteBoite(executable: hoteReel)
            for _ in 0..<2 { _ = try await ex.rendre(e, jetons: jetons, hote: hote).get() }
            await hote.arreter()
        }
        try await Task.sleep(for: .milliseconds(500))
        let apres = descripteurs()
        // Une preuve à la demande dit ce qu'elle a MESURÉ, pas seulement qu'elle passe sous le seuil.
        print("BOITE_REELLE descripteurs : \(avant) → \(apres) après 10 lancements et 20 rendus")
        #expect(apres - avant < 10,"descripteurs : \(avant) → \(apres) après 10 lancements et 20 rendus")
        #expect(serveur.requetesRecues.count == 21, "chaque rendu a relu la lampe")
        #expect(ex.copiesRestantes.isEmpty)
    }

    @Test("Home Assistant refuse le jeton : la phrase du MODULE arrive jusqu'à la carte, sans le jeton")
    func jetonRefuse() async throws {
        let ex = try ExempleInstalle(); defer { ex.banc.nettoyer() }
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 401, corps: Data("{}".utf8)))
        defer { serveur.arreter() }
        let jetons = TrousseauMemoire().jetons
        let e = try ex.exemplaire(port: serveur.port, jetons: jetons)
        defer { jetons.effacerTout(de: e, manifeste: ex.manifeste) }
        let hote = HoteBoite(executable: hoteReel)

        let r = await ex.rendre(e, jetons: jetons, hote: hote)
        await hote.arreter()

        guard case .failure(let echec) = r else { Issue.record("attendu : un échec, lu \(r)"); return }
        guard case .boite(.erreurPlugin) = echec else { Issue.record("attendu : une erreur du plugin, lu \(echec)"); return }
        #expect(echec.phrase.contains("401"), "\(echec.phrase)")
        #expect(!echec.phrase.contains(JETON))
        // Contrôle positif : la lecture est bien partie, avec le jeton (le refus vient du serveur, pas d'un garde-fou).
        #expect(serveur.requetesRecues.first?.entetes["authorization"] == "Bearer \(JETON)")
        #expect(ex.copiesRestantes.isEmpty)
    }

    /// La boucle entière contre `Scripts/ha-factice.py`, qui APPLIQUE les gestes : ce que la personne touche change la maison,
    /// et la relecture le montre. Le seul essai où la réponse suivante dépend de ce qui est vraiment parti.
    @Test("une maison pilotée : le geste part, la relecture montre son effet")
    func pilotee() async throws {
        let ex = try ExempleInstalle(); defer { ex.banc.nettoyer() }
        let maison = try HomeAssistantFactice(["--jeton", JETON]); defer { maison.arreter() }
        let jetons = TrousseauMemoire().jetons
        let e = try ex.exemplaire(port: maison.port, jetons: jetons)
        let hote = HoteBoite(executable: hoteReel)

        func element(_ entite: String) async throws -> ElementRiche {
            try #require(try await ex.rendre(e, jetons: jetons, hote: hote).get().commandesRiches.first { $0.entite == entite })
        }
        func toucher(_ commande: String, _ entite: String, geste: Double? = nil) async throws -> Bool {
            let c = try #require(ex.manifeste.commandes.first { $0.id == commande })
            let r = try ExecutionCommandePlugin.preparer(c, manifeste: ex.manifeste, exemplaire: e, jetons: jetons,
                                                         geste: geste, entite: entite).get()
            return (try? await ExecutionCommandePlugin.executer(r).get()) != nil
        }

        #expect(try await element("switch.coffee_machine").genre == .interrupteur(allume: false))
        #expect(try await toucher("toggle_switch", "switch.coffee_machine"))
        #expect(try await element("switch.coffee_machine").genre == .interrupteur(allume: true))

        #expect(try await toucher("position", "cover.living_room_blind", geste: 20))
        #expect(try await element("cover.living_room_blind").genre == .volet(ouverture: 20))

        // La serrure change de commande avec son état : la relecture propose l'autre sens.
        #expect(try await element("lock.front_door").commandesCitees == ["unlock"])
        #expect(try await toucher("unlock", "lock.front_door"))
        #expect(try await element("lock.front_door").commandesCitees == ["lock"])
        await hote.arreter()
    }

    @Test("un compte sans droit d'administrateur : une phrase, un seul refus, puis la maison sans ses pièces")
    func sansAdministrateur() async throws {
        let ex = try ExempleInstalle(); defer { ex.banc.nettoyer() }
        let maison = try HomeAssistantFactice(["--jeton", JETON, "--sans-admin"]); defer { maison.arreter() }
        let jetons = TrousseauMemoire().jetons
        var e = try ex.exemplaire(port: maison.port, jetons: jetons)
        let hote = HoteBoite(executable: hoteReel)

        guard case .failure(let echec) = await ex.rendre(e, jetons: jetons, hote: hote) else { Issue.record("attendu : un échec"); return }
        #expect(echec.phrase.contains("administrator"), "\(echec.phrase)")
        e.valeurs["read_rooms"] = .booleen(false)
        let reponse = try await ex.rendre(e, jetons: jetons, hote: hote).get()
        await hote.arreter()
        #expect(reponse.commandesRiches.contains { $0.entite == "light.living_room_lamp" && $0.piece == nil })
        #expect(maison.stats().contains(#""POST /api/template 401": 1"#), "un seul essai refusé : \(maison.stats())")
    }
}

/// `Scripts/ha-factice.py` dans son processus : son port, lu à son démarrage.
private final class HomeAssistantFactice {
    let port: UInt16
    private let processus = Process()
    private let entree = Pipe()
    private let sortie: FileHandle

    init(_ options: [String]) throws {
        let tube = Pipe()
        processus.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        processus.arguments = ["python3", RACINE.appendingPathComponent("Scripts/ha-factice.py").path] + options
        processus.standardInput = entree
        processus.standardOutput = tube
        sortie = tube.fileHandleForReading
        try processus.run()
        let ligne = Self.ligne(sortie)
        port = try #require(UInt16(ligne.dropFirst("PORT ".count)), "le serveur fictif n'a pas donné son port : « \(ligne) »")
    }

    func stats() -> String {
        entree.fileHandleForWriting.write(Data("stats\n".utf8))
        return Self.ligne(sortie)
    }

    func arreter() {
        try? entree.fileHandleForWriting.close()
        processus.waitUntilExit()
    }

    /// Une ligne de sa sortie, octet par octet (un tube n'a pas de lecture par ligne) ; vide à sa fermeture.
    private static func ligne(_ f: FileHandle) -> String {
        var d = Data()
        while let o = try? f.read(upToCount: 1), o != Data("\n".utf8), !o.isEmpty { d.append(o) }
        return String(decoding: d, as: UTF8.self)
    }
}
