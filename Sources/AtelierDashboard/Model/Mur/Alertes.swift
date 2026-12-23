import Foundation
import MonitorEngine

// MARK: - Les alertes : la seule chose qui déplace quelque chose sur le mur (R2, D6')
//
// Le mur est rangé par la personne (`DispositionMur`). Rien ne le réarrange selon l'heure, l'humeur ou une note
// d'importance. Seules QUATRE situations pressantes, dans cet ordre de force, déplacent un widget :
//
//   1. un service en panne
//   2. un rendez-vous dans 30 minutes ou moins
//   3. un agent qui attend l'utilisateur (une cause déclarée par l'unité agents depuis P1d, `ModuleUnite.causesAlerte`)
//   4. l'échec d'un plugin (P4) — seulement si la personne l'a autorisé à l'approbation du plugin
//
// Ce que fait une alerte : elle ÉCHANGE sa place avec la grande case de la page 1 (le widget qui y était
// prend la case de l'alerte, tout est dit et rien ne disparaît). Une SECONDE alerte échange sa place avec la
// première tuile de la page 1 qui n'est pas déjà une alerte. Au plus deux alertes bougent quelque chose : une
// troisième reste où l'utilisateur l'a rangée (elle reste visible, le mur ne devient pas un jeu de chaises).
//
// Quand l'alerte cesse, tout reste en place encore 60 secondes (`Alertes.tenue`) : une panne qui clignote
// (revient, repart) ne fait pas danser le mur. Passé ce délai tout revient comme l'utilisateur l'a rangé.
//
// Un widget hors du mur (services et agents par défaut) revient le temps de son alerte, SANS page 2. Ce qu'il déplace
// reste à l'écran : il prend la case de la dernière tuile de la page 1 (à la plus grande de ses formes qui y tient), et
// cette tuile sort du mur le temps de l'alerte (dit). Aucune forme ne tient ou aucune tuile : le déplacé sort (dit).
//
// Tout ce fichier est pur : l'heure est un paramètre (`now`), jamais lue ici. Les règles sont des TABLES
// (`TableAlertes`, `ReglesAlertes`) que les tests de mutation altèrent une à une.

/// Pourquoi un widget réclame la grande case. Ouverte depuis P1d (décision « unités en modules » du 30/11) : le cœur déclare
/// les causes qu'il connaît (une panne, un rendez-vous, un plugin), une unité déclare les siennes
/// (`ModuleUnite.causesAlerte` : « un agent attend » est à l'unité agents), avec leur FORCE. L'ordre de production
/// (`TableAlertes.production`) est celui des forces, pas celui du registre.
public struct CauseAlerte: Hashable, CaseIterable, Sendable, CustomStringConvertible {
    /// Stable : l'ancien nom du cas (`agentQuiAttend`).
    let id: String
    /// Dite à la personne (Réglages > Widgets, aperçu).
    let phrase: String
    /// Le rang dans l'ordre de force, de la plus forte (0) à la plus faible.
    let force: Int

    // L'identité est l'identifiant : la phrase et la force en dérivent.
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
    public var description: String { id }

    /// `package` depuis P2d : une unité d'un module séparé (les agents) déclare sa cause. Même signature que l'initialiseur
    /// membre à membre.
    public init(id: String, phrase: String, force: Int) { self.id = id; self.phrase = phrase; self.force = force }

    static let panneDeService = CauseAlerte(id: "panneDeService", phrase: L("un service est tombé"), force: 0)
    static let rendezVousImminent = CauseAlerte(id: "rendezVousImminent", phrase: L("un rendez-vous est dans 30 minutes ou moins"),
                                                force: 1)
    static let echecDePlugin = CauseAlerte(id: "echecDePlugin", phrase: L("un plugin a échoué"), force: 3)

    /// Les causes du cœur, puis celles que les unités du mur déclarent, par force.
    public static var allCases: [CauseAlerte] {
        ([panneDeService, rendezVousImminent, echecDePlugin] + RegistreModules.tous.flatMap(\.causesAlerte))
            .sorted { $0.force != $1.force ? $0.force < $1.force : $0.id < $1.id }
    }
}

/// Un widget qui réclame de la place, et pourquoi.
public struct AlerteMur: Hashable, Sendable {
    var ref: WidgetRef
    var cause: CauseAlerte

    /// `package` depuis P2d (l'alerte « un agent attend »). Même signature que l'initialiseur membre à membre.
    public init(ref: WidgetRef, cause: CauseAlerte) { self.ref = ref; self.cause = cause }
}

/// L'ordre de force des causes : UNE table, pas une comparaison éparpillée. Les tests de mutation la retournent.
struct TableAlertes: Equatable, Sendable {
    /// De la plus forte à la plus faible.
    var ordre: [CauseAlerte]

    /// Les causes connues, par force (`CauseAlerte.allCases`) : une unité qui déclare une cause y prend son rang.
    static let production = TableAlertes(ordre: CauseAlerte.allCases)

    func rang(_ cause: CauseAlerte) -> Int { ordre.firstIndex(of: cause) ?? ordre.count }

    func trier(_ alertes: [AlerteMur]) -> [AlerteMur] {
        alertes.sorted {
            let (a, b) = (rang($0.cause), rang($1.cause))
            return a != b ? a < b : $0.ref.cle < $1.ref.cle
        }
    }
}

/// Les règles de l'échange. La production les prend toutes ; chaque champ est un endroit où le code pourrait
/// se tromper, et `AlertesMutationTests` joue le code SANS une règle pour vérifier que les tests la voient.
struct ReglesAlertes: Equatable, Sendable {
    /// Au plus ce nombre d'alertes déplacent quelque chose.
    var maximum = 2
    /// Le widget déplacé prend la case de l'alerte (sinon il serait perdu).
    var cedeReprendLaCaseDeLAlerte = true
    /// Un widget hors du mur (masqué) revient le temps de son alerte : une panne se voit toujours (09/11 :
    /// la page 2 par défaut gênait, les services et les agents sont sortis du mur, leurs alertes doivent rester).
    var leMasqueRevientEnAlerte = true
    /// Quand l'alerte vient de hors du mur, le déplacé (la musique) reste À L'ÉCRAN, dans la case de la dernière tuile,
    /// qui sort du mur le temps de l'alerte (28/11 : « une panne ne chasse pas la musique »). Levée, la musique
    /// disparaît de l'écran (le comportement du 09/11 au 28/11, la régression).
    var leDeplaceResteAuMurSiLAlerteVientDuMasque = true
    /// La seconde alerte prend la première tuile (sinon elle prendrait aussi la grande case).
    var secondePrendLaPremiereTuile = true
    /// Un même widget en deux alertes ne compte qu'une fois (la plus forte).
    var dedoublonne = true

    static let production = ReglesAlertes()
}

/// Ce que l'application des alertes a fait, et pas fait : tout est dit.
struct ResultatAlertes: Equatable, Sendable {
    var disposition: DispositionMur
    /// Les échanges faits, dans l'ordre.
    var echanges: [Echange]
    /// Les alertes qui n'ont rien déplacé, avec la raison.
    var ignorees: [Ignoree]

    struct Echange: Equatable, Sendable {
        var alerte: AlerteMur
        /// Le widget qui a cédé sa case (nil : la page 1 était vide, l'alerte s'y est posée).
        var cede: WidgetRef?
        /// Le déplacé n'avait pas de case à sa taille chez l'alerte : il est passé en page 2, ou masqué faute de place.
        var deplaceEn: PageMur?
        /// La tuile qui a quitté le mur pour faire de la place au déplacé (`deplaceEn == .premiere` : il est resté à
        /// l'écran, dans sa case). nil : personne n'est sorti du mur à cause de ce déplacement.
        var sortie: WidgetRef? = nil
    }

    struct Ignoree: Equatable, Sendable {
        var alerte: AlerteMur
        var raison: Raison
        enum Raison: Equatable, Sendable {
            /// Le widget est hors du mur et la règle `leMasqueRevientEnAlerte` est levée (jamais en production).
            case masque
            /// Le widget n'a pas de place dans la disposition (inconnu).
            case absent
            /// Déjà dans la grande case (ou la première tuile) : rien à déplacer.
            case dejaEnPlace
            /// Aucune de ses formes ne tient dans la case visée, ou celle du déplacé dans la sienne.
            case neTientPas
            /// Au-delà du maximum d'alertes qui déplacent.
            case tropDAlertes
            /// Aucune tuile à prendre (la page 1 n'a que l'alerte).
            case aucuneTuile
        }
    }

    /// Le mur a bougé.
    var aBouge: Bool { !echanges.isEmpty }

    /// Une phrase par échange, pour l'aperçu des Réglages.
    func phrases(titre: (WidgetRef) -> String) -> [String] {
        echanges.map { e in
            let debut = L("\(titre(e.alerte.ref)) passe devant : \(e.alerte.cause.phrase).")
            guard let cede = e.cede else { return debut }
            switch e.deplaceEn {
            case nil: return debut + L(" \(titre(cede)) prend sa place.")
            case .seconde?: return debut + L(" \(titre(cede)) passe en page 2.")
            case .masque?: return debut + L(" \(titre(cede)) n'a plus de place le temps de l'alerte.")
            case .premiere?:
                if let sortie = e.sortie {
                    return debut + L(" \(titre(cede)) prend la place de \(titre(sortie)), qui n'a plus de place le temps de l'alerte.")
                }
                return debut + L(" \(titre(cede)) prend sa place.")
            }
        }
    }
}

enum Alertes {

    /// Après la FIN d'une alerte, tout reste en place encore ce temps.
    static let tenue: TimeInterval = 60
    /// Un rendez-vous est une alerte dans cette limite (incluse).
    static let delaiRendezVous: TimeInterval = 30 * 60

    // MARK: Détecter (pur)

    /// Les alertes que `d` porte à l'instant `now`. `echecsAutorises` : les plugins en échec dont la personne
    /// a autorisé, à l'approbation, qu'ils prennent la grande case (P4).
    /// Chaque unité dit les siennes (`ModuleUnite.alertes`, P1 : la panne d'un service, le rendez-vous imminent, l'agent qui
    /// attend), dans l'ordre du registre ; le rang de leur cause les départage ensuite (`TableAlertes`).
    static func detecter(_ d: DisplayState, now: Date, echecsAutorises: [WidgetRef] = []) -> [AlerteMur] {
        var alertes = RegistreModules.tous.flatMap { $0.alertes(d, now: now) }
        for ref in echecsAutorises { alertes.append(AlerteMur(ref: ref, cause: .echecDePlugin)) }
        return alertes
    }

    // MARK: Appliquer (pur)

    /// La disposition vue par la personne : `base` rangée par elle, plus les échanges des alertes.
    static func appliquer(_ alertes: [AlerteMur], a base: DispositionMur, _ declarations: FormesDeclarees,
                          geometrie: GeometrieGrille = .mur, table: TableAlertes = .production,
                          regles: ReglesAlertes = .production) -> ResultatAlertes {
        var poses = base.poses
        var echanges: [ResultatAlertes.Echange] = []
        var ignorees: [ResultatAlertes.Ignoree] = []
        /// Les alertes qui occupent leur place : la seconde n'en prend pas une des premières.
        var promues = Set<WidgetRef>()
        /// Les déplacés déjà relogés sur le mur par une alerte venue de hors du mur : une seconde alerte ne les sort pas.
        var reloges = Set<WidgetRef>()

        var triees = table.trier(alertes)
        if regles.dedoublonne {
            var vus = Set<WidgetRef>()
            triees = triees.filter { vus.insert($0.ref).inserted }
        }
        /// Tout widget en alerte, retenue ou non : une tuile qui a sa propre alerte n'est jamais celle qu'on sort du mur.
        let alertesVues = Set(triees.map(\.ref))

        for (i, alerte) in triees.enumerated() {
            if i >= regles.maximum { ignorees.append(.init(alerte: alerte, raison: .tropDAlertes)); continue }
            guard let ia = poses.firstIndex(where: { $0.ref == alerte.ref }) else {
                ignorees.append(.init(alerte: alerte, raison: .absent)); continue
            }
            if !regles.leMasqueRevientEnAlerte, poses[ia].page == .masque {
                ignorees.append(.init(alerte: alerte, raison: .masque)); continue
            }

            // La case visée : la grande case de la page 1 pour la première, la première tuile pour la suivante.
            let visee: Int?
            if i == 0 || !regles.secondePrendLaPremiereTuile {
                visee = indexGrandeCase(poses, sauf: promues.subtracting([alerte.ref]))
            } else {
                visee = indexPremiereTuile(poses, sauf: promues.union([alerte.ref]))
            }

            guard let ic = visee else {
                // Page 1 vide : l'alerte s'y pose, tout au plus grand de ses formes.
                if i == 0, poses.allSatisfy({ $0.page != .premiere }),
                   let (forme, c, l) = DispositionMur.premierePlace(formesParTaille(declarations[alerte.ref] ?? []),
                                                                    page: .premiere, parmi: poses, geometrie: geometrie) {
                    poses[ia].page = .premiere; poses[ia].forme = forme; poses[ia].colonne = c; poses[ia].ligne = l
                    promues.insert(alerte.ref)
                    echanges.append(.init(alerte: alerte, cede: nil, deplaceEn: nil))
                } else {
                    ignorees.append(.init(alerte: alerte, raison: .aucuneTuile))
                }
                continue
            }
            if ic == ia {
                promues.insert(alerte.ref)
                ignorees.append(.init(alerte: alerte, raison: .dejaEnPlace)); continue
            }

            let (pa, pc) = (poses[ia], poses[ic])
            // L'alerte prend la case de `pc` ; `pc` prend celle de l'alerte.
            guard let formeAlerte = formeLaPlusGrandeQuiTientDans(pc.forme, declarations[pa.ref] ?? []) else {
                ignorees.append(.init(alerte: alerte, raison: .neTientPas)); continue
            }
            var deplaceEn: PageMur?
            var sortie: WidgetRef?
            if regles.cedeReprendLaCaseDeLAlerte, pa.page == .masque {
                // L'alerte venait de hors du mur. Jamais de page 2 : une page qui n'existait pas apparaîtrait pour
                // une minute. Le déplacé (souvent la musique) reste À L'ÉCRAN : il prend la case de la DERNIÈRE tuile de
                // la page 1, et c'est cette tuile qui sort du mur le temps de l'alerte (dit). Les poses lues ici sont
                // celles d'APRÈS les échanges précédents : une tuile déjà partie ou déjà relogée n'a plus de case.
                // Jamais une tuile qui a elle-même une alerte (elle doit rester visible), ni un déplacé déjà relogé.
                let intouchables = promues.union(reloges).union(alertesVues).union([pc.ref])
                if regles.leDeplaceResteAuMurSiLAlerteVientDuMasque,
                   let ir = indexDerniereTuile(poses, sauf: intouchables),
                   let formeRelogee = formeLaPlusGrandeQuiTientDans(poses[ir].forme, declarations[pc.ref] ?? []) {
                    let tuile = poses[ir]
                    poses[ic] = PoseWidget(ref: pc.ref, page: tuile.page, colonne: tuile.colonne, ligne: tuile.ligne, forme: formeRelogee)
                    poses[ir] = PoseWidget(ref: tuile.ref, page: .masque, colonne: 0, ligne: 0, forme: tuile.forme)
                    deplaceEn = .premiere
                    sortie = tuile.ref
                    reloges.insert(pc.ref)
                } else {
                    // Aucune tuile disponible, ou aucune forme du déplacé ne tient dans sa case : il passe hors du mur
                    // le temps de l'alerte, à sa forme, et c'est dit.
                    poses[ic] = PoseWidget(ref: pc.ref, page: .masque, colonne: 0, ligne: 0, forme: pc.forme)
                    deplaceEn = .masque
                }
            } else if regles.cedeReprendLaCaseDeLAlerte {
                if let formeCede = formeQuiTientDans(pa.forme, declarations[pc.ref] ?? [], preferee: pc.forme) {
                    poses[ic] = PoseWidget(ref: pc.ref, page: pa.page, colonne: pa.colonne, ligne: pa.ligne, forme: formeCede)
                } else {
                    // Le déplacé n'a aucune forme assez petite pour la case de l'alerte : première place libre en
                    // page 2, sinon masqué le temps de l'alerte (dit). La case de l'alerte devient libre.
                    var autres = poses; autres.remove(at: ic)
                    if let (forme, c, l) = DispositionMur.premierePlace(declarations[pc.ref] ?? [.small], page: .seconde,
                                                                        parmi: autres.filter { $0.ref != pa.ref }, geometrie: geometrie) {
                        poses[ic] = PoseWidget(ref: pc.ref, page: .seconde, colonne: c, ligne: l, forme: forme)
                        deplaceEn = .seconde
                    } else {
                        poses[ic] = PoseWidget(ref: pc.ref, page: .masque, colonne: 0, ligne: 0, forme: pc.forme)
                        deplaceEn = .masque
                    }
                }
            } else {
                poses[ic].page = .masque
            }
            poses[ia] = PoseWidget(ref: pa.ref, page: pc.page, colonne: pc.colonne, ligne: pc.ligne, forme: formeAlerte)
            promues.insert(alerte.ref)
            echanges.append(.init(alerte: alerte, cede: pc.ref, deplaceEn: deplaceEn, sortie: sortie))
        }
        return ResultatAlertes(disposition: DispositionMur(poses: poses), echanges: echanges, ignorees: ignorees)
    }

    // MARK: Les cases visées

    /// La grande case : la pose de page 1 de plus grande aire, la première dans l'ordre de lecture à égalité.
    static func indexGrandeCase(_ poses: [PoseWidget], sauf: Set<WidgetRef> = []) -> Int? {
        poses.indices
            .filter { poses[$0].page == .premiere && !sauf.contains(poses[$0].ref) }
            .min { a, b in
                let (pa, pb) = (poses[a], poses[b])
                if pa.forme.aire != pb.forme.aire { return pa.forme.aire > pb.forme.aire }
                return (pa.ligne, pa.colonne, pa.ref.cle) < (pb.ligne, pb.colonne, pb.ref.cle)
            }
    }

    /// La première tuile de la page 1 dans l'ordre de lecture (ligne, colonne), hors `sauf`.
    static func indexPremiereTuile(_ poses: [PoseWidget], sauf: Set<WidgetRef>) -> Int? {
        poses.indices
            .filter { poses[$0].page == .premiere && !sauf.contains(poses[$0].ref) }
            .min { (poses[$0].ligne, poses[$0].colonne, poses[$0].ref.cle) < (poses[$1].ligne, poses[$1].colonne, poses[$1].ref.cle) }
    }

    /// La DERNIÈRE tuile de la page 1 dans le même ordre de lecture, hors `sauf` : celle qui sort du mur quand une
    /// alerte venue de hors du mur laisse le déplacé à l'écran.
    static func indexDerniereTuile(_ poses: [PoseWidget], sauf: Set<WidgetRef>) -> Int? {
        poses.indices
            .filter { poses[$0].page == .premiere && !sauf.contains(poses[$0].ref) }
            .max { (poses[$0].ligne, poses[$0].colonne, poses[$0].ref.cle) < (poses[$1].ligne, poses[$1].colonne, poses[$1].ref.cle) }
    }

    // MARK: Les formes

    /// Les formes, de la plus grande à la plus petite (ordre de déclaration à égalité).
    static func formesParTaille(_ formes: [Forme]) -> [Forme] {
        formes.enumerated().sorted { a, b in
            a.element.aire != b.element.aire ? a.element.aire > b.element.aire : a.offset < b.offset
        }.map(\.element)
    }

    /// L'emprise de `forme` tient dans celle de `cadre` (colonnes et lignes).
    static func tientDans(_ forme: Forme, _ cadre: Forme) -> Bool {
        forme.cases.colonnes <= cadre.cases.colonnes && forme.cases.lignes <= cadre.cases.lignes
    }

    /// La plus grande forme de `declarees` qui tient dans l'emprise de `cadre` : celle que prend l'ALERTE.
    static func formeLaPlusGrandeQuiTientDans(_ cadre: Forme, _ declarees: [Forme]) -> Forme? {
        formesParTaille(declarees).first { tientDans($0, cadre) }
    }

    /// La forme que garde le widget DÉPLACÉ dans la case de l'alerte : la sienne si elle y tient, sinon la
    /// plus grande qui y tient. `nil` = aucune ne tient.
    static func formeQuiTientDans(_ cadre: Forme, _ declarees: [Forme], preferee: Forme) -> Forme? {
        if declarees.contains(preferee), tientDans(preferee, cadre) { return preferee }
        return formeLaPlusGrandeQuiTientDans(cadre, declarees)
    }
}

// MARK: - Le suivi : l'alerte tenue 60 secondes après sa fin (pur, l'heure est injectée)

struct SuiviAlertes: Equatable, Sendable {
    /// Dernier instant où chaque alerte a été VUE active.
    private(set) var vues: [AlerteMur: Date] = [:]
    var tenue: TimeInterval

    init(tenue: TimeInterval = Alertes.tenue) { self.tenue = tenue }

    /// Note les alertes actives à `now` et rend celles qui comptent : les actives ET celles finies depuis moins
    /// de `tenue` secondes. Une alerte qui revient pendant la tenue repart de zéro.
    mutating func observer(_ actives: [AlerteMur], a now: Date) -> [AlerteMur] {
        for a in actives { vues[a] = now }
        vues = vues.filter { now.timeIntervalSince($0.value) < tenue }
        return Array(vues.keys)
    }

    /// Oublie les alertes de `refs` (R2, re-revue Codex #72) : leur source a été RETIRÉE par la personne, la tenue ne vaut pas
    /// pour elles. Une alerte encore active (une autre source dit la même chose) revient au battement même.
    mutating func oublier(_ refs: Set<WidgetRef>) {
        guard !refs.isEmpty else { return }
        vues = vues.filter { !refs.contains($0.key.ref) }
    }

    /// Les alertes tenues sans être actives à `now` (pour le dire).
    func enTenue(actives: [AlerteMur], a now: Date) -> [AlerteMur] {
        vues.keys.filter { !actives.contains($0) && now.timeIntervalSince(vues[$0] ?? .distantPast) < tenue }
    }
}
