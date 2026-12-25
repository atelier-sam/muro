import CoreGraphics

/// Ce que le mur MONTRE sur un écran donné : pour chaque page, ses placements et la grille où ils se posent.
///
/// C'est un calcul d'affichage, jamais un rangement : rien d'ici ne s'écrit dans `mur.json`. Rebrancher l'écran d'origine
/// redonne le mur d'origine. Pour cette raison le résultat est fait de `Placement` et pas de `PoseWidget`, le type du fichier.
struct AffichageMur: Equatable, Sendable {
    struct Page: Equatable, Sendable {
        var placements: [Placement]
        var grille: GeometrieGrille
    }

    var premiere: Page
    var seconde: Page
    /// La composition d'où vient la page (mur par priorité) : ce que l'arrangeur dit d'une carte (montrée, qui attend).
    var composition: CompositionMur.Resultat?
    /// Les cartes à droite de la page musique d'un écran très large (`AdaptationMur.panneau`). `nil` ailleurs.
    var panneauMusique: Page? = nil

    func page(_ page: PageMur) -> Page {
        page == .seconde ? seconde : premiere
    }

    /// La disposition telle quelle, sur la grille de référence.
    static func reference(_ d: DispositionMur, composition: CompositionMur.Resultat? = nil) -> AffichageMur {
        AffichageMur(premiere: Page(placements: d.placements(page: .premiere), grille: .mur),
                     seconde: Page(placements: d.placements(page: .seconde), grille: .mur), composition: composition)
    }
}

/// Un rangement fait pour la référence (5 × 2), porté sur la grille d'un autre écran. Pur.
enum AdaptationMur {

    // MARK: Mur rangé par priorité

    /// La page composée sur la grille de l'écran. Un écran qui a plus de cases montre aussi les cartes « quand elle a à dire »
    /// qui n'ont rien à dire : la personne ne les a pas refusées (`jamais` reste dehors), elles manquaient de place. Elles
    /// passent en DERNIER : une carte qui a quelque chose à dire n'attend jamais pour elles. Un plugin muet reste dehors, il
    /// n'aurait qu'un « en attente » à montrer.
    static func ranger(_ cartes: [CarteRangee], aDire: Set<WidgetRef>, urgentes: [WidgetRef], ecran: PlanCanevas,
                       plafonds: [WidgetRef: Etendue] = [:], vides: Set<WidgetRef> = []) -> AffichageMur {
        var liste = cartes
        var plafonds = plafonds
        if ecran.grille != .mur {
            (liste, plafonds) = resserrer(bornees(cartes, plafonds: plafonds), vides: vides.subtracting(urgentes), plafonds: plafonds)
        }
        var parlent = aDire
        if ecran.aPlusDeCases {
            let enAlerte = Set(urgentes)
            let calmes = liste.filter {
                $0.presence == .siADire && !$0.ref.estPlugin && !aDire.contains($0.ref) && !enAlerte.contains($0.ref)
            }
            let refs = Set(calmes.map(\.ref))
            liste = liste.filter { !refs.contains($0.ref) } + calmes
            parlent.formUnion(refs)
        }
        let r = CompositionMur.composer(liste, aDire: parlent, urgentes: urgentes, geometrie: ecran.grille)
        let page = remplir(r.poses, cartes: liste, grille: ecran.grille, plafonds: plafonds)
        return AffichageMur(premiere: page, seconde: .init(placements: [], grille: ecran.grille), composition: r)
    }

    // MARK: Le panneau de droite d'un écran très large

    /// Les cartes à droite d'une page plein cadre : celles du mur, dans l'ordre de la personne, SANS celle qui occupe la
    /// gauche. Les cartes calmes (« quand elle a à dire » qui n'ont rien à dire) passent en dernier, comme sur le mur élargi :
    /// le panneau a la place, et la personne ne les a pas refusées. Aucune case vide. Pur, rien ne s'écrit.
    static func panneau(_ cartes: [CarteRangee], aDire: Set<WidgetRef>, urgentes: [WidgetRef], sans gauche: WidgetRef,
                        ecran: PlanCanevas, plafonds: [WidgetRef: Etendue] = [:], vides: Set<WidgetRef> = [])
        -> AffichageMur.Page {
        let grille = ecran.grillePanneau
        let enAlerte = Set(urgentes)
        var liees = bornees(cartes, plafonds: plafonds)
        var plafonds = plafonds
        // À une seule colonne, chaque carte est posée en « moyenne » : rien à resserrer.
        if grille.colonnes > 1 {
            (liees, plafonds) = resserrer(liees, vides: vides.subtracting(enAlerte), plafonds: plafonds)
        }
        let restantes = liees
            .filter { $0.ref != gauche && $0.presence != .jamais && !$0.formes.isEmpty }
        func parle(_ c: CarteRangee) -> Bool { c.presence == .toujours || aDire.contains(c.ref) || enAlerte.contains(c.ref) }
        let calmes = restantes.filter { !parle($0) && !$0.ref.estPlugin }
        let liste = restantes.filter(parle) + calmes
        let parlent = aDire.union(calmes.map(\.ref))

        // Une seule colonne : deux cartes l'une sur l'autre, dans leur dessin « moyenne », étiré à la case. La composition ne sait
        // pas le faire (la moyenne occupe deux colonnes), on les pose ici.
        guard grille.colonnes > 1 else {
            let premieres = (urgentes.compactMap { u in liste.first { $0.ref == u } } + liste.filter { !enAlerte.contains($0.ref) })
                .filter { $0.formes.contains(.medium) }.prefix(2)
            let placements = premieres.enumerated().map { i, c in
                Placement(ref: c.ref, forme: .medium, colonne: 0, ligne: i, etendue: Etendue(colonnes: 1, lignes: 1))
            }
            // Deux lignes gardées : une carte seule ne prend pas toute la hauteur, elle se centre.
            return centrer(placements, grille: grille.avec(colonnes: 1, lignes: 2))
        }
        let r = CompositionMur.composer(liste, aDire: parlent, urgentes: urgentes, geometrie: grille)
        return remplir(r.poses, cartes: liste, grille: grille, plafonds: plafonds)
    }

    // MARK: Les cartes sans contenu

    /// Une carte vide ne garde que sa plus petite forme permise, et son plafond est cette forme : les cases qu'elle ne prend
    /// pas reviennent à une voisine qui a quelque chose à montrer. L'ordre de la personne ne change pas.
    static func resserrer(_ cartes: [CarteRangee], vides: Set<WidgetRef>, plafonds: [WidgetRef: Etendue])
        -> (cartes: [CarteRangee], plafonds: [WidgetRef: Etendue]) {
        var plafonds = plafonds
        let serrees = cartes.map { carte in
            guard vides.contains(carte.ref), let petite = carte.formes.min(by: { $0.aire < $1.aire }) else { return carte }
            var carte = carte
            carte.formes = [petite]
            plafonds[carte.ref] = Etendue(colonnes: petite.cases.colonnes, lignes: petite.cases.lignes)
            return carte
        }
        return (serrees, plafonds)
    }

    // MARK: Le plafond d'étirement

    /// Les formes qu'un agrandissement AUTOMATIQUE peut donner : celles qui tiennent sous le plafond du widget. Une personne qui
    /// n'en a permis que de plus grandes les garde : le plafond ne vaut pas contre son choix.
    static func bornees(_ cartes: [CarteRangee], plafonds: [WidgetRef: Etendue]) -> [CarteRangee] {
        cartes.map { carte in
            let plafond = plafonds[carte.ref] ?? .plafondParDefaut
            let sous = carte.formes.filter(plafond.contient)
            guard !sous.isEmpty else { return carte }
            var carte = carte
            carte.formes = sous
            return carte
        }
    }

    /// Le groupe au milieu de la grille, ses cases à leur taille : les colonnes et les lignes en trop restent autour de lui.
    private static func centrer(_ places: [Placement], grille: GeometrieGrille) -> AffichageMur.Page {
        guard let colonne = places.map(\.colonne).min(), let ligne = places.map(\.ligne).min() else {
            return .init(placements: [], grille: grille)
        }
        let decalees = places.map { pl in
            var pl = pl
            pl.colonne -= colonne
            pl.ligne -= ligne
            return pl
        }
        return .init(placements: decalees,
                     grille: grille.centree(colonnes: decalees.map { $0.colonne + $0.cases.colonnes }.max() ?? 1,
                                            lignes: decalees.map { $0.ligne + $0.cases.lignes }.max() ?? 1))
    }

    // MARK: Mur posé à la case

    /// Les poses de la personne restent à leur case ; les colonnes et les lignes en plus accueillent les cartes hors du mur
    /// qu'elle n'a pas retirées exprès (`complements`). Si une pose ne tient plus (écran plus étroit), la page se recompose
    /// dans l'ordre de lecture.
    static func poser(_ d: DispositionMur, declarations: FormesDeclarees, complements: [WidgetRef], verrous: Set<WidgetRef>,
                      ecran: PlanCanevas, plafonds: [WidgetRef: Etendue] = [:], vides: Set<WidgetRef> = []) -> AffichageMur {
        func page(_ p: PageMur, complements: [WidgetRef]) -> AffichageMur.Page {
            let places = d.placements(page: p)
            // Une page sans carte dit quoi faire (`MurSansCarte`) : la remplir d'office mentirait.
            guard !places.isEmpty else { return .init(placements: [], grille: ecran.grille) }
            let (extra, serres) = resserrer(bornees(complements.map { carte($0, declarations: declarations, verrous: verrous) }
                .filter { !$0.formes.isEmpty }, plafonds: plafonds), vides: vides, plafonds: plafonds)
            guard places.allSatisfy({ Grille.tient($0.forme, colonne: $0.colonne, ligne: $0.ligne, geometrie: ecran.grille) }) else {
                // La page se recompose : les cartes sans contenu s'y resserrent aussi. Une pose qui tient, elle, ne bouge pas.
                let posees = resserrer(places.map { pl in
                    var c = carte(pl.ref, declarations: declarations, verrous: verrous)
                    if c.formes.isEmpty { c.formes = [pl.forme] }
                    return c
                }, vides: vides, plafonds: serres)
                let cartes = posees.cartes + extra
                return remplir(CompositionMur.composer(cartes, aDire: [], geometrie: ecran.grille).poses, cartes: cartes,
                               grille: ecran.grille, plafonds: posees.plafonds)
            }
            return completer(places, avec: extra, grille: ecran.grille, plafonds: serres)
        }
        return AffichageMur(premiere: page(.premiere, complements: ecran.aPlusDeCases ? complements : []),
                            seconde: page(.seconde, complements: []), composition: nil)
    }

    static func carte(_ ref: WidgetRef, declarations: FormesDeclarees, verrous: Set<WidgetRef>) -> CarteRangee {
        CarteRangee(ref: ref, formes: CompositionMur.trier(declarations[ref] ?? []), presence: .toujours,
                    verrou: verrous.contains(ref))
    }

    /// Les cases au-delà de la référence, à droite OU en bas (un écran n'a jamais les deux), composées comme un petit mur.
    private static func completer(_ places: [Placement], avec extra: [CarteRangee], grille: GeometrieGrille,
                                  plafonds: [WidgetRef: Etendue]) -> AffichageMur.Page {
        let base = GeometrieGrille.mur
        let aDroite = grille.colonnes > base.colonnes
        // La référence va jusqu'à la dernière case occupée : un écran déjà plus large qu'elle peut porter une pose au-delà.
        let debut = aDroite ? max(base.colonnes, places.map { $0.colonne + $0.cases.colonnes }.max() ?? 0)
                            : max(base.lignes, places.map { $0.ligne + $0.cases.lignes }.max() ?? 0)
        let reste = (aDroite ? grille.colonnes : grille.lignes) - debut
        guard reste > 0 else { return .init(placements: places, grille: grille) }
        let coin = grille.avec(colonnes: aDroite ? reste : grille.colonnes, lignes: aDroite ? grille.lignes : reste)
        let ajout = extra.isEmpty ? nil
            : remplir(CompositionMur.composer(extra, aDire: [], geometrie: coin).poses, cartes: extra, grille: coin,
                       // Seul le sens ajouté se resserre : dans l'autre, les cases de la personne tiennent la grille.
                       plancher: aDroite ? (1, coin.lignes) : (coin.colonnes, 1), plafonds: plafonds)
        guard let ajout, !ajout.placements.isEmpty else {
            // Personne à y mettre : celles de la personne gardent leur taille, au milieu.
            return centrer(places, grille: grille)
        }
        let decalees = ajout.placements.map { pl in
            var pl = pl
            if aDroite { pl.colonne += debut } else { pl.ligne += debut }
            return pl
        }
        return centrer(places + decalees, grille: grille)
    }

    // MARK: Ne laisser aucune case vide

    /// 1. Les colonnes et les lignes que personne n'occupe s'en vont : les cartes se rapprochent.
    /// 2. Les cases encore vides reviennent à une voisine, la plus petite d'abord, jamais au-delà de son PLAFOND (`plafonds`,
    ///    2 × 2 par défaut) : une carte trop étirée n'est que du vide.
    /// 3. Une carte agrandie prend la plus grande de ses formes permises qui tient dans sa nouvelle place.
    /// 4. Ce que personne ne peut prendre reste autour du groupe, qui garde sa taille et se centre (`centrer`).
    ///
    /// La référence 16:9 (`.mur`) n'a pas de plafond et ne change pas d'un pixel : les cases vides s'y étirent, et la grille
    /// ne descend pas sous `plancher`.
    static func remplir(_ poses: [CompositionMur.Pose], cartes: [CarteRangee], grille: GeometrieGrille,
                        plancher: (colonnes: Int, lignes: Int)? = nil,
                        plafonds: [WidgetRef: Etendue] = [:]) -> AffichageMur.Page {
        guard !poses.isEmpty else { return .init(placements: [], grille: grille) }
        let plafonne = grille != .mur
        let plancher = plafonne ? (0, 0) : plancher
            ?? (min(GeometrieGrille.mur.colonnes, grille.colonnes), min(GeometrieGrille.mur.lignes, grille.lignes))
        // La plus grande place de chaque carte : son plafond, ou la forme que la composition lui a déjà donnée (le choix de la
        // personne passe devant).
        let maxima = poses.map { p in
            guard plafonne else { return Etendue(colonnes: grille.colonnes, lignes: grille.lignes) }
            let plafond = plafonds[p.ref] ?? .plafondParDefaut
            return Etendue(colonnes: max(plafond.colonnes, p.forme.cases.colonnes), lignes: max(plafond.lignes, p.forme.cases.lignes))
        }
        var r = poses.map { p in
            Rectangle(colonne: p.colonne, ligne: p.ligne, colonnes: p.forme.cases.colonnes, lignes: p.forme.cases.lignes)
        }
        var colonnes = grille.colonnes, lignes = grille.lignes
        // Sous plafond, les cartes se resserrent mais la grille garde ses cases : la place libérée reste à prendre.
        for c in (0..<colonnes).reversed() where colonnes > plancher.0 && !r.contains(where: { $0.enColonnes.contains(c) }) {
            for i in r.indices where r[i].colonne > c { r[i].colonne -= 1 }
            if !plafonne { colonnes -= 1 }
        }
        for l in (0..<lignes).reversed() where lignes > plancher.1 && !r.contains(where: { $0.enLignes.contains(l) }) {
            for i in r.indices where r[i].ligne > l { r[i].ligne -= 1 }
            if !plafonne { lignes -= 1 }
        }

        func libre(_ zone: Rectangle) -> Bool {
            zone.colonne >= 0 && zone.ligne >= 0 && zone.colonne + zone.colonnes <= colonnes && zone.ligne + zone.lignes <= lignes
                && !r.contains { $0.touche(zone) }
        }
        var bouge = true
        while bouge {
            bouge = false
            // La plus petite d'abord ; à égalité, la moins haute dans la liste (la première garde sa taille).
            for i in r.indices.sorted(by: { (r[$0].aire, -$0) < (r[$1].aire, -$1) }) {
                let a = r[i]
                let droite = Rectangle(colonne: a.colonne + a.colonnes, ligne: a.ligne, colonnes: 1, lignes: a.lignes)
                let gauche = Rectangle(colonne: a.colonne - 1, ligne: a.ligne, colonnes: 1, lignes: a.lignes)
                let bas = Rectangle(colonne: a.colonne, ligne: a.ligne + a.lignes, colonnes: a.colonnes, lignes: 1)
                let haut = Rectangle(colonne: a.colonne, ligne: a.ligne - 1, colonnes: a.colonnes, lignes: 1)
                let enLargeur = a.colonnes < maxima[i].colonnes, enHauteur = a.lignes < maxima[i].lignes
                if enLargeur, libre(droite) { r[i].colonnes += 1 }
                else if enLargeur, libre(gauche) { r[i].colonne -= 1; r[i].colonnes += 1 }
                else if enHauteur, libre(bas) { r[i].lignes += 1 }
                else if enHauteur, libre(haut) { r[i].ligne -= 1; r[i].lignes += 1 }
                else { continue }
                bouge = true
                break
            }
        }

        let permises = Dictionary(cartes.map { ($0.ref, $0.formes) }, uniquingKeysWith: { a, _ in a })
        let placements = zip(poses, r).map { p, zone in
            let tiennent = CompositionMur.trier((permises[p.ref] ?? []) + [p.forme])
                .filter { $0.cases.colonnes <= zone.colonnes && $0.cases.lignes <= zone.lignes }
            let forme = tiennent.max { $0.aire < $1.aire } ?? p.forme
            return Placement(ref: p.ref, forme: forme, colonne: zone.colonne, ligne: zone.ligne,
                             etendue: forme.cases == (zone.colonnes, zone.lignes) ? nil
                                : Etendue(colonnes: zone.colonnes, lignes: zone.lignes))
        }
        let ordonnes = placements.sorted { ($0.ligne, $0.colonne) < ($1.ligne, $1.colonne) }
        guard !plafonne else { return centrer(ordonnes, grille: grille) }
        return .init(placements: ordonnes, grille: grille.avec(colonnes: colonnes, lignes: lignes))
    }

    private struct Rectangle {
        var colonne: Int, ligne: Int, colonnes: Int, lignes: Int
        var enColonnes: Range<Int> { colonne..<(colonne + colonnes) }
        var enLignes: Range<Int> { ligne..<(ligne + lignes) }
        var aire: Int { colonnes * lignes }
        func touche(_ b: Rectangle) -> Bool { enColonnes.overlaps(b.enColonnes) && enLignes.overlaps(b.enLignes) }
    }
}
