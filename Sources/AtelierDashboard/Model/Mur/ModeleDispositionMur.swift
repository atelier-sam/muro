import Foundation
import MonitorEngine
import Observation

// MARK: - Le mur vivant : lu du fichier, édité par les Réglages, déplacé par les alertes
//
// Un seul modèle pour le MUR et la fenêtre de Réglages (`partage`) : un geste de l'éditeur se voit sur le mur
// sans relancer. Le fichier reste la source : le mur le relit quand il change (`recharger`, appelé par la
// boucle de relevé), qu'il ait été édité à la main ou par un agent.
//
// Deux états à ne pas confondre :
//  - `disposition` : ce que la personne a rangé. Les Réglages l'éditent, le fichier la porte, rien d'autre ne la change ;
//  - ce que le mur MONTRE (`resultat`) : cette disposition plus les échanges des alertes en cours
//    (`Alertes.appliquer`). Les alertes ne s'écrivent jamais dans le fichier.
//
// Les PLUGINS (P4) arrivent après le lancement : le dossier se découvre quand le modèle des plugins a tourné, et
// un plugin n'est « déclaré » au mur que tant qu'il est approuvé, allumé et inchangé (`declarer(plugins:)`).
// Une pose de plugin dont le plugin n'est PAS déclaré n'est pas réparée (réparer, c'est retirer l'inconnu) : elle
// est gardée de côté (`posesReservees`), réécrite telle quelle dans le fichier, et rendue au plugin quand il
// revient. Sans cela chaque lancement, chaque coupure de l'interrupteur et chaque modification suspendue
// effaceraient la place que la personne avait choisie. Un plugin neuf, lui, n'a pas de pose : il arrive HORS DU
// MUR (page `masque`, « Hors du mur »), jamais en page 1 ni en page 2, et c'est la personne qui le pose
// (Réglages > Widgets). WHY (09/11) : le mur par défaut n'a plus de page 2 ; approuver un plugin ne la recrée pas.

@MainActor
@Observable
final class ModeleDispositionMur {
    /// Le mur de l'app. Il naît déjà au courant des unités retirées (lues des préférences, comme `SettingsStore`) : une unité
    /// retirée ne passe pas un instant sur le mur au lancement avant que la vue ne le dise.
    static let partage = ModeleDispositionMur(
        unitesRetirees: UnitesDuMur.retirees(unites: RegistreUnites.versionsDuProduit,
                                             ajoutees: UnitesAjoutees.lire(UserDefaults.standard.object(forKey: UnitesAjoutees.cle))),
        rangementActif: true)

    /// Ce que la personne a rangé. Chaque changement réel avance `generation` (M1).
    private(set) var disposition: DispositionMur {
        didSet { if disposition != oldValue { generation &+= 1; recomposer() } }
    }

    // MARK: Le mur par priorité (BRIEF du 14/12) : le rangement et la page composée
    //
    // `rangement` non nil = le mur se COMPOSE (`CompositionMur`) : la page 1 vient de la liste ordonnée, des présences et des
    // alertes ; plus aucun échange forcé (`Alertes.appliquer`). Les alertes gardent leur cause et leur tenue de 60 s
    // (`SuiviAlertes`) : elles font monter leur carte en tête, la composition fait le reste. Les poses (`disposition`) restent :
    // elles disent quelles cartes le mur sert (plugins absents gardés de côté, unités retirées) et portent les notes de version.
    // nil = le mur posé à la case (version 2), tel qu'avant ; un modèle construit avec `rangementActif` (celui de l'app) migre un
    // mur composé dès sa lecture (BRIEF §8), copie de l'ancien fichier gardée (`mur.json.avant-rangement`).

    /// Le rangement de la personne (toutes les cartes, servies ou gardées de côté). Chaque changement avance `generation`.
    private(set) var rangement: [CarteRangee]? {
        didSet { if rangement != oldValue { generation &+= 1; recomposer() } }
    }
    /// Les pages du carrousel rangées (onglets de l'arrangeur) ; nil = l'ordre des rangs, toutes affichées.
    private(set) var pagesRangees: [PageRangee]? {
        didSet { if pagesRangees != oldValue { generation &+= 1 } }
    }
    /// La dernière composition (nil hors rangement) : ce que l'arrangeur dit d'une carte (montrée, qui attend).
    private(set) var composition: CompositionMur.Resultat?
    /// La page que le mur MONTRE en mode rangement (page 1 composée, le reste hors du mur). Recalculée seulement quand une
    /// entrée change (rangement, cartes servies, présences, alertes) : jamais à chaque donnée (BRIEF §5, pas de clignotement).
    private(set) var dispositionComposee: DispositionMur?
    /// Le mur se compose-t-il (version 3) ?
    var enModeRangement: Bool { rangement != nil }
    /// Les cartes qui ont quelque chose à dire, au dernier battement (`battre`).
    /// Observées : sur un écran plus grand que la référence, une présence peut changer la page sans rien changer à la composition
    /// de référence (`affichage`). N'est écrit que quand l'ensemble change.
    private(set) var aDire: Set<WidgetRef> = []
    /// Les natifs sans rien à montrer au dernier battement (`ModuleUnite.aUnContenu`). Observés, écrits au changement seul.
    private(set) var vides: Set<WidgetRef> = []
    @ObservationIgnored private let rangementActif: Bool
    @ObservationIgnored private let defautsRangement: DefautsRangement

    /// Les cartes du rangement que le mur SERT aujourd'hui (déclarées et posées), dans l'ordre de la liste.
    var cartesServies: [CarteRangee] {
        guard let rangement else { return [] }
        let decl = declarations
        return rangement.filter { decl[$0.ref] != nil && disposition.pose($0.ref) != nil }
    }

    private func recomposer() {
        guard rangement != nil else {
            if dispositionComposee != nil { dispositionComposee = nil }
            if composition != nil { composition = nil }
            return
        }
        let r = CompositionMur.composer(cartesServies, aDire: aDire, urgentes: alertesEffectives.map(\.ref))
        let d = RangementMur.disposition(r, servies: disposition.poses)
        if r != composition { composition = r }
        if d != dispositionComposee { dispositionComposee = d }
    }

    /// La composition d'une situation donnée (l'aperçu de l'arrangeur, les captures), sans rien changer au mur.
    func composer(aDire: Set<WidgetRef>, urgentes: [WidgetRef], cartes: [CarteRangee]? = nil) -> CompositionMur.Resultat {
        let decl = declarations
        let servies = (cartes ?? rangement ?? []).filter { decl[$0.ref] != nil && disposition.pose($0.ref) != nil }
        return CompositionMur.composer(servies, aDire: aDire, urgentes: urgentes)
    }

    /// La carte est-elle sur le mur (de la personne, alertes à part) ? Rangement : servie et pas `jamais` ; posé à la case : hors
    /// du bac. Lu par ce qui dépend de la présence d'une carte (le lecteur de musique, R5).
    func estAuMur(_ ref: WidgetRef) -> Bool {
        if rangement != nil { return cartesServies.contains { $0.ref == ref && $0.presence != .jamais } }
        return disposition.pose(ref).map { $0.page != .masque } ?? false
    }

    /// La personne lui a-t-elle donné une place, même si le mur ne le sert pas en ce moment (plugin suspendu, unité retirée) ?
    func aSaPlace(_ ref: WidgetRef) -> Bool {
        if let rangement { return rangement.contains { $0.ref == ref && $0.presence != .jamais } }
        return (disposition.poses + posesReservees).contains { $0.ref == ref && $0.page != .masque }
    }

    /// Le rangement réparé selon les déclarations d'aujourd'hui (`RangementMur.reparer`).
    private func reparerRangement(_ cartes: [CarteRangee]) -> [CarteRangee] {
        RangementMur.reparer(cartes, declarations: declarations, defauts: defautsRangement)
    }

    /// Phrase dite à la migration (une fois, quand la copie est faite).
    static let phraseMigrationRangement = L("Le mur se range maintenant par priorité ; l'ancien mur est gardé à côté : mur.json.avant-rangement.")

    /// Migre un mur posé à la case en rangement (BRIEF §8) : seulement pour le modèle de l'app (`rangementActif`), et seulement
    /// un mur COMPOSÉ (pendant l'accueil, les cartes se posent encore une à une ; la fin de l'accueil migre). L'ancien fichier
    /// est copié AVANT la réécriture (`garderAvantRangement`, une seule fois). Un fichier illisible n'est pas remplacé (M3) :
    /// le rangement vit en mémoire jusqu'au premier geste.
    private func migrerVersRangementSiBesoin() {
        guard rangementActif, rangement == nil, compose else { return }
        let migre = reparerRangement(RangementMur.migrer(disposition.poses + posesReservees, declarations: declarations,
                                                         defauts: defautsRangement))
        let copie = fichierIllisibleGarde ? false : magasin.garderAvantRangement()
        rangement = migre
        guard !fichierIllisibleGarde else { return }
        if enregistrer(), copie { dire([Self.phraseMigrationRangement]) }
    }
    /// Compte les changements de `disposition`, d'où qu'ils viennent (un geste, les Réglages, un plugin déclaré, une relecture)
    /// (M1, revue AVAL #72). Une surface qui glisse note la génération au départ : si elle a bougé au lâcher, le mur n'est plus
    /// celui qu'on tenait (la carte a pu changer de page ou de case) et le geste est annulé. Une session n'écrit rien pendant son
    /// propre glisser (`essai` seulement) : tout changement pendant ce temps vient d'ailleurs. Non observé : lu au départ et au
    /// lâcher seulement, jamais dans un `body`.
    @ObservationIgnored private(set) var generation = 0
    /// Combien de fois ce modèle a réellement remplacé `mur.json`. `generation`, elle, avance à chaque changement en mémoire.
    @ObservationIgnored private(set) var ecritures = 0
    /// Les alertes qui comptent à l'instant (actives ou tenues 60 s), de la plus forte à la plus faible.
    private(set) var alertesEffectives: [AlerteMur] = [] {
        didSet { if alertesEffectives != oldValue { recomposer() } }
    }
    /// Ce qui a été laissé de côté ou réparé à la lecture, ou pourquoi le fichier est illisible. `nil` = rien à dire.
    private(set) var avertissement: String?
    /// Dernière écriture ratée (disque plein, droits) : dite dans les Réglages, jamais avalée.
    private(set) var erreurEcriture: String?
    /// Le dernier geste refusé de l'éditeur, en phrase (jusqu'au prochain geste).
    private(set) var dernierRefus: String?

    // MARK: Le mur composé (#72, A6) : l'accueil s'ouvre tant que personne ne l'a composé

    /// Le mur a-t-il été composé ? Faux seulement pour un mur NEUF (fichier absent, toutes les cartes hors du mur) tant que
    /// l'accueil n'est pas fini (ou fermé) et qu'aucun geste d'arrangement n'a été écrit. Écrit à la racine de `mur.json`
    /// (`MagasinDispositionMur.cleCompose`) par CHAQUE écriture ; un fichier sans le champ est composé (le mur existant).
    private(set) var compose = true

    /// Ce qu'un fichier ABSENT donne (premier lancement, ou `mur.json` supprimé à la main).
    enum MurNeuf: Sendable {
        /// Toutes les cartes hors du mur, `compose: false` écrit : l'accueil propose les cartes une à une. Celui de l'app.
        case aComposer
        /// Le mur par défaut, composé d'office (le comportement d'avant l'accueil) : les épreuves qui partent d'un mur rangé.
        case parDefaut
    }

    // MARK: Arranger le mur (#72, A2a) : le modèle partagé ne porte QUE le gel et les relectures

    /// Combien de surfaces arrangent le mur en ce moment (le mur, demain les Réglages). Un compteur et pas un booléen : deux
    /// surfaces ouvertes puis une fermée ne lèvent pas le gel de l'autre. La session de chacune (onglet, carte choisie, carte
    /// en main) vit dans SA vue, jamais ici : `GrilleVue` ne lit rien de ce qui bouge pendant qu'on range (`GardeCpuMurTests`).
    private(set) var arrangementsOuverts = 0
    /// Le mur est-il en cours d'arrangement ? Gèle la bascule automatique (`PlanAutoBascule.Entree.arrangement`).
    var enArrangement: Bool { arrangementsOuverts > 0 }
    /// Compte les relectures du fichier changé AILLEURS (`recharger`) qui ont changé le mur : une surface qui arrange annule
    /// ce qu'elle avait en main quand il bouge (le geste porterait sur un mur qui n'existe plus).
    private(set) var relectures = 0
    /// La phrase de la dernière de ces relectures.
    private(set) var phraseRelecture: String?
    static let phraseMurChangeAilleurs = L("Le mur a changé ailleurs : je repars de la nouvelle disposition.")

    func ouvrirArrangement() { arrangementsOuverts += 1 }
    func fermerArrangement() { arrangementsOuverts = max(0, arrangementsOuverts - 1) }

    /// Les formes que déclarent les plugins présents (approuvés, allumés, inchangés) ; vide tant que le dossier
    /// n'a pas été découvert. Suivi par l'observation : l'éditeur et le mur se redessinent quand il change.
    private(set) var plugins: FormesDeclarees = [:] {
        didSet { if plugins != oldValue { recomposer() } }
    }

    /// Les plafonds d'étirement des plugins, donnés avec leurs formes. Ceux des natifs viennent de leurs modules.
    @ObservationIgnored private var plafondsPlugins: [WidgetRef: Etendue] = [:]
    @ObservationIgnored private let plafondsNatifs: [WidgetRef: Etendue]
    var plafonds: [WidgetRef: Etendue] { plafondsNatifs.merging(plafondsPlugins) { natif, _ in natif } }

    /// Les unités du registre que la personne a retirées (Réglages > Plugins > « Retirer », `UnitesDuMur.retirees`). Leurs widgets
    /// natifs ne sont plus déclarés : ils quittent le mur et la grille des Réglages, mais leur pose est gardée de côté
    /// (`posesReservees`) et revient à sa place quand l'unité est ajoutée. Suivi par l'observation : le mur se redessine seul.
    private(set) var unitesRetirees: Set<String> {
        didSet { if unitesRetirees != oldValue { recomposer() } }
    }

    /// Les formes que chaque widget déclare : tout ce que la disposition a besoin de savoir du registre.
    var declarations: FormesDeclarees {
        UnitesDuMur.servies(natifs, retirees: unitesRetirees).merging(plugins) { natif, _ in natif }
    }

    @ObservationIgnored private let natifs: FormesDeclarees
    /// Les notes `version_posee` du fichier (V1.9, `NoteVersionPosee`), par clé de place : la version de l'unité installée quand la
    /// personne a rangé la place. À côté de la disposition (qui reste pure) ; lues avec elle, réécrites avec elle, jamais baissées.
    @ObservationIgnored private(set) var versionsPosees: [String: String] = [:]
    /// La version installée de chaque plugin, par dossier (`declarer(plugins:versions:)`). Vide tant que le dossier n'est pas découvert.
    @ObservationIgnored private var versionsDesPlugins: [String: String] = [:]
    /// La version installée d'un widget natif : celle du registre (`VersionsWidgets.version`), remplaçable pour les essais.
    @ObservationIgnored private let versionNative: (WidgetKind) -> String?
    /// Les phrases de version déjà dites (place + numéros) : un relevé par seconde ne les redit pas.
    @ObservationIgnored private var versionsDites: Set<String> = []
    /// Les places de plugins que le fichier porte et que cette session ne sert pas (plugin absent, coupé, modifié) :
    /// ni réparées, ni montrées, ni comptées dans l'éditeur, mais réécrites avec le reste.
    @ObservationIgnored private(set) var posesReservees: [PoseWidget] = []
    @ObservationIgnored private let magasin: MagasinDispositionMur
    @ObservationIgnored private var signatureLue: String?
    @ObservationIgnored private var copieAvantEcriture: URL?
    /// Le fichier lu est illisible (version plus récente, JSON cassé) (M3) : aucune écriture AUTOMATIQUE (plugin déclaré, unité
    /// retirée) ne le remplace ; seul un geste de la personne l'écrit, après la copie en `mur.json.illisible`.
    @ObservationIgnored private var fichierIllisibleGarde = false
    @ObservationIgnored private var suivi: SuiviAlertes
    @ObservationIgnored private let masquesP3: Set<WidgetRef>
    @ObservationIgnored private let table: TableAlertes
    @ObservationIgnored private let murNeuf: MurNeuf

    /// - `murNeuf` : ce qu'un fichier absent donne. Par défaut celui de l'app (`aComposer`) : un modèle construit sans y penser
    ///   n'invente jamais un mur que la personne n'a pas choisi.
    init(magasin: MagasinDispositionMur = .parDefaut,
         unitesRetirees: Set<String> = [],
         modules: [any WidgetModule] = RegistreWidgets.natifs,
         preferencesP3: Data? = UserDefaults.standard.data(forKey: MigrationDispositionMur.clePreferencesP3),
         table: TableAlertes = .production,
         tenue: TimeInterval = Alertes.tenue,
         murNeuf: MurNeuf = .aComposer,
         rangementActif: Bool = false,
         defautsRangement: DefautsRangement = .registre,
         versionNative: @escaping (WidgetKind) -> String? = { VersionsWidgets.version($0) }) {
        let declarations = UnitesDuMur.servies(RegistreWidgets.declarations(modules), retirees: unitesRetirees)
        self.natifs = RegistreWidgets.declarations(modules)
        self.plafondsNatifs = RegistreWidgets.plafonds(modules)
        self.unitesRetirees = unitesRetirees
        self.versionNative = versionNative
        self.murNeuf = murNeuf
        self.rangementActif = rangementActif
        self.defautsRangement = defautsRangement
        self.magasin = magasin
        self.table = table
        self.suivi = SuiviAlertes(tenue: tenue)
        let masques = MigrationDispositionMur.masquesDepuisPreferencesP3(preferencesP3)
        self.masquesP3 = masques
        self.disposition = MigrationDispositionMur.disposition(masques: masques, declarations: declarations)
        charger(premiereLecture: true)
    }

    // MARK: Lecture

    /// Sépare ce que la session sert de ce qu'elle garde de côté : une pose de plugin dont le plugin n'est pas
    /// déclaré n'est pas réparée (donc pas retirée) ; il en va de même d'un widget natif dont la personne a retiré l'unité.
    /// Tout le reste passe par la réparation.
    private func partager(_ poses: [PoseWidget], declarations: FormesDeclarees) -> (servies: [PoseWidget], reservees: [PoseWidget]) {
        var reservees: [PoseWidget] = []
        var vues = Set<WidgetRef>()
        let servies = poses.filter { pose in
            guard pose.ref.estPlugin || UnitesDuMur.estRetire(pose.ref, retirees: unitesRetirees),
                  declarations[pose.ref] == nil else { return true }
            if vues.insert(pose.ref).inserted { reservees.append(pose) }   // un doublon gardé de côté ne l'est qu'une fois
            return false
        }
        return (servies, reservees)
    }

    /// Les réparations qui valent un avertissement : l'arrivée d'un plugin neuf hors du mur est son fonctionnement
    /// normal, pas une anomalie du fichier.
    private func notables(_ reparations: [Reparation]) -> [Reparation] {
        reparations.filter { if case .ajoutee(let ref) = $0, ref.estPlugin { false } else { true } }
    }

    /// Les clés des places de `apres` qui ne sont pas, à l'identique, dans `avant` : celles qu'un geste ou une réparation vient de
    /// poser, donc celles dont la note `version_posee` se renouvelle (`NoteVersionPosee.prochaine`, `geste`).
    private func changees(_ avant: [PoseWidget], _ apres: [PoseWidget]) -> Set<String> {
        let anciennes = Dictionary(avant.map { ($0.ref.cle, $0) }, uniquingKeysWith: { premiere, _ in premiere })
        return Set(apres.filter { anciennes[$0.ref.cle] != $0 }.map(\.ref.cle))
    }

    // MARK: Les versions posées (V1.9)

    /// La version installée de ce que montre cette place : celle du registre pour un natif, celle du manifeste pour un plugin.
    /// Nil quand on ne la connaît pas (plugin pas encore découvert ou absent) : rien à comparer, la note ne bouge pas.
    private func versionInstallee(_ ref: WidgetRef) -> String? {
        switch ref {
        case .natif(let kind): versionNative(kind)
        case .plugin(let id, _): versionsDesPlugins[id]
        }
    }

    /// Les places que le fichier dit rangées par une version PLUS RÉCENTE que l'installée (lues telles quelles, jamais baissées), et
    /// celles dont la note n'est pas du SemVer (gardée telle quelle, ne compte pas). Une phrase par place, dite UNE fois tant que
    /// `versionsDites` n'est pas vidé.
    private func phrasesDeVersions() -> [String] {
        var phrases: [String] = []
        for pose in disposition.poses + posesReservees {
            let cle = pose.ref.cle
            let titre = TitresWidgets.titre(pose.ref)
            switch NoteVersionPosee.verdict(note: versionsPosees[cle], installee: versionInstallee(pose.ref)) {
            case .plusRecente(let posee, let installee):
                guard versionsDites.insert("\(cle)@\(posee)>\(installee)").inserted else { continue }
                phrases.append(L("« \(titre) » était rangé avec la version \(posee) ; la version installée est la \(installee). ")
                               + L("Sa place est lue telle quelle, et sa note de version n'est pas baissée."))
            case .illisible(let texte):
                guard versionsDites.insert("\(cle)@illisible:\(texte)").inserted else { continue }
                phrases.append(L("La place de « \(titre) » note une version posée qui n'est pas du SemVer (« \(TextePlugin.assainir(texte, max: 40)) ») : ")
                               + L("elle est gardée telle quelle et ne compte pas."))
            case .absente, .installeeInconnue, .courante:
                continue
            }
        }
        return phrases
    }

    /// Ce que la dernière lecture du fichier a trouvé (le modèle en tire sa phrase après une modification du dehors).
    private enum EtatLu { case absent, lu, illisible }

    /// La phrase d'un `mur.json` supprimé pendant que l'app tourne (M4).
    static let phraseFichierDisparu = L("mur.json avait disparu : je l'ai réécrit.")
    /// La même, quand la réécriture a échoué (R8) : le mur reste en mémoire, l'erreur d'écriture dit pourquoi.
    static let phraseFichierDisparuNonReecrit = L("mur.json a disparu et je n'ai pas pu le réécrire : ton mur reste en mémoire.")

    /// - `premiereLecture` : la lecture du lancement (init). Un fichier absent n'y a pas le même sens qu'à une relecture (M4).
    @discardableResult
    private func charger(premiereLecture: Bool = false) -> EtatLu {
        // UNE lecture (H1) : la disposition, la sonde et la signature viennent des mêmes octets.
        let lu = magasin.lireTout()
        switch lu.lecture {
        case .absent where !premiereLecture:
            // Supprimé PENDANT que l'app tourne (M4, revue AVAL #72) : le mur en mémoire est la dernière chose que la personne a
            // vue et rangée. Il est réécrit tel quel (poses gardées de côté et `compose` compris) et c'est dit ; l'accueil ne se
            // rouvre pas (il se revoit par le menu). Supprimé app fermée, le lancement suivant repart d'un mur à composer.
            fichierIllisibleGarde = false
            copieAvantEcriture = nil
            signatureLue = nil   // lu absent : l'écriture attend un fichier absent (R1)
            // Dit APRÈS la tentative (R8, re-revue Codex #72) : réécrit, ou l'échec. Une réécriture ratée (dossier retiré, disque
            // plein) se retente au relevé suivant ; chaque phrase n'est dite qu'une fois.
            let reecrit = enregistrer()
            // Raté : une signature qui ne vaut aucun fichier, pour que le relevé suivant (`recharger`) retente.
            if !reecrit { signatureLue = "à réécrire" }
            let phrase = reecrit ? Self.phraseFichierDisparu : Self.phraseFichierDisparuNonReecrit
            if avertissement?.hasSuffix(phrase) != true {
                avertissement = ModificationExterne.ajouter(phrase, a: avertissement)
            }
            return .absent
        case .absent:
            // Premier lancement (ou fichier supprimé à la main app fermée), écrit tout de suite pour que le fichier existe, se
            // lise et s'édite. Pour l'app (#72, A6) : TOUTES les cartes hors du mur et `compose: false`, l'accueil les propose
            // une à une et n'en pose une qu'après un « oui » abouti (décision du PLAN, revue d'ingénierie HIGH 1). Pour une
            // épreuve qui le demande : le mur par défaut, composé (les widgets masqués de P3 le restent).
            fichierIllisibleGarde = false
            signatureLue = nil   // lu absent : l'écriture attend un fichier absent (R1)
            posesReservees = []
            versionsPosees = [:]
            rangement = nil
            switch murNeuf {
            case .aComposer:
                disposition = MigrationDispositionMur.aComposer(declarations: declarations)
                compose = false
                avertissement = nil
            case .parDefaut:
                disposition = MigrationDispositionMur.disposition(masques: masquesP3, declarations: declarations)
                compose = true
                avertissement = masquesP3.isEmpty ? nil : L("Les widgets que tu avais masqués restent masqués ; le reste reprend sa place par défaut.")
            }
            copieAvantEcriture = nil
            // Le mur par défaut est écrit PAR cette version : chacune de ses places en porte la note.
            enregistrer(touchees: Set(disposition.poses.map(\.ref.cle)))
            migrerVersRangementSiBesoin()   // un mur par défaut composé d'office ; un mur à composer attend la fin de l'accueil
            return .absent
        case .lu(let lue, let avertissements):
            // Version 1 (V1 §1.1) : les places de plugin s'écrivaient `plugin.<id>`, lues ici comme l'exemplaire
            // « principal ». La PREMIÈRE écriture (quelle qu'en soit la cause) garde l'ancien fichier à côté, en
            // `mur.json.v1` ; et si une place de plugin doit changer de clé, l'écriture a lieu tout de suite.
            fichierIllisibleGarde = false
            let sonde = lu.sonde
            // La signature des octets lus (H1), posée AVANT toute écriture de cette lecture : une écriture la remplace par la
            // sienne ; sans écriture, c'est celle du fichier dont on a la disposition, jamais celle d'un fichier venu après.
            signatureLue = lu.signature
            versionsPosees = sonde.versionsPosees
            // Sans le champ : composé (un fichier d'avant l'accueil n'est jamais réécrit pour l'ajouter ; il apparaît, `true`, à
            // la prochaine écriture normale).
            compose = sonde.estCompose
            // Version 3 : le rangement du fichier, réparé selon les déclarations d'aujourd'hui (une carte neuve ajoutée, des formes
            // qui ne sont plus déclarées retirées) ; réécrit si la réparation l'a changé.
            rangement = sonde.rangement.map(reparerRangement)
            pagesRangees = sonde.pages
            let rangementRepare = sonde.rangement != nil && rangement != sonde.rangement
            defer { migrerVersRangementSiBesoin() }
            // Une copie déjà là est la plus ancienne : elle n'est jamais remplacée (`garderLaVersion1`).
            let copieMontee: URL? = sonde.estVersion1 && !FileManager.default.fileExists(atPath: magasin.fichierV1.path)
                ? magasin.fichierV1 : nil
            // Un fichier qui DIT `compose: true` a été écrit par un Dashboard de l'accueil (#72) : son rangement, même identique à
            // l'ancien défaut, est un choix de la personne. La migration R2 ne joue jamais dessus (M2, revue AVAL #72).
            if avertissements.isEmpty, sonde.compose != true,
               let neuf = MigrationDispositionMur.depuisAncienDefaut(lue, masques: masquesP3, declarations: declarations) {
                // L'ancien mur par défaut, jamais rangé à la main : il perd sa page 2 (copie gardée à côté).
                disposition = neuf
                avertissement = L("Les services et les agents sortent du mur : ils n'y apparaissent plus que le temps d'une alerte.")
                // La copie de la version 1 se fait à part : l'écriture n'en garde qu'une, et celle-ci est la copie historique.
                if copieMontee != nil { magasin.garderLaVersion1() }
                copieAvantEcriture = magasin.fichierAvantReparation
                enregistrer(touchees: changees(lue.poses, disposition.poses))
                return .lu
            }
            let (servies, reservees) = partager(lue.poses, declarations: declarations)
            let (reparee, reparations) = DispositionMur(poses: servies).reparee(declarations)
            disposition = reparee
            posesReservees = reservees
            var phrases = avertissements
            phrases += notables(reparations).map(\.phrase)
            // Les places que ce fichier dit rangées par une version PLUS RÉCENTE que l'installée : lues telles quelles, dites ici.
            // ⚠ Elles ne comptent pas comme « réserves » du fichier (pas de copie à côté, pas de réécriture pour cela) : la place
            // n'est ni réparée ni changée, la note reste celle du fichier.
            versionsDites.removeAll()   // une relecture redit ce qui est encore vrai ; seul le relevé des plugins ne se répète pas
            let phrasesVersions = phrasesDeVersions()
            avertissement = (phrases + phrasesVersions).isEmpty ? nil : (phrases + phrasesVersions).joined(separator: " ")
            if phrases.isEmpty {
                copieAvantEcriture = copieMontee
                // Un plugin neuf n'est pas une anomalie, mais sa place est à écrire pour que le fichier la porte ;
                // une place à l'ancienne clé aussi (sans quoi chaque lancement la relirait comme « principal »).
                if !reparations.isEmpty || sonde.clesDePluginSansExemplaire || rangementRepare {
                    enregistrer(touchees: changees(lue.poses, reparee.poses + reservees))
                }
            } else {
                // Le fichier lu avec des réserves est copié à côté, puis réécrit réparé (sans quoi chaque relevé
                // réparerait de nouveau et redirait la même chose).
                if copieMontee != nil { magasin.garderLaVersion1() }
                copieAvantEcriture = magasin.fichierAvantReparation
                enregistrer(touchees: changees(lue.poses, reparee.poses + reservees))
            }
            return .lu
        case .illisible(let raison):
            posesReservees = []
            // Illisible = composé : un fichier existe, quelqu'un l'a écrit ; l'accueil ne s'ouvre pas sur un mur qu'on ne sait
            // pas relire (le mur par défaut en mémoire, la raison dite).
            compose = true
            disposition = MigrationDispositionMur.disposition(masques: masquesP3, declarations: declarations)
            rangement = nil
            defer { migrerVersRangementSiBesoin() }   // en mémoire seulement : un fichier illisible n'est pas remplacé (M3)
            avertissement = L("mur.json est illisible (\(raison)). Le mur reprend sa disposition par défaut ; le fichier est gardé tel quel.")
            copieAvantEcriture = magasin.fichierIllisible
            fichierIllisibleGarde = true
            signatureLue = lu.signature
            return .illisible
        }
    }

    /// Le fichier a-t-il changé depuis la dernière lecture ou écriture de ce modèle ? Un `stat`.
    private var fichierModifieDehors: Bool { magasin.signature() != signatureLue }

    /// À appeler AVANT tout geste ou toute écriture que le modèle décide seul : si le fichier a changé dehors
    /// (la personne, un agent), on le RELIT d'abord, sans quoi l'état en mémoire l'écraserait (revue Codex, MED 3,
    /// `ModificationExterne`). Rend `true` si la relecture a changé ce que le mur porte, donc s'il y a une phrase
    /// à dire : un fichier simplement retouché à l'identique, supprimé ou illisible ne l'est pas (la relecture dit
    /// déjà ce qu'elle a fait).
    private func adopterLeFichierDuDehors() -> Bool {
        guard fichierModifieDehors else { return false }
        let (avant, reservees) = (disposition, posesReservees)
        guard charger() == .lu else { return false }
        return disposition != avant || posesReservees != reservees
    }

    // MARK: Les plugins du mur

    /// Dit au mur quels plugins il peut poser (approuvés, allumés, inchangés) et dans quelles formes. Appelé après
    /// chaque découverte ; sans effet tant que rien ne change.
    ///  - Un plugin NEUF (aucune pose, ni dans la disposition ni gardée de côté) arrive HORS DU MUR : ni la page 1
    ///    (celle de la personne) ni une page 2 qu'il ferait naître. La personne le pose dans les Réglages.
    ///  - Un plugin qui revient (rallumé, réapprouvé) retrouve sa place si elle est libre, sinon sort du mur avec sa
    ///    phrase : le Dashboard ne range jamais un plugin de lui-même sur une page.
    ///  - Un plugin qui s'en va (coupé, modifié, supprimé) quitte le mur et la page 2 s'éteint s'il y était seul ;
    ///    sa place est gardée de côté pour son retour.
    ///
    /// `versions` (V1.9) : la version installée de chaque plugin, par dossier. Les places d'un plugin que le fichier dit rangées par
    /// une version plus récente que celle-ci sont dites (une fois), lues telles quelles. Sans `versions`, rien n'est comparé.
    func declarer(plugins nouveaux: FormesDeclarees, versions: [String: String] = [:], plafonds: [WidgetRef: Etendue] = [:]) {
        plafondsPlugins = plafonds
        let versionsChangees = versions != versionsDesPlugins
        versionsDesPlugins = versions
        let nouveaux = nouveaux.filter { $0.key.estPlugin && !$0.value.isEmpty }
        guard nouveaux != plugins else {
            if versionsChangees { dire(phrasesDeVersions()) }
            return
        }
        // Une édition du dehors est relue AVANT que la place des plugins soit récrite par-dessus (MED 3).
        if adopterLeFichierDuDehors() { avertissement = ModificationExterne.ajouter(ModificationExterne.relu("mur.json"), a: avertissement) }
        plugins = nouveaux
        repartirApresDeclaration()
    }

    // MARK: Ajouter un plugin (« Terminer » du parcours, `ModeleAjoutPlugin`)

    /// Ce que devient le plugin qu'on ajoute.
    enum Accueil: Equatable, Sendable { case montrer, ranger }

    enum IssueAccueil: Equatable, Sendable {
        case ecrit
        /// Le mur n'est plus celui sur lequel la place a été proposée : rien n'est écrit, la proposition est à refaire.
        case murChange
        case plein
        case echec(String)
    }

    /// Déclare le plugin ET lui donne sa place, en UNE écriture : le déclarer d'abord (`declarer(plugins:)`) écrirait une première fois.
    /// `attendue` : la génération du mur sur laquelle la place a été montrée ; `nil` quand rien n'a été montré (« ranger »).
    func accueillir(_ ref: WidgetRef, formes: [Forme], plafond: Etendue, version: String?, _ accueil: Accueil, attendue: Int?) -> IssueAccueil {
        if adopterLeFichierDuDehors() { avertissement = ModificationExterne.ajouter(ModificationExterne.relu("mur.json"), a: avertissement) }
        if let attendue, attendue != generation { return .murChange }
        guard case .plugin(let id, _) = ref, !formes.isEmpty else { return .echec(L("Ce plugin n'a rien à montrer sur le mur.")) }
        let avant = (disposition: disposition, reservees: posesReservees, rangement: rangement, plugins: plugins, plafonds: plafondsPlugins,
                     versions: versionsDesPlugins)
        func rendre() {
            plugins = avant.plugins; plafondsPlugins = avant.plafonds; versionsDesPlugins = avant.versions
            posesReservees = avant.reservees; disposition = avant.disposition; rangement = avant.rangement
        }
        plugins[ref] = formes
        plafondsPlugins[ref] = plafond
        versionsDesPlugins[id] = version
        // La place d'un ancien passage n'est pas reprise : la personne vient d'en voir une autre, ou de dire « pas sur le mur ».
        let (servies, reservees) = partager((avant.disposition.poses + avant.reservees).filter { $0.ref != ref }, declarations: declarations)
        var nouvelle = DispositionMur(poses: servies + [PoseWidget(ref: ref, page: .masque, colonne: 0, ligne: 0, forme: formes[0])])
            .reparee(declarations).disposition
        if accueil == .montrer, rangement == nil {
            guard case .success(let posee) = PoseAcceptee.poser(nouvelle, ref, defaut: nil, declarations: declarations) else {
                rendre()
                return .plein
            }
            nouvelle = posee
        }
        posesReservees = reservees
        disposition = nouvelle
        rangement = avant.rangement.map {
            reparerRangement(RangementMur.avec(ref, formes: formes, presence: accueil == .montrer ? .toujours : .jamais, dans: $0))
        }
        gestePerdu = false
        if enregistrer(touchees: [ref.cle]) { return .ecrit }
        guard gestePerdu else {
            rendre()
            return .echec(erreurEcriture ?? L("Écriture impossible."))
        }
        // Un autre écrivain est passé : `enregistrer` a déjà relu SON fichier, le plugin compris. On l'en retire en mémoire.
        plugins = avant.plugins; plafondsPlugins = avant.plafonds; versionsDesPlugins = avant.versions
        charger()
        return .murChange
    }

    /// Dit au mur quelles unités du registre la personne a retirées (`UnitesDuMur.retirees`, lues de `SettingsStore.unitesAjoutees`).
    /// Sans effet tant que rien ne change ; sinon le changement est IMMÉDIAT (le modèle est observé) :
    ///  - un widget natif dont l'unité est retirée quitte le mur et la grille des Réglages ; sa pose est gardée de côté ;
    ///  - une unité qu'on ajoute de nouveau retrouve sa place (`partager` rend la pose gardée, `reparee` ne la déplace que si elle
    ///    est occupée), jamais une pose neuve à la place de celle que la personne avait rangée.
    func declarer(unitesRetirees nouvelles: Set<String>) {
        guard nouvelles != unitesRetirees else { return }
        // Une édition du dehors est relue AVANT, avec les anciennes déclarations (même raison que `declarer(plugins:)`).
        if adopterLeFichierDuDehors() { avertissement = ModificationExterne.ajouter(ModificationExterne.relu("mur.json"), a: avertissement) }
        unitesRetirees = nouvelles
        repartirApresDeclaration()
    }

    /// Ce que le mur sert (déclaré) et ce qu'il garde de côté (plugin absent, unité retirée), selon les déclarations d'AUJOURD'HUI.
    private func repartirApresDeclaration() {
        let avant = disposition.poses + posesReservees
        let (servies, reservees) = partager(avant, declarations: declarations)
        let (reparee, reparations) = DispositionMur(poses: servies).reparee(declarations)
        posesReservees = reservees
        let anterieure = disposition
        disposition = reparee
        // Le rangement suit les déclarations : un plugin approuvé y entre (à la fin, `jamais`), une forme retirée en sort.
        let rangementAnterieur = rangement
        if let r = rangement { rangement = reparerRangement(r) }
        let phrases = notables(reparations).map(\.phrase) + phrasesDeVersions()
        dire(phrases)
        // Écrit pour que le fichier porte les places gardées de côté et celles que les plugins viennent de recevoir. Écriture
        // AUTOMATIQUE : elle ne remplace jamais un fichier illisible (M3).
        if reparee != anterieure || !reservees.isEmpty || !reparations.isEmpty || rangement != rangementAnterieur {
            enregistrer(touchees: changees(avant, reparee.poses + reservees), automatique: true)
        }
    }

    /// Ajoute des phrases à celle que le modèle porte déjà, sans rien effacer.
    private func dire(_ phrases: [String]) {
        guard !phrases.isEmpty else { return }
        avertissement = ([avertissement].compactMap { $0 } + phrases).joined(separator: " ")
    }

    /// Relit le fichier s'il a changé depuis la dernière lecture ou écriture. Léger : un `stat`.
    func recharger() {
        guard magasin.signature() != signatureLue else { return }
        let (avant, reservees) = (disposition, posesReservees)
        charger()
        // Ce modèle relit seulement ce qu'il n'a pas écrit (sa signature suit ses écritures) : c'est le dehors. Un fichier
        // retouché à l'identique ne change rien et ne se dit pas.
        if disposition != avant || posesReservees != reservees {
            relectures += 1
            phraseRelecture = Self.phraseMurChangeAilleurs
        }
    }

    // MARK: Ce que le mur montre

    /// La disposition rangée, plus les échanges des alertes en cours.
    /// En mode rangement : la page COMPOSÉE, sans aucun échange (l'alerte fait monter sa carte, BRIEF §4).
    var resultat: ResultatAlertes {
        if let composee = dispositionComposee { return ResultatAlertes(disposition: composee, echanges: [], ignorees: []) }
        return Alertes.appliquer(alertesEffectives, a: disposition, declarations, table: table)
    }

    // MARK: L'écran où le mur se montre

    /// La forme du dernier écran où CE mur s'est dessiné, notée par la racine : l'aperçu des Réglages, dans une autre fenêtre, montre
    /// le mur à cette forme. Rien ne s'en écrit.
    var ecran: PlanCanevas = .reference

    /// Ce que le mur montre sur `ecran` (`AdaptationMur`). Sur la référence : `resultat`, tel quel. `sansAlertes` : le rangement
    /// posé à la case, pendant qu'on l'arrange.
    func affichage(_ ecran: PlanCanevas, sansAlertes: Bool = false) -> AffichageMur {
        var a = pageDuMur(ecran, sansAlertes: sansAlertes)
        if ecran.doublePanneau { a.panneauMusique = panneau(ecran, sans: .natif(.spotify)) }
        return a
    }

    /// Les cartes à droite d'une page plein cadre sur un écran très large : `gauche` est celle qui l'occupe.
    func panneau(_ ecran: PlanCanevas, sans gauche: WidgetRef) -> AffichageMur.Page {
        let montree = resultat.disposition
        let cle = CleAffichage(ecran: ecran, disposition: montree, rangee: disposition, declarations: declarations,
                               cartes: rangement == nil ? [] : cartesServies, aDire: aDire,
                               urgentes: alertesEffectives.map(\.ref), vides: vides, gauche: gauche)
        if let m = affichages.first(where: { $0.cle == cle }) { return m.valeur.premiere }
        let cartes: [CarteRangee]
        if rangement != nil {
            cartes = cartesServies
        } else {
            // Mur posé à la case : la page 1 puis la 2, lues comme un texte, puis ce qui n'est pas au mur et n'a pas été retiré.
            let lues = [PageMur.premiere, .seconde].flatMap { page in
                montree.placements(page: page).sorted { ($0.ligne, $0.colonne) < ($1.ligne, $1.colonne) }.map(\.ref)
            }
            let defaut = DispositionMur.parDefaut(declarations)
            let calmes = montree.poses.filter { $0.page == .masque }.map(\.ref)
                .filter { !$0.estPlugin && defaut.pose($0)?.page == .masque }
            cartes = (lues + calmes).map { AdaptationMur.carte($0, declarations: declarations, verrous: defautsRangement.verrou) }
        }
        let page = AdaptationMur.panneau(cartes, aDire: aDire, urgentes: alertesEffectives.map(\.ref), sans: gauche, ecran: ecran,
                                         plafonds: plafonds, vides: vides)
        return retenir(cle, AffichageMur(premiere: page, seconde: .init(placements: [], grille: page.grille),
                                         composition: nil)).premiere
    }

    private func pageDuMur(_ ecran: PlanCanevas, sansAlertes: Bool) -> AffichageMur {
        let montree = sansAlertes && !enModeRangement ? disposition : resultat.disposition
        guard ecran.grille != .mur else { return .reference(montree, composition: composition) }
        guard rangement == nil else { return affichage(ecran, aDire: aDire, urgentes: alertesEffectives.map(\.ref), vides: vides) }
        let cle = CleAffichage(ecran: ecran, disposition: montree, rangee: disposition, declarations: declarations, vides: vides)
        if let m = affichages.first(where: { $0.cle == cle }) { return m.valeur }
        // « Retirée exprès » : hors du mur alors que le mur par défaut la montrait. Un plugin n'y vient que par la personne.
        let defaut = DispositionMur.parDefaut(declarations)
        let dehors = montree.poses.filter { $0.page == .masque }.map(\.ref)
        // Une carte qu'une alerte a sortie faute de place revient la première : c'est la personne qui l'avait posée.
        let sorties = dehors.filter { disposition.pose($0)?.page == .premiere }
        let calmes = dehors.filter { !sorties.contains($0) && !$0.estPlugin && defaut.pose($0)?.page == .masque }
        return retenir(cle, AdaptationMur.poser(montree, declarations: declarations, complements: sorties + calmes,
                                                verrous: defautsRangement.verrou, ecran: ecran, plafonds: plafonds,
                                                vides: vides))
    }

    /// Le mur par priorité dans une situation donnée (le mur lui-même, l'aperçu de l'arrangeur).
    func affichage(_ ecran: PlanCanevas, aDire: Set<WidgetRef>, urgentes: [WidgetRef], vides: Set<WidgetRef> = [])
        -> AffichageMur {
        guard ecran.grille != .mur else {
            let r = composer(aDire: aDire, urgentes: urgentes)
            return .reference(RangementMur.disposition(r, servies: disposition.poses), composition: r)
        }
        let cartes = cartesServies
        let cle = CleAffichage(ecran: ecran, cartes: cartes, aDire: aDire, urgentes: urgentes, vides: vides)
        if let m = affichages.first(where: { $0.cle == cle }) { return m.valeur }
        return retenir(cle, AdaptationMur.ranger(cartes, aDire: aDire, urgentes: urgentes, ecran: ecran, plafonds: plafonds,
                                                 vides: vides))
    }

    /// La racine se redessine dix fois par seconde en musique : le même mur sur le même écran ne se recalcule pas.
    private struct CleAffichage: Equatable {
        var ecran: PlanCanevas
        var disposition: DispositionMur?
        var rangee: DispositionMur?
        var declarations: FormesDeclarees = [:]
        var cartes: [CarteRangee] = []
        var aDire: Set<WidgetRef> = []
        var urgentes: [WidgetRef] = []
        var vides: Set<WidgetRef> = []
        /// La carte à gauche : seuls les panneaux de droite la portent.
        var gauche: WidgetRef? = nil
    }
    /// Les derniers calculs, le plus récent d'abord : le mur et l'aperçu des Réglages alternent.
    @ObservationIgnored private var affichages: [(cle: CleAffichage, valeur: AffichageMur)] = []

    private func retenir(_ cle: CleAffichage, _ valeur: AffichageMur) -> AffichageMur {
        affichages = [(cle, valeur)] + affichages.prefix(5)
        return valeur
    }

    // MARK: Ranger (l'arrangeur du mur par priorité) : la même relecture du dehors et le même fichier que les autres gestes

    /// Joue un geste sur le rangement COURANT (relu d'abord s'il a changé dehors), l'écrit, et rend le mur composé. Sans
    /// rangement (mur posé à la case), rien.
    func ranger(_ geste: ([CarteRangee]) -> [CarteRangee]) {
        let dit = adopterLeFichierDuDehors()
        guard let actuel = rangement else { return }
        let nouveau = reparerRangement(geste(actuel))
        if dit { avertissement = ModificationExterne.ajouter(ModificationExterne.rejoue("mur.json"), a: avertissement) }
        guard nouveau != actuel else { return }
        dernierRefus = nil
        rangement = nouveau
        if enregistrer(compose: true) { compose = true }
    }

    /// Range les pages du carrousel (`PlanPages`) : relu du dehors d'abord, écrit avec le reste. Sans rangement, rien.
    func rangerPages(connues: [String], _ geste: ([PageRangee]) -> [PageRangee]) {
        if adopterLeFichierDuDehors() { avertissement = ModificationExterne.ajouter(ModificationExterne.rejoue("mur.json"), a: avertissement) }
        guard rangement != nil else { return }
        let actuelles = PlanPages.reparer(pagesRangees, connues: connues)
        let nouvelles = geste(actuelles)
        guard nouvelles != actuelles || pagesRangees == nil else { return }
        pagesRangees = nouvelles
        if enregistrer(compose: true) { compose = true }
    }

    /// Déplace la carte `ref` à la position `index` de la liste (`GesteRangement.deplacer`).
    func deplacerCarte(_ ref: WidgetRef, vers index: Int) { ranger { GesteRangement.deplacer($0, ref, vers: index) } }
    /// Permet ou retire une forme (jamais la dernière, `GesteRangement.basculerForme`).
    func basculerForme(_ ref: WidgetRef, _ forme: Forme) {
        let declarees = declarations[ref] ?? []
        ranger { GesteRangement.basculerForme($0, ref, forme, declarees: declarees) }
    }
    /// Pose ou lève le verrou.
    func basculerVerrou(_ ref: WidgetRef) { ranger { GesteRangement.basculerVerrou($0, ref) } }
    /// Change la présence (● → ◐ → ○).
    func changerPresence(_ ref: WidgetRef, _ presence: PresenceCarte) {
        ranger { GesteRangement.changerPresence($0, ref, presence) }
    }

    /// La page 2 existe-t-elle ? Absente quand rien n'y est rangé (même après les échanges d'alertes).
    var aUneSecondePage: Bool { resultat.disposition.poses.contains { $0.page == .seconde } }

    /// Un battement : note les alertes de `d` à l'instant `now` (l'horloge est injectée). N'écrit que quand
    /// l'ensemble change : un battement par seconde ne redessine rien tant que rien ne bouge.
    /// `pluginsADire` (mur par priorité) : les plugins qui ont quelque chose à dire (`ModelePlugins.ontADire`). Les natifs le
    /// disent eux-mêmes (`ModuleUnite.aQuelqueChoseADire`). Une présence qui change recompose le mur, rien d'autre.
    func battre(_ d: DisplayState, now: Date, echecsAutorises: [WidgetRef] = [], pluginsADire: Set<WidgetRef> = []) {
        // Une source retirée depuis le dernier battement (R2) : ses alertes tenues sont levées, sans attendre la fin de la tenue.
        let retirees = Set(d.retraitsDeSource.filter { retraitsVus[$0.key] != $0.value }.keys)
        if !retirees.isEmpty {
            suivi.oublier(retirees)
            retraitsVus = d.retraitsDeSource
        }
        let actives = Alertes.detecter(d, now: now, echecsAutorises: echecsAutorises)
        let effectives = table.trier(suivi.observer(actives, a: now))
        if effectives != alertesEffectives { alertesEffectives = effectives }
        // Lu par les écrans autres que la référence seulement ; ne recompose rien, la vue qui le lit se redessine.
        let sansContenu = SituationsMur.vides(d)
        if sansContenu != vides { vides = sansContenu }
        if rangement != nil {
            let presents = Set(RegistreModules.tous.filter { $0.aQuelqueChoseADire(d, now: now) }.map { WidgetRef.natif($0.kind) })
                .union(pluginsADire)
            if presents != aDire { aDire = presents; recomposer() }
        }
    }

    // MARK: Édition (les Réglages)

    func deplacer(_ ref: WidgetRef, colonnes: Int, lignes: Int) {
        appliquer { EditionMur.decaler($0, ref, colonnes: colonnes, lignes: lignes) }
    }

    func deplacer(_ ref: WidgetRef, colonne: Int, ligne: Int) {
        appliquer { EditionMur.deplacer($0, ref, colonne: colonne, ligne: ligne) }
    }

    func changerForme(_ ref: WidgetRef, forme: Forme) {
        appliquer { EditionMur.changerForme($0, ref, forme: forme, declarations: declarations) }
    }

    func changerPage(_ ref: WidgetRef, page: PageMur) {
        appliquer { EditionMur.changerPage($0, ref, page: page, declarations: declarations) }
    }

    // MARK: Arranger le mur à la main (#72, A1) : les mêmes `appliquer`, donc la même relecture du dehors et le même fichier

    /// Lâche `ref` à une case de sa page : déplacement, échange, ou refus en phrase (`EditionMur.deposer`).
    func deposer(_ ref: WidgetRef, colonne: Int, ligne: Int) {
        appliquer { EditionMur.deposer($0, ref, colonne: colonne, ligne: ligne) }
    }

    /// Pose une carte du bac (hors du mur) à une case de `page` (`EditionMur.poserDepuisLeBac`).
    func poserDepuisLeBac(_ ref: WidgetRef, page: PageMur, colonne: Int, ligne: Int) {
        appliquer { EditionMur.poserDepuisLeBac($0, ref, page: page, colonne: colonne, ligne: ligne, declarations: declarations) }
    }

    /// Le coin tiré à `colonnes` × `lignes` cases : la forme déclarée la plus proche qui tient (`EditionMur.changerFormeParLaMain`).
    func changerFormeParLaMain(_ ref: WidgetRef, colonnes: Int, lignes: Int) {
        appliquer { EditionMur.changerFormeParLaMain($0, ref, colonnes: colonnes, lignes: lignes, declarations: declarations) }
    }

    /// Ce que ferait un geste sur la disposition COURANTE, sans rien écrire ni rien dire : la disposition qui en résulterait,
    /// ou son refus. L'ombre de destination et la phrase pendant un glisser (A2b) en viennent ; la vue ne recalcule rien.
    func essai(_ geste: (DispositionMur, FormesDeclarees) -> EditionMur.Resultat) -> EditionMur.Resultat {
        geste(disposition, declarations)
    }

    /// « Rétablir le mur par défaut » : tout reprend sa place d'origine (services et agents hors du mur).
    func retablir() {
        appliquer { _ in .success(EditionMur.retablir(declarations)) }
        // Mur par priorité : le rangement repart de celui du mur par défaut (même migration que d'un mur posé à la case).
        if rangement != nil {
            ranger { [declarations, defautsRangement, disposition, posesReservees] _ in
                RangementMur.migrer(disposition.poses + posesReservees, declarations: declarations, defauts: defautsRangement)
            }
        }
    }

    // MARK: L'accueil (#72, A6)

    /// Pose `ref` après un « oui » ABOUTI de l'accueil (la musique acceptée, l'accès au calendrier accordé) : à sa case par
    /// défaut (`defaut`, `ModuleUnite.poseParDefaut`) si elle est libre, sinon à la première place libre de la page 1
    /// (`PoseAcceptee.poser`). Même chemin d'écriture que l'éditeur (`appliquer`, relecture du dehors comprise), mais ce n'est
    /// PAS un geste d'arrangement : le mur ne devient pas « composé » pour autant (l'accueil n'est pas fini ; s'il est
    /// interrompu, il se rouvre au lancement suivant). Rend vrai si la carte est sur le mur après coup (déjà là compris) ;
    /// faux = refusée, la phrase est dans `dernierRefus`.
    @discardableResult
    func poserParLAccueil(_ ref: WidgetRef, defaut: PoseParDefaut?) -> Bool {
        appliquer(composer: false) { PoseAcceptee.poser($0, ref, defaut: defaut, declarations: declarations) }
        return disposition.pose(ref).map { $0.page != .masque } ?? false
    }

    /// Le mur est composé : fin de l'accueil (« Arranger le mur », « C'est bien comme ça »), fenêtre de l'accueil fermée. Écrit
    /// une fois (un mur déjà composé ne réécrit rien), après avoir relu un fichier changé dehors (jamais l'écraser).
    /// `compose` ne passe à vrai en mémoire qu'APRÈS une écriture réussie (M5, revue AVAL #72) : un échec (disque plein, droits)
    /// rend faux, `erreurEcriture` le dit, et l'accueil reste ouvert (sinon il se rouvrirait au lancement sans que rien ne l'ait dit).
    @discardableResult
    func marquerCompose() -> Bool {
        if adopterLeFichierDuDehors() { avertissement = ModificationExterne.ajouter(ModificationExterne.relu("mur.json"), a: avertissement) }
        guard !compose else { return true }
        // Deux essais : un fichier changé dehors juste avant l'écriture est adopté par le premier (R1), le second l'écrit composé.
        for _ in 0..<2 {
            if enregistrer(compose: true) {
                compose = true
                migrerVersRangementSiBesoin()   // la fin de l'accueil : le mur composé se range par priorité
                return true
            }
            if compose { return true }   // le fichier adopté était déjà composé
        }
        return false
    }

    /// Un changement de page ou de widget choisi n'est pas un geste sur le mur : la phrase du dernier refus ne
    /// parle plus de ce qu'on a sous les yeux.
    func effacerRefus() { dernierRefus = nil }

    /// Joue `corps` (un ou plusieurs gestes) seulement si la disposition est encore à la génération `attendue` APRÈS la relecture
    /// du dehors que fait chaque geste (R3) : sinon aucun geste n'est fait. Rend faux si un geste a été écarté pour cela.
    func sousGeneration(_ attendue: Int, _ corps: () -> Void) -> Bool {
        generationAttendue = attendue
        gestePerdu = false
        defer { generationAttendue = nil }
        corps()
        return !gestePerdu
    }
    @ObservationIgnored private var generationAttendue: Int?
    @ObservationIgnored private var gestePerdu = false
    /// Les écritures refusées par le compare-and-swap en cours d'adoption (R1) : la relecture qu'elles déclenchent peut écrire à
    /// son tour ; au-delà de trois, on s'arrête (le relevé suivant reprendra).
    @ObservationIgnored private var conflitsEnCours = 0
    /// Les retraits de source déjà vus par `battre` (R2).
    @ObservationIgnored private var retraitsVus: [WidgetRef: Int] = [:]

    /// Ce que ferait un geste, sans le faire : l'éditeur grise un bouton dont le geste serait refusé.
    func refusDe(_ geste: (DispositionMur, FormesDeclarees) -> EditionMur.Resultat) -> EditionMur.Refus? {
        if case .failure(let r) = geste(disposition, declarations) { return r }
        return nil
    }

    /// Un geste est une fonction de la disposition COURANTE, pas un résultat calculé d'avance : si le fichier a
    /// changé dehors depuis la dernière lecture, il est relu d'abord et le geste se rejoue sur CETTE version
    /// (revue Codex, MED 3). Refusé sur elle, il n'est pas fait, et la version du dehors est gardée à côté.
    /// `composer` (#72, A6) : un geste d'arrangement ÉCRIT rend le mur composé (l'accueil ne se rouvrira plus) ; une pose de
    /// l'accueil, non (`poserParLAccueil`).
    private func appliquer(composer: Bool = true, _ geste: (DispositionMur) -> EditionMur.Resultat) {
        // Illisible ou supprimé du dehors : la relecture le dit déjà (copie en `.illisible`, mur par défaut comme
        // au relevé) et le geste s'applique à ce mur, sans autre phrase.
        let dit = adopterLeFichierDuDehors()
        // Un geste jugé sur une génération précise (le lâcher d'un glisser, `sousGeneration`) : la relecture ci-dessus a pu la
        // changer (fichier réécrit juste avant le lâcher). Il n'est alors PAS rejoué sur le nouveau mur (R3, re-revue Codex #72).
        if let attendue = generationAttendue, attendue != generation {
            gestePerdu = true
            return
        }
        switch geste(disposition) {
        case .success(let nouvelle):
            dernierRefus = nil
            if dit { avertissement = ModificationExterne.ajouter(ModificationExterne.rejoue("mur.json"), a: avertissement) }
            guard nouvelle != disposition else { return }
            // Les places que ce geste a touchées renouvellent leur note de version ; les autres gardent la leur.
            let touchees = changees(disposition.poses, nouvelle.poses)
            disposition = nouvelle
            // Composé en mémoire seulement si l'écriture a porté `compose: true` (M5).
            if enregistrer(touchees: touchees, compose: composer ? true : compose), composer { compose = true }
        case .failure(let refus):
            dernierRefus = refus.phrase
            if dit {
                let copie = ModificationExterne.garder(magasin.fichier, vers: magasin.fichierExterne)
                avertissement = ModificationExterne.ajouter(
                    ModificationExterne.conflit("mur.json", raison: refus.phrase, copie: copie ? magasin.fichierExterne.lastPathComponent : nil),
                    a: avertissement)
            }
        }
    }

    /// Écrit le mur. `touchees` : les places qu'un geste ou une réparation vient de poser ; leur note `version_posee` se renouvelle
    /// (jamais vers le bas), celle des autres reste ce que le fichier disait (`NoteVersionPosee.prochaine`).
    /// - `compose` : la valeur à écrire (nil : celle en mémoire). Le modèle ne la prend qu'après une écriture réussie (M5).
    /// - `automatique` : une écriture que le modèle décide seul (plugin déclaré, unité retirée). Sur un fichier illisible, elle
    ///   n'a PAS lieu (M3) : le fichier reste tel quel jusqu'au premier geste de la personne, qui le copie d'abord à côté.
    /// Rend vrai si le fichier a été écrit.
    @discardableResult
    private func enregistrer(touchees: Set<String> = [], compose composeEcrit: Bool? = nil, automatique: Bool = false) -> Bool {
        if automatique && fichierIllisibleGarde { return false }
        do {
            let copie = copieAvantEcriture
            let poses = disposition.poses + posesReservees
            var notes: [String: String] = [:]
            for pose in poses {
                let cle = pose.ref.cle
                if let note = NoteVersionPosee.prochaine(ancienne: versionsPosees[cle], installee: versionInstallee(pose.ref),
                                                         geste: touchees.contains(cle)) {
                    notes[cle] = note
                }
            }
            // `compose` part avec CHAQUE écriture (une réécriture d'un plugin ou d'une réparation ne le perd pas, #72 A6).
            // Compare-and-swap (R1) : seulement si le fichier est encore celui que ce modèle a lu ou écrit en dernier.
            let signature = try magasin.ecrireSigne(DispositionMur(poses: poses), versionsPosees: notes,
                                                    compose: composeEcrit ?? compose, rangement: rangement,
                                                    pages: pagesRangees, copierAvant: copie,
                                                    attendu: .signature(signatureLue))
            ecritures += 1
            versionsPosees = notes
            if let copie {
                avertissement = [avertissement, L("L'ancien fichier est gardé à côté : \(copie.lastPathComponent).")]
                    .compactMap { $0 }.joined(separator: " ")
            }
            copieAvantEcriture = nil
            fichierIllisibleGarde = false
            erreurEcriture = nil
            // La signature du fichier ÉCRIT (H1), jamais celle du chemin relu après : une écriture du dehors juste derrière la
            // nôtre serait sinon prise pour la nôtre.
            signatureLue = signature ?? magasin.signature()
            return true
        } catch is MagasinDispositionMur.ChangeDehors {
            // Un autre écrivain est passé entre notre lecture et notre écriture (R1, re-revue Codex #72) : rien n'est écrit, son
            // fichier est ADOPTÉ (relu avec les déclarations d'aujourd'hui, qui y reposent les plugins et réécrivent par-dessus le
            // SIEN). Un geste en cours n'est pas rejoué sur ce nouveau mur (`gestePerdu`). Borné : un fichier qui change sans
            // cesse n'emballe pas la relecture.
            gestePerdu = true
            guard conflitsEnCours < 3 else { return false }
            conflitsEnCours += 1
            defer { conflitsEnCours -= 1 }
            let (avant, reservees) = (disposition, posesReservees)
            charger()
            if disposition != avant || posesReservees != reservees {
                relectures += 1
                phraseRelecture = Self.phraseMurChangeAilleurs
            }
            return false
        } catch {
            erreurEcriture = L("Le mur n'a pas pu être enregistré : \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: - Où arrive une carte acceptée dans l'accueil (#72, A6) : PUR, testé

/// La place d'une carte que la personne vient d'accepter dans l'accueil : sa case par DÉFAUT (celle que l'unité déclare,
/// `PoseParDefaut`) si elle tient et qu'aucune carte ne l'occupe ; sinon la première place libre de la page 1, sa forme par
/// défaut d'abord, puis celles qu'elle déclare. Rien ne bouge d'autre : jamais une carte poussée pour lui faire place.
enum PoseAcceptee {
    static func poser(_ d: DispositionMur, _ ref: WidgetRef, defaut: PoseParDefaut?, declarations: FormesDeclarees,
                      geometrie: GeometrieGrille = .mur) -> EditionMur.Resultat {
        guard let formes = declarations[ref], !formes.isEmpty, let i = d.poses.firstIndex(where: { $0.ref == ref }) else {
            return .failure(.inconnu(ref))
        }
        // Déjà sur le mur (un accueil revu, une alerte n'y compte pas : elle ne s'écrit pas) : rien à faire.
        guard d.poses[i].page == .masque else { return .success(d) }
        let autres = d.poses.enumerated().filter { $0.offset != i }.map(\.element)
        var resultat = d
        if let defaut, defaut.page != .masque, formes.contains(defaut.forme),
           Grille.tient(defaut.forme, colonne: defaut.colonne, ligne: defaut.ligne, geometrie: geometrie),
           !autres.contains(where: { $0.page == defaut.page
               && Grille.chevauchent($0.forme, $0.colonne, $0.ligne, defaut.forme, defaut.colonne, defaut.ligne) }) {
            resultat.poses[i] = PoseWidget(ref: ref, page: defaut.page, colonne: defaut.colonne, ligne: defaut.ligne, forme: defaut.forme)
            return .success(resultat)
        }
        var ordre: [Forme] = []
        for f in [defaut?.forme, d.poses[i].forme].compactMap({ $0 }) + formes where formes.contains(f) && !ordre.contains(f) {
            ordre.append(f)
        }
        guard let (forme, colonne, ligne) = DispositionMur.premierePlace(ordre, page: .premiere, parmi: autres, geometrie: geometrie)
        else { return .failure(.pageSansPlace(.premiere)) }
        resultat.poses[i] = PoseWidget(ref: ref, page: .premiere, colonne: colonne, ligne: ligne, forme: forme)
        return .success(resultat)
    }
}
