import Foundation
import MonitorEngine   // DonneesPlugin (ce qu'un plugin rend)

// MARK: - Le rangement du mur : une liste ORDONNÉE de cartes (BRIEF « mur par priorité », 14/12, §1)
//
// Avant (R2, 09/11) la personne posait chaque carte à une case d'une page. 14/12 : « notre système est adaptatif selon
// le contexte » ; poser à la case ne l'est pas, et le mur gardait de la place vide pendant que des cartes restaient dehors.
// Désormais la personne RANGE : une liste dans l'ordre de ce qui compte, et pour chaque carte
//  - les formes qu'elle accepte de prendre (un sous-ensemble de celles que le widget déclare) ;
//  - sa présence : toujours là, là quand elle a quelque chose à dire, ou jamais ;
//  - un verrou : elle garde sa plus grande taille, une carte plus bas dans la liste ne la fait jamais rétrécir (la musique,
//    « fais attention à ce que certains widgets ne se redimensionnent pas trop, notamment le widget de musique »).
// La page du mur se COMPOSE à partir de ce rangement (`CompositionMur`, pur) : rien n'est posé à la main.
//
// Ce fichier est pur : pas de disque, pas de vue. Le fichier est `mur.json` version 3 (`DispositionMur`, champ `rangement`).

/// Quand une carte rangée se montre.
public enum PresenceCarte: String, Codable, Sendable, CaseIterable {
    /// Toujours sur le mur, qu'elle ait ou non quelque chose à dire (la caisse, la musique).
    case toujours
    /// Sur le mur quand elle a quelque chose à dire (un rendez-vous aujourd'hui, un service tombé, une session qui attend).
    case siADire
    /// Jamais sur le mur. Une carte retirée reste dans la liste (le bac « À ajouter » n'existe plus, BRIEF §7).
    case jamais

    /// Le symbole de l'arrangeur (consigne : des symboles, pas des phrases).
    var symbole: String {
        switch self {
        case .toujours: "●"
        case .siADire: "◐"
        case .jamais: "○"
        }
    }

    /// Le geste de l'arrangeur fait tourner la présence : ● → ◐ → ○ → ●.
    var suivante: PresenceCarte {
        switch self {
        case .toujours: .siADire
        case .siADire: .jamais
        case .jamais: .toujours
        }
    }
}

/// Une carte du rangement.
struct CarteRangee: Equatable, Sendable, Codable {
    var ref: WidgetRef
    /// Les formes PERMISES, de la plus grande à la plus petite (`CompositionMur.ordreDesFormes`). Jamais vide pour une carte
    /// déclarée une fois le rangement réparé (`RangementMur.reparer`) : une liste vide reprend toutes les formes déclarées.
    var formes: [Forme]
    var presence: PresenceCarte
    var verrou: Bool

    init(ref: WidgetRef, formes: [Forme], presence: PresenceCarte, verrou: Bool = false) {
        self.ref = ref; self.formes = formes; self.presence = presence; self.verrou = verrou
    }

    private enum Cles: String, CodingKey { case ref, formes, presence, verrou }

    /// Lecture TOLÉRANTE : une forme que ce Dashboard ne connaît pas est laissée de côté (pas toute la carte) ; un verrou absent
    /// vaut non. La référence et la présence, elles, sont exigées : sans elles la carte n'a pas de sens.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        ref = try c.decode(WidgetRef.self, forKey: .ref)
        presence = try c.decode(PresenceCarte.self, forKey: .presence)
        let brutes = (try? c.decodeIfPresent([String].self, forKey: .formes)) ?? []
        formes = brutes.compactMap(Forme.init(rawValue:))
        verrou = (try? c.decodeIfPresent(Bool.self, forKey: .verrou)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Cles.self)
        try c.encode(ref, forKey: .ref)
        try c.encode(formes, forKey: .formes)
        try c.encode(presence, forKey: .presence)
        try c.encode(verrou, forKey: .verrou)
    }
}

/// Ce que les unités déclarent pour un rangement neuf : présence et verrou par défaut (`ModuleUnite.presenceParDefaut`,
/// `verrouParDefaut`). Une table, pour que la migration et la réparation se testent sans registre.
struct DefautsRangement: Sendable {
    var presence: [WidgetRef: PresenceCarte] = [:]
    var verrou: Set<WidgetRef> = []
    /// Celles qui arrivent éteintes sur un mur déjà rangé (`ModuleUnite.attendSurUnMurDejaRange`).
    var attendent: Set<WidgetRef> = []

    /// Celle du registre des unités.
    static var registre: DefautsRangement {
        DefautsRangement(presence: Dictionary(RegistreModules.tous.map { (WidgetRef.natif($0.kind), $0.presenceParDefaut) },
                                              uniquingKeysWith: { premiere, _ in premiere }),
                         verrou: Set(RegistreModules.tous.filter(\.verrouParDefaut).map { .natif($0.kind) }),
                         attendent: Set(RegistreModules.tous.filter(\.attendSurUnMurDejaRange).map { .natif($0.kind) }))
    }

    /// La présence d'une carte qu'on sert pour la première fois : celle que son unité déclare ; un plugin vient quand il a des
    /// données (son contrat dit ce qu'il rend, `PresencePlugin`).
    func presence(_ ref: WidgetRef) -> PresenceCarte {
        ref.estPlugin ? .siADire : (presence[ref] ?? .toujours)
    }
}

// MARK: - Migration (mur posé à la case → rangement) et réparation, pures

enum RangementMur {
    /// Les plugins qui, HORS du mur posé à la case, deviennent `siADire` à la migration (BRIEF §8) ; les autres plugins hors du
    /// mur deviennent `jamais`. WHY : la personne avait sorti « Tâches lourdes » du mur faute de place (« je ne peux même pas afficher
    /// le mur des tâches »), pas parce qu'il n'en voulait pas ; ses variantes `-mini` et `-stats` étaient des essais.
    static let pluginsGardesALaMigration: Set<String> = ["taches-lourdes"]

    /// Le rangement d'un mur posé à la case (version 2), BRIEF §8 :
    ///  - ORDRE : la page 1 par position (colonne puis ligne), puis la page 2 de même, puis ce qui était hors du mur, dans l'ordre
    ///    du fichier ;
    ///  - FORMES : toutes celles que le widget déclare (celle de sa pose seule s'il n'est pas servi aujourd'hui) ;
    ///  - PRÉSENCE : une carte posée prend la présence de son unité ; hors du mur, un natif qui vient « quand il a à dire » le
    ///    garde (les services et les agents revenaient déjà le temps de leur alerte), sauf celui qui attend (la météo) ; les autres passent à `jamais` ; un plugin
    ///    hors du mur passe à `jamais`, sauf ceux de `pluginsGardesALaMigration` ;
    ///  - VERROU : celui de l'unité (la musique).
    static func migrer(_ poses: [PoseWidget], declarations: FormesDeclarees, defauts: DefautsRangement) -> [CarteRangee] {
        let parPosition: (PoseWidget, PoseWidget) -> Bool = { ($0.colonne, $0.ligne, $0.ref.cle) < ($1.colonne, $1.ligne, $1.ref.cle) }
        let ordre = poses.filter { $0.page == .premiere }.sorted(by: parPosition)
            + poses.filter { $0.page == .seconde }.sorted(by: parPosition)
            + poses.filter { $0.page == .masque }
        var vues = Set<WidgetRef>()
        return ordre.filter { vues.insert($0.ref).inserted }.map { pose in
            let declarees = CompositionMur.trier(declarations[pose.ref] ?? [])
            let presence: PresenceCarte
            switch (pose.page, pose.ref) {
            case (.premiere, _), (.seconde, _):
                presence = defauts.presence(pose.ref)
            case (.masque, .natif):
                presence = defauts.presence(pose.ref) == .siADire && !defauts.attendent.contains(pose.ref) ? .siADire : .jamais
            case (.masque, .plugin(let id, _)):
                presence = pluginsGardesALaMigration.contains(id) ? .siADire : .jamais
            }
            // BRIEF §8 : « formes = toutes celles déclarées ». Un plugin n'est déclaré qu'après la lecture du mur (son
            // manifeste se lit ensuite) : sa liste reste VIDE, et la déclaration la remplit de toutes ses formes (`reparer`).
            // Reprendre la seule forme posée l'aurait figé à cette taille pour toujours.
            return CarteRangee(ref: pose.ref, formes: declarees, presence: presence,
                               verrou: defauts.verrou.contains(pose.ref))
        }
    }

    /// Une carte que le rangement ne connaissait pas (unité neuve, plugin approuvé) : un natif prend les défauts de son unité,
    /// sauf s'il attend sur un mur déjà rangé ;
    /// un plugin arrive `jamais` (comme avant il arrivait hors du mur) : c'est la personne qui le fait venir.
    static func carteNeuve(_ ref: WidgetRef, declarations: FormesDeclarees, defauts: DefautsRangement) -> CarteRangee {
        CarteRangee(ref: ref, formes: CompositionMur.trier(declarations[ref] ?? []),
                    presence: ref.estPlugin || defauts.attendent.contains(ref) ? .jamais : defauts.presence(ref), verrou: defauts.verrou.contains(ref))
    }

    /// Une carte que la personne vient d'ajouter : à la FIN de la liste, donc jamais à la place d'une autre (la composition montre les
    /// premières d'abord), dans toutes ses formes. `toujours` et non `siADire` : elle reste là où on la lui a montrée.
    static func avec(_ ref: WidgetRef, formes: [Forme], presence: PresenceCarte, dans cartes: [CarteRangee]) -> [CarteRangee] {
        cartes.filter { $0.ref != ref } + [CarteRangee(ref: ref, formes: CompositionMur.trier(formes), presence: presence)]
    }

    /// Rend un rangement valide : chaque carte une fois ; les formes d'une carte servie sont celles qu'elle déclare (dans l'ordre
    /// d'essai), toutes si aucune ne reste ; une carte servie absente du rangement est ajoutée à la FIN (`carteNeuve`, par clé).
    /// Une carte non servie (plugin absent, unité retirée) est GARDÉE telle quelle : elle retrouve sa place à son retour.
    static func reparer(_ cartes: [CarteRangee], declarations: FormesDeclarees, defauts: DefautsRangement) -> [CarteRangee] {
        var vues = Set<WidgetRef>()
        var sortie: [CarteRangee] = []
        for var c in cartes where vues.insert(c.ref).inserted {
            if let declarees = declarations[c.ref], !declarees.isEmpty {
                let gardees = CompositionMur.trier(c.formes.filter(declarees.contains))
                c.formes = gardees.isEmpty ? CompositionMur.trier(declarees) : gardees
            } else {
                c.formes = CompositionMur.trier(c.formes)
            }
            sortie.append(c)
        }
        for ref in declarations.keys.sorted(by: { $0.cle < $1.cle })
        where !vues.contains(ref) && !(declarations[ref] ?? []).isEmpty {
            sortie.append(carteNeuve(ref, declarations: declarations, defauts: defauts))
        }
        return sortie
    }

    /// La disposition que le mur MONTRE (celle que `GrilleVue` dessine) : la page composée en page 1, toute autre carte servie
    /// hors du mur (à sa forme). Jamais de page 2 : ce qui ne tient pas attend.
    static func disposition(_ r: CompositionMur.Resultat, servies: [PoseWidget]) -> DispositionMur {
        let montrees = r.poses.map { PoseWidget(ref: $0.ref, page: .premiere, colonne: $0.colonne, ligne: $0.ligne, forme: $0.forme) }
        let posees = Set(r.poses.map(\.ref))
        let dehors = servies.filter { !posees.contains($0.ref) }
            .map { PoseWidget(ref: $0.ref, page: .masque, colonne: 0, ligne: 0, forme: $0.forme) }
        return DispositionMur(poses: montrees + dehors)
    }
}

// MARK: - Un plugin a-t-il quelque chose à dire ?

/// Le contrat des plugins dit ce qu'un plugin rend (`AffichagePlugin`, `DonneesPlugin`) : il a quelque chose à dire quand sa
/// réponse FRAÎCHE porte une donnée non vide (une liste avec au moins une ligne, un texte, un chiffre, un état). En attente ou
/// muet (pas de réponse fraîche) : rien à dire ; un échec que la personne a autorisé est une ALERTE, il passe par là.
enum PresencePlugin {
    static func aQuelqueChoseADire(_ affichage: AffichagePlugin) -> Bool {
        guard case .donnees(let r) = affichage else { return false }
        let plein: (String?) -> Bool = { !($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        switch r.donnees {
        case .list(let l): return !l.lignes.isEmpty
        case .text(let t): return plein(t.texte)
        case .stat(let s): return plein(s.valeur)
        case .status(let e): return plein(e.titre)
        case .gauge: return true
        }
    }
}

// MARK: - Les gestes de l'arrangeur sur le rangement, purs

enum GesteRangement {
    /// La carte `ref` passe à la position `index` (bornée à la liste). Une carte inconnue : rien.
    static func deplacer(_ cartes: [CarteRangee], _ ref: WidgetRef, vers index: Int) -> [CarteRangee] {
        guard let i = cartes.firstIndex(where: { $0.ref == ref }) else { return cartes }
        var r = cartes
        let c = r.remove(at: i)
        r.insert(c, at: max(0, min(index, r.count)))
        return r
    }

    /// Permet `forme` si elle est déclarée et absente ; la retire si elle est permise, SAUF la dernière (une carte a toujours
    /// une forme : pour l'enlever du mur, c'est la présence `jamais`).
    static func basculerForme(_ cartes: [CarteRangee], _ ref: WidgetRef, _ forme: Forme, declarees: [Forme]) -> [CarteRangee] {
        guard let i = cartes.firstIndex(where: { $0.ref == ref }) else { return cartes }
        var r = cartes
        if r[i].formes.contains(forme) {
            guard r[i].formes.count > 1 else { return cartes }
            r[i].formes.removeAll { $0 == forme }
        } else {
            guard declarees.contains(forme) else { return cartes }
            r[i].formes = CompositionMur.trier(r[i].formes + [forme])
        }
        return r
    }

    static func basculerVerrou(_ cartes: [CarteRangee], _ ref: WidgetRef) -> [CarteRangee] {
        cartes.map { c in var c = c; if c.ref == ref { c.verrou.toggle() }; return c }
    }

    static func changerPresence(_ cartes: [CarteRangee], _ ref: WidgetRef, _ presence: PresenceCarte) -> [CarteRangee] {
        cartes.map { c in var c = c; if c.ref == ref { c.presence = presence }; return c }
    }
}

// MARK: - Les pages du carrousel (onglets de l'arrangeur, BRIEF §7) : leur place et si elles s'affichent

/// Une page d'unité du carrousel (Agents, Serveur…), telle que la personne la range. Le mur (toujours la première page) et
/// l'Ambient (toujours la dernière) n'y sont pas : ils ne se déplacent ni ne se cachent.
struct PageRangee: Equatable, Sendable, Codable {
    var id: String
    var affichee: Bool
}

enum PlanPages {
    /// Les pages rangées, réparées contre celles que ce Dashboard connaît (`connues`, dans l'ordre de leurs rangs) : une page
    /// inconnue est GARDÉE (son unité peut revenir), une page connue absente est ajoutée à la fin, affichée ; chaque page une
    /// fois. Sans rangement (nil) : l'ordre des rangs, toutes affichées.
    static func reparer(_ rangees: [PageRangee]?, connues: [String]) -> [PageRangee] {
        var vues = Set<String>()
        var sortie = (rangees ?? []).filter { vues.insert($0.id).inserted }
        for id in connues where !vues.contains(id) { sortie.append(PageRangee(id: id, affichee: true)) }
        return sortie
    }

    /// Les pages à montrer, dans l'ordre rangé (seulement celles que ce Dashboard connaît).
    static func visibles(_ rangees: [PageRangee]?, connues: [String]) -> [String] {
        reparer(rangees, connues: connues).filter { $0.affichee && connues.contains($0.id) }.map(\.id)
    }

    static func deplacer(_ pages: [PageRangee], _ id: String, vers index: Int) -> [PageRangee] {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return pages }
        var r = pages
        let p = r.remove(at: i)
        r.insert(p, at: max(0, min(index, r.count)))
        return r
    }

    static func basculer(_ pages: [PageRangee], _ id: String) -> [PageRangee] {
        pages.map { p in var p = p; if p.id == id { p.affichee.toggle() }; return p }
    }
}
