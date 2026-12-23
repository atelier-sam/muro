import CoreGraphics
import Foundation
import MonitorEngine

// MARK: - La mise en page des cartes de plugin : PURE, testée sans SwiftUI
//
// Les cinq composants dans leurs formes (`ComposantPlugin.formesSupportees`). Le plan dit combien de lignes tiennent, quelle taille de police,
// combien d'actions : la vue (`CartePluginVue`) ne fait que dessiner ce qu'il a décidé, avec les mesures
// d'ici. Les tailles de police suivent celles des autres tuiles du mur (12 à 18 pt dans le rail, plus gros
// dans les grandes cases) ; la règle « rien sous 22 pt » est celle des CARTES plein écran, pas des tuiles.
//
// Tout texte venu du plugin est une DONNÉE, déjà assainie et bornée par le contrat (`TextePlugin.Borne`) : le
// plan ne fait qu'ajouter la borne d'AFFICHAGE (lignes, ellipse), jamais une interprétation.

enum PlanCartePlugin {

    /// Marge intérieure de la carte : celle de la tuile native de la même forme (`Forme.margeTuile`), pour que les
    /// textes d'une colonne mêlant natifs et plugins s'alignent.
    static func marge(_ forme: Forme) -> CGFloat { forme.margeTuile }
    /// Hauteur de l'en-tête (nom du plugin + pastille) et de l'écart qui le sépare du contenu.
    static let enTete: CGFloat = 26
    /// Les formes qui portent des boutons d'action : celles qui ont la hauteur d'une rangée de plus. Dans les
    /// autres, les actions ne sont pas montrées (la fenêtre de Réglages les liste).
    static let formesAvecActions: Set<Forme> = [.tall, .large, .full]
    static let actionsMax = 3
    static let hauteurActions: CGFloat = 44

    static func hauteurUtile(_ forme: Forme, grille: GeometrieGrille = .mur) -> CGFloat {
        forme.taille(grille: grille).height - 2 * marge(forme) - enTete
    }

    static func largeurUtile(_ forme: Forme, grille: GeometrieGrille = .mur) -> CGFloat {
        forme.taille(grille: grille).width - 2 * marge(forme)
    }

    /// Combien d'actions la forme montre.
    static func actionsVisibles(forme: Forme, accordees: Int) -> Int {
        formesAvecActions.contains(forme) ? min(accordees, actionsMax) : 0
    }

    /// Les versions d'un texte d'UNE ligne, de la plus longue à la plus courte : coupé avant chaque « · » (en partant de
    /// la fin), puis, si `auxMots`, avant chaque espace de son premier morceau. La vue montre la plus longue qui tient,
    /// jamais un mot tronqué. En petite case, « CAISSE SQUARE · ATELIER » s'écrivait « CAISSE SQUA… » et
    /// « moy. 95 €/j · 1 640 € sur 2 000 € ce mois » « moy. 95 €/j · 1640 € s… » (captures V3, 25/11). Les coupes
    /// suivent le texte tel qu'il arrive : aucune espace n'est réécrite, celles des bords sont retirées.
    static func replis(_ texte: String, auxMots: Bool) -> [String] {
        let net = texte.trimmingCharacters(in: .whitespaces)
        var versions = [net]
        // Avant chaque point médian, de droite à gauche : « A · B · C », « A · B », « A ».
        for point in net.indices.reversed() where net[point] == "·" {
            versions.append(String(net[..<point]).trimmingCharacters(in: .whitespaces))
        }
        if auxMots, let premier = versions.last {
            // Avant chaque espace du premier morceau (U+00A0 et U+202F comprises : une espace insécable ne se coupe
            // pas au mur, mais un nom trop long doit bien finir par tenir).
            for espace in premier.indices.reversed() where premier[espace].isWhitespace {
                versions.append(String(premier[..<espace]).trimmingCharacters(in: .whitespaces))
            }
        }
        var vues = Set<String>()
        return versions.filter { !$0.isEmpty && vues.insert($0).inserted }
    }

    // MARK: stat

    struct GabaritStat: Equatable {
        var valeur: CGFloat
        var libelle: CGFloat
        var detail: CGFloat
        var lignesLibelle: Int
        var lignesDetail: Int
        /// La valeur à gauche, le texte à droite (formes basses et larges) ; sinon empilés.
        var horizontal: Bool
        /// La tendance dite en mots (« En hausse ») à côté de la flèche.
        var tendanceEnMots: Bool
    }

    static func stat(_ forme: Forme) -> GabaritStat {
        switch forme {
        // `colonne` n'est jamais servie à un plugin (`FormesPlugin`) : elle prend le gabarit de sa largeur, la petite case.
        case .small, .colonne:  GabaritStat(valeur: 46, libelle: 14, detail: 12, lignesLibelle: 2, lignesDetail: 1, horizontal: false, tendanceEnMots: false)
        case .medium: GabaritStat(valeur: 60, libelle: 17, detail: 14, lignesLibelle: 2, lignesDetail: 2, horizontal: true, tendanceEnMots: false)
        case .wide:   GabaritStat(valeur: 72, libelle: 20, detail: 15, lignesLibelle: 2, lignesDetail: 2, horizontal: true, tendanceEnMots: true)
        case .tall:   GabaritStat(valeur: 84, libelle: 20, detail: 16, lignesLibelle: 3, lignesDetail: 4, horizontal: false, tendanceEnMots: true)
        case .large:  GabaritStat(valeur: 110, libelle: 24, detail: 18, lignesLibelle: 2, lignesDetail: 3, horizontal: false, tendanceEnMots: true)
        case .full:   GabaritStat(valeur: 130, libelle: 28, detail: 20, lignesLibelle: 2, lignesDetail: 3, horizontal: true, tendanceEnMots: true)
        }
    }

    // MARK: gauge

    enum DispositionJauge: Equatable {
        /// Un anneau, sa valeur au centre, son libellé dessous.
        case anneau(diametre: CGFloat)
        /// Une barre horizontale, la valeur à gauche.
        case barre
        /// Un anneau à gauche, le texte à droite.
        case anneauEtTexte(diametre: CGFloat)
    }

    static func jauge(_ forme: Forme) -> DispositionJauge {
        switch forme {
        case .small, .colonne: .anneau(diametre: 84)
        case .medium, .wide: .barre
        case .tall: .anneau(diametre: 190)
        case .large: .anneauEtTexte(diametre: 210)
        case .full: .anneauEtTexte(diametre: 210)
        }
    }

    // MARK: status

    struct GabaritEtat: Equatable {
        var pictogramme: CGFloat
        var titre: CGFloat
        var message: CGFloat
        var lignesTitre: Int
        var lignesMessage: Int
        var horizontal: Bool
    }

    static func etat(_ forme: Forme) -> GabaritEtat {
        switch forme {
        case .small, .colonne:  GabaritEtat(pictogramme: 40, titre: 16, message: 0, lignesTitre: 3, lignesMessage: 0, horizontal: false)
        case .medium: GabaritEtat(pictogramme: 52, titre: 21, message: 15, lignesTitre: 2, lignesMessage: 2, horizontal: true)
        case .wide:   GabaritEtat(pictogramme: 60, titre: 26, message: 17, lignesTitre: 2, lignesMessage: 2, horizontal: true)
        case .tall:   GabaritEtat(pictogramme: 92, titre: 26, message: 18, lignesTitre: 3, lignesMessage: 6, horizontal: false)
        case .large:  GabaritEtat(pictogramme: 104, titre: 30, message: 20, lignesTitre: 2, lignesMessage: 5, horizontal: true)
        case .full:   GabaritEtat(pictogramme: 120, titre: 34, message: 22, lignesTitre: 2, lignesMessage: 5, horizontal: true)
        }
    }

    // MARK: list

    struct GabaritListe: Equatable {
        var colonnes: Int
        var lignesParColonne: Int
        var police: CGFloat
        var hauteurLigne: CGFloat
        /// Combien de lignes sont dessinées, sur combien il y en a (`reste` = « et N autres »).
        var visibles: Int
        var reste: Int
    }

    static func liste(forme: Forme, nombre: Int, avecActions: Bool = false, avecTitre: Bool = false,
                      grille: GeometrieGrille = .mur) -> GabaritListe {
        let police: CGFloat = forme == .full ? 17 : 15
        let ligne: CGFloat = forme == .full ? 32 : 28
        let colonnes = (forme == .wide || forme == .full) ? 2 : 1
        var hauteur = hauteurUtile(forme, grille: grille)
        if avecActions { hauteur -= hauteurActions }
        if avecTitre { hauteur -= ligne }
        // La phrase « et N autres » prend une ligne quand tout ne tient pas : on la réserve d'abord, puis on
        // rend la place si finalement tout tient.
        let parColonne = max(1, Int(hauteur / ligne))
        let capacite = colonnes * parColonne
        if nombre <= capacite {
            // Tout tient : les colonnes se partagent les lignes (3 + 2, jamais 5 + 0 avec la moitié du bandeau vide), et
            // sous quatre lignes une seule colonne occupe toute la largeur.
            let cols = colonnes > 1 && nombre < 4 ? 1 : colonnes
            let par = cols == 1 ? max(1, nombre) : max(1, (nombre + cols - 1) / cols)
            return GabaritListe(colonnes: cols, lignesParColonne: par, police: police, hauteurLigne: ligne,
                                visibles: nombre, reste: 0)
        }
        let parColonneAvecReste = max(1, Int((hauteur - ligne) / ligne))
        let visibles = colonnes * parColonneAvecReste
        return GabaritListe(colonnes: colonnes, lignesParColonne: parColonneAvecReste, police: police, hauteurLigne: ligne,
                            visibles: min(visibles, nombre), reste: max(0, nombre - visibles))
    }

    // MARK: text

    struct GabaritTexte: Equatable {
        var police: CGFloat
        var lignes: Int
        var lignesTitre: Int
        var policeTitre: CGFloat
    }

    static func texte(_ forme: Forme, avecActions: Bool = false, avecTitre: Bool = false,
                      grille: GeometrieGrille = .mur) -> GabaritTexte {
        let police: CGFloat
        let policeTitre: CGFloat
        switch forme {
        case .small, .medium, .colonne: police = 15; policeTitre = 16
        case .wide: police = 16; policeTitre = 18
        case .tall: police = 18; policeTitre = 20
        case .large: police = 19; policeTitre = 22
        case .full: police = 22; policeTitre = 24
        }
        var hauteur = hauteurUtile(forme, grille: grille) - (avecTitre ? policeTitre * 1.5 : 0)
        if avecActions { hauteur -= hauteurActions }
        let lignes = max(1, Int(hauteur / (police * 1.35)))
        return GabaritTexte(police: police, lignes: lignes, lignesTitre: 1, policeTitre: policeTitre)
    }

    // MARK: Pictogrammes et mots

    static func pictogramme(_ s: StatutPlugin) -> String {
        switch s {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .fail: "xmark.octagon.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }

    static func mot(_ s: StatutPlugin) -> String {
        switch s {
        case .ok: L("En ordre")
        case .warn: L("À surveiller")
        case .fail: L("En panne")
        case .unknown: L("Inconnu")
        }
    }

    static func tendance(_ t: TendancePlugin) -> (symbole: String, mots: String) {
        switch t {
        case .hausse: ("arrow.up.right", L("En hausse"))
        case .baisse: ("arrow.down.right", L("En baisse"))
        case .stable: ("arrow.right", L("Stable"))
        }
    }

    /// La valeur d'une jauge telle qu'on la lit : sans décimale inutile (« 73 », « 73,5 »), virgule française.
    static func nombre(_ x: Double) -> String {
        guard x.isFinite else { return "–" }
        // Hors de l'intervalle sûr d'un `Int` : notation scientifique, jamais une conversion qui planterait.
        guard abs(x) < 1e15 else { return String(format: "%.3g", x).replacingOccurrences(of: ".", with: ",") }
        let arrondi = (x * 10).rounded() / 10
        if arrondi == arrondi.rounded() { return String(Int(arrondi)) }
        return String(arrondi).replacingOccurrences(of: ".", with: ",")
    }
}
