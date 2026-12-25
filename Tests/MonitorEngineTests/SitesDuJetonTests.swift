// SitesDuJetonTests.swift
//
// Une clé ne part que vers le site pour lequel la personne l'a donnée. Trousseau EN MÉMOIRE, serveurs de boucle locale, clés fictives.

import Foundation
import Testing
@testable import MonitorEngine

private let CLE = "cle-fictive-0123456789abcdef"
private let AUTRE = "autre-cle-fictive-0123456789"
private let entete = ["Authorization": "Bearer {secret.cle}"]

private func secret(_ nom: String, _ reglage: String) -> [String: Any] { ["nom": nom, "libelle": "Clé \(nom)", "hotes": "adresse:\(reglage)"] }

private func manifeste(url: String = "{reglage.serveur.origine}/api", reglages: [[String: Any]] = [reglageAdresse],
                       secrets: [[String: Any]] = [secret("cle", "serveur")], commandes: [[String: Any]] = []) throws -> ManifestePlugin {
    try manifesteV2(reglages: reglages, transport: ["type": "http", "url": url, "entetes": entete], secrets: secrets, commandes: commandes)
}

private func exemplaire(_ serveur: String, id: String = "salon", plus: [String: ValeurReglage] = [:]) -> ExemplairePlugin {
    ExemplairePlugin(plugin: "maison", id: id, valeurs: ["serveur": .texte(serveur)].merging(plus) { $1 })
}

/// Les en-têtes de la lecture de cet exemplaire, tel qu'il est écrit maintenant.
private func entetes(_ j: JetonsPlugin, _ m: ManifestePlugin, _ e: ExemplairePlugin) throws -> Result<[String: String], EchecJeton> {
    guard case .http(let url) = m.transport else { throw EchecJeton.adresseIllisible }
    return j.entetes(manifeste: m, exemplaire: e, adresse: try e.adresseDeLecture(manifeste: m, url: url).get())
}

private func refuse(_ r: Result<[String: String], EchecJeton>, _ nom: String = "cle") -> Bool { r == .failure(.jetonAutreAdresse("Clé \(nom)")) }

@Suite("Le site d'une clé", .serialized)
struct SitesDuJetonTests {

    @Test("une adresse modifiée à la main dans le fichier : rien ne part, la lecture échoue avec sa phrase")
    func fichierModifieALaMain() async throws {
        let ancien = try await ServeurLoopback.demarrer(), neuf = try await ServeurLoopback.demarrer()
        defer { ancien.arreter(); neuf.arreter() }
        let p = try PluginInstalle(id: "maison", transport: ["type": "http", "url": "{reglage.serveur.origine}/ok", "entetes": entete],
                                   schema: 2, reglages: [reglageAdresse], secrets: [secret("cle", "serveur")])
        defer { p.nettoyer() }
        try p.approuver()
        let m = try #require(p.decouvert.manifeste), j = TrousseauMemoire().jetons
        #expect(j.poser(CLE, nom: "cle", de: exemplaire("127.0.0.1:\(ancien.port)"), manifeste: m))
        func lire(_ port: UInt16) async -> Result<ReponsePlugin, EchecLecturePlugin> {
            await LecteurPlugin.lireApprouve(p.decouvert, exemplaire: exemplaire("127.0.0.1:\(port)"), approbations: p.registre,
                                             home: p.banc.racine.path, jetons: j)
        }
        guard case .failure(.nonLancable(let phrase)) = await lire(neuf.port) else { Issue.record("la lecture aurait dû échouer"); return }
        #expect(phrase == "La clé « Clé cle » n'a pas été donnée pour cette adresse : redonne-la dans Réglages › Plugins. Rien n'est envoyé.")
        #expect(neuf.connexions == 0 && ancien.connexions == 0)
        _ = await lire(ancien.port)
        #expect(ancien.entetesRecus.last?["authorization"] == "Bearer \(CLE)", "le témoin : l'ancienne adresse reçoit sa clé")
    }

    @Test("protocole, hôte ou port changé : la clé est à redonner ; le reste de l'adresse, non")
    func ceQuiCompte() throws {
        let m = try manifeste(url: "{reglage.serveur.origine}/{reglage.chemin}",
                              reglages: [reglageAdresse, ["cle": "chemin", "type": "texte", "libelle": "Chemin", "requis": true]])
        func apres(_ avant: String, _ neuf: String, chemin: String = "a") throws -> Result<[String: String], EchecJeton> {
            let j = TrousseauMemoire().jetons
            #expect(j.poser(CLE, nom: "cle", de: exemplaire(avant, plus: ["chemin": .texte("a")]), manifeste: m))
            let e = exemplaire(neuf, plus: ["chemin": .texte(chemin)])
            // Le formulaire et l'envoi disent toujours la même chose.
            let r = try entetes(j, m, e)
            #expect(j.sitesDesJetons(de: e, manifeste: m).aRedonner(exemplaire: e, manifeste: m).isEmpty == ((try? r.get()) != nil), "\(avant) → \(neuf)")
            return r
        }
        for (a, b) in [("https://ha.exemple.fr", "http://ha.exemple.fr"), ("https://ha.exemple.fr", "https://ha2.exemple.fr"),
                       ("https://ha.exemple.fr", "https://ha.exemple.fr:8123"), ("nas.local:8123", "nas.local:8124"),
                       ("nas.local:8123", "https://nas.local:8123"), ("ha.exemple.fr", "http://ha.exemple.fr"),
                       ("https://ha.exemple.fr", "https://ha.exemple.fr.pirate.fr"), ("https://nas.local:80", "https://nas.local")] {
            #expect(try refuse(apres(a, b)), "\(a) → \(b)")
        }
        for (a, b) in [("https://ha.exemple.fr", "https://HA.Exemple.FR"), ("https://ha.exemple.fr", "https://ha.exemple.fr:443"),
                       ("https://ha.exemple.fr", "ha.exemple.fr"), ("http://nas.local", "nas.local:80"), ("nas.local:8123", "http://nas.local:8123/")] {
            #expect(try apres(a, b).get() == ["Authorization": "Bearer \(CLE)"], "\(a) → \(b)")
        }
        #expect(try apres("https://ha.exemple.fr", "https://ha.exemple.fr", chemin: "b").get()["Authorization"] != nil, "le chemin ne compte pas")
    }

    /// Sans `{reglage.x.origine}`, c'est le manifeste qui écrit le protocole : la clé suit celui-là.
    @Test("un manifeste qui écrit lui-même le protocole")
    func protocoleDuManifeste() throws {
        let https = try manifeste(url: "https://{reglage.serveur}/api"), http = try manifeste(url: "http://{reglage.serveur}/api")
        let j = TrousseauMemoire().jetons
        #expect(j.poser(CLE, nom: "cle", de: exemplaire("ha.exemple.fr"), manifeste: https))
        #expect(try entetes(j, https, exemplaire("https://ha.exemple.fr:443")).isReussi)
        #expect(try entetes(j, https, exemplaire("https://ha.exemple.fr")).isReussi)
        #expect(try refuse(entetes(j, http, exemplaire("ha.exemple.fr"))), "une mise à jour du plugin qui repasse en clair n'emporte pas la clé")
    }

    @Test("un module qui forme ses adresses : un protocole jamais dit peut devenir https, pas http")
    func protocoleInconnu() {
        let nu = SiteDonne(protocole: nil, hote: "nas.local", port: nil)
        #expect(nu.vautPour(nu) && nu.vautPour(SiteDonne(protocole: "https", hote: "nas.local", port: 443)))
        #expect(!nu.vautPour(SiteDonne(protocole: "http", hote: "nas.local", port: nil)))
        #expect(!SiteDonne(protocole: "https", hote: "nas.local", port: nil).vautPour(nu))
    }

    @Test("deux exemplaires du même plugin : chacun sa clé et son site")
    func deuxExemplaires() throws {
        let m = try manifeste(), j = TrousseauMemoire().jetons
        let salon = exemplaire("salon.exemple.fr"), cave = exemplaire("cave.exemple.fr", id: "cave")
        #expect(j.poser(CLE, nom: "cle", de: salon, manifeste: m) && j.poser(AUTRE, nom: "cle", de: cave, manifeste: m))
        #expect(try entetes(j, m, salon).get() == ["Authorization": "Bearer \(CLE)"])
        #expect(try entetes(j, m, cave).get() == ["Authorization": "Bearer \(AUTRE)"])
        #expect(try refuse(entetes(j, m, exemplaire("cave.exemple.fr"))), "l'adresse de l'un ne donne pas la clé de l'autre")
    }

    @Test("deux clés, deux adresses : seule celle dont l'adresse change est à redonner")
    func deuxCles() throws {
        let camera: [String: Any] = ["cle": "camera", "type": "adresse", "libelle": "Caméra", "requis": true]
        let m = try manifeste(reglages: [reglageAdresse, camera], secrets: [secret("cle", "serveur"), secret("deux", "camera")],
                              commandes: [["id": "go", "libelle": "Go", "methode": "POST", "url": "{reglage.camera.origine}/go",
                                           "entetes": ["X-Cle": "{secret.deux}"]]])
        let j = TrousseauMemoire().jetons, avant = exemplaire("nas.local", plus: ["camera": .texte("cam.exemple.fr")])
        #expect(j.poser(CLE, nom: "cle", de: avant, manifeste: m) && j.poser(AUTRE, nom: "deux", de: avant, manifeste: m))
        let apres = exemplaire("nas.local", plus: ["camera": .texte("ailleurs.exemple.fr")])
        #expect(try entetes(j, m, apres).get() == ["Authorization": "Bearer \(CLE)"])
        let c = try #require(m.commandes.first)
        #expect(ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: apres, jetons: j).raison == .jeton(.jetonAutreAdresse("Clé deux")))
        #expect((try? ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: avant, jetons: j).get()) != nil)
        let sites = j.sitesDesJetons(de: avant, manifeste: m)
        #expect(sites.aRedonner(exemplaire: apres, manifeste: m) == ["deux"])
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "S", saisies: ["serveur": "nas.local", "camera": "ailleurs.exemple.fr"], id: "salon",
                                              existants: [], jetonsPoses: ["cle", "deux"], sites: sites)
        #expect(v.refus == [RefusSaisie(cle: "secret.deux", phrase: SitesDesJetons.phraseRefus)], "au bon champ, et lui seul")
    }

    @Test("une adresse facultative vide : la clé ne part jamais, les autres lectures du module continuent")
    func adresseFacultativeVide() async throws {
        let serveur = try await ServeurLoopback.demarrer()
        defer { serveur.arreter() }
        let libre: [String: Any] = ["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": false]
        let m = try manifesteV2(reglages: [libre], transport: ["type": "wasm", "module": "plugin.wasm", "hotes": ["127.0.0.1:\(serveur.port)"], "entetes": entete],
                                secrets: [secret("cle", "serveur")])
        let j = TrousseauMemoire().jetons, vide = ExemplairePlugin(plugin: "maison", id: "salon")
        for avant in [exemplaire("nas.local"), vide] {
            #expect(j.poser(CLE, nom: "cle", de: avant, manifeste: m))
            #expect(j.echecDAdresse(de: vide, manifeste: m) == nil, "rien n'arrête le module")
            func lire(_ noms: [String]) async -> ResultatHttpBoite {
                await LecteurPlugin.lectureDeBoite(url: "http://127.0.0.1:\(serveur.port)/ok", noms: noms, manifeste: m, exemplaire: vide, jetons: j,
                                                   echeance: 5, session: nil)
            }
            let connexions = serveur.connexions
            guard case .refusee = await lire(["Authorization"]) else { Issue.record("la clé n'a aucun site"); return }
            #expect(serveur.connexions == connexions, "rien n'est parti")
            guard case .reponse(200, _, _) = await lire([]) else { Issue.record("la lecture sans clé devait aboutir"); return }
            #expect(serveur.entetesRecus.last?["authorization"] == nil)
        }
        #expect(j.echecDAdresse(de: exemplaire("nas.local"), manifeste: m) == .jetonAutreAdresse("Clé cle"),
                "donnée sans adresse, elle ne vaut pour aucune : la carte le dit dès qu'une adresse est là")
    }

    @Test("l'écoute en direct suit la même règle")
    func abonnement() throws {
        let o: [String: Any] = [
            "schema": 2, "id": "maison", "nom": "M", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": ["type": "http", "url": "{reglage.serveur.origine}/api"], "reglages": [reglageAdresse], "secrets": [secret("cle", "serveur")],
            "abonnement": ["type": "homeassistant", "hote": "adresse:serveur", "secret": "cle"],
        ]
        let m = try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o)), a = try #require(m.abonnement)
        let j = TrousseauMemoire().jetons
        #expect(j.poser(CLE, nom: "cle", de: exemplaire("nas.local"), manifeste: m))
        func jeton(_ e: ExemplairePlugin) throws -> Result<String, EchecJeton> {
            j.jeton(abonnement: a, site: try JetonsPlugin.connexion(a, manifeste: m, exemplaire: e).get().site, manifeste: m, exemplaire: e)
        }
        #expect(try jeton(exemplaire("nas.local")) == .success(CLE))
        #expect(try jeton(exemplaire("ailleurs.exemple.fr")) == .failure(.jetonAutreAdresse("Clé cle")))
    }

    @Test("l'essai d'une adresse neuve part avec la clé tapée, jamais avec celle qui est rangée")
    func essai() throws {
        let m = try manifeste(), j = TrousseauMemoire().jetons, neuf = exemplaire("ailleurs.exemple.fr")
        #expect(j.poser(CLE, nom: "cle", de: exemplaire("nas.local"), manifeste: m))
        #expect(try refuse(entetes(j.pourUnEssai([:], de: neuf, manifeste: m), m, neuf)))
        #expect(try entetes(j.pourUnEssai(["cle": AUTRE], de: neuf, manifeste: m), m, neuf).get() == ["Authorization": "Bearer \(AUTRE)"])
    }

    @Test("une clé remise revient avec son site")
    func sauvegarde() throws {
        let m = try manifeste(), j = TrousseauMemoire().jetons, avant = exemplaire("nas.local"), neuf = exemplaire("ailleurs.exemple.fr")
        #expect(j.poser(CLE, nom: "cle", de: avant, manifeste: m))
        let s = j.sauvegarder(["cle"], plugin: "maison", exemplaire: "salon")
        #expect(j.poser(AUTRE, nom: "cle", de: neuf, manifeste: m))
        #expect(s.remettre())
        #expect(try entetes(j, m, avant).get() == ["Authorization": "Bearer \(CLE)"])
        #expect(try refuse(entetes(j, m, neuf)))
    }

    // MARK: Les clés d'avant

    @Test("les clés d'avant reçoivent le site de leur exemplaire, une seule fois")
    func migration() throws {
        let m = try manifeste(), t = TrousseauMemoire(), j = t.jetons, salon = exemplaire("nas.local"), ailleurs = exemplaire("ailleurs.exemple.fr")
        j.poser(CLE, plugin: "maison", exemplaire: "salon", nom: "cle")
        #expect(try refuse(entetes(j, m, salon)), "sans site noté, rien ne part")
        j.noterLesSitesDAvant([(salon, m)])
        #expect(try entetes(j, m, salon).get() == ["Authorization": "Bearer \(CLE)"])
        // Rejouée sur un fichier modifié entre-temps : la note ne bouge pas.
        t.jetons.noterLesSitesDAvant([(ailleurs, m)])
        #expect(try refuse(entetes(j, m, ailleurs)))
        #expect(try entetes(j, m, salon).isReussi)
        // Une clé sans site arrivée APRÈS (une ancienne version de l'app relancée) n'a plus droit à cette confiance.
        j.poser(AUTRE, plugin: "maison", exemplaire: "salon", nom: "cle")
        t.jetons.noterLesSitesDAvant([(salon, m)])
        #expect(try refuse(entetes(j, m, salon)))
    }

    /// Le même trousseau, qui refuse de lire ou d'écrire certains éléments (par leur nom) le temps d'un lancement.
    private func refusant(_ t: TrousseauMemoire, lire muets: Set<String> = [], poser figes: Set<String> = []) -> JetonsPlugin {
        let r = t.jetons.rangement
        return JetonsPlugin(racine: "essai.", connexions: .commun, rangement: RangementJetons(
            lire: { muets.contains($0) ? nil : r.lire($0, $1) }, poser: { figes.contains($1) ? false : r.poser($0, $1, $2) },
            effacer: r.effacer, existe: r.existe), viderService: { _ in false })
    }

    @Test("un trousseau qui refuse : la reprise applique le plan du premier passage, jamais les réglages réécrits depuis", arguments: [true, false])
    func migrationInachevee(muet: Bool) throws {
        let m = try manifeste(), t = TrousseauMemoire(), j = t.jetons, ailleurs = exemplaire("ailleurs.exemple.fr")
        let salon = exemplaire("nas.local"), cave = exemplaire("cave.exemple.fr", id: "cave")
        for id in ["salon", "cave"] { j.poser(CLE, plugin: "maison", exemplaire: id, nom: "cle") }
        refusant(t, lire: muet ? ["cle"] : [], poser: muet ? [] : ["cle"]).noterLesSitesDAvant([(salon, m)])
        #expect(try refuse(entetes(j, m, salon)), "rien n'a pu être noté")
        for _ in 0..<2 {
            t.jetons.noterLesSitesDAvant([(ailleurs, m), (cave, m)])
            #expect(try refuse(entetes(j, m, ailleurs)), "le site du fichier réécrit")
            #expect(try entetes(j, m, salon).get() == ["Authorization": "Bearer \(CLE)"], "le site du premier passage")
            #expect(try refuse(entetes(j, m, cave)), "pas au plan : la personne la redonnera")
        }
    }

    @Test("un plan qui ne se range pas ne note rien ; un plan illisible n'en fait pas naître un autre")
    func planPerdu() throws {
        let m = try manifeste(), t = TrousseauMemoire(), j = t.jetons, salon = exemplaire("nas.local")
        j.poser(CLE, plugin: "maison", exemplaire: "salon", nom: "cle")
        refusant(t, poser: ["notes"]).noterLesSitesDAvant([(salon, m)])
        #expect(try refuse(entetes(j, m, salon)))
        refusant(t, poser: ["cle"]).noterLesSitesDAvant([(salon, m)])
        refusant(t, lire: ["notes"]).noterLesSitesDAvant([(exemplaire("ailleurs.exemple.fr"), m)])
        #expect(try refuse(entetes(j, m, exemplaire("ailleurs.exemple.fr"))))
        j.noterLesSitesDAvant([])
        #expect(try entetes(j, m, salon).isReussi)
    }

    @Test("une clé donnée sans adresse pendant qu'un plan attend ne reçoit pas le site de l'ancienne")
    func cleSansAdressePendantLePlan() throws {
        let libre: [String: Any] = ["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": false]
        let m = try manifeste(reglages: [libre]), t = TrousseauMemoire(), j = t.jetons, salon = exemplaire("nas.local")
        j.poser(CLE, plugin: "maison", exemplaire: "salon", nom: "cle")
        refusant(t, poser: ["cle"]).noterLesSitesDAvant([(salon, m)])
        #expect(j.poser(AUTRE, nom: "cle", de: ExemplairePlugin(plugin: "maison", id: "salon"), manifeste: m))
        j.noterLesSitesDAvant([])
        #expect(try refuse(entetes(j, m, salon)))
    }

    @Test("des sites écrits au manifeste ne demandent rien, même pour une clé d'avant")
    func sitesDuManifeste() throws {
        let m = try manifeste(url: "https://api.exemple.fr/v1", secrets: [["nom": "cle", "libelle": "Clé cle", "hotes": ["api.exemple.fr"]]])
        let j = TrousseauMemoire().jetons
        j.poser(CLE, plugin: "maison", exemplaire: "salon", nom: "cle")
        #expect(try entetes(j, m, exemplaire("nas.local")).get() == ["Authorization": "Bearer \(CLE)"])
        // Le même jeton, qu'une mise à jour lie soudain à une adresse réglée : personne ne l'a donné pour elle.
        #expect(try refuse(entetes(j, manifeste(), exemplaire("nas.local"))))
    }

    @Test("ce qui est rangé : une app d'avant n'y lit aucune clé valable, un élément abîmé non plus")
    func ecriture() throws {
        let brut = try #require(CleRangee(valeur: CLE, sites: [SiteDonne(protocole: "https", hote: "a.fr", port: nil)]).ecriture)
        #expect(!JetonsPlugin.estUnJetonValable(brut))
        #expect(CleRangee(ecriture: brut).valeur == CLE)
        let abime = CleRangee(ecriture: String(brut.dropLast(3)))
        #expect(abime.sites == nil && !JetonsPlugin.estUnJetonValable(abime.valeur))
        #expect(CleRangee(ecriture: CLE) == CleRangee(valeur: CLE, sites: nil))
    }
}

private extension Result {
    var isReussi: Bool { if case .success = self { true } else { false } }
    var raison: Failure? { if case .failure(let e) = self { e } else { nil } }
}
