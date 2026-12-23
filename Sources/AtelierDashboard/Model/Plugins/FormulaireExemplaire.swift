import Foundation
import Observation
import MonitorEngine

// MARK: - Le formulaire « Ajouter un exemplaire » (V1 §1.1), généré depuis le schéma des réglages
//
// Le manifeste déclare ses réglages (`reglages: [{cle, type, libelle, defaut?, choix?, requis}]`) ; la vue ne connaît
// aucun plugin : elle dessine les CHAMPS que ce plan calcule. Tout ce qui se décide est ici, pur et testé :
//  - le champ de chaque réglage (texte, nombre, interrupteur, menu, adresse) et ce qu'il montre en grisé (le défaut) ;
//  - la phrase sous le champ qui a été refusé, et l'aperçu EN DIRECT d'une adresse (« nas.local:8123 sera ajouté aux
//    sites que cet exemplaire peut joindre ») : la personne voit, AVANT d'ajouter, quel site elle autorise ;
//  - le bouton « Ajouter » : actif seulement quand rien ne manque.
//
// Le texte d'un manifeste est une DONNÉE : libellés et valeurs par défaut sont assainis avant d'être affichés
// (`TextePlugin.assainir`), et posés en `Text(verbatim:)` par la vue.

/// Ce que la personne est en train de saisir.
struct BrouillonExemplaire: Equatable, Sendable {
    let plugin: String
    /// L'identifiant de l'exemplaire qu'on retouche ; `nil` : un exemplaire neuf.
    let modifie: String?
    var nom: String
    var saisies: [String: String]
    /// Les refus du dernier essai d'enregistrement (rendus d'un coup, champ par champ).
    var refus: [RefusSaisie] = []

    init(plugin: String, modifie: String? = nil, nom: String = "", saisies: [String: String] = [:]) {
        self.plugin = plugin; self.modifie = modifie; self.nom = nom; self.saisies = saisies
    }

    /// Le brouillon d'un exemplaire existant : ses valeurs, écrites comme la personne les a tapées.
    init(retouche e: ExemplairePlugin) {
        self.init(plugin: e.plugin, modifie: e.id, nom: e.nom,
                  saisies: e.valeurs.mapValues { $0.enTexte })
    }
}

/// Un champ du formulaire, prêt à dessiner.
struct ChampFormulaire: Equatable, Identifiable, Sendable {
    var id: String { cle }
    let cle: String
    let libelle: String
    let type: TypeReglagePlugin
    let requis: Bool
    let choix: [String]
    /// La valeur tapée.
    let valeur: String
    /// Ce qui est montré en grisé quand le champ est vide : le défaut du manifeste, sinon un exemple du type.
    let indication: String
    /// Pourquoi le champ est refusé (après un essai d'enregistrement).
    let refus: String?
    /// Pour une adresse seulement : ce que la saisie autoriserait, ou pourquoi elle ne vaut pas.
    let apercu: ApercuAdresseChamp?
}

struct ApercuAdresseChamp: Equatable, Sendable {
    let phrase: String
    let valide: Bool
}

/// Le champ d'un JETON (V1 §1.2) : un champ MASQUÉ, jamais rempli d'avance, qui dit seulement si le trousseau en détient
/// un et vers quels sites il partira. La valeur tapée vit dans le brouillon le temps du formulaire (`saisies["secret.<nom>"]`)
/// et n'est montrée nulle part.
struct ChampJeton: Equatable, Identifiable, Sendable {
    var id: String { nom }
    let nom: String
    /// La clé de la saisie dans le brouillon (`SecretPlugin.cleDeSaisie`).
    let cle: String
    let libelle: String
    /// Le trousseau détient déjà un jeton pour cet exemplaire.
    let pose: Bool
    /// La personne vient d'en taper un (il remplacera le jeton posé à l'enregistrement).
    let saisi: Bool
    /// La lecture en a besoin : sans lui, l'exemplaire reste « à régler ».
    let requis: Bool
    /// Où il partira, en une phrase : le site est lu AVANT que la personne enregistre.
    let destination: String
    let refus: String?
    /// Le secret est une connexion OAuth (`oauth2`, V2 §2.4f) : rien à coller, la personne se connecte. nil : un jeton à coller.
    var connexion: ConnexionChamp? = nil

    /// La phrase sous le libellé : où en est la connexion, ou la destination du jeton à coller.
    var phrase: String { connexion?.phrase(destination: destination) ?? destination }
    /// En ambre : la dernière connexion a échoué.
    var ambre: Bool { if case .echec = connexion?.etat { true } else { false } }
}

/// Une connexion OAuth vue du formulaire : chez qui l'on se connecte, et où en est la dernière autorisation.
struct ConnexionChamp: Equatable, Sendable {
    /// Le site de connexion (`oauth2.autorisation`), dit comme l'approbation le dit (`PlanApprobationPlugin.site`).
    let chez: String
    let etat: Etat

    enum Etat: Equatable, Sendable {
        /// Exemplaire neuf : ses jetons n'ont pas encore de place au trousseau (`JetonsPlugin.service`). On l'enregistre d'abord.
        case aEnregistrer
        /// « Se connecter ».
        case aFaire
        /// Le navigateur est ouvert ; le Dashboard attend le retour (« Annuler »).
        case attente
        /// La dernière autorisation a échoué : sa phrase, en ambre, et « Se connecter » pour réessayer.
        case echec(String)
        /// Les jetons sont au trousseau (« Déconnecter »).
        case connectee
    }

    func phrase(destination: String) -> String {
        switch etat {
        case .aEnregistrer: L("Ajoute d'abord l'exemplaire : tu te connecteras ensuite chez « \(chez) », dans ton navigateur.")
        case .aFaire: L("Tu te connectes chez « \(chez) », dans ton navigateur. Le jeton \(Self.minuscule(destination))")
        case .attente: L("Termine la connexion dans ton navigateur, chez « \(chez) ».")
        case .echec(let p): p
        case .connectee: L("Connecté chez « \(chez) ». Le jeton \(Self.minuscule(destination))")
        }
    }

    /// « Ne part que vers… » devient « ne part que vers… » après « Le jeton ».
    private static func minuscule(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }
}

enum PlanFormulaireExemplaire {

    /// Les champs de jetons du formulaire. `poses` : les noms que le trousseau détient pour l'exemplaire retouché.
    /// `connexions` : où en est l'autorisation de chaque connexion OAuth de cet exemplaire (`ConnexionsExemplaires.etats(de:)`).
    static func champsJetons(manifeste: ManifestePlugin, brouillon: BrouillonExemplaire, poses: Set<String>,
                             connexions: [String: EtatAutorisationApp] = [:]) -> [ChampJeton] {
        let requis = Set(manifeste.secretsDeLecture.map(\.nom))
        return manifeste.secrets.map { s in
            let cle = SecretPlugin.cleDeSaisie(s.nom)
            let pose = poses.contains(s.nom)
            return ChampJeton(
                nom: s.nom, cle: cle, libelle: s.libelle, pose: pose,
                saisi: s.oauth2 == nil && !(brouillon.saisies[cle] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                requis: requis.contains(s.nom), destination: destination(de: s, manifeste: manifeste, brouillon: brouillon),
                refus: brouillon.refus.first { $0.cle == cle }?.phrase,
                connexion: s.oauth2.map { o in
                    ConnexionChamp(chez: PlanApprobationPlugin.site(o.autorisation),
                                   etat: etatConnexion(neuf: brouillon.modifie == nil, pose: pose, autorisation: connexions[s.nom]))
                })
        }
    }

    /// L'ordre où l'état prime : un exemplaire neuf n'a rien à connecter ; une autorisation en cours se dit avant les
    /// jetons posés (« Se connecter » n'est proposé qu'à une connexion non faite, mais une seconde fenêtre peut l'avoir
    /// faite entre-temps) ; puis les jetons ; puis le dernier échec.
    static func etatConnexion(neuf: Bool, pose: Bool, autorisation: EtatAutorisationApp?) -> ConnexionChamp.Etat {
        if neuf { return .aEnregistrer }
        if autorisation == .attente { return .attente }
        if pose { return .connectee }
        if case .echec(let e) = autorisation { return .echec(e.phrase) }
        return .aFaire
    }

    /// Où part ce jeton : la liste du manifeste, ou le site que la personne choisit (lu sur le champ d'adresse du brouillon).
    static func destination(de s: SecretPlugin, manifeste: ManifestePlugin, brouillon: BrouillonExemplaire) -> String {
        switch s.hotes {
        case .liste(let sites):
            return L("Ne part que vers « \(sites.joined(separator: " », « ")) » et nulle part ailleurs.")
        case .adresse(let cle):
            let libelle = manifeste.reglages.first { $0.cle == cle }?.libelle ?? cle
            if case .success(let a) = AdresseReglage.normaliser(brouillon.saisies[cle] ?? "") {
                return L("Ne part que vers « \(a.ecriture) » (l'adresse de « \(libelle) ») et nulle part ailleurs.")
            }
            return L("Ne partira que vers l'adresse que tu écris dans « \(libelle) », et nulle part ailleurs.")
        }
    }

    static func champs(manifeste: ManifestePlugin, brouillon: BrouillonExemplaire) -> [ChampFormulaire] {
        manifeste.reglages.map { r in
            let valeur = brouillon.saisies[r.cle] ?? ""
            return ChampFormulaire(
                cle: r.cle, libelle: TextePlugin.assainir(r.libelle, max: ReglagePlugin.borneTexte), type: r.type,
                requis: r.requis, choix: r.choix.map { TextePlugin.assainir($0, max: ReglagePlugin.borneChoix) },
                valeur: valeur, indication: indication(r),
                refus: brouillon.refus.first { $0.cle == r.cle }?.phrase,
                apercu: r.type == .adresse ? apercu(valeur: valeur) : nil)
        }
    }

    /// La phrase sous le champ nom (le refus qui ne vise aucun réglage : le nom vide, la liste pleine).
    static func refusGeneral(_ brouillon: BrouillonExemplaire) -> [String] {
        brouillon.refus.filter { $0.cle == nil }.map(\.phrase)
    }

    private static func indication(_ r: ReglagePlugin) -> String {
        if let defaut = r.defaut { return TextePlugin.assainir(defaut.enTexte, max: ReglagePlugin.borneTexte) }
        switch r.type {
        case .adresse: return "nas.local:8123"
        case .nombre: return "0"
        case .texte, .choix, .booleen: return ""
        }
    }

    /// L'aperçu d'une adresse tapée : vide tant que rien n'est tapé, sinon ce qu'elle autoriserait ou pourquoi non.
    static func apercu(valeur: String) -> ApercuAdresseChamp? {
        let t = valeur.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        switch AdresseReglage.normaliser(t) {
        case .success(let a):
            return ApercuAdresseChamp(phrase: L("Ce plugin pourra joindre « \(a.ecriture) » pour cet exemplaire, et rien d'autre."), valide: true)
        case .failure(let e):
            return ApercuAdresseChamp(phrase: e.phrase.prefix(1).uppercased() + e.phrase.dropFirst(), valide: false)
        }
    }

    /// Les sites que le plugin pourra joindre pour ce brouillon : ceux de ses réglages d'adresse déjà valables.
    static func sitesJoignables(manifeste: ManifestePlugin, brouillon: BrouillonExemplaire) -> [String] {
        manifeste.reglages.filter { $0.type == .adresse }.compactMap { r in
            guard case .success(let a) = AdresseReglage.normaliser(brouillon.saisies[r.cle] ?? "") else { return nil }
            return a.ecriture
        }
    }

    /// Peut-on tenter l'enregistrement ? Le nom est donné ; les refus précis sont dits APRÈS l'essai, champ par champ.
    static func peutEnregistrer(_ brouillon: BrouillonExemplaire) -> Bool {
        !brouillon.nom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Les formulaires ouverts (état d'écran, observable : un test le pilote)

/// Quel plugin a son formulaire ouvert, et ce qui y est tapé. Un objet à part (et non un `@State` de la vue) pour que le
/// test de la porte de mouvement ouvre et ferme le formulaire sans toucher la vue.
@MainActor
@Observable
final class FormulairesExemplaire {
    private(set) var brouillons: [String: BrouillonExemplaire] = [:]

    func brouillon(_ plugin: String) -> BrouillonExemplaire? { brouillons[plugin] }
    func estOuvert(_ plugin: String) -> Bool { brouillons[plugin] != nil }

    func ouvrir(plugin: String) { brouillons[plugin] = BrouillonExemplaire(plugin: plugin) }
    func ouvrir(retouche e: ExemplairePlugin) { brouillons[e.plugin] = BrouillonExemplaire(retouche: e) }
    func fermer(plugin: String) { brouillons[plugin] = nil }

    func nommer(_ plugin: String, _ nom: String) { brouillons[plugin]?.nom = nom }
    func saisir(_ plugin: String, cle: String, _ valeur: String) { brouillons[plugin]?.saisies[cle] = valeur }
    func refuser(_ plugin: String, _ refus: [RefusSaisie]) { brouillons[plugin]?.refus = refus }
}
