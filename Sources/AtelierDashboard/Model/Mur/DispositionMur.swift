import Foundation
import MonitorEngine

// MARK: - La disposition du mur : ce que l'utilisateur a rangé, une fonction PURE et versionnée (R2, D5')
//
// Avant R2 le mur se plaçait tout seul d'après une note d'importance (0-100) par widget : la grande case
// allait au plus « important » du moment, et ce qui ne tenait pas disparaissait en silence. L'utilisateur a tranché
// (re-cadrage du 09/11) : c'est LUI qui range. Une disposition dit, pour chaque widget, sa page (1, 2 ou
// masqué), sa case d'origine et sa forme parmi celles que le widget déclare. Rien d'autre ne place : ni score,
// ni heure, ni humeur. Seules les alertes déplacent quelque chose, temporairement (`Alertes`), SANS toucher
// à ce fichier.
//
// Tout ici est pur : pas de disque, pas de vue, pas d'horloge. Le stockage est `MagasinDispositionMur`,
// l'état observable `ModeleDispositionMur`.
//
// Trois garanties :
//  1. Une disposition APRÈS réparation est toujours valide : chaque widget du registre y figure UNE fois, sa
//     forme est une de celles qu'il déclare, rien ne sort de la grille, rien ne se chevauche sur une page.
//  2. Ce qui ne peut pas rester où le fichier le dit (case hors grille, chevauchement, widget que le fichier
//     ne connaissait pas) est POUSSÉ en page 2, jamais perdu en silence : chaque réparation est dite
//     (`Reparation.phrase`). Le seul cas où un widget finit masqué faute de place est dit aussi.
//  3. Par défaut RIEN n'est masqué : le mur de musique d'avant R2 en page 1 (Spotify en grande case, la caisse
//     et les rendez-vous à droite), les services et les agents en page 2.

/// La page du mur où un widget est rangé.
public enum PageMur: String, Codable, CaseIterable, Sendable {
    case premiere = "1"
    case seconde = "2"
    /// Hors du mur : il n'apparaît que le temps d'une alerte (une panne se voit toujours).
    case masque = "masque"

    var libelle: String {
        switch self {
        case .premiere: L("Page 1")
        case .seconde: L("Page 2")
        case .masque: L("Hors du mur")
        }
    }
}

/// Où un widget est rangé : sa page, sa case d'origine et sa forme.
struct PoseWidget: Equatable, Sendable, Codable {
    var ref: WidgetRef
    var page: PageMur
    var colonne: Int
    var ligne: Int
    var forme: Forme

    var placement: Placement { Placement(ref: ref, forme: forme, colonne: colonne, ligne: ligne) }

    // MARK: La note « version posée » (V1.9), à côté de la pose et jamais dedans
    //
    // `version_posee` est ÉCRITE à côté de chaque place (`NoteVersionPosee`) mais n'est PAS un champ de la pose : la disposition
    // reste pure, deux poses au même endroit sont égales quelle que soit leur note, et la réparation, l'éditeur et les alertes ne
    // la voient jamais. Les notes voyagent par un canal à côté : le modèle les tient (`ModeleDispositionMur.versionsPosees`), le
    // magasin les lit (`MagasinDispositionMur.sonder`) et les écrit en passant ce dictionnaire à l'encodeur.
    private enum CodingKeys: String, CodingKey {
        case ref, page, colonne, ligne, forme
        case versionPosee = "version_posee"
    }

    /// Clé de `userInfo` : le dictionnaire `ref.cle → note` que l'encodeur écrit à côté de chaque pose.
    static let cleVersionsPosees = CodingUserInfoKey(rawValue: "atelier.mur.versionsPosees")!

    init(ref: WidgetRef, page: PageMur, colonne: Int, ligne: Int, forme: Forme) {
        self.ref = ref; self.page = page; self.colonne = colonne; self.ligne = ligne; self.forme = forme
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(WidgetRef.self, forKey: .ref)
        page = try c.decode(PageMur.self, forKey: .page)
        colonne = try c.decode(Int.self, forKey: .colonne)
        ligne = try c.decode(Int.self, forKey: .ligne)
        forme = try c.decode(Forme.self, forKey: .forme)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ref, forKey: .ref)
        try c.encode(page, forKey: .page)
        try c.encode(colonne, forKey: .colonne)
        try c.encode(ligne, forKey: .ligne)
        try c.encode(forme, forKey: .forme)
        if let note = (encoder.userInfo[Self.cleVersionsPosees] as? [String: String])?[ref.cle] {
            try c.encode(note, forKey: .versionPosee)
        }
    }
}

/// Ce que le registre sait de chaque widget : ses formes déclarées, la préférée d'abord. La disposition n'a
/// besoin de rien d'autre (ni de vue, ni de données).
typealias FormesDeclarees = [WidgetRef: [Forme]]

/// Une chose que la réparation a dû changer : dite à la personne, jamais corrigée en silence.
enum Reparation: Equatable, Sendable {
    /// Le widget n'existe pas (plus) dans ce Dashboard : sa pose est retirée.
    case inconnuRetire(String)
    /// Deux poses pour le même widget : la seconde est retirée.
    case doublonRetire(WidgetRef)
    /// La forme n'est pas une de celles que le widget déclare.
    case formeCorrigee(WidgetRef, de: Forme, vers: Forme)
    /// Case hors de la grille ou déjà prise : poussé en page 2.
    case poussee(WidgetRef, RaisonPoussee)
    /// Le widget n'avait aucune pose : le Dashboard lui en donne une (page 2, ou sa place du mur par défaut
    /// quand plus rien du fichier ne servait ; un plugin va hors du mur, `ReglesReparation.pluginsHorsDuMur`).
    case ajoutee(WidgetRef)
    /// Plus aucune place nulle part (page 2 pleine) : masqué, en le disant.
    case masqueFauteDePlace(WidgetRef)

    enum RaisonPoussee: Equatable, Sendable {
        case horsGrille
        case chevauche(WidgetRef)
    }

    var phrase: String {
        switch self {
        case .inconnuRetire(let cle): L("« \(cle) » n'existe pas dans cette app : sa place est retirée du mur.")
        case .doublonRetire(let ref): L("« \(TitresWidgets.titre(ref)) » était rangé deux fois : la seconde place est retirée.")
        case .formeCorrigee(let ref, let de, let vers): L("« \(TitresWidgets.titre(ref)) » ne sait pas prendre la forme \(de.rawValue) : il prend \(vers.rawValue).")
        case .poussee(let ref, .horsGrille): L("« \(TitresWidgets.titre(ref)) » sortait de la grille : \(Self.devenir(ref)).")
        case .poussee(let ref, .chevauche(let autre)): L("« \(TitresWidgets.titre(ref)) » recouvrait « \(TitresWidgets.titre(autre)) » : \(Self.devenir(ref)).")
        case .ajoutee(let ref): L("« \(TitresWidgets.titre(ref)) » n'avait pas encore de place : l'app lui en donne une.")
        case .masqueFauteDePlace(let ref): L("« \(TitresWidgets.titre(ref)) » n'a trouvé aucune place, même en page 2 : il est masqué. Libère de la place pour le remettre.")
        }
    }

    /// Où va ce qui ne tient pas, dit à la personne. Un plugin ne va jamais en page 2 de lui-même (voir
    /// `ReglesReparation.pluginsHorsDuMur`) : il sort du mur, et les Réglages le remettent.
    private static func devenir(_ ref: WidgetRef) -> String {
        ref.estPlugin ? L("il est sorti du mur (Réglages > Widgets le remet)") : L("il est passé en page 2")
    }
}

/// Les règles de la réparation. La production les prend TOUTES (`.production`) ; chaque champ est un endroit
/// où le code pourrait se tromper, et `ReparationMutationTests` joue une version du code à laquelle UNE règle
/// manque pour vérifier que les tests la remarqueraient (test de mutation de la table, pas de la prod).
struct ReglesReparation: Equatable, Sendable {
    var retireLesInconnus = true
    var retireLesDoublons = true
    var corrigeLesFormes = true
    var verifieLaGrille = true
    var verifieLesChevauchements = true
    var ajouteLesAbsents = true
    /// Où va ce qui ne tient pas. La page 2, jamais la page 1 (celle de la personne) ni nulle part.
    var pageDeRepli: PageMur = .seconde
    /// Un plugin sans place (neuf, ou dont la case ne tient plus) va HORS DU MUR, jamais en page 2. WHY (demande du
    /// 09/11 : « j'ai une page en plus, ce n'est pas très pratique ») : approuver un plugin ne doit pas faire
    /// apparaître une page que la personne n'a pas voulue ; c'est elle qui le pose (Réglages > Widgets). Sans cette
    /// règle, le premier plugin approuvé recréerait la page 2 que le mur par défaut vient de perdre.
    var pluginsHorsDuMur = true
    /// Les cartes natives apparues après coup qui attendent hors du mur, SANS rien dire ni réécrire le fichier
    /// (`ModuleUnite.attendSurUnMurDejaRange`) : le mur de la personne ne bouge pas tout seul (la météo, 23/12).
    var attendent: Set<WidgetRef> = []

    static let production = ReglesReparation(attendent: DefautsRangement.registre.attendent)
}

struct DispositionMur: Equatable, Sendable {
    /// Version 2 (V1 §1.1) : un plugin se pose par EXEMPLAIRE (`plugin.<id>#<exemplaire>`). La version 1 écrivait
    /// `plugin.<id>` ; elle est toujours lue (comme l'exemplaire « principal ») et réécrite en version 2 avec une
    /// copie de l'ancien fichier (`mur.json.v1`, `ModeleDispositionMur.charger`).
    static let versionCourante = 2
    /// Version 3 (mur par priorité, 14/12) : le fichier porte en plus, à la racine, le `rangement` (`CarteRangee`), écrit À CÔTÉ
    /// des poses comme `compose` (la disposition reste pure). Les poses y restent : elles disent quelles cartes le mur sert et
    /// gardent les places des plugins absents. Écrite seulement quand un rangement l'accompagne (`MagasinDispositionMur.ecrire`).
    static let versionRangement = 3
    /// Les versions que ce Dashboard sait lire.
    static let versionsLues = 1...3
    /// Clé de `userInfo` : la version que l'encodeur écrit (3 quand un rangement accompagne les poses). Absente : 2.
    static let cleVersionEcrite = CodingUserInfoKey(rawValue: "atelier.mur.versionEcrite")!

    /// Les poses, dans l'ordre du fichier (stable : un diff reste lisible).
    var poses: [PoseWidget]

    init(poses: [PoseWidget] = []) { self.poses = poses }

    func pose(_ ref: WidgetRef) -> PoseWidget? { poses.first { $0.ref == ref } }

    /// Les poses d'une page, dans l'ordre de lecture (ligne, puis colonne).
    func poses(page: PageMur) -> [PoseWidget] {
        poses.filter { $0.page == page }.sorted { ($0.ligne, $0.colonne, $0.ref.cle) < ($1.ligne, $1.colonne, $1.ref.cle) }
    }

    func placements(page: PageMur) -> [Placement] { poses(page: page).map(\.placement) }

    // MARK: Le mur par défaut

    /// Le mur de musique en page 1 ; les services et les agents hors du mur, ils n'apparaissent qu'en alerte.
    /// WHY (09/11 : « j'ai une page en plus, ce n'est pas très pratique ») : la pastille de l'en-tête dit
    /// déjà l'état des services et la page Agents existe ; une page 2 par défaut doublait les deux.
    /// Un widget que le registre déclare et que cette table ne connaît pas (un plugin) est posé HORS DU MUR par
    /// la réparation (`pluginsHorsDuMur`) : la personne le place elle-même.
    static func parDefaut(_ declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur,
                          regles: ReglesReparation = .production) -> DispositionMur {
        DispositionMur(poses: tableParDefaut(declarations, geometrie: geometrie))
            .reparee(declarations, geometrie: geometrie, regles: regles).disposition
    }

    /// La table du mur par défaut, réduite à ce que les widgets déclarent. Valide par construction (les cases
    /// ci-dessous tiennent dans la grille et ne se recouvrent pas) : la réparation s'en sert aussi quand il ne
    /// reste AUCUNE pose d'un fichier (voir `reparee`).
    ///
    /// Chaque unité DÉCLARE sa case (`ModuleUnite.poseParDefaut`, P1) : la musique en grand, la caisse puis les rendez-vous
    /// à droite en page 1, les services et les agents hors du mur. Une unité absente de cette build n'y est pas, et ses
    /// voisines gardent la leur. L'ordre est le RANG déclaré : c'est l'ordre des poses que `mur.json` écrit.
    static func tableParDefaut(_ declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur) -> [PoseWidget] {
        table(declarees: RegistreModules.tous.compactMap { m in m.poseParDefaut.map { (kind: m.kind, pose: $0) } },
              declarations: declarations, geometrie: geometrie)
    }

    /// La table depuis ce que les unités déclarent (pur, testé sans registre : `MurParDefautCombleTests`).
    ///
    /// 1. Chaque case déclarée, dans l'ordre du RANG, si l'unité déclare bien cette forme.
    /// 2. Puis les cases que la build laisse VIDES en page 1 sont COMBLÉES (P4b, 01/12) : une unité hors du mur qui le déclare
    ///    (`PoseParDefaut.comble`) y prend la première place libre (`premierePlace`, sa forme préférée d'abord), dans l'ordre
    ///    du rang. WHY : le produit public n'a pas la caisse ; sa case (3, 0) restait blanche sur une installation neuve
    ///    (capture du mur public, P4). Un mur neuf est plein, jamais une case blanche ni une donnée inventée : seule une unité
    ///    qui a une donnée sans compte le déclare (les services, que ce Mac surveille). Chez l'atelier la page 1 est pleine
    ///    (musique 3 × 2, caisse, rendez-vous) : rien n'est comblé, son mur ne change pas d'une case.
    /// Valide par construction : les cases déclarées ne se recouvrent pas (`DispositionMurTests`), et une case comblée est
    /// une place libre par définition.
    static func table(declarees: [(kind: WidgetKind, pose: PoseParDefaut)], declarations: FormesDeclarees,
                      geometrie: GeometrieGrille = .mur) -> [PoseWidget] {
        let retenues = declarees
            .sorted { $0.pose.rang < $1.pose.rang }
            .map { kind, pose in
                (pose: PoseWidget(ref: .natif(kind), page: pose.page, colonne: pose.colonne, ligne: pose.ligne, forme: pose.forme),
                 comble: pose.comble)
            }
            .filter { declarations[$0.pose.ref]?.contains($0.pose.forme) == true }
        var table = retenues.map(\.pose)
        for i in retenues.indices where retenues[i].comble && table[i].page == .masque {
            let formes = [table[i].forme] + (declarations[table[i].ref] ?? []).filter { $0 != table[i].forme }
            guard let (forme, colonne, ligne) = premierePlace(formes, page: .premiere, parmi: table, geometrie: geometrie)
            else { continue }
            table[i] = PoseWidget(ref: table[i].ref, page: .premiere, colonne: colonne, ligne: ligne, forme: forme)
        }
        return table
    }

    /// Le mur par défaut des natifs : ce que montre une scène sans carrousel (capture, test) et ce que
    /// « Rétablir le mur par défaut » remet. Calculé depuis les formes que les natifs déclarent.
    static let parDefautDesNatifs: DispositionMur = {
        parDefaut(FormesNatives.declarations)
    }()

    // MARK: La réparation

    /// Ce que la réparation changerait : vide = la disposition est valide.
    func verifier(_ declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur,
                  regles: ReglesReparation = .production) -> [Reparation] {
        reparee(declarations, geometrie: geometrie, regles: regles).reparations
    }

    /// Rend une disposition VALIDE où rien n'est perdu : chaque widget du registre y figure une fois, dans une
    /// forme qu'il déclare, dans la grille, sans chevaucher personne. Ce qui ne tient pas passe en page 2.
    /// Déterministe : même entrée, même sortie, dans l'ordre du fichier puis par clé.
    func reparee(_ declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur,
                 regles: ReglesReparation = .production) -> (disposition: DispositionMur, reparations: [Reparation]) {
        var reparations: [Reparation] = []
        var gardees: [PoseWidget] = []
        var vus = Set<WidgetRef>()
        /// Ce qui doit trouver une place en page de repli : la forme voulue d'abord.
        var apousser: [(ref: WidgetRef, forme: Forme)] = []

        for var pose in poses {
            if regles.retireLesInconnus, declarations[pose.ref] == nil {
                reparations.append(.inconnuRetire(pose.ref.cle)); continue
            }
            if !vus.insert(pose.ref).inserted, regles.retireLesDoublons {
                reparations.append(.doublonRetire(pose.ref)); continue
            }
            if regles.corrigeLesFormes, let formes = declarations[pose.ref], let premiere = formes.first,
               !formes.contains(pose.forme) {
                reparations.append(.formeCorrigee(pose.ref, de: pose.forme, vers: premiere))
                pose.forme = premiere
            }
            if pose.page != .masque {
                if regles.verifieLaGrille, !Grille.tient(pose.forme, colonne: pose.colonne, ligne: pose.ligne, geometrie: geometrie) {
                    reparations.append(.poussee(pose.ref, .horsGrille))
                    apousser.append((pose.ref, pose.forme)); continue
                }
                if regles.verifieLesChevauchements,
                   let autre = gardees.first(where: {
                       $0.page == pose.page && Grille.chevauchent($0.forme, $0.colonne, $0.ligne, pose.forme, pose.colonne, pose.ligne)
                   }) {
                    reparations.append(.poussee(pose.ref, .chevauche(autre.ref)))
                    apousser.append((pose.ref, pose.forme)); continue
                }
            }
            gardees.append(pose)
        }

        if regles.ajouteLesAbsents {
            // Un fichier dont plus aucune pose ne survit (vide, ou que des widgets disparus) est un mur jamais
            // réglé : il prend le mur par défaut, pas une pile en page 2 où le dernier arrivé n'aurait plus de
            // place (la musique, la plus grande, tombait la dernière dans l'ordre des clés).
            if gardees.isEmpty, apousser.isEmpty {
                for pose in Self.tableParDefaut(declarations, geometrie: geometrie) {
                    reparations.append(.ajoutee(pose.ref))
                    gardees.append(pose); vus.insert(pose.ref)
                }
            }
            for ref in declarations.keys.sorted(by: { $0.cle < $1.cle }) where !vus.contains(ref) {
                if regles.attendent.contains(ref) {
                    gardees.append(PoseWidget(ref: ref, page: .masque, colonne: 0, ligne: 0, forme: declarations[ref]?.first ?? .small))
                    continue
                }
                reparations.append(.ajoutee(ref))
                apousser.append((ref, declarations[ref]?.first ?? .small))
            }
        }

        for (ref, voulue) in apousser {
            let formes = [voulue] + (declarations[ref] ?? []).filter { $0 != voulue }
            if regles.pluginsHorsDuMur, ref.estPlugin {
                // Hors du mur, sa forme préférée gardée : c'est celle qu'il prendra quand la personne le posera.
                gardees.append(PoseWidget(ref: ref, page: .masque, colonne: 0, ligne: 0, forme: formes.first ?? .small))
                continue
            }
            if let (forme, colonne, ligne) = Self.premierePlace(formes, page: regles.pageDeRepli, parmi: gardees, geometrie: geometrie) {
                gardees.append(PoseWidget(ref: ref, page: regles.pageDeRepli, colonne: colonne, ligne: ligne, forme: forme))
            } else {
                reparations.append(.masqueFauteDePlace(ref))
                gardees.append(PoseWidget(ref: ref, page: .masque, colonne: 0, ligne: 0, forme: formes.first ?? .small))
            }
        }
        return (DispositionMur(poses: gardees), reparations)
    }

    /// La première case libre de `page` pour l'une des `formes` (essayées dans l'ordre), lue ligne par ligne.
    static func premierePlace(_ formes: [Forme], page: PageMur, parmi poses: [PoseWidget],
                              geometrie: GeometrieGrille = .mur) -> (forme: Forme, colonne: Int, ligne: Int)? {
        let sur = poses.filter { $0.page == page }
        for forme in formes {
            for ligne in 0..<geometrie.lignes {
                for colonne in 0..<geometrie.colonnes
                where Grille.tient(forme, colonne: colonne, ligne: ligne, geometrie: geometrie)
                    && !sur.contains(where: { Grille.chevauchent($0.forme, $0.colonne, $0.ligne, forme, colonne, ligne) }) {
                    return (forme, colonne, ligne)
                }
            }
        }
        return nil
    }
}

// MARK: - Le fichier : JSON versionné, lu élément par élément

extension DispositionMur: Codable {
    private enum Cles: String, CodingKey { case version, poses }

    /// Le fichier d'une version plus récente que ce Dashboard n'est pas deviné.
    enum ErreurFichier: Error, Equatable {
        case versionIncompatible(Int)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        let version = try c.decode(Int.self, forKey: .version)
        guard Self.versionsLues.contains(version) else { throw ErreurFichier.versionIncompatible(version) }
        let collecteur = decoder.userInfo[FichierRaccourcis.cleCollecteur] as? FichierRaccourcis.Collecteur
        var liste = try c.nestedUnkeyedContainer(forKey: .poses)
        // Une pose qu'on ne comprend pas (widget inconnu, forme inconnue) est laissée de côté ET dite : elle ne
        // défait pas les autres. La réparation rend ensuite sa place à un widget connu qui y perdait la sienne.
        poses = FichierRaccourcis.lireTolerant(PoseWidget.self, dans: &liste, collecteur: collecteur) {
            L("Une place du mur est ignorée : \($0)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Cles.self)
        try c.encode(encoder.userInfo[Self.cleVersionEcrite] as? Int ?? Self.versionCourante, forKey: .version)
        try c.encode(poses, forKey: .poses)
    }
}
