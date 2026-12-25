import XCTest
@testable import AtelierDashboard

// Le texte d'un plugin est une DONNÉE. Ce garde lit les SOURCES des vues qui dessinent ce que le plugin a écrit
// et refuse tout ce qui le ferait interpréter (Markdown, texte attribué, image distante, lien, processus,
// NSWorkspace) : un changement qui rouvrirait cette porte rougit ici, avant la revue.
//
// Il lit les fichiers depuis `#filePath` (aucun chemin de disque en dur) et porte ses propres témoins : une
// source mauvaise fabriquée ici DOIT être refusée, une bonne acceptée — sinon le garde ne garde rien.
final class GardeSourcesPluginsTests: XCTestCase {

    /// Les fichiers qui dessinent du texte venu d'un plugin ou la décision à son sujet.
    private static let fichiers = [
        "Sources/AtelierDashboard/UI/Plugins/CartePluginVue.swift",
        "Sources/AtelierDashboard/UI/Plugins/CarteDetailPluginVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/ReglagesPluginsVue.swift",
        // Refonte (PLAN §1.10) : la fiche d'un plugin (ce qu'il déclare, la décision à son sujet) et la page de ses exemplaires.
        "Sources/AtelierDashboard/UI/Reglages/FichePluginVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/ExemplairesPluginVue.swift",
        // La bibliothèque : tout ce qui y montre un texte de plugin.
        "Sources/AtelierDashboard/UI/Reglages/Plugins/ApercuPluginVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/BibliothequeVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/BlocsPlanPlugin.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/ConnecterPluginVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/FicheAjoutVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/GererPluginsVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/GrillePluginsVue.swift",
        "Sources/AtelierDashboard/UI/Reglages/Plugins/PlacerPluginVue.swift",
        // Le module (geste d'une action, aperçu de l'éditeur) : il ouvre par OuvreurRaccourci, jamais par NSWorkspace.
        "Sources/AtelierDashboard/UI/Grille/ModulePlugin.swift",
    ]

    private static var racine: URL {
        // Tests/AtelierDashboardTests/GardeSourcesPluginsTests.swift → racine du dépôt (ou du worktree).
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Ce qui ne doit JAMAIS figurer dans ces sources, hors commentaire.
    static let interdits: [(motif: String, raison: String)] = [
        ("AttributedString", "texte attribué : du Markdown interprété"),
        ("LocalizedStringKey", "clé de localisation : interpole et interprète le Markdown"),
        ("AsyncImage", "image distante : une requête réseau dictée par le plugin"),
        ("Link(", "lien : ouvre une adresse sans le filtre d'actions"),
        ("openURL", "ouvre une adresse sans le filtre d'actions"),
        ("Process(", "un processus lancé par une vue"),
        ("NSWorkspace", "l'ouverture passe par OuvreurRaccourci, derrière le filtre"),
        ("NSAttributedString", "texte attribué"),
        ("markdown", "Markdown"),
        ("WKWebView", "un moteur web"),
        ("URLSession", "un accès réseau depuis une vue"),
        ("Image(nsImage", "image fournie par le code, pas par le catalogue"),
        ("Image(uiImage", "image fournie par le code, pas par le catalogue"),
    ]

    private static let dossierDesPlugins = "NSWorkspace.shared.activateFileViewerSelecting([modele.dossier])"

    /// Les raisons pour lesquelles une source est refusée (vide = acceptée).
    static func problemes(source: String, fichier: String) -> [String] {
        var trouves: [String] = []
        for (i, brut) in source.components(separatedBy: "\n").enumerated() {
            let ligne = brut.trimmingCharacters(in: .whitespaces)
            if ligne.hasPrefix("//") { continue }
            let code = enleverCommentaire(ligne)
            let lieu = "\(fichier):\(i + 1)"
            for (motif, raison) in interdits where code.localizedCaseInsensitiveContains(motif) {
                // La seule exception : montrer dans le Finder le dossier des plugins de l'APPLICATION (un chemin qu'elle
                // choisit, jamais celui que dit un plugin). Toute autre ouverture est refusée.
                if motif == "NSWorkspace", code.contains(dossierDesPlugins) { continue }
                trouves.append("\(lieu) : « \(motif) » — \(raison)")
            }
            for r in codeTextes(code) {
                // Text(verbatim: …) est la seule forme qui prend du texte variable ; Text("littéral") sans
                // interpolation est une constante de l'application.
                if r.hasPrefix("verbatim:") { continue }
                if r.hasPrefix("\"") {
                    let corps = r.dropFirst().prefix { $0 != "\"" }
                    if !corps.contains("\\(") { continue }
                    trouves.append("\(lieu) : Text(\"…\\(…)\") interpole dans une clé de localisation (utiliser Text(verbatim:))")
                    continue
                }
                trouves.append("\(lieu) : Text(\(r.prefix(30))…) prend une valeur non littérale (utiliser Text(verbatim:))")
            }
            // Un littéral interpolé donné à un contrôle est une LocalizedStringKey : même risque que Text.
            for ctrl in ["Button(\"", "Label(\"", "Toggle(\"", "Section(\"", "Picker(\"", "LabeledContent(\""]
            where code.contains(ctrl) {
                if let r = code.range(of: ctrl) {
                    let corps = code[r.upperBound...].prefix { $0 != "\"" }
                    if corps.contains("\\(") { trouves.append("\(lieu) : \(ctrl)…\\(…)) interpole dans une clé de localisation") }
                }
            }
        }
        return trouves
    }

    /// Les débuts de ce qui suit chaque `Text(` dans la ligne (un `Text(` précédé d'une lettre — `AttributedText(` —
    /// n'en est pas un).
    private static func codeTextes(_ ligne: String) -> [String] {
        var sorties: [String] = []
        var depart = ligne.startIndex
        while let r = ligne.range(of: "Text(", range: depart..<ligne.endIndex) {
            depart = r.upperBound
            if r.lowerBound > ligne.startIndex {
                let avant = ligne[ligne.index(before: r.lowerBound)]
                if avant.isLetter || avant.isNumber || avant == "_" { continue }
            }
            sorties.append(String(ligne[r.upperBound...]))
        }
        return sorties
    }

    private static func enleverCommentaire(_ ligne: String) -> String {
        // Un « // » hors d'une chaîne ouvre un commentaire de fin de ligne ; les adresses « https:// » sont dans des chaînes.
        var dansChaine = false
        var precedent: Character = " "
        for (i, c) in ligne.enumerated() {
            if c == "\"" && precedent != "\\" { dansChaine.toggle() }
            if !dansChaine, c == "/", precedent == "/" {
                return String(ligne.prefix(i - 1))
            }
            precedent = c
        }
        return ligne
    }

    // MARK: Les sources réelles

    func testLesVuesDeTextePluginNeLInterpretentJamais() throws {
        for chemin in Self.fichiers {
            let url = Self.racine.appendingPathComponent(chemin)
            let source = try String(contentsOf: url, encoding: .utf8)
            XCTAssertGreaterThan(source.count, 500, "\(chemin) : lu vide, le garde ne garderait rien")
            XCTAssertEqual(Self.problemes(source: source, fichier: chemin), [])
        }
    }

    func testLesVuesLisentDuTexteEnVerbatimEnAssezGrandNombre() throws {
        // Témoin que le garde regarde au bon endroit : ces vues dessinent bien beaucoup de `Text(verbatim:`.
        for chemin in [Self.fichiers[0], "Sources/AtelierDashboard/UI/Reglages/FichePluginVue.swift"] {
            let source = try String(contentsOf: Self.racine.appendingPathComponent(chemin), encoding: .utf8)
            XCTAssertGreaterThan(source.components(separatedBy: "Text(verbatim:").count - 1, 10, chemin)
        }
    }

    /// Un nom de symbole mal écrit dessine un trou sans rien dire : chaque symbole écrit en littéral dans ces
    /// vues existe dans SF Symbols.
    func testLesSymbolesEcritsDansLesVuesExistent() throws {
        let motif = try NSRegularExpression(pattern: #"(?:systemImage|systemName|symbole): "([a-z0-9.]+)""#)
        var vus = Set<String>()
        for chemin in Self.fichiers {
            let source = try String(contentsOf: Self.racine.appendingPathComponent(chemin), encoding: .utf8)
            for m in motif.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                vus.insert(String(source[Range(m.range(at: 1), in: source)!]))
            }
        }
        // La refonte (PLAN §1.10) dessine ses pictogrammes par `IconesReglages` (éprouvé par `IconesReglagesTests`) : il reste peu
        // de symboles littéraux dans ces vues. Le témoin sert à prouver que la lecture trouve ce qui existe, pas à en exiger.
        XCTAssertGreaterThanOrEqual(vus.count, 1)
        for nom in vus.sorted() {
            XCTAssertNotNil(NSImage(systemSymbolName: nom, accessibilityDescription: nil), "« \(nom) » n'est pas un symbole SF")
        }
    }

    // MARK: Témoins du garde lui-même

    func testTemoinPositif_UneSourceMauvaiseEstRefuseeSurChaqueMotif() {
        let mauvaises: [String] = [
            #"Text(plugin.nom)"#,
            #"Text("Bonjour \(plugin.nom)")"#,
            #"let a = try AttributedString(markdown: texte)"#,
            #"Text(LocalizedStringKey(texte))"#,
            #"AsyncImage(url: URL(string: u))"#,
            #"Link("Ouvrir", destination: u)"#,
            #"NSWorkspace.shared.open(u)"#,
            #"NSWorkspace.shared.activateFileViewerSelecting([plugin.chemin])"#,
            #"let p = Process()  // Process("#,
            #"Button("Ouvrir \(nom)") { }"#,
            #"Label("Nom \(nom)", systemImage: "link")"#,
            #"URLSession.shared.data(from: u)"#,
            #"@Environment(\.openURL) var ouvrir"#,
            #"let t = texte.markdown"#,
        ]
        for m in mauvaises {
            XCTAssertFalse(Self.problemes(source: m, fichier: "synthetique").isEmpty, "accepté à tort : \(m)")
        }
    }

    func testTemoinNegatif_UneBonneSourceEstAcceptee() {
        let bonnes: [String] = [
            #"Text(verbatim: presentation.nom).font(.caption)"#,
            #"Text("Un plugin ajoute un widget au mur.")"#,
            #"Button { Task { await modele.oublier(id) } } label: { Text("Oublier mon accord") }"#,
            #"Label("Relire le dossier", systemImage: "arrow.clockwise")"#,
            #"NSWorkspace.shared.activateFileViewerSelecting([modele.dossier])"#,
            #"// Text(plugin.nom) dans un commentaire"#,
            #"let u = "https://exemple.fr"  // une adresse dans une chaîne"#,
            #".accessibilityLabel(Text(verbatim: "\(a), \(b)"))"#,
            #"Label { Text(verbatim: c) } icon: { Image(systemName: "xmark") }"#,
            #"MonText(variable)"#,
        ]
        for b in bonnes {
            XCTAssertEqual(Self.problemes(source: b, fichier: "synthetique"), [], "refusé à tort : \(b)")
        }
    }
}
