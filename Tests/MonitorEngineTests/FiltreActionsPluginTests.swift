// FiltreActionsPluginTests.swift
//
// Le filtre d'actions (une réponse de plugin ne peut ouvrir que ce que son manifeste approuvé déclare) et la
// fraîcheur (« un plugin sans réponse fraîche n'est jamais vert »), lus par les mêmes vecteurs d'or que le SDK Rust.

import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Aides

private func actionDemandee(_ j: [String: Any]) throws -> ActionDemandee {
    switch j["type"] as? String {
    case "url": return .url(label: "x", url: try #require(j["url"] as? String))
    case "app": return .app(label: "x", id: try #require(j["id"] as? String))
    case "commande": return .commande(id: try #require(j["id"] as? String))
    case "musique":
        return .musique(geste: try #require((j["geste"] as? String).flatMap(CommandeMusique.depuis(nomContrat:))))
    default: Issue.record("type d'action inconnu dans un vecteur"); return .app(label: "x", id: "")
    }
}

private func manifeste(actions: [[String: Any]]) throws -> ManifestePlugin {
    let m: [String: Any] = [
        "schema": 1, "id": "horloge", "nom": "Horloge", "version": "1.0.0", "composant": "stat", "formes": ["small"],
        "transport": ["type": "file", "chemin": "/tmp/etat.json"], "actions_autorisees": actions,
    ]
    return try ManifestePlugin.depuis(json: try JSONSerialization.data(withJSONObject: m))
}

/// Un morceau de vecteur, relu comme l'hôte lit un manifeste : ses clés se comparent en octets.
private func lu(_ brut: Any) throws -> Any {
    let d = try JSONSerialization.data(withJSONObject: brut, options: .fragmentsAllowed)
    return try JSONLu.parser(d, tailleMax: d.count)
}

@Suite("Plugins : filtre d'actions")
struct FiltreActionsPluginTests {

    @Test("vecteurs d'or : accordées ou refusées avec le même code que le SDK Rust")
    func vecteurs() throws {
        let cas = try VecteursPlugin.cas("filtre-actions.json")
        #expect(cas.count >= 65)
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let autorisees = try ManifestePlugin.lireActionsAutorisees(try c["autorisees"].map(lu))
            // Le vecteur ne nomme que les IDENTIFIANTS des commandes que le manifeste déclarerait : le filtre ne regarde
            // que cela (l'adresse et le corps d'une commande ne sont pas son affaire). Un objet `{id, domaines}` déclare une
            // commande sur l'élément touché.
            let commandes = (c["commandes"] as? [Any] ?? []).map { k in
                let o = k as? [String: Any]
                return CommandePlugin(id: k as? String ?? o?["id"] as? String ?? "", libelle: "Bouton", methode: .post, url: "https://exemple.fr/",
                                      domaines: (o?["domaines"] as? [String] ?? []).compactMap(DomaineCommande.init(rawValue:)))
            }
            // Les points du manifeste (V2 §2.4) : seuls les noms, lus comme dans un manifeste de schéma 2 à transport wasm
            // (le seul où lire et commander sont permis tous deux).
            var points = PointsPlugin.aucun
            if let brut = c["points"] { points = try PointsPlugin.lire(try lu(brut), transport: .wasm(module: "m.wasm", hotes: [])) }
            let action = try actionDemandee(try #require(c["action"] as? [String: Any]))
            let attendu = try #require(c["attendu"] as? [String: Any])
            do {
                let o = try FiltreActionsPlugin.evaluer(action, autorisees: autorisees, commandes: commandes, points: points)
                #expect(attendu["ok"] != nil, "\(nom) : accordée, devait être refusée (\(attendu["erreur"] ?? "?"))")
                #expect(VecteursPlugin.egaux(o.normalise, attendu["ok"]), "\(nom) : ouverture \(o.normalise)")
            } catch {
                #expect(attendu["erreur"] as? String == error.code.rawValue, "\(nom) : code \(error.code.rawValue)")
            }
        }
    }

    @Test("file: reste refusé même si une déclaration l'autorisait (défense en profondeur : le manifeste le refuse déjà)")
    func fileToujoursRefuse() {
        let declare: [ActionAutorisee] = [.url(schemas: ["file", "javascript", "data", "https"], hotes: ["exemple.fr", "localhost"])]
        for brut in ["file:///etc/passwd", "file://localhost/etc/passwd", "FILE://exemple.fr/x", "javascript:alert(1)", "data:text/html,x"] {
            do {
                _ = try FiltreActionsPlugin.evaluer(.url(label: "x", url: brut), autorisees: declare, commandes: [], points: .aucun)
                Issue.record("\(brut) a été accordée")
            } catch { #expect(error.code == .schemaInterdit, "\(brut) : \(error.code)") }
        }
        // Témoin positif : la même déclaration accorde https.
        #expect((try? FiltreActionsPlugin.evaluer(.url(label: "x", url: "https://exemple.fr/"), autorisees: declare, commandes: [], points: .aucun)) != nil)
    }

    @Test("chaque code de refus du contrat a au moins un vecteur")
    func chaqueCodeAUnVecteur() throws {
        let vus = Set(try VecteursPlugin.cas("filtre-actions.json").compactMap { ($0["attendu"] as? [String: Any])?["erreur"] as? String })
        // url_ambigue dépend de l'analyseur du système (testé plus bas) ; plugin_non_approuve de l'état d'approbation.
        for code in CodeRefusAction.allCases where code != .urlAmbigue && code != .pluginNonApprouve {
            #expect(vus.contains(code.rawValue), "aucun vecteur pour \(code.rawValue)")
        }
    }

    @Test("toute adresse que l'analyseur étroit accepte est lue pareil par URLComponents et URL")
    func lesDeuxAnalyseursSAccordent() throws {
        var acceptees = 0
        for c in try VecteursPlugin.cas("adresses.json") {
            guard let attendu = c["attendu"] as? [String: Any], let brut = c["entree"] as? String,
                  let schema = attendu["schema"] as? String, let hote = attendu["hote"] as? String,
                  !AdressePlugin.schemasInterdits.contains(schema) else { continue }
            acceptees += 1
            let a = try #require(AdressePlugin.analyser(brut), "\(c["nom"] ?? "?")")
            #expect(FiltreActionsPlugin.systemeLitPareil(brut, a), "\(c["nom"] ?? "?") : URLComponents lit autre chose")
            // Et le filtre complet l'accorde quand le manifeste la déclare : jamais « ambiguë » à tort.
            let o = try FiltreActionsPlugin.evaluer(.url(label: "x", url: brut), autorisees: [.url(schemas: [schema], hotes: [hote])], commandes: [], points: .aucun)
            #expect(o == .url(brut), "\(c["nom"] ?? "?")")
        }
        #expect(acceptees >= 10)
    }

    @Test("le second avis refuse quand le système lit autre chose (mutation : un site différent)")
    func secondAvisRefuse() throws {
        let brut = "https://exemple.fr/"
        let vrai = try #require(AdressePlugin.analyser(brut))
        #expect(FiltreActionsPlugin.systemeLitPareil(brut, vrai))   // témoin positif
        for faux in [AdressePlugin(brut: brut, schema: "https", hote: "pirate.fr", port: nil),
                     AdressePlugin(brut: brut, schema: "http", hote: "exemple.fr", port: nil),
                     AdressePlugin(brut: brut, schema: "https", hote: "exemple.fr", port: 8443)] {
            #expect(!FiltreActionsPlugin.systemeLitPareil(brut, faux), "\(faux)")
        }
    }

    @Test("le second avis refuse un identifiant ou un port que l'analyseur étroit n'a pas lus")
    func secondAvisIdentifiantEtPort() {
        // L'analyseur étroit refuse déjà « @ » dans l'autorité : on fabrique le désaccord à la main, en donnant au second
        // avis une adresse « lue » SANS identifiant ni port. Chaque lecture du système (URLComponents, URL) regarde l'un
        // et l'autre ; retirer les deux d'une même propriété rendrait ce test rouge (le banc `Scripts/mutations-plugins.py`).
        let exemple = AdressePlugin(brut: "", schema: "https", hote: "exemple.fr", port: nil)
        #expect(FiltreActionsPlugin.systemeLitPareil("https://exemple.fr/", exemple))   // témoin positif
        #expect(!FiltreActionsPlugin.systemeLitPareil("https://utilisateur@exemple.fr/", exemple), "identifiant")
        #expect(!FiltreActionsPlugin.systemeLitPareil("https://utilisateur:secret@exemple.fr/", exemple), "identifiant et mot de passe")
        #expect(!FiltreActionsPlugin.systemeLitPareil("https://exemple.fr:8443/", exemple), "port non lu")
        let avecPort = AdressePlugin(brut: "", schema: "https", hote: "exemple.fr", port: 8443)
        #expect(FiltreActionsPlugin.systemeLitPareil("https://exemple.fr:8443/", avecPort))   // témoin positif
        #expect(!FiltreActionsPlugin.systemeLitPareil("https://exemple.fr:9000/", avecPort), "port différent")
    }

    @Test("un site en punycode est refusé « ambigu » : le système le lit décodé, donc autre chose que ce que le manifeste déclare")
    func punycodeRefuse() throws {
        let brut = "https://xn--bcher-kva.example/"
        let a = try #require(AdressePlugin.analyser(brut), "l'analyseur étroit l'accepte")
        #expect(a.hote == "xn--bcher-kva.example")
        // Témoin : ce système décode le site (« bücher.example ») : c'est LE différentiel que le second avis existe pour
        // attraper, et la seule entrée qui sépare aujourd'hui les deux analyseurs. Si un jour il ne le décode plus, ce
        // test n'a plus d'adresse qui les sépare : il faut en retrouver une, pas effacer le test.
        let lu = try #require(URLComponents(string: brut)?.host, "URLComponents ne lit plus cette adresse")
        #expect(lu != a.hote, "témoin : URLComponents lit le site tel qu'écrit, plus aucune entrée de test pour le second avis")
        let declare: [ActionAutorisee] = [.url(schemas: ["https"], hotes: ["xn--bcher-kva.example"])]
        do {
            _ = try FiltreActionsPlugin.evaluer(.url(label: "x", url: brut), autorisees: declare, commandes: [], points: .aucun)
            Issue.record("accordée alors que le système lit un autre site")
        } catch { #expect(error.code == .urlAmbigue, "code \(error.code)") }
        // Témoin positif : le même manifeste accorde un site ordinaire déclaré de la même façon.
        let ordinaire: [ActionAutorisee] = [.url(schemas: ["https"], hotes: ["exemple.fr"])]
        #expect((try? FiltreActionsPlugin.evaluer(.url(label: "x", url: "https://exemple.fr/"), autorisees: ordinaire, commandes: [], points: .aucun)) != nil)
    }

    @Test("un plugin non approuvé n'obtient rien, même pour une action déclarée ; témoin positif une fois approuvé")
    func approbationRequise() throws {
        let m = try manifeste(actions: [url(["https"], ["exemple.fr"])])
        let action = ActionDemandee.url(label: "x", url: "https://exemple.fr/")
        let nonApprouves: [EtatApprobation] = [.nonApprouve, .desactive, .refuse, .suspendu([.manifeste])]
        for etat in nonApprouves {
            do {
                _ = try FiltreActionsPlugin.evaluer(action, manifeste: m, etat: etat)
                Issue.record("une action a été accordée à un plugin dans l'état \(etat)")
            } catch {
                #expect(error.code == .pluginNonApprouve)
            }
        }
        #expect(try FiltreActionsPlugin.evaluer(action, manifeste: m, etat: .approuve) == .url("https://exemple.fr/"))
    }

    @Test("les actions déclarées sont celles du manifeste lu, pas celles que la réponse invente")
    func manifesteSansAction() throws {
        let m = try manifeste(actions: [])
        for a in [ActionDemandee.url(label: "x", url: "https://exemple.fr/"), .app(label: "x", id: "com.apple.Notes")] {
            do {
                _ = try FiltreActionsPlugin.evaluer(a, manifeste: m, etat: .approuve)
                Issue.record("action accordée sans déclaration")
            } catch { #expect(error.code == .actionNonDeclaree) }
        }
    }

    @Test("chaque refus a sa phrase en français, sans retour à la ligne, et cite le détail borné")
    func phrases() {
        for code in CodeRefusAction.allCases {
            let p = RefusAction(code, nil).phrase
            #expect(!p.isEmpty && !p.contains("\n"), "\(code)")
        }
        let long = RefusAction(.hoteHorsManifeste, "pirate.fr").phrase
        #expect(long.contains("pirate.fr"))
        // L'extrait de l'adresse est assaini : un retour à la ligne glissé par le plugin ne passe pas.
        do {
            _ = try FiltreActionsPlugin.evaluer(.url(label: "x", url: "https://exemple.fr/\n\u{202E}evil"),
                                                autorisees: [.url(schemas: ["https"], hotes: ["exemple.fr"])], commandes: [], points: .aucun)
        } catch {
            #expect(!error.phrase.contains("\n") && !error.phrase.contains("\u{202E}"))
        }
    }

    private func url(_ schemas: [String], _ hotes: [String]) -> [String: Any] {
        ["type": "url", "schemas": schemas, "hotes": hotes]
    }
}

@Suite("Plugins : fraîcheur")
struct FraicheurPluginTests {

    @Test("vecteurs d'or")
    func vecteurs() throws {
        let cas = try VecteursPlugin.cas("fraicheur.json")
        #expect(cas.count >= 10)
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let etat = FraicheurPlugin.evaluer(generatedAtEpoch: try #require(c["generated_at_epoch"] as? Int),
                                               relectureSecondes: try #require(c["relecture_s"] as? Int),
                                               maintenant: try #require(c["maintenant"] as? Int))
            let attendu = try #require(c["attendu"] as? [String: Any])
            switch (attendu["etat"] as? String, etat) {
            case ("frais", .frais(let a)): #expect(a == attendu["age_s"] as? Int, "\(nom)")
            case ("perime", .perime(let a)): #expect(a == attendu["age_s"] as? Int, "\(nom)")
            case ("horloge_en_avance", .horlogeEnAvance(let e)): #expect(e == attendu["ecart_s"] as? Int, "\(nom)")
            default: Issue.record("\(nom) : attendu \(attendu), obtenu \(etat)")
            }
        }
    }

    @Test("jamais répondu : ni frais, ni vert")
    func jamaisRepondu() {
        let e = FraicheurPlugin.evaluer(generatedAtEpoch: nil, relectureSecondes: 60, maintenant: 1_790_000_000)
        #expect(e == .jamaisRepondu && !e.estFrais)
        for s in StatutPlugin.allCases { #expect(FraicheurPlugin.statutAffiche(reponse: s, fraicheur: e) == .unknown) }
        #expect(FraicheurPlugin.statutAffiche(reponse: nil, fraicheur: .frais(ageSecondes: 1)) == .unknown)
    }

    @Test("le statut affiché est celui du plugin seulement quand la réponse est fraîche")
    func statutAffiche() {
        let nonFrais: [EtatFraicheur] = [.perime(ageSecondes: 999), .horlogeEnAvance(ecartSecondes: 999), .jamaisRepondu]
        for s in StatutPlugin.allCases {
            #expect(FraicheurPlugin.statutAffiche(reponse: s, fraicheur: .frais(ageSecondes: 0)) == s)   // témoin
            for f in nonFrais { #expect(FraicheurPlugin.statutAffiche(reponse: s, fraicheur: f) == .unknown, "\(s) \(f)") }
        }
    }

    @Test("durées et phrases")
    func phrases() {
        let table: [(Int, String)] = [(0, "0 s"), (59, "59 s"), (89, "89 s"), (90, "2 min"), (600, "10 min"), (5399, "90 min"),
                                      (5400, "2 h"), (7200, "2 h"), (36 * 3600 - 1, "36 h"), (36 * 3600, "2 j"), (86400 * 3, "3 j"), (-5, "0 s")]
        for (s, attendu) in table { #expect(FraicheurPlugin.dureeEnPhrase(s) == attendu, "\(s)") }
        #expect(FraicheurPlugin.phrase(.frais(ageSecondes: 3)) == nil)
        #expect(FraicheurPlugin.phrase(.perime(ageSecondes: 600)) == "Muet depuis 10 min")
        #expect(FraicheurPlugin.phrase(.jamaisRepondu) == "N'a pas encore répondu")
        #expect(FraicheurPlugin.phrase(.horlogeEnAvance(ecartSecondes: 7200))?.contains("2 h") == true)
    }
}
