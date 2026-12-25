// RecherchePlugins.swift
//
// Chercher un plugin, dans la bibliothèque et parmi ceux de ce Mac à la fois. Pur : l'index est déjà là (`LecteurCatalogue`), les
// mots cherchés ne sortent jamais du Mac.
//
// Chaque mot de la question doit se retrouver quelque part dans la fiche (nom, mots clés, auteur, description), dans l'une ou
// l'autre langue, sans accent ni casse. Un début de mot suffit (on cherche en tapant) ; une faute est tolérée à partir de quatre
// lettres, deux à partir de huit. L'ordre ne dépend que de la question et des fiches, jamais de leur ordre d'arrivée.

import Foundation

public struct PluginCherchable: Equatable, Sendable, Identifiable {
    public let id: String
    public let nom: String
    /// Ses noms dans les deux langues : on trouve « Météo » en cherchant « weather ».
    public let autresNoms: [String]
    public let auteur: String
    public let descriptions: [String]
    public let motsCles: [String]
    /// Présent dans le dossier des plugins de ce Mac.
    public let installe: Bool
    /// Publié dans la bibliothèque.
    public let publie: Bool

    public init(id: String, nom: String, autresNoms: [String] = [], auteur: String = "", descriptions: [String] = [],
                motsCles: [String] = [], installe: Bool, publie: Bool) {
        self.id = id; self.nom = nom; self.autresNoms = autresNoms; self.auteur = auteur; self.descriptions = descriptions; self.motsCles = motsCles
        self.installe = installe; self.publie = publie
    }

    /// L'index et les plugins de ce Mac (identifiant → nom de leur manifeste), chacun une seule fois. Le nom d'un plugin présent
    /// est celui que la personne connaît.
    public static func reunir(index: IndexCatalogue?, installes: [String: String]) -> [PluginCherchable] {
        let publies = (index?.fiches ?? []).map { f in
            PluginCherchable(id: f.id, nom: installes[f.id] ?? f.nom.enService, autresNoms: [f.nom.fr, f.nom.en], auteur: f.auteur,
                             descriptions: [f.description.fr, f.description.en], motsCles: f.motsCles.fr + f.motsCles.en,
                             installe: installes[f.id] != nil, publie: true)
        }
        let connus = Set(publies.map(\.id))
        return publies + installes.filter { !connus.contains($0.key) }.map { PluginCherchable(id: $0.key, nom: $0.value, installe: true, publie: false) }
    }
}

public enum RecherchePlugins {
    /// Au-delà, le reste de la question est ignoré : personne ne tape dix mots, et chaque mot parcourt toute la bibliothèque.
    static let motsMax = 8, longueurMax = 100

    /// Les plugins qui répondent, le meilleur d'abord ; tous, par nom, pour une question vide.
    public static func chercher(_ question: String, dans plugins: [PluginCherchable]) -> [PluginCherchable] {
        Preparee(plugins).chercher(question)
    }

    /// Les textes déjà découpés et pliés : plier mille fiches à chaque lettre tapée prenait l'essentiel du temps. Les fiches se partagent
    /// UN vocabulaire : « maison » écrit dans trois cents descriptions n'est comparé qu'une fois par frappe.
    public struct Preparee: Sendable {
        private struct Entree: Sendable {
            let plugin: PluginCherchable
            let nom: String
        }

        private let entrees: [Entree]
        private let vocabulaire: [Mot]
        /// Pour chaque mot du vocabulaire, les fiches qui le portent et le poids du meilleur champ où il est.
        private let porteurs: [[(rang: Int, poids: Int)]]

        public init(_ plugins: [PluginCherchable]) {
            var triees: [Entree] = plugins.map { p in Entree(plugin: p, nom: plier(p.nom)) }
            triees.sort { (a: Entree, b: Entree) -> Bool in a.nom == b.nom ? a.plugin.id < b.plugin.id : a.nom < b.nom }
            var numeros: [[Character]: Int] = [:], vocabulaire: [Mot] = [], porteurs: [[(rang: Int, poids: Int)]] = []
            for (rang, e) in triees.enumerated() {
                let p = e.plugin
                // Du champ le plus lourd au plus léger : la première place d'un mot dans une fiche est la meilleure.
                let champs: [(Int, [String])] = [(8, [p.nom] + p.autresNoms), (6, p.motsCles), (4, [p.auteur]), (2, p.descriptions)]
                for (poids, textes) in champs {
                    for lettres in textes.flatMap(decouper) {
                        let n = numeros[lettres] ?? vocabulaire.count
                        if n == vocabulaire.count { numeros[lettres] = n; vocabulaire.append(Mot(lettres)); porteurs.append([]) }
                        if porteurs[n].last?.rang != rang { porteurs[n].append((rang, poids)) }
                    }
                }
            }
            entrees = triees
            self.vocabulaire = vocabulaire
            self.porteurs = porteurs
        }

        public func chercher(_ question: String) -> [PluginCherchable] {
            let mots = decouper(String(question.prefix(longueurMax))).prefix(motsMax).map(Mot.init)
            guard !mots.isEmpty else { return entrees.map(\.plugin) }
            var totaux: [Int: Int]?
            for mot in mots {
                var meilleures: [Int: Int] = [:]
                for (n, m) in vocabulaire.enumerated() where mot.peutRessembler(a: m) {
                    let r = ressemblance(mot.lettres, m.lettres)
                    guard r > 0 else { continue }
                    for (rang, poids) in porteurs[n] where poids * r > meilleures[rang] ?? 0 { meilleures[rang] = poids * r }
                }
                // Tous les mots sont demandés : une fiche qui en manque un sort.
                if let avant = totaux {
                    var communs: [Int: Int] = [:]
                    for (rang, note) in meilleures { if let deja = avant[rang] { communs[rang] = deja + note } }
                    totaux = communs
                } else {
                    totaux = meilleures
                }
            }
            let notes: [(rang: Int, note: Int)] = (totaux ?? [:]).map { (rang: $0.key, note: $0.value) }
            // Les fiches sont déjà par nom : à note égale, leur rang départage.
            return notes.sorted { $0.note == $1.note ? $0.rang < $1.rang : $0.note > $1.note }.map { entrees[$0.rang].plugin }
        }
    }

    /// Un mot et l'ensemble de ses lettres, un bit par lettre (deux lettres peuvent partager le leur). Une faute ne rattrape qu'UNE
    /// lettre absente : un mot à qui il en manque plus que de fautes permises est écarté sans être comparé.
    struct Mot: Sendable {
        let lettres: [Character]
        let masque: UInt64

        init(_ lettres: [Character]) {
            self.lettres = lettres
            // Par `hashValue`, égal pour deux écritures de la même lettre, comme le `==` qui les compare ensuite.
            masque = lettres.reduce(0) { $0 | (1 << UInt64($1.hashValue & 63)) }
        }

        func peutRessembler(a mot: Mot) -> Bool {
            (masque & ~mot.masque).nonzeroBitCount <= fautesPermises(lettres.count)
        }
    }

    static func fautesPermises(_ longueur: Int) -> Int { longueur >= 8 ? 2 : longueur >= 4 ? 1 : 0 }

    /// 4 : le même mot ; 3 : son début ; 2 : une faute légère ; 1 : au milieu d'un mot ; 0 : rien à voir.
    static func ressemblance(_ cherche: [Character], _ mot: [Character]) -> Int {
        if cherche == mot { return 4 }
        if mot.starts(with: cherche) { return 3 }
        let permis = fautesPermises(cherche.count)
        if permis > 0 {
            // Le mot entier, ou son début seul : « domotq » pendant qu'on tape « domotique ».
            if distance(cherche, mot, max: permis) || distance(cherche, Array(mot.prefix(cherche.count)), max: permis) { return 2 }
        }
        if cherche.count >= 3, mot.count > cherche.count,
           (0...(mot.count - cherche.count)).contains(where: { Array(mot[$0..<$0 + cherche.count]) == cherche }) { return 1 }
        return 0
    }

    /// Au plus `max` lettres oubliées, ajoutées, changées, ou voisines échangées.
    static func distance(_ a: [Character], _ b: [Character], max: Int) -> Bool {
        guard abs(a.count - b.count) <= max, !b.isEmpty else { return false }
        var avant: [Int] = [], ligne = Array(0...b.count)
        for i in 1...a.count {
            var suivante = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                suivante[j] = Swift.min(ligne[j] + 1, suivante[j - 1] + 1, ligne[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { suivante[j] = Swift.min(suivante[j], avant[j - 2] + 1) }
            }
            if suivante.min()! > max { return false }
            (avant, ligne) = (ligne, suivante)
        }
        return ligne[b.count] <= max
    }

    static func decouper(_ s: String) -> [[Character]] {
        plier(s).split { !$0.isLetter && !$0.isNumber }.map(Array.init)
    }

    /// Sans accent, casse ni largeur ; `œ` et `æ` ne sont pas des accents pour Foundation.
    static func plier(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae")
    }
}
