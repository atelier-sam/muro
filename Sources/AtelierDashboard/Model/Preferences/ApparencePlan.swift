import Foundation
import MonitorEngine

// MARK: - Ce que Réglages › Apparence propose comme thème (pur, testé)
//
// La liste est DÉRIVÉE du dossier des thèmes lu (`DossierThemes.Liste`) : l'Atelier embarqué d'abord (toujours là, même
// dossier absent), puis chaque fichier dans l'ordre des octets de son nom. Un fichier refusé reste dans la liste avec la
// phrase de son refus et ne peut pas être choisi : il disparaître en silence laisserait la personne chercher pourquoi son
// thème n'apparaît pas.

struct LigneTheme: Identifiable, Equatable, Sendable {
    /// L'identifiant stocké dans les réglages : le nom du fichier sans « .theme.json » ; VIDE = l'Atelier embarqué.
    let id: String
    let titre: String
    /// Sous le titre : le fichier et les deux familles de polices.
    let detail: String
    let choisi: Bool
    /// La phrase du refus quand le fichier ne passe pas la lecture ; nil = choisissable.
    let refus: String?
    /// Quatre teintes pour reconnaître le thème d'un coup d'œil : fond, surface, texte, accent (en `#RRGGBB`).
    let teintesClair: [String]
    let teintesSombre: [String]
    /// La version de CE thème, dite telle qu'elle est écrite (« 1.0.1 ») ; nil = « non versionné » ou refusé.
    var version: String? = nil
    /// Le thème du Dashboard (l'Atelier) : un point de départ qu'on duplique, jamais un fichier qu'on retouche.
    var livre = false
    /// Le nom du fichier dans le dossier des thèmes ; nil pour l'Atelier embarqué.
    var fichier: String? = nil
    /// Les deux familles de police, dites en mots (« Inter », « Titres en Playfair Display, texte en Inter »).
    var polices = ""

    var choisissable: Bool { refus == nil }
}

enum ApparencePlan {
    /// Les lignes de la liste, dans l'ordre où la personne les voit.
    static func lignes(themes: DossierThemes.Liste, choisi: String) -> [LigneTheme] {
        var lignes = [ligne(id: "", titre: "Atelier", fichier: nil, theme: .atelier, choisi: choisi.isEmpty)]
        for e in themes.entrees {
            switch e.issue {
            case .theme(let t):
                lignes.append(ligne(id: e.id, titre: t.nom, fichier: e.fichier, theme: t, choisi: e.id == choisi))
            case .refuse(let phrase):
                lignes.append(LigneTheme(id: e.id, titre: e.id, detail: e.fichier, choisi: e.id == choisi, refus: phrase,
                                         teintesClair: [], teintesSombre: [], fichier: e.fichier))
            }
        }
        return lignes
    }

    /// La phrase sous la liste quand le dossier en contient plus que ce qui est lu.
    static func pied(themes: DossierThemes.Liste) -> String? {
        guard themes.ignores > 0 else { return nil }
        let reste = themes.ignores == 1 ? L("Un fichier de plus n'est pas lu") : L("\(themes.ignores) fichiers de plus ne sont pas lus")
        return L("\(reste) (\(DossierThemes.maxFichiers) au plus).")
    }

    private static func ligne(id: String, titre: String, fichier: String?, theme t: ThemeJetons, choisi: Bool) -> LigneTheme {
        let polices = t.titres == t.corps ? L("Police \(t.titres)") : L("Titres en \(t.titres), texte en \(t.corps)")
        // V1.9 : la version de CE thème (jamais son format) s'affiche à droite de la ligne et dans la fiche ; la redire dans
        // le détail la montrait trois fois (capture du 23/11). Seule son ABSENCE se dit ici : « non versionné », pas une erreur.
        let suffixe = t.version == nil ? L(" · non versionné") : ""
        let detail = (fichier.map { "\($0) · \(polices)" } ?? L("Celui de l'app · \(polices)")) + suffixe
        func teintes(_ m: ModeTheme) -> [String] {
            [JetonTheme.fond, .surface, .texte, .accent].map { t.couleur($0, m).hex }
        }
        return LigneTheme(id: id, titre: titre, detail: detail, choisi: choisi, refus: nil,
                          teintesClair: teintes(.clair), teintesSombre: teintes(.sombre),
                          version: t.version.map { TextePlugin.assainir($0, max: 64) }, livre: fichier == nil, fichier: fichier,
                          polices: polices)
    }
}
