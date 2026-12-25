import Foundation
import Testing
@testable import MonitorEngine

/// Chaque `L("…")` du code public a son anglais, avec les mêmes valeurs, et la table ne garde rien d'orphelin.
struct TableAnglaiseTests {
    private static let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Les clés des `L("…")` d'un source : une valeur `\(…)`, même avec des parenthèses ou des guillemets dedans, vaut `%@`.
    static func cles(_ source: String) -> [String] {
        var trouvees: [String] = []
        for ligne in source.split(separator: "\n") where !ligne.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            var reste = ligne[...]
            while let debut = reste.range(of: #"(?<![A-Za-z0-9_])L\(""#, options: .regularExpression) {
                var i = debut.upperBound, cle = ""
                while i < reste.endIndex, reste[i] != "\"" {
                    let c = reste[i]
                    i = reste.index(after: i)
                    guard c == "\\", i < reste.endIndex else { cle.append(c); continue }
                    let suivant = reste[i]
                    i = reste.index(after: i)
                    guard suivant == "(" else { cle.append(suivant == "n" ? "\n" : suivant); continue }
                    var profondeur = 1
                    while i < reste.endIndex, profondeur > 0 {
                        if reste[i] == "(" { profondeur += 1 } else if reste[i] == ")" { profondeur -= 1 }
                        i = reste.index(after: i)
                    }
                    cle += "%@"
                }
                trouvees.append(cle)
                reste = reste[min(i, reste.endIndex)...]
            }
        }
        return trouvees
    }

    private static func clesDuCode() throws -> Set<String> {
        var toutes = Set<String>()
        for cible in ["AtelierDashboard", "MonitorEngine", "MuroApp"] {
            let dossier = racine.appending(path: "Sources/\(cible)")
            let fichiers = try #require(FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: nil))
            for case let f as URL in fichiers where f.pathExtension == "swift" {
                toutes.formUnion(cles(try String(contentsOf: f, encoding: .utf8)))
            }
        }
        return toutes
    }

    @Test func leLecteurDePhrasesComprendLesValeurs() {
        #expect(Self.cles(#"a(L("Il reste \(max(n, f(2))) min"), L("fin"))"#) == ["Il reste %@ min", "fin"])
        #expect(Self.cles(#"// L("commentaire")"#).isEmpty && Self.cles(#"URL("https")"#).isEmpty)
    }

    /// Deux anglais pour une phrase : la lecture en garde un sans le dire (une fusion en laisse facilement).
    @Test func aucunePhraseNEstTraduiteDeuxFois() throws {
        let texte = try String(contentsOf: Self.racine.appending(path: "Sources/AtelierDashboard/Resources/en.strings"), encoding: .utf8)
        let cles: [String] = texte.components(separatedBy: "\n").compactMap { ligne in
            guard ligne.hasPrefix("\""), let egal = ligne.range(of: "\" = \"") else { return nil }
            return String(ligne[..<egal.lowerBound])
        }
        #expect(cles.count > 1000)
        #expect(Dictionary(grouping: cles, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted() == [])
    }

    @Test func chaquePhraseASonAnglaisEtRienDeTrop() throws {
        let table = try #require(Traduction.lire(Self.racine.appending(path: "Sources/AtelierDashboard/Resources/en.strings")))
        let code = try Self.clesDuCode()
        #expect(code.count > 30, "le relevé du code ne doit pas être vide")
        #expect(code.subtracting(table.keys).sorted() == [], "phrases sans anglais")
        #expect(Set(table.keys).subtracting(code).sorted() == [], "phrases de la table que le code n'écrit plus")
        for (francais, anglais) in table {
            let valeurs = (0..<(francais.components(separatedBy: "%@").count - 1)).map { "<\($0)>" }
            let dite = Phrase.remplir(anglais, valeurs)
            #expect(dite != nil, "« \(francais) » : l'anglais n'a pas les mêmes valeurs")
        }
    }

    // MARK: Aucun texte français hors de `L(…)` (une phrase oubliée resterait en français dans Muro)

    /// Un accent, des guillemets « », une élision, ou un de ces mots. Un mot français seul, sans accent et absent de la liste,
    /// passe : la liste grandit quand on en trouve un.
    private static let francais = #"[éèêëàâùûçôîïœÉÈÀÇ«»]|\b([ldnsjcmLDNSJCM]|[Qq]u)'[a-zà-ü]|(?<![\w./-])(?i:le|la|les|des|du|un|une|est|pas|sur|pour|avec|dans|il|elle|aux|au|jamais|valider|continuer|libre|prise|natif|lecture|raccourcis?|demande|alerte|panne)(?![\w./-])"#

    /// Des appels dont le texte ne va qu'au journal, à un plantage de développement ou à la justification d'une animation.
    private static let jamaisMontre = #"journal|Logger|[Ll]og\??\.|\blog\(|logger|\.(info|error|debug|warning|notice|fault|trace|critical)\(|print\(|NSLog|preconditionFailure|fatalError|assert|precondition\(|debugDescription|secQuand|Mouvement\.sec|\.aucune?\(raison:"#

    /// Ce que le banc d'images et la démonstration dessinent : des données inventées, pas l'interface.
    private static let inventes = ["Capture", "DemoPlugins", "ScenariosDemo"]

    /// Les exceptions. `fichier` vide : partout ; `textes` vide : tout le fichier. Chacune doit encore servir.
    private static let exceptions: [(fichier: String, textes: Set<String>, raison: String)] = [
        ("Design/SurfacesAnimees.swift", [], "justifications des animations, jamais montrées"),
        ("Design/GardeRendu.swift", [], "journal du guetteur de rendu, et un glyphe mesuré"),
        ("", ["natif:%@"], "identifiant d'unité"),
        ("Model/Widget.swift", ["raccourcis"], "identifiant de carte"),
        ("Model/Plugins/Ajout/AccordRegroupe.swift", ["lecture:"], "préfixe d'une capacité"),
        ("UI/Raccourcis/ModuleRaccourcis.swift", ["raccourcis"], "identifiant d'unité"),
        ("Data/ServicesFileClient.swift", ["dégradé"], "mot cherché dans le message d'une sonde"),
        ("Model/Mur/SituationsMur.swift", ["panne"], "identifiant de scénario"),
        ("Model/Mur/ModeleDispositionMur.swift", ["à réécrire"], "marque interne d'une signature"),
        ("Model/Vente/ServiceLicence.swift", ["le"], "clé JSON du serveur de licences"),
        ("Model/Plugins/PlanMaison.swift", ["aeiouyéèêâîôû", "véranda", "pièce", "bibliothèque", "entrée", "séjour", "étage"],
         "noms de pièces reconnus dans les données, pour l'article"),
        ("Model/Raccourcis/ModeleRaccourcis.swift", ["illisibles, rien n'est écrit de notre initiative tant qu'il n'est pas propre."],
         "suite d'une ligne de journal"),
        ("UI/Modules/InscriptionsUnites.swift", ["(Sources/AtelierDashboardApp/ModulesEnregistres.swift), et une épreuve lier l'exécutable."],
         "suite d'un plantage de développement"),
        ("UI/Reglages/ReglagesWidgetsVue.swift", ["la session des Réglages est la leur, sur le même mur"], "écrite pour le développeur"),
        ("Kiosk.swift", ["Atelier Dashboard — écran mural"], "nom de l'assertion d'alimentation, lu par pmset seulement"),
        ("UI/EcranDuMur.swift", ["libre"], "marque enregistrée du choix « fenêtre libre », jamais affichée"),
    ]

    /// Les textes français qu'un fichier écrit hors de `L(`.
    static func oubliees(_ source: String) -> [String] {
        let vues = LexiqueSwift.decouper(source)
        let octets = Array(vues.sansCommentaires.utf8)
        let lignes = vues.sansCommentaires.split(separator: "\n", omittingEmptySubsequences: false)
        func dansL(_ debut: Int) -> Bool {
            var i = debut - 1
            while i >= 0, octets[i] == UInt8(ascii: " ") || octets[i] == UInt8(ascii: "\n") { i -= 1 }
            guard i >= 1, octets[i] == UInt8(ascii: "("), octets[i - 1] == UInt8(ascii: "L") else { return false }
            guard i >= 2 else { return true }
            let avant = Character(UnicodeScalar(octets[i - 2]))
            return !(avant.isLetter || avant.isNumber || avant == "_")
        }
        return vues.litteraux.filter { l in
            !l.brut && !dansL(l.debut) && l.texte.range(of: francais, options: .regularExpression) != nil
                && lignes[l.ligne].range(of: jamaisMontre, options: .regularExpression) == nil
        }.map(\.texte)
    }

    @Test func leLecteurTrouveUnTexteEnDur() {
        #expect(Self.oubliees(#"Text("Aucun compte connecté.") // "déjà vu""#) == ["Aucun compte connecté."])
        #expect(Self.oubliees(#"Text(L("Aucun compte connecté."))"#).isEmpty)
        #expect(Self.oubliees(#"return ok ? "jamais" : L("Valider")"#) == ["jamais"])
        #expect(Self.oubliees(#"Text(L("Il y a \(n) min")); Text("\(n) services en panne")"#) == ["%@ services en panne"])
        #expect(Self.oubliees(#"journal("Écriture refusée"); XL("é")"#).isEmpty)
    }

    @Test func aucunTextePublicNestEcritHorsDeL() throws {
        let base = Self.racine.appending(path: "Sources/AtelierDashboard")
        let fichiers = try #require(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil))
        var servies = Set<String>()
        var lus = 0
        for case let f as URL in fichiers where f.pathExtension == "swift" {
            guard !Self.inventes.contains(where: { f.lastPathComponent.hasPrefix($0) }) else { continue }
            let chemin = String(f.path(percentEncoded: false).split(separator: "Sources/AtelierDashboard/").last ?? "")
            lus += 1
            let restantes = Self.oubliees(try String(contentsOf: f, encoding: .utf8)).filter { texte in
                for (rang, e) in Self.exceptions.enumerated()
                where (e.fichier.isEmpty || e.fichier == chemin) && (e.textes.isEmpty || e.textes.contains(texte)) {
                    servies.insert("\(rang)")
                    return false
                }
                return true
            }
            #expect(restantes == [], "\(chemin)")
        }
        #expect(lus > 100, "le relevé ne doit pas être vide")
        let inutiles = Self.exceptions.indices.filter { !servies.contains("\($0)") }.map { Self.exceptions[$0].raison }
        #expect(inutiles == [], "exceptions qui ne servent plus : à retirer")
    }
}
