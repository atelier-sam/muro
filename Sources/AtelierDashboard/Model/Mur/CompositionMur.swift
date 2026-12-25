import Foundation

// MARK: - La composition du mur : du rangement à la page, une fonction PURE (BRIEF « mur par priorité », 14/12, §3)
//
// Le rangement (`CarteRangee`, une liste ordonnée) dit ce qui compte ; la composition en tire la page du mur à l'instant, sur
// la grille 5 × 2. Elle essaie TOUTES les combinaisons (chaque carte dans chacune de ses formes permises, ou absente), garde
// celles qui tiennent, et choisit, dans cet ordre (comparaison lexicographique, `score`) :
//   1. les cartes en ALERTE sont montrées (elles passent en tête de liste le temps de l'alerte, tenue comprise) ;
//   1 bis. les VERROUILLÉES sont montrées (à leur plus petite taille s'il le faut : la musique ne disparaît jamais) ;
//   1 ter. les alertes deviennent LISIBLES : leur plus grande forme jusqu'à 4 cases (`aireAlerte`), avant que les autres
//      se montrent ;
//   2. montrer les cartes dans l'ordre de la liste (la 1re montrée vaut mieux que les 2e et 3e réunies) ;
//   3. les cartes VERROUILLÉES (hors alerte), à leur plus grande taille : elles ne rétrécissent que pour qu'une carte de plus
//      se MONTRE (15/12), jamais pour qu'une autre grandisse ;
//   3 bis. les cartes en alerte, à la plus grande taille qui reste ;
//   4. couvrir le plus de cases ;
//   5. la plus grande taille à la plus haute dans la liste.
// À égalité parfaite, la PREMIÈRE combinaison essayée gagne (formes de chaque carte de la plus grande à la plus petite, puis
// l'absence) : c'est l'ordre de la maquette, dont la règle est la référence (`maquette.html`, fonctions `composer`/`disposer`).
//
// Tenir sur deux rangées (`disposer`) : les cartes HAUTES (2 rangées) prennent des colonnes entières, de gauche à droite dans
// l'ordre ; les cartes PLATES se rangent ensemble dans les colonnes qui restent, en un bloc posé à la place de la première
// d'entre elles dans l'ordre, sur deux rangées (la plus haute dans la liste en rangée du haut quand c'est possible).
// Une carte visible qui ne tient pas ATTEND (hors écran), elle n'est jamais perdue.
//
// Recherche : la maquette parcourt tout (jusqu'à 8^n feuilles). Ici, même parcours, même ordre, ÉLAGUÉ : une branche est
// coupée quand une BORNE de son score (chaque carte non choisie à sa plus grande aire et montrée) ne bat pas STRICTEMENT le
// meilleur déjà trouvé. Une feuille de la branche ne pourrait au mieux qu'égaler, et à égalité la première gagne : le
// résultat est celui de la recherche complète (prouvé par `CompositionMurTests.testElagageIdentiqueALaRechercheComplete`).
// Coupée aussi : une branche qui couvre plus de cases que la grille n'en a (aucune disposition ne la tiendrait).
// Alternatives écartées (stack pre-flight) : programmation dynamique par colonnes (le critère 3 dépend de l'ordre de toute
// la liste, pas d'une colonne) ; glouton (ne garantit pas le même résultat que la règle).

//
// Une AUTRE grille que la référence (un écran plus large, plus haut, en hauteur, `PlanCanevas`) suit la même règle, avec deux
// différences : la recherche part d'une solution gloutonne et s'arrête après `noeudsMaximum` essais (douze colonnes ont trop de
// combinaisons pour toutes les voir), et une grille de plus de deux lignes se remplit case par case (`disposerEnLignes`).

enum CompositionMur {

    /// Combien d'essais la recherche se permet hors de la référence. Au-delà, elle garde la meilleure trouvée.
    static let noeudsMaximum = 3000

    /// Les formes de la plus grande à la plus petite ; à aire égale (moyenne 2 × 1 et colonne 1 × 2), la plate d'abord, comme
    /// la maquette (`ORDRE_FORMES`, `M` avant `N`). C'est l'ordre d'essai, donc celui qui départage deux égalités.
    static let ordreDesFormes: [Forme] = [.full, .large, .tall, .wide, .medium, .colonne, .small]

    /// La taille qu'une alerte obtient AVANT que les autres cartes se montrent : 4 cases (la haute, 2 × 2), ou sa plus grande
    /// forme en dessous. Assez pour nommer ce qui ne va pas (Services : les pannes par leur nom), pas assez pour réduire la
    /// musique à une bande sans raison (14/12 : un RDV en 2 × 2 suffit).
    static let aireAlerte = Forme.tall.aire

    /// `formes` sans doublon, dans l'ordre d'essai (`ordreDesFormes`).
    static func trier(_ formes: [Forme]) -> [Forme] {
        ordreDesFormes.filter(formes.contains)
    }

    /// Une carte posée par la composition, en cases (colonne et ligne depuis 0).
    struct Pose: Equatable, Sendable {
        var ref: WidgetRef
        var forme: Forme
        var colonne: Int
        var ligne: Int
    }

    struct Resultat: Equatable, Sendable {
        /// Les cartes montrées, avec leur forme et leur case.
        var poses: [Pose]
        /// Les cartes visibles (présentes, ou qui ont à dire) qui ne tiennent pas : elles attendent, dans l'ordre de la liste.
        var attendent: [WidgetRef]
        /// Les cartes en alerte retenues (visibles), de la plus forte à la plus faible.
        var urgentes: [WidgetRef]
        /// Les cartes visibles, dans l'ordre de la liste.
        var visibles: [WidgetRef]

        func pose(_ ref: WidgetRef) -> Pose? { poses.first { $0.ref == ref } }
    }

    // MARK: Composer

    /// La page du mur pour ce rangement, à cet instant.
    /// - `aDire` : les cartes qui ont quelque chose à dire maintenant (présence `siADire`).
    /// - `urgentes` : les cartes en alerte, de la plus forte à la plus faible (`TableAlertes`). Une carte en alerte a, par
    ///   définition, quelque chose à dire ; une carte `jamais` reste dehors, même en alerte (la pastille de l'en-tête la dit).
    static func composer(_ cartes: [CarteRangee], aDire: Set<WidgetRef>, urgentes: [WidgetRef] = [],
                         geometrie: GeometrieGrille = .mur) -> Resultat {
        let enAlerte = Set(urgentes)
        let visibles = cartes.filter { c in
            switch c.presence {
            case .toujours: true
            case .siADire: aDire.contains(c.ref) || enAlerte.contains(c.ref)
            case .jamais: false
            }
        }
        let refsVisibles = Set(visibles.map(\.ref))
        // Les urgentes retenues, dans l'ordre de force ; une seule fois chacune.
        var vues = Set<WidgetRef>()
        let urgentesRetenues = urgentes.filter { refsVisibles.contains($0) && vues.insert($0).inserted }
        let parRef = Dictionary(visibles.map { ($0.ref, $0) }, uniquingKeysWith: { premiere, _ in premiere })
        let ordre = urgentesRetenues.compactMap { parRef[$0] } + visibles.filter { !vues.contains($0.ref) }

        let poses = Recherche(ordre: ordre, nbUrgentes: urgentesRetenues.count, geometrie: geometrie).meilleure() ?? []
        let posees = Set(poses.map(\.ref))
        return Resultat(poses: poses, attendent: visibles.map(\.ref).filter { !posees.contains($0) },
                        urgentes: urgentesRetenues, visibles: visibles.map(\.ref))
    }

    // MARK: Disposer : une combinaison de formes tient-elle sur deux rangées ?

    /// Les cases de chaque carte montrée (`formes[i]` nil = absente), ou nil si la combinaison ne tient pas. Voir l'en-tête.
    static func disposer(_ ordre: [WidgetRef], formes: [Forme?], colonnes: Int) -> [Pose]? {
        var largeurHautes = 0
        var plates: [Int] = []
        for (i, f) in formes.enumerated() {
            guard let f else { continue }
            if f.cases.lignes >= 2 { largeurHautes += f.cases.colonnes } else { plates.append(i) }
        }
        let libre = colonnes - largeurHautes
        guard libre >= 0 else { return nil }
        let k = plates.count
        var rangees: [[Int]]?
        // Sur une grille large, essayer toutes les répartitions de douze plates coûterait des milliers de tours : la première
        // rangée se remplit dans l'ordre, puis la seconde. Sur cinq colonnes, plus de dix plates ne tiennent jamais.
        if k > 10 { return disposerPlates(plates, ordre, formes, colonnes: colonnes, libre: libre) }
        // Le masque le plus grand d'abord : la carte plate la plus haute dans la liste en rangée du haut quand c'est possible.
        var m = (1 << k) - 1
        while m >= 0 && rangees == nil {
            var haut: [Int] = [], bas: [Int] = []
            var lh = 0, lb = 0
            for (j, i) in plates.enumerated() {
                let w = formes[i]!.cases.colonnes
                if (m >> (k - 1 - j)) & 1 == 1 { haut.append(i); lh += w } else { bas.append(i); lb += w }
            }
            if lh <= libre && lb <= libre { rangees = [haut, bas] }
            m -= 1
        }
        guard let rangees else { return nil }
        var poses: [Pose] = []
        var x = 0
        var blocPose = k == 0
        for (i, f) in formes.enumerated() {
            guard let f else { continue }
            if f.cases.lignes >= 2 {
                poses.append(Pose(ref: ordre[i], forme: f, colonne: x, ligne: 0))
                x += f.cases.colonnes
            } else if !blocPose {
                blocPose = true
                for (y, rangee) in rangees.enumerated() {
                    var xi = x
                    for p in rangee {
                        let fp = formes[p]!
                        poses.append(Pose(ref: ordre[p], forme: fp, colonne: xi, ligne: y))
                        xi += fp.cases.colonnes
                    }
                }
                x += libre
            }
        }
        return poses
    }

    /// `disposer` quand les plates sont nombreuses : les hautes d'abord, puis les plates, rangée du haut puis du bas.
    private static func disposerPlates(_ plates: [Int], _ ordre: [WidgetRef], _ formes: [Forme?], colonnes: Int, libre: Int) -> [Pose]? {
        var poses: [Pose] = []
        var x = 0
        for (i, f) in formes.enumerated() {
            guard let f, f.cases.lignes >= 2 else { continue }
            poses.append(Pose(ref: ordre[i], forme: f, colonne: x, ligne: 0))
            x += f.cases.colonnes
        }
        var prises = [0, 0]
        for i in plates {
            let w = formes[i]!.cases.colonnes
            guard let y = prises.firstIndex(where: { $0 + w <= libre }) else { return nil }
            poses.append(Pose(ref: ordre[i], forme: formes[i]!, colonne: x + prises[y], ligne: y))
            prises[y] += w
        }
        return poses
    }

    /// Une grille de plus de deux lignes : chaque carte prend la première place libre, lue ligne par ligne. Essayé dans l'ordre de
    /// la liste, puis les plus grandes d'abord (elles ne trouvent plus de place quand les petites ont semé la grille).
    static func disposerEnLignes(_ ordre: [WidgetRef], formes: [Forme?], geometrie: GeometrieGrille) -> [Pose]? {
        let montrees = formes.indices.filter { formes[$0] != nil }
        let parTaille = montrees.sorted { (-formes[$0]!.aire, $0) < (-formes[$1]!.aire, $1) }
        essai: for suite in [montrees, parTaille] {
            var prises = [Bool](repeating: false, count: geometrie.colonnes * geometrie.lignes)
            var poses: [Pose?] = Array(repeating: nil, count: formes.count)
            for i in suite {
                let f = formes[i]!, (w, h) = f.cases
                guard w <= geometrie.colonnes, h <= geometrie.lignes else { return nil }
                var place: (Int, Int)?
                recherche: for y in 0...(geometrie.lignes - h) {
                    for x in 0...(geometrie.colonnes - w)
                    where (y..<(y + h)).allSatisfy({ l in (x..<(x + w)).allSatisfy { !prises[l * geometrie.colonnes + $0] } }) {
                        place = (x, y)
                        break recherche
                    }
                }
                guard let (x, y) = place else { continue essai }
                for l in y..<(y + h) { for c in x..<(x + w) { prises[l * geometrie.colonnes + c] = true } }
                poses[i] = Pose(ref: ordre[i], forme: f, colonne: x, ligne: y)
            }
            return poses.compactMap { $0 }
        }
        return nil
    }

    // MARK: Le score (lexicographique, le plus grand gagne)

    /// `a` vaut-il STRICTEMENT mieux que `b` ? Même longueur.
    static func mieux(_ a: [Int], _ b: [Int]) -> Bool {
        for i in a.indices where a[i] != b[i] { return a[i] > b[i] }
        return false
    }

    /// La recherche élaguée (`elaguer: false` : la recherche complète de la maquette, pour la preuve d'équivalence).
    struct Recherche {
        let ordre: [CarteRangee]
        let nbUrgentes: Int
        let geometrie: GeometrieGrille
        var elaguer = true
        /// Feuilles visitées (mesure de l'élagage, lue par les tests).
        private(set) var feuilles = 0

        init(ordre: [CarteRangee], nbUrgentes: Int, geometrie: GeometrieGrille, elaguer: Bool = true) {
            self.ordre = ordre; self.nbUrgentes = nbUrgentes; self.geometrie = geometrie; self.elaguer = elaguer
        }

        func meilleure() -> [Pose]? {
            var r = self
            return r.chercher()
        }

        mutating func chercher() -> [Pose]? {
            let n = ordre.count
            let refs = ordre.map(\.ref)
            let colonnes = geometrie.colonnes
            let cases = colonnes * geometrie.lignes
            // Les verrouillées hors alerte, dans l'ordre (critère 2).
            let verrous = (nbUrgentes..<n).filter { ordre[$0].verrou }
            let aireMax = ordre.map { min(cases, $0.formes.map(\.aire).max() ?? 0) }
            let peutMontrer = ordre.map { !$0.formes.isEmpty }
            // La plus petite aire de chaque carte, pour borner « montrer » (`score`). Resserrée le 15/12 : « montrer » passe avant
            // le verrou, et avec l'ancienne borne (toute carte non choisie comptée montrée) la recherche de 8 cartes à toutes les
            // formes prenait 13 ms (exigence : moins de 5).
            let aireMin = ordre.map { $0.formes.map(\.aire).min() ?? Int.max }
            // La taille LISIBLE de chaque carte en alerte : sa plus grande forme jusqu'à `aireAlerte`, sinon sa plus petite.
            // (Les Agents n'ont pas de 2 × 2 : sans ce plafond par carte, leur 3 × 2 comptait comme « lisible » et faisait
            // attendre les tâches lourdes, captures du 15/12.)
            let cibleAlerte = ordre.map { c in
                c.formes.map(\.aire).filter { $0 <= CompositionMur.aireAlerte }.max() ?? (c.formes.map(\.aire).min() ?? 0)
            }
            var choix = [Forme?](repeating: nil, count: n)
            var meilleur: (score: [Int], poses: [Pose])?
            var feuillesVues = 0
            // La référence garde sa recherche complète, à l'identique.
            let reference = geometrie.colonnes == GeometrieGrille.mur.colonnes && geometrie.lignes == GeometrieGrille.mur.lignes
            let grille = geometrie
            var noeuds = 0

            func disposer(_ choix: [Forme?]) -> [Pose]? {
                grille.lignes == 2 ? CompositionMur.disposer(refs, formes: choix, colonnes: colonnes)
                                   : CompositionMur.disposerEnLignes(refs, formes: choix, geometrie: grille)
            }

            /// Le score si les cartes `0..<i` sont choisies et les autres à leur meilleur possible (`i == n` : le score exact).
            func score(jusqua i: Int) -> [Int] {
                var aires = [Int](repeating: 0, count: n)
                var montre = [Int](repeating: 0, count: n)
                // Borne plus serrée : une carte non choisie ne peut pas dépasser les cases encore libres.
                var prises = 0
                for j in 0..<i { prises += choix[j]?.aire ?? 0 }
                let libres = max(0, cases - prises)
                // « Montrer » des cartes non choisies : dans l'ordre de la liste, chacune prend au moins sa plus petite aire dans
                // ce qui reste. C'est une borne LEXICOGRAPHIQUE exacte : si une vraie combinaison montrait une carte que ce
                // décompte refuse, elle montrerait aussi toutes celles d'avant (même préfixe), qui prennent au moins leur plus
                // petite aire ; il ne lui resterait pas plus de cases qu'ici, contradiction.
                var resteAMontrer = libres
                // « Montrer » d'une verrouillée, borné carte par carte (elle passe avant les autres, le décompte dans l'ordre
                // de la liste ne la borne pas).
                var verrouMontre = [Int](repeating: 0, count: n)
                for j in 0..<n {
                    if j < i {
                        aires[j] = choix[j]?.aire ?? 0
                        montre[j] = choix[j] == nil ? 0 : 1
                        verrouMontre[j] = montre[j]
                    } else {
                        verrouMontre[j] = peutMontrer[j] && aireMin[j] <= libres ? 1 : 0
                        // Une carte que le décompte ne montre pas compte 0 case : une combinaison au même « montrer » ne la
                        // montre pas non plus (sinon son « montrer » différerait, et la comparaison s'arrêterait là).
                        if peutMontrer[j] && aireMin[j] <= resteAMontrer {
                            montre[j] = 1
                            resteAMontrer -= aireMin[j]
                            aires[j] = min(aireMax[j], libres)
                        }
                    }
                }
                var s: [Int] = []
                s.reserveCapacity(2 * nbUrgentes + 2 * verrous.count + 2 * n + 1)
                // Une alerte est d'abord MONTRÉE, puis les verrouillées sont MONTRÉES (la musique rétrécit, elle ne disparaît
                // jamais pour qu'une alerte grandisse : captures du 15/12, deux alertes en 2 × 2 la faisaient sortir), puis
                // l'alerte devient LISIBLE (sa taille d'alerte, `cibleAlerte`), puis toutes les cartes qui ont à dire, puis les verrouillées gardent leur taille, puis seulement l'alerte grandit au-delà.
                // - Lisible AVANT « montrer » : aux captures du 15/12, six pannes tombaient en 1 × 1 (« 6 en panne », aucun nom)
                //   pour laisser une « Caisse indisponible » se montrer. Une alerte qui ne dit pas quoi n'en est plus une.
                // - Verrou APRÈS « montrer » (15/12 : « que la musique prenne une taille beaucoup plus petite pour
                //   afficher d'autres widgets s'il y a des problèmes ou des choses en cours ») : une verrouillée cède de la place
                //   pour qu'une carte de plus SE MONTRE, jamais pour qu'une autre GRANDISSE.
                // - Verrou AVANT la taille des alertes (14/12 : la musique ne doit pas trop rétrécir ; aux captures, un
                //   RDV en alerte la réduisait à une bande pour prendre 3 × 2 alors qu'il tient très bien en 2 × 2 à côté d'elle).
                s += montre[0..<nbUrgentes]
                s += verrous.map { verrouMontre[$0] }
                s += (0..<nbUrgentes).map { min(aires[$0], cibleAlerte[$0]) }
                s += montre
                s += verrous.map { aires[$0] }
                s += aires[0..<nbUrgentes]
                s.append(min(cases, aires.reduce(0, +)))
                s += aires
                return s
            }

            func descendre(_ i: Int, largeurHautes: Int, aire: Int) {
                if grille.lignes == 2, largeurHautes > colonnes { return }
                noeuds += 1
                if !reference, noeuds > CompositionMur.noeudsMaximum { return }
                if elaguer {
                    if aire > cases { return }
                    if let m = meilleur, i < n, !CompositionMur.mieux(score(jusqua: i), m.score) { return }
                }
                if i == n {
                    feuillesVues += 1
                    guard let poses = disposer(choix) else { return }
                    let s = score(jusqua: n)
                    if meilleur == nil || CompositionMur.mieux(s, meilleur!.score) { meilleur = (s, poses) }
                    return
                }
                for f in ordre[i].formes {
                    choix[i] = f
                    descendre(i + 1, largeurHautes: largeurHautes + (f.cases.lignes >= 2 ? f.cases.colonnes : 0),
                              aire: aire + f.aire)
                }
                choix[i] = nil
                descendre(i + 1, largeurHautes: largeurHautes, aire: aire)
            }
            /// La solution gloutonne d'où part la recherche hors de la référence : chaque carte se montre à sa plus petite taille
            /// (alertes et verrouillées d'abord), puis elles grandissent (verrouillées, alertes, puis toutes à tour de rôle).
            func amorcer() {
                func essayer(_ i: Int, _ f: Forme) -> Bool {
                    let avant = choix[i]
                    choix[i] = f
                    if disposer(choix) != nil { return true }
                    choix[i] = avant
                    return false
                }
                let tete = Array(0..<nbUrgentes) + verrous
                for i in tete + (0..<n).filter({ !tete.contains($0) }) {
                    for f in ordre[i].formes.sorted(by: { $0.aire < $1.aire }) where choix[i] == nil { _ = essayer(i, f) }
                }
                for i in verrous + Array(0..<nbUrgentes) where choix[i] != nil {
                    for f in ordre[i].formes where f.aire > choix[i]!.aire { if essayer(i, f) { break } }
                }
                var grandi = true
                while grandi {
                    grandi = false
                    for i in 0..<n where choix[i] != nil {
                        for f in ordre[i].formes.sorted(by: { $0.aire < $1.aire }) where f.aire > choix[i]!.aire {
                            if essayer(i, f) { grandi = true; break }
                        }
                    }
                }
                if let poses = disposer(choix) { meilleur = (score(jusqua: n), poses) }
                choix = [Forme?](repeating: nil, count: n)
            }
            if !reference { amorcer() }
            descendre(0, largeurHautes: 0, aire: 0)
            feuilles = feuillesVues
            return meilleur?.poses
        }
    }
}
