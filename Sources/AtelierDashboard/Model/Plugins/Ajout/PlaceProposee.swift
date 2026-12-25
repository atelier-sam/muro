import Foundation
import MonitorEngine

// MARK: - « Il se met là. Ça te va ? » (pur, testé)
//
// La place d'un plugin est CALCULÉE sur le mur réel et montrée avant d'être écrite : le mur d'aujourd'hui, celui d'après, et les voisines
// qui bougent. Le même calcul que le mur (`AdaptationMur.ranger`, `PoseAcceptee`), avec la carte en plus : ce qui est montré est ce que
// « Terminer » écrira (`ModeleDispositionMur.accueillir`, qui refuse si le mur a changé entre-temps).
//
// Les alertes en cours ne comptent pas : une panne de dix minutes ne décide pas de la place d'une carte.

struct PlaceProposee: Equatable, Sendable {
    struct Voisine: Equatable, Sendable, Identifiable {
        enum Changement: Equatable, Sendable { case seDeplace, raccourcit, grandit, attend }
        let ref: WidgetRef
        let changement: Changement
        var id: WidgetRef { ref }

        var phrase: String {
            let nom = TitresWidgets.titre(ref)
            return switch changement {
            case .seDeplace: L("« \(nom) » se décale.")
            case .raccourcit: L("« \(nom) » prend moins de place.")
            case .grandit: L("« \(nom) » prend plus de place.")
            case .attend: L("« \(nom) » n'a plus la place : elle attend hors du mur.")
            }
        }
    }

    let ref: WidgetRef
    let avant: AffichageMur.Page
    /// `nil` : le mur est plein.
    let apres: AffichageMur.Page?
    let voisines: [Voisine]
    /// La génération du mur sur laquelle tout ceci est calculé.
    let generation: Int
    /// Il est déjà sur le mur (une mise à jour, un réglage de plus) : « Terminer » n'y touche pas.
    var dejaAuMur = false

    var pleine: Bool { apres == nil && !dejaAuMur }
    var placement: Placement? { (apres ?? avant).placements.first { $0.ref == ref } }

    var titre: String {
        dejaAuMur ? L("Il est déjà sur ton mur.") : pleine ? L("Ton mur est plein.") : L("Il se met là. Ça te va ?")
    }

    /// Ce qui bouge, ou ce qu'on peut faire quand rien ne tient.
    var phrases: [String] {
        if pleine { return [L("Range-le sans l'afficher : tu lui feras une place plus tard, dans Disposition.")] }
        return voisines.isEmpty && !dejaAuMur ? [L("Rien d'autre ne bouge.")] : voisines.map(\.phrase)
    }

    static func voisines(avant: AffichageMur.Page, apres: AffichageMur.Page, sauf ref: WidgetRef) -> [Voisine] {
        avant.placements.filter { $0.ref != ref }.compactMap { a in
            guard let b = apres.placements.first(where: { $0.ref == a.ref }) else { return Voisine(ref: a.ref, changement: .attend) }
            let (la, lb) = (a.cases.colonnes * a.cases.lignes, b.cases.colonnes * b.cases.lignes)
            if lb < la { return Voisine(ref: a.ref, changement: .raccourcit) }
            if lb > la { return Voisine(ref: a.ref, changement: .grandit) }
            let immobile = a.colonne == b.colonne && a.ligne == b.ligne && a.cases == b.cases
            return immobile ? nil : Voisine(ref: a.ref, changement: .seDeplace)
        }
    }
}

extension ModeleDispositionMur {
    /// La place qu'aurait ce plugin. N'écrit rien et ne déclare rien.
    func proposer(_ ref: WidgetRef, formes: [Forme], plafond: Etendue) -> PlaceProposee {
        let ecran = self.ecran
        var plafonds = self.plafonds
        plafonds[ref] = plafond
        let avant: AffichageMur.Page, apres: AffichageMur.Page
        if let rangement {
            func page(_ cartes: [CarteRangee]) -> AffichageMur.Page {
                guard ecran.grille != .mur else {
                    // Comme `affichage` sur la référence : les cases de la composition, sans étirement.
                    let r = CompositionMur.composer(cartes, aDire: aDire)
                    return .init(placements: r.poses.map { Placement(ref: $0.ref, forme: $0.forme, colonne: $0.colonne, ligne: $0.ligne) }
                        .sorted { ($0.ligne, $0.colonne) < ($1.ligne, $1.colonne) }, grille: .mur)
                }
                return AdaptationMur.ranger(cartes, aDire: aDire, urgentes: [], ecran: ecran, plafonds: plafonds, vides: vides).premiere
            }
            let servies = Set(cartesServies.map(\.ref))
            avant = page(cartesServies)
            apres = page(RangementMur.avec(ref, formes: formes, presence: .toujours, dans: rangement.filter { servies.contains($0.ref) }))
        } else {
            // Un mur posé à la case : la première place libre de la page 1, et personne ne bouge.
            avant = AffichageMur.reference(disposition).premiere
            var decl = declarations
            decl[ref] = formes
            let avec = DispositionMur(poses: disposition.poses.filter { $0.ref != ref }
                + [PoseWidget(ref: ref, page: .masque, colonne: 0, ligne: 0, forme: formes.first ?? .small)])
            apres = (try? PoseAcceptee.poser(avec, ref, defaut: nil, declarations: decl).get()).map { AffichageMur.reference($0).premiere } ?? avant
        }
        let tient = apres.placements.contains { $0.ref == ref }
        return PlaceProposee(ref: ref, avant: avant, apres: tient ? apres : nil,
                             voisines: tient ? PlaceProposee.voisines(avant: avant, apres: apres, sauf: ref) : [], generation: generation,
                             dejaAuMur: false)
    }
}
