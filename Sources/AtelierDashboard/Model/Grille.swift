import Foundation
import MonitorEngine

// MARK: - La grille du mur : géométrie des cases, pure et sans état
//
// Depuis R2 (D5') le mur n'est plus PLACÉ par un score d'importance : la personne range ses widgets (`DispositionMur`,
// une page et une case chacun) et seules les alertes déplacent quelque chose (`Alertes`). Ce fichier ne garde
// que ce qui reste vrai quelle que soit la disposition : l'identité d'un widget, un placement, les bandes de
// cartes à hauteur naturelle, et les tests de case (tient, chevauche).

/// Ce qui identifie un widget posé sur le mur : un natif, ou UN EXEMPLAIRE d'un plugin de données (P4,
/// `plugins/<id>/plugin.json` ; V1 §1.1 : le même plugin peut être posé plusieurs fois, chaque exemplaire avec ses
/// réglages). Les raccourcis ne sont plus des widgets du mur (R1 : ce sont les boutons de l'en-tête). Un plugin ne
/// peut pas se faire passer pour un natif : l'identité d'un plugin est son dossier, préfixée `plugin.`.
/// `package` depuis P2d (le type seul) : l'alerte d'une unité d'un module séparé (les agents) nomme sa tuile.
public enum WidgetRef: Hashable, Sendable {
    case natif(WidgetKind)
    /// `(dossier du plugin, exemplaire)`. L'exemplaire « principal » est celui d'un plugin que personne n'a dupliqué.
    case plugin(String, exemplaire: String)

    /// Le plugin posé une seule fois : son exemplaire principal.
    static func pluginPrincipal(_ id: String) -> WidgetRef { .plugin(id, exemplaire: ExemplairePlugin.principal) }

    /// Clé stable : celle du fichier de disposition et du tri (`natif.sales`, `plugin.horloge-atelier#principal`).
    var cle: String {
        switch self {
        case .natif(let kind): return "natif.\(kind.rawValue)"
        case .plugin(let id, let exemplaire): return "plugin.\(id)#\(exemplaire)"
        }
    }

    /// L'inverse de `cle`. `nil` pour un widget que ce Dashboard ne connaît pas (un natif d'une version plus
    /// récente) ou pour un identifiant de plugin que le contrat refuserait : la disposition le laisse de côté et
    /// le dit (`DispositionMur.lire`). Un plugin désinstallé, lui, reste lisible : sa place est gardée de côté
    /// par le modèle du mur tant que le plugin n'est pas là (`ModeleDispositionMur`).
    ///
    /// ⚠ Migration (V1 §1.1) : un fichier de version 1 écrit `plugin.<id>` sans exemplaire ; il est lu comme
    /// `plugin.<id>#principal`, et le mur le réécrit sous sa nouvelle clé (`ModeleDispositionMur.charger`).
    init?(cle: String) {
        if cle.hasPrefix("natif."), let kind = WidgetKind(rawValue: String(cle.dropFirst("natif.".count))) {
            self = .natif(kind)
        } else if cle.hasPrefix("plugin.") {
            let reste = String(cle.dropFirst("plugin.".count))
            let morceaux = reste.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard ManifestePlugin.idValide(morceaux[0]) else { return nil }
            if morceaux.count == 1 {
                self = .plugin(morceaux[0], exemplaire: ExemplairePlugin.principal)
            } else if ExemplairePlugin.idValide(morceaux[1]) {
                self = .plugin(morceaux[0], exemplaire: morceaux[1])
            } else {
                return nil
            }
        } else {
            return nil
        }
    }

    /// Le dossier du plugin, pour un plugin.
    var idPlugin: String? {
        if case .plugin(let id, _) = self { return id }
        return nil
    }

    /// `true` pour une clé de version 1 (`plugin.<id>` sans exemplaire) : elle sera réécrite.
    static func estCleDePluginSansExemplaire(_ cle: String) -> Bool {
        cle.hasPrefix("plugin.") && !cle.contains("#")
    }

    /// Le widget est-il un plugin ?
    var estPlugin: Bool {
        if case .plugin = self { return true }
        return false
    }
}

extension WidgetRef: Codable {
    // `package` : témoins d'une conformité d'un type `package` (le compilateur l'exige).
    public init(from decoder: Decoder) throws {
        let cle = try decoder.singleValueContainer().decode(String.self)
        guard let ref = WidgetRef(cle: cle) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "widget inconnu : \(cle)"))
        }
        self = ref
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(cle)
    }
}

/// Où un widget est posé : sa forme et sa case d'origine (colonne et ligne depuis 0). La PAGE est dans la
/// disposition (`PoseWidget.page`) : une `GrilleVue` dessine les placements d'une page.
struct Placement: Equatable, Sendable, Identifiable {
    var ref: WidgetRef
    var forme: Forme
    var colonne: Int
    var ligne: Int
    /// Les cases réellement couvertes quand la carte est ÉTIRÉE au-delà de sa forme (un écran d'une autre forme que la
    /// référence, `AdaptationMur.remplir`). `nil` : celles de sa forme.
    var etendue: Etendue? = nil

    var id: WidgetRef { ref }
    var cases: (colonnes: Int, lignes: Int) { etendue.map { ($0.colonnes, $0.lignes) } ?? forme.cases }
}

/// Un rectangle de cases.
public struct Etendue: Equatable, Sendable {
    public var colonnes: Int
    public var lignes: Int

    public init(colonnes: Int, lignes: Int) { self.colonnes = colonnes; self.lignes = lignes }

    /// Le plafond d'un widget qui n'en déclare pas : la plus grande place où le mur l'agrandit de lui-même.
    public static let plafondParDefaut = Etendue(colonnes: 2, lignes: 2)

    func contient(_ forme: Forme) -> Bool { forme.cases.colonnes <= colonnes && forme.cases.lignes <= lignes }
}

/// Un empilement vertical de tuiles qui gardent leur hauteur naturelle (voir `Grille.bandes`).
struct Bande: Equatable, Sendable {
    var colonne: Int
    /// Ligne de la case la plus haute de la bande.
    var ligne: Int
    /// Largeur de la bande, en colonnes.
    var largeur: Int
    /// Hauteur RÉSERVÉE à la bande, en lignes : de la case de la première tuile jusqu'à la première case
    /// occupée par un autre widget sous elle, ou le bas de la grille (`Grille.bandes`).
    var lignes: Int
    /// Les widgets de haut en bas.
    var refs: [WidgetRef]
}

// MARK: - Arithmétique des cases : jamais de débordement

// Une pose vient d'un FICHIER (`mur.json`) que n'importe quel éditeur ou outil peut écrire : `"colonne":
// 9223372036854775807` est un entier valide. Une addition `colonne + largeur` sur cette valeur plantait le
// Dashboard (trap de débordement, revue Codex du 09/11, MED 4). Règle : aucune somme ni différence sur une
// coordonnée lue d'un fichier sans passer par ces deux opérations, qui SATURENT au lieu de déborder, ou par
// une comparaison qui n'additionne pas (`colonne <= colonnes - largeur`, où les deux termes sont petits).
extension Int {
    /// `self + autre`, ramené à `Int.max` / `Int.min` au lieu de déborder.
    func ajoutSature(_ autre: Int) -> Int {
        let (somme, deborde) = addingReportingOverflow(autre)
        return deborde ? (autre > 0 ? Int.max : Int.min) : somme
    }

    /// `|self - autre|`, ramené à `Int.max` au lieu de déborder (`abs(Int.min)` plante aussi).
    func ecartSature(_ autre: Int) -> Int {
        let (difference, deborde) = subtractingReportingOverflow(autre)
        return deborde ? Int.max : Int(clamping: difference.magnitude)
    }
}

enum Grille {

    /// Les tuiles qui GARDENT leur hauteur naturelle (rendu rail, `Forme.rendHeros == false`), regroupées en
    /// bandes verticales : mêmes colonnes, lignes consécutives. Dans une bande les tuiles s'empilent de
    /// haut en bas, séparées par la gouttière, comme le rail d'avant la grille : une tuile qui mesure 186 pt
    /// (la caisse) ne laisse pas un trou ni ne mord sur sa voisine, à la différence d'une case de 174 pt.
    /// Les formes qui remplissent leur case (rendu héros) n'ont pas de bande : elles occupent leur cadre.
    ///
    /// La bande RÉSERVE aussi les cases libres sous sa dernière tuile, jusqu'à la première occupée ou au bas
    /// de la grille : le rail d'avant la grille occupait toute la hauteur, et une carte à contenu flexible
    /// (le placeholder « Connexion aux services… », qui se termine par un `Spacer`) s'y étirait. Cette
    /// fidélité est voulue en P1 (le mur ne change pas) ; elle se rediscute quand un widget flexible aura sa
    /// propre forme.
    ///
    /// `enBande` dit quels placements gardent leur hauteur naturelle (par défaut le rendu rail,
    /// `!rendHeros`) : un module qui remplit sa case (`HauteurDeVue.cadre`) n'est pas empilé, il occupe
    /// SON cadre, mais ses cases comptent comme occupées pour la réserve.
    static func bandes(_ places: [Placement], geometrie: GeometrieGrille = .mur,
                       enBande: (Placement) -> Bool = { !$0.forme.rendHeros }) -> [Bande] {
        // Une tuile hors de la grille n'a pas de bande : sans ce filtre, une ligne lue d'un fichier à `Int.min`
        // ferait compter `bas += 1` jusqu'au bas de la grille depuis 2^63 cases en dessous (un gel, pas un trap).
        let tuiles = places
            .filter(enBande)
            .filter { tient($0.forme, colonne: $0.colonne, ligne: $0.ligne, geometrie: geometrie) }
            .sorted { ($0.colonne, $0.ligne, $0.ref.cle) < ($1.colonne, $1.ligne, $1.ref.cle) }
        var sortie: [Bande] = []
        var prochaineLigne = 0
        for t in tuiles {
            let largeur = t.cases.colonnes
            let bas = t.ligne.ajoutSature(t.cases.lignes)
            if let derniere = sortie.last, derniere.colonne == t.colonne, derniere.largeur == largeur,
               prochaineLigne == t.ligne {
                sortie[sortie.count - 1].refs.append(t.ref)
                sortie[sortie.count - 1].lignes = bas.ecartSature(derniere.ligne)
            } else {
                sortie.append(Bande(colonne: t.colonne, ligne: t.ligne, largeur: largeur,
                                    lignes: t.cases.lignes, refs: [t.ref]))
            }
            prochaineLigne = bas
        }

        // Cases prises par un widget, hors de la bande elle-même.
        func occupee(_ colonne: Int, _ ligne: Int) -> Bool {
            places.contains { p in
                let (w, h) = p.cases
                return (p.colonne..<p.colonne.ajoutSature(w)).contains(colonne)
                    && (p.ligne..<p.ligne.ajoutSature(h)).contains(ligne)
            }
        }
        for i in sortie.indices {
            var bas = sortie[i].ligne.ajoutSature(sortie[i].lignes)
            while bas < geometrie.lignes,
                  (sortie[i].colonne..<sortie[i].colonne.ajoutSature(sortie[i].largeur)).allSatisfy({ !occupee($0, bas) }) {
                bas += 1
            }
            sortie[i].lignes = bas.ecartSature(sortie[i].ligne)
        }
        return sortie
    }

    // MARK: - Les cases

    /// La forme posée à (`colonne`, `ligne`) tient-elle dans la grille ?
    static func tient(_ forme: Forme, colonne: Int, ligne: Int, geometrie: GeometrieGrille = .mur) -> Bool {
        let (largeur, hauteur) = forme.cases
        // Jamais `colonne + largeur` : `colonne` vient d'un fichier et peut valoir `Int.max`.
        return colonne >= 0 && ligne >= 0 && colonne <= geometrie.colonnes - largeur && ligne <= geometrie.lignes - hauteur
    }

    /// Deux formes posées chacune à sa case se recouvrent-elles ?
    static func chevauchent(_ a: Forme, _ ca: Int, _ la: Int, _ b: Forme, _ cb: Int, _ lb: Int) -> Bool {
        let (wa, ha) = a.cases, (wb, hb) = b.cases
        return ca < cb.ajoutSature(wb) && cb < ca.ajoutSature(wa) && la < lb.ajoutSature(hb) && lb < la.ajoutSature(ha)
    }

    /// Une forme tient-elle dans un rectangle de `colonnes` × `lignes` cases ?
    static func tientDans(_ forme: Forme, colonnes: Int, lignes: Int) -> Bool {
        forme.cases.colonnes <= colonnes && forme.cases.lignes <= lignes
    }

    // MARK: - La hauteur d'une bande (P4b)

    /// Les hauteurs des tuiles d'une bande empilée (de haut en bas), dans `disponible` points avec `ecart` entre deux tuiles.
    /// Pur, testé (`PartageHauteurBandeTests`).
    ///
    /// - `naturelles` : la hauteur que chaque tuile prend seule (sa hauteur idéale ; pour une tuile bornée, celle de tout son
    ///   contenu) ;
    /// - `manques` : ce qu'il manque à chacune pour montrer TOUT son contenu (0 : elle montre tout) ;
    /// - `bornees` : celles qui cèdent quand la bande est trop courte (la liste des rendez-vous) ;
    /// - `extensibles` : celles qui PEUVENT grandir (défaut : toutes). Une tuile prévue sur une ligne (la barre musique
    ///   compacte) ne l'est pas : étirée, elle devenait une grande carte vide (mur de démo public, 01/12).
    ///
    /// Hauteur LIBRE (la bande descend jusqu'au bas du héros, ses tuiles n'y arrivent pas) : parmi les tuiles extensibles,
    /// celle qui a le plus de contenu à montrer prend le surplus d'abord, jusqu'à ce qu'elle montre tout, puis la suivante ;
    /// le reste se partage à parts égales entre elles. Elles arrivent alors au bas de la bande (capture du mur public, 01/12 :
    /// ≈ 170 px de vide sous la colonne de droite). Aucune extensible : le vide reste en bas. Pas de hauteur libre : chaque
    /// tuile garde sa hauteur naturelle, et si la bande est trop courte, les tuiles bornées cèdent la place qui manque (en
    /// partant du bas), comme la pile d'avant.
    static func partagerHauteur(naturelles: [CGFloat], manques: [CGFloat]? = nil, bornees: [Bool]? = nil,
                                extensibles: [Bool]? = nil, disponible: CGFloat, ecart: CGFloat) -> [CGFloat] {
        let n = naturelles.count
        guard n > 0 else { return [] }
        let manques = (manques ?? []).count == n ? manques! : Array(repeating: 0, count: n)
        let bornees = (bornees ?? []).count == n ? bornees! : Array(repeating: false, count: n)
        let extensibles = (extensibles ?? []).count == n ? extensibles! : Array(repeating: true, count: n)
        var hauteurs = naturelles.map { max(0, $0) }
        let libre = disponible - hauteurs.reduce(0, +) - CGFloat(n - 1) * ecart
        if libre < 0 {
            var trop = -libre
            for i in (0..<n).reversed() where bornees[i] && trop > 0 {
                let cede = min(trop, hauteurs[i])
                hauteurs[i] -= cede; trop -= cede
            }
            return hauteurs
        }
        var reste = libre
        // Le plus de contenu caché d'abord ; à égalité, la plus haute dans la bande.
        for i in (0..<n).sorted(by: { (manques[$0], -$0) > (manques[$1], -$1) })
        where extensibles[i] && manques[i] > 0 && reste > 0 {
            let pris = min(reste, manques[i])
            hauteurs[i] += pris; reste -= pris
        }
        let nExtensibles = extensibles.filter { $0 }.count
        if reste > 0 && nExtensibles > 0 {
            for i in 0..<n where extensibles[i] { hauteurs[i] += reste / CGFloat(nExtensibles) }
        }
        return hauteurs
    }
}
