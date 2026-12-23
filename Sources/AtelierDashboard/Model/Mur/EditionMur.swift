import Foundation
import MonitorEngine

// MARK: - Les gestes de l'éditeur du mur (Réglages > Widgets, et le mode « arranger » du mur, #72) : des fonctions PURES
//
// Chaque geste rend une disposition VALIDE (rien ne sort de la grille, rien ne se chevauche, chaque forme est
// une de celles que le widget déclare) ou un REFUS dit en phrase : jamais une disposition à moitié bonne qui
// serait « réparée » plus tard sans qu'on sache pourquoi. La vue grise un bouton quand le geste est refusé et
// montre la phrase ; elle ne recalcule rien.

enum EditionMur {

    enum Refus: Error, Equatable, Sendable {
        case inconnu(WidgetRef)
        case masque(WidgetRef)
        case horsGrille
        case occupee(par: WidgetRef)
        case formeNonDeclaree(Forme)
        case pasDePlace(Forme, PageMur)
        case pageSansPlace(PageMur)
        /// Lâchée sur une carte qui ne tiendrait pas à la place libérée (elle sortirait de la grille ou en recouvrirait
        /// une autre, y compris la carte lâchée) : pas d'échange (#72, A1).
        case echangeImpossible(avec: WidgetRef)
        /// Poser depuis le bac une carte qui est déjà sur le mur.
        case dejaSurLeMur(WidgetRef)

        var phrase: String {
            switch self {
            case .inconnu(let r): L("« \(TitresWidgets.titre(r)) » n'est pas dans le mur.")
            case .masque: L("Ce widget est hors du mur : choisis d'abord une page pour le remettre.")
            case .horsGrille: L("Ça sortirait de la grille.")
            case .occupee(let autre): L("La case est prise par « \(TitresWidgets.titre(autre)) ».")
            case .formeNonDeclaree(let f): L("Ce widget ne sait pas prendre la forme « \(f.libelle) ».")
            case .pasDePlace(let f, let page): L("Pas de place pour « \(f.libelle) » en \(page.libelle.lowercased()) : libère de la place d'abord.")
            case .pageSansPlace(let page): L("Plus aucune place en \(page.libelle.lowercased()).")
            case .echangeImpossible(let autre): L("Pas d'échange avec « \(TitresWidgets.titre(autre)) » : il ne tiendrait pas à la place libérée.")
            case .dejaSurLeMur(let r): L("« \(TitresWidgets.titre(r)) » est déjà sur le mur.")
            }
        }
    }

    typealias Resultat = Result<DispositionMur, Refus>

    // MARK: Tests de case

    /// La première pose de `page` (hors `ref`) qui recouvre la forme posée à (`colonne`, `ligne`).
    static func occupant(_ d: DispositionMur, page: PageMur, forme: Forme, colonne: Int, ligne: Int,
                         sauf ref: WidgetRef) -> WidgetRef? {
        d.poses.first {
            $0.ref != ref && $0.page == page
                && Grille.chevauchent($0.forme, $0.colonne, $0.ligne, forme, colonne, ligne)
        }?.ref
    }

    // MARK: Déplacer

    /// Pose `ref` sur la case (`colonne`, `ligne`), même forme, même page.
    static func deplacer(_ d: DispositionMur, _ ref: WidgetRef, colonne: Int, ligne: Int,
                         geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let pose = d.pose(ref) else { return .failure(.inconnu(ref)) }
        guard pose.page != .masque else { return .failure(.masque(ref)) }
        guard Grille.tient(pose.forme, colonne: colonne, ligne: ligne, geometrie: geometrie) else { return .failure(.horsGrille) }
        if let autre = occupant(d, page: pose.page, forme: pose.forme, colonne: colonne, ligne: ligne, sauf: ref) {
            return .failure(.occupee(par: autre))
        }
        return .success(remplacer(d, PoseWidget(ref: ref, page: pose.page, colonne: colonne, ligne: ligne, forme: pose.forme)))
    }

    /// D'une case dans une direction (les boutons ← → ↑ ↓).
    static func decaler(_ d: DispositionMur, _ ref: WidgetRef, colonnes: Int, lignes: Int,
                        geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let pose = d.pose(ref) else { return .failure(.inconnu(ref)) }
        return deplacer(d, ref, colonne: pose.colonne.ajoutSature(colonnes), ligne: pose.ligne.ajoutSature(lignes), geometrie: geometrie)
    }

    // MARK: Changer de forme

    /// Donne à `ref` la forme `forme`. Elle reste sur sa case si elle y tient ; sinon la case libre la plus proche
    /// de la sienne, sur la même page ; sinon refus.
    static func changerForme(_ d: DispositionMur, _ ref: WidgetRef, forme: Forme, declarations: FormesDeclarees,
                             geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let pose = d.pose(ref) else { return .failure(.inconnu(ref)) }
        guard declarations[ref]?.contains(forme) == true else { return .failure(.formeNonDeclaree(forme)) }
        guard pose.page != .masque else { return .failure(.masque(ref)) }
        if pose.forme == forme { return .success(d) }
        if Grille.tient(forme, colonne: pose.colonne, ligne: pose.ligne, geometrie: geometrie),
           occupant(d, page: pose.page, forme: forme, colonne: pose.colonne, ligne: pose.ligne, sauf: ref) == nil {
            return .success(remplacer(d, PoseWidget(ref: ref, page: pose.page, colonne: pose.colonne, ligne: pose.ligne, forme: forme)))
        }
        var meilleure: (distance: Int, colonne: Int, ligne: Int)?
        for ligne in 0..<geometrie.lignes {
            for colonne in 0..<geometrie.colonnes
            where Grille.tient(forme, colonne: colonne, ligne: ligne, geometrie: geometrie)
                && occupant(d, page: pose.page, forme: forme, colonne: colonne, ligne: ligne, sauf: ref) == nil {
                let distance = colonne.ecartSature(pose.colonne).ajoutSature(ligne.ecartSature(pose.ligne))
                if meilleure == nil || distance < meilleure!.distance { meilleure = (distance, colonne, ligne) }
            }
        }
        guard let m = meilleure else { return .failure(.pasDePlace(forme, pose.page)) }
        return .success(remplacer(d, PoseWidget(ref: ref, page: pose.page, colonne: m.colonne, ligne: m.ligne, forme: forme)))
    }

    // MARK: Changer de page

    /// Range `ref` sur `page` : la première case libre pour sa forme (sinon pour une autre qu'il déclare).
    /// `.masque` retire le widget du mur ; le remettre lui cherche une case.
    static func changerPage(_ d: DispositionMur, _ ref: WidgetRef, page: PageMur, declarations: FormesDeclarees,
                            geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let pose = d.pose(ref) else { return .failure(.inconnu(ref)) }
        if pose.page == page { return .success(d) }
        if page == .masque {
            return .success(remplacer(d, PoseWidget(ref: ref, page: .masque, colonne: pose.colonne, ligne: pose.ligne, forme: pose.forme)))
        }
        let declarees = declarations[ref] ?? []
        let souhaitees = ([pose.forme] + declarees).filter(declarees.contains)
        let autres = d.poses.filter { $0.ref != ref }
        guard let (forme, c, l) = DispositionMur.premierePlace(souhaitees, page: page, parmi: autres, geometrie: geometrie) else {
            return .failure(.pageSansPlace(page))
        }
        return .success(remplacer(d, PoseWidget(ref: ref, page: page, colonne: c, ligne: l, forme: forme)))
    }

    // MARK: Arranger le mur à la main (#72, A1) : déposer, tirer le coin, poser depuis le bac

    /// Toutes les poses de `page` (hors `ref`) que recouvrirait la forme posée à (`colonne`, `ligne`), dans l'ordre du fichier.
    static func occupants(_ d: DispositionMur, page: PageMur, forme: Forme, colonne: Int, ligne: Int,
                          sauf ref: WidgetRef) -> [PoseWidget] {
        d.poses.filter {
            $0.ref != ref && $0.page == page
                && Grille.chevauchent($0.forme, $0.colonne, $0.ligne, forme, colonne, ligne)
        }
    }

    /// Lâche `ref` (déjà sur le mur) à la case (`colonne`, `ligne`) de SA page, sa forme gardée.
    ///  - case libre : comme `deplacer` ;
    ///  - un seul occupant B : ÉCHANGE si B, dans sa forme, tient à l'ancienne case de `ref` sans recouvrir personne
    ///    (`ref` compris, posée à sa nouvelle case) ; sinon `.echangeImpossible(avec: B)` ;
    ///  - deux occupants ou plus : `.occupee(par:)` le premier (un échange à trois n'a pas de sens sous la main).
    ///
    /// Les places RÉSERVÉES du modèle (plugin absent, unité retirée : `ModeleDispositionMur.posesReservees`) ne sont pas dans
    /// `d` : elles ne bloquent pas le dépôt. WHY : la personne voit la case vide ; un refus au nom d'une carte invisible serait
    /// incompréhensible. Au retour de son plugin, la place réservée recouverte est réparée comme aujourd'hui (le plugin sort
    /// du mur, dit), exactement comme après un `deplacer` des Réglages.
    static func deposer(_ d: DispositionMur, _ ref: WidgetRef, colonne: Int, ligne: Int,
                        geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let a = d.pose(ref) else { return .failure(.inconnu(ref)) }
        guard a.page != .masque else { return .failure(.masque(ref)) }
        guard Grille.tient(a.forme, colonne: colonne, ligne: ligne, geometrie: geometrie) else { return .failure(.horsGrille) }
        let pris = occupants(d, page: a.page, forme: a.forme, colonne: colonne, ligne: ligne, sauf: ref)
        guard let b = pris.first else { return deplacer(d, ref, colonne: colonne, ligne: ligne, geometrie: geometrie) }
        guard pris.count == 1 else { return .failure(.occupee(par: b.ref)) }
        guard echangePossible(d, a: a, b: b, colonne: colonne, ligne: ligne, geometrie: geometrie) else {
            return .failure(.echangeImpossible(avec: b.ref))
        }
        let aPosee = PoseWidget(ref: a.ref, page: a.page, colonne: colonne, ligne: ligne, forme: a.forme)
        let bPosee = PoseWidget(ref: b.ref, page: b.page, colonne: a.colonne, ligne: a.ligne, forme: b.forme)
        return .success(remplacer(remplacer(d, aPosee), bPosee))
    }

    /// La règle d'échange : B, gardant sa forme, va à l'ancienne case de A ; il doit y tenir, ne pas recouvrir A posée à
    /// (`colonne`, `ligne`), ni aucune autre carte de la page. Isolée pour la mutation (#72 A1).
    static func echangePossible(_ d: DispositionMur, a: PoseWidget, b: PoseWidget, colonne: Int, ligne: Int,
                                geometrie: GeometrieGrille) -> Bool {
        guard Grille.tient(b.forme, colonne: a.colonne, ligne: a.ligne, geometrie: geometrie) else { return false }
        if Grille.chevauchent(b.forme, a.colonne, a.ligne, a.forme, colonne, ligne) { return false }
        return !d.poses.contains {
            $0.ref != a.ref && $0.ref != b.ref && $0.page == a.page
                && Grille.chevauchent($0.forme, $0.colonne, $0.ligne, b.forme, a.colonne, a.ligne)
        }
    }

    /// Le coin tiré à `colonnes` × `lignes` cases : parmi les formes DÉCLARÉES qui tiennent à l'origine de la pose sans
    /// recouvrir personne, la plus proche du rectangle (|Δc| + |Δl|), à égalité la plus petite aire (puis l'ordre déclaré).
    /// L'origine ne bouge jamais : la main tire le coin bas-droit. La forme actuelle tient toujours (mur valide) : un
    /// rectangle qui ne ressemble à rien de déclaré la garde. Aucune forme déclarée ne tient (mur invalide) : refus.
    static func changerFormeParLaMain(_ d: DispositionMur, _ ref: WidgetRef, colonnes: Int, lignes: Int,
                                      declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let pose = d.pose(ref) else { return .failure(.inconnu(ref)) }
        guard pose.page != .masque else { return .failure(.masque(ref)) }
        let declarees = declarations[ref] ?? []
        let candidates = declarees.enumerated().filter { _, forme in
            Grille.tient(forme, colonne: pose.colonne, ligne: pose.ligne, geometrie: geometrie)
                && occupant(d, page: pose.page, forme: forme, colonne: pose.colonne, ligne: pose.ligne, sauf: ref) == nil
        }
        func distance(_ f: Forme) -> Int {
            f.cases.colonnes.ecartSature(colonnes).ajoutSature(f.cases.lignes.ecartSature(lignes))
        }
        guard let choisie = candidates.min(by: { x, y in
            (distance(x.element), x.element.aire, x.offset) < (distance(y.element), y.element.aire, y.offset)
        })?.element else {
            return .failure(.pasDePlace(pose.forme, pose.page))
        }
        if choisie == pose.forme { return .success(d) }
        return .success(remplacer(d, PoseWidget(ref: ref, page: pose.page, colonne: pose.colonne, ligne: pose.ligne, forme: choisie)))
    }

    /// Pose depuis le bac (`ref` hors du mur) à la case (`colonne`, `ligne`) de `page` : la forme qu'il garde d'abord,
    /// puis ses formes dans l'ordre déclaré, la première qui tient sans recouvrir personne. La case elle-même tenue par
    /// une carte : refus en phrase (jamais un échange vers le bac, décision #72). Rien ne tient : `.pasDePlace`.
    static func poserDepuisLeBac(_ d: DispositionMur, _ ref: WidgetRef, page: PageMur, colonne: Int, ligne: Int,
                                 declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur) -> Resultat {
        guard let pose = d.pose(ref) else { return .failure(.inconnu(ref)) }
        guard pose.page == .masque else { return .failure(.dejaSurLeMur(ref)) }
        guard page != .masque else { return .success(d) }
        guard Grille.tient(.small, colonne: colonne, ligne: ligne, geometrie: geometrie) else { return .failure(.horsGrille) }
        if let autre = occupant(d, page: page, forme: .small, colonne: colonne, ligne: ligne, sauf: ref) {
            return .failure(.occupee(par: autre))
        }
        let declarees = declarations[ref] ?? []
        var formes = declarees.contains(pose.forme) ? [pose.forme] : []
        formes += declarees.filter { !formes.contains($0) }
        guard !formes.isEmpty else { return .failure(.formeNonDeclaree(pose.forme)) }
        for forme in formes
        where Grille.tient(forme, colonne: colonne, ligne: ligne, geometrie: geometrie)
            && occupant(d, page: page, forme: forme, colonne: colonne, ligne: ligne, sauf: ref) == nil {
            return .success(remplacer(d, PoseWidget(ref: ref, page: page, colonne: colonne, ligne: ligne, forme: forme)))
        }
        return .failure(.pasDePlace(formes[0], page))
    }

    /// La case visée par une main qui tient une carte : le point du pointeur (dans l'espace de la zone de grille, 912 × 364
    /// sur le mur) moins l'endroit où la carte a été prise (`decalagePrise`, depuis son coin haut-gauche), calé sur la case
    /// la plus proche. Pas bornée à la grille : c'est le geste qui dit « ça sortirait de la grille ». Nil pour un point qui
    /// n'est pas un nombre (un événement abîmé ne devient jamais la case 0, 0).
    static func caseVisee(_ point: CGPoint, decalagePrise: CGSize, geometrie: GeometrieGrille = .mur) -> (colonne: Int, ligne: Int)? {
        let x = point.x - decalagePrise.width, y = point.y - decalagePrise.height
        guard x.isFinite, y.isFinite else { return nil }
        let pasX = geometrie.largeurColonne + geometrie.gouttiere, pasY = geometrie.hauteurLigne + geometrie.gouttiere
        guard pasX > 0, pasY > 0 else { return nil }
        // Borné avant la conversion : un point à 1e300 ne fait pas planter `Int(_:)`.
        let borne: CGFloat = 1_000_000
        let c = min(max((x / pasX).rounded(), -borne), borne), l = min(max((y / pasY).rounded(), -borne), borne)
        return (Int(c), Int(l))
    }

    // MARK: Le mur par défaut

    static func retablir(_ declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur) -> DispositionMur {
        DispositionMur.parDefaut(declarations, geometrie: geometrie)
    }

    // MARK: Interne

    private static func remplacer(_ d: DispositionMur, _ pose: PoseWidget) -> DispositionMur {
        var copie = d
        if let i = copie.poses.firstIndex(where: { $0.ref == pose.ref }) { copie.poses[i] = pose } else { copie.poses.append(pose) }
        return copie
    }
}
