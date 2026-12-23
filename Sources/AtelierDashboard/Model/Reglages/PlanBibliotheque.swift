import Foundation
import MonitorEngine

// MARK: - Réglages > Connexions : la bibliothèque de connecteurs (décision du 30/11 ; pur, testé)
//
// Remplace `PlanConnexions`, qui listait les comptes écrits dans le code de la page (« Square : Posé », sans aucun geste).
// La page est maintenant une bibliothèque, comme les connecteurs des applications d'IA : « Connectés » (dont ceux à
// reconnecter) puis « Disponibles », et une fiche par connecteur avec ses gestes Connecter, Reconnecter, Retirer.
//
// Trois états, rien d'inventé :
//   - connecté : un secret du compte est posé (trousseau, environnement ou source de secrets de développement), ou l'application
//     s'est connectée elle-même (OAuth) ;
//   - à reconnecter : il est posé, mais la dernière autorisation menée par l'application a dit que le compte ne répond
//     plus (`EchecOAuth.aReconnecter`). Le plan ne lit aucune date d'expiration : il n'en invente pas ;
//   - disponible : rien de posé, ou RETIRÉ par la personne (`ConnecteursRetires`) : ses secrets ne sont plus servis,
//     même si une autre couche les détient encore.
//
// Qui s'en sert vient des DÉCLARATIONS : `DeclarationsUnites.besoins` pour les unités livrées (avec les noms du registre,
// une unité absente ou non ajoutée ne compte pas), le champ `connecteurs` du manifeste pour un plugin du dossier approuvé.
// Ce fichier ne nomme aucune unité (`GardePorteeReglagesTests`).
//
// Les jetons PROPRES à un plugin du dossier (`secrets` de son manifeste, rangés par exemplaire) ne sont pas des
// connecteurs : ils restent listés à part, avec « Ouvrir le plugin », comme avant.

public struct PlanBibliotheque: Equatable, Sendable {

    enum Etat: Equatable, Sendable {
        case connecte, aReconnecter, disponible

        var libelle: String {
            switch self {
            case .connecte: L("Connecté")
            case .aReconnecter: L("À reconnecter")
            case .disponible: L("Disponible")
            }
        }
        var branche: Bool { self != .disponible }
    }

    /// Comment « Connecter » s'y prend pour CE connecteur, maintenant.
    enum Mode: Equatable, Sendable {
        /// Coller les champs du connecteur, dans la fiche.
        case formulaire
        /// L'application mène l'autorisation dans le navigateur (`ModeleConnexionsApp`) : l'identifiant de sa connexion.
        case navigateur(String)
    }

    enum Geste: Equatable, Sendable {
        case connecter
        case reconnecter
        case retirer
        /// Le navigateur est ouvert et l'application attend le retour.
        case annulerConnexion
        /// Le chemin qu'une unité offre en plus (« Ré-autoriser par Echo ») : le nom que le registre lui donne.
        case reautoriserPar(String)
    }

    /// Un plugin qui s'en sert : son nom, ce qu'il en fait, et la fiche de Réglages › Plugins qui le montre.
    struct Usager: Identifiable, Equatable, Sendable {
        let id: String
        let nom: String
        let usage: String
    }

    struct Ligne: Identifiable, Equatable, Sendable {
        let id: IdConnecteur
        let nom: String
        /// « Sert Caisse et Rendez-vous Square ».
        let sous: String
        let etat: Etat
        let lettre: String
        let couleur: UInt32
    }

    struct Fiche: Identifiable, Equatable, Sendable {
        let id: IdConnecteur
        let nom: String
        /// « connect.squareup.com · livré avec le Dashboard ».
        let origine: String
        let etat: Etat
        /// Retiré par la personne : la fiche le dit, et les plugins qui s'en servaient attendent une nouvelle connexion.
        let retire: Bool
        let par: String
        /// Où est le secret (« dans le trousseau du Mac »), jamais le secret.
        let secret: String
        let permet: String
        let usagers: [Usager]
        let mode: Mode
        let champs: [ChampConnecteur]
        /// Les gestes, dans l'ordre de la fiche ; le premier est le principal (plein) quand il le faut.
        let gestes: [Geste]
        /// La phrase ambre : la dernière autorisation a échoué, ou le compte est à reconnecter.
        let probleme: String?
        /// Le navigateur est ouvert : « Termine la connexion dans le navigateur… ».
        let attente: Bool
        /// Une précision sous les champs (où se règle le reste, quel appareil).
        let note: String?
        /// L'adresse de retour à inscrire chez le service (OAuth par l'application), sur sa propre ligne.
        let adresseRetour: String?

        var principal: Geste? {
            switch etat {
            case .disponible: .connecter
            case .aReconnecter: .reconnecter
            case .connecte: nil
            }
        }
    }

    /// Un jeton propre à un plugin du dossier (pas un connecteur) : « Ouvrir le plugin ».
    struct Jeton: Identifiable, Equatable, Sendable {
        let id: String
        let nom: String
        let sous: String
        /// « Pas de jeton posé : utilisée par X » ; `nil` quand le trousseau le détient.
        let probleme: String?
        let pluginId: String
        var pose: Bool { probleme == nil }
    }

    let connectes: [Ligne]
    let disponibles: [Ligne]
    let fiches: [IdConnecteur: Fiche]
    let jetons: [Jeton]

    var lignes: [Ligne] { connectes + disponibles }
    func fiche(_ id: IdConnecteur?) -> Fiche? { id.flatMap { fiches[$0] } }
    func etat(_ id: IdConnecteur) -> Etat? { fiches[id]?.etat }

    static let phraseAttente = L("Termine la connexion dans le navigateur. Adresse de retour à inscrire chez le service : \(OAuth.adresseRetourAInscrire).")
    static let phraseAucunUsager = L("Aucun plugin ne s'en sert pour l'instant.")
    /// Dite par « Ré-autoriser par … » quand l'adresse d'autorisation ne se construit pas (audit du 30/11 : le bouton ne
    /// faisait rien et ne disait rien).
    static let phraseSansIdentifiantApp =
        L("L'autorisation ne peut pas commencer : l'identifiant de l'application (client id) manque. Colle-le dans « Connecter ».")

    // MARK: Calcul

    /// - Parameters:
    ///   - registre: les connecteurs livrés.
    ///   - natifs: le registre des unités ; donne leurs noms et dit lesquelles existent.
    ///   - besoins, reautorisation: ce que les unités déclarent (`DeclarationsUnites`).
    ///   - plugins: les entrées groupées par plugin (`ModelePlugins.groupes`).
    ///   - ajoutees: `SettingsStore.unitesAjoutees` ; `nil` = tout est ajouté.
    ///   - poses: ce que la lecture des secrets dit d'une clé, garde des retirés comprise (`SettingsStore.isSet`).
    ///   - retires: `ConnecteursRetires.ids`.
    ///   - parApp, etatsApp: les connexions menées par l'application (`ModeleConnexionsApp`).
    ///   - dansLeTrousseau: l'élément existe-t-il au trousseau (une requête d'attributs, jamais la valeur) ; les captures
    ///     répondent pour lui.
    ///   - sources: les noms des sources de secrets du produit (`SecretStore.nomsDesSources`), pour dire d'où vient un
    ///     secret posé hors du trousseau.
    static func calculer(registre: [Connecteur] = RegistreConnecteurs.livres, natifs: [UniteNative],
                         besoins: [String: [BesoinConnecteur]] = DeclarationsUnites.besoins,
                         reautorisation: [IdConnecteur: String] = DeclarationsUnites.reautorisation,
                         plugins: [[EntreePlugin]], ajoutees: Set<String>?, poses: (SecretKey) -> Bool,
                         retires: Set<IdConnecteur>, parApp: Set<String> = [],
                         etatsApp: [String: EtatAutorisationApp] = [:],
                         dansLeTrousseau: (SecretKey) -> Bool = { _ in true },
                         sources: [String] = SecretStore.nomsDesSources) -> PlanBibliotheque {
        let presents = natifs.filter { PlanPlugins.estAjoutee($0, ajoutees) }
        var fiches: [IdConnecteur: Fiche] = [:]
        var lignes: [Ligne] = []

        for c in registre {
            // Les unités livrées qui le déclarent, dans l'ordre du registre des unités (le même à chaque ouverture).
            var usagers: [Usager] = presents.compactMap { u in
                guard let b = besoins[u.id]?.first(where: { $0.connecteur == c.id }) else { return nil }
                return Usager(id: "natif:\(u.id)", nom: TextePlugin.assainir(Traduction.mot(u.nom), max: 64), usage: b.usage)
            }
            usagers += usagersDuDossier(c.id, plugins)

            // Le chemin d'une autre unité n'existe que si elle est là ; sans elle, le jeton qu'on collait pour elle ne sert
            // à personne et ne rend pas le compte « connecté ».
            let par = reautorisation[c.id].flatMap { id in presents.first { $0.id == id } }
            let jetonUtile = reautorisation[c.id] == nil || par != nil
            let retire = retires.contains(c.id)
            let parLApp = c.autorisationApp.map { parApp.contains($0) } ?? false
            let pose = !retire && (parLApp || (jetonUtile && c.secrets.contains(where: poses)))
            let etatApp = c.autorisationApp.flatMap { etatsApp[$0] } ?? .repos
            let echec: EchecOAuth? = if case .echec(let e) = etatApp { e } else { nil }
            let etat: Etat = !pose ? .disponible : (echec?.aReconnecter == true ? .aReconnecter : .connecte)

            // « Connecter » mène l'autorisation dans le navigateur quand l'application le peut (son identifiant est
            // posé) ; sinon on colle ce qu'il faut.
            let mode: Mode
            var champs = c.champs
            if let app = c.autorisationApp, let cleId = c.identifiants.first, poses(cleId) {
                mode = .navigateur(app)
            } else {
                mode = .formulaire
            }
            // Le jeton qu'on colle pour le chemin d'une autre unité n'a de sens que si elle est là.
            if !jetonUtile { champs.removeAll { c.secrets.contains($0.cle) } }

            var gestes: [Geste] = []
            let attente = etatApp == .attente
            if attente {
                gestes = [.annulerConnexion]
            } else {
                switch etat {
                case .disponible: gestes = [.connecter]
                case .connecte, .aReconnecter: gestes = [.reconnecter, .retirer]
                }
            }
            if let par, !attente { gestes.insert(.reautoriserPar(TextePlugin.assainir(par.nom, max: 40)), at: 1 <= gestes.count ? 1 : 0) }

            let secret: String
            if retire { secret = L("effacé du trousseau") }
            else if !pose { secret = L("aucun") }
            else if parLApp || c.secrets.contains(where: dansLeTrousseau) { secret = L("dans le trousseau du Mac") }
            else { secret = phraseHorsTrousseau(sources) }

            let probleme: String? = echec.map { e in
                // L'avis est titré « À reconnecter » : la phrase de l'échec suffit, sans le redire.
                e.aReconnecter ? e.phrase : L("La dernière connexion a échoué : \(e.phrase)")
            }
            let fiche = Fiche(
                id: c.id, nom: c.nom, origine: L("\(c.hote) · livré avec l'app"), etat: etat, retire: retire, par: c.par,
                secret: secret, permet: c.permet, usagers: usagers, mode: mode, champs: champs, gestes: gestes,
                probleme: probleme, attente: attente, note: note(c),
                adresseRetour: c.autorisationApp == nil ? nil : OAuth.adresseRetourAInscrire)
            fiches[c.id] = fiche
            let sous = usagers.isEmpty ? phraseAucunUsager : L("Sert ") + enumeration(usagers.map(\.nom))
            lignes.append(Ligne(id: c.id, nom: c.nom, sous: sous, etat: etat, lettre: c.lettre, couleur: c.couleur))
        }

        return PlanBibliotheque(connectes: lignes.filter { $0.etat.branche }, disponibles: lignes.filter { !$0.etat.branche },
                                fiches: fiches, jetons: jetonsDesPlugins(plugins))
    }

    /// D'où vient un secret posé hors du trousseau : les sources que le produit inscrit (« hors du trousseau (variable
    /// d'environnement ou gestionnaire de secrets) » dans le produit privé). Aucune source : « hors du trousseau », sans inventer d'où.
    static func phraseHorsTrousseau(_ sources: [String]) -> String {
        guard !sources.isEmpty else { return L("hors du trousseau") }
        let noms = sources.joined(separator: L(" ou "))
        return L("hors du trousseau (\(noms))")
    }

    /// Les plugins du dossier APPROUVÉS (ou désactivés) dont le manifeste cite ce connecteur. Un plugin jamais approuvé ne
    /// reçoit rien : il ne compte pas parmi ceux qui s'en servent.
    private static func usagersDuDossier(_ id: IdConnecteur, _ plugins: [[EntreePlugin]]) -> [Usager] {
        plugins.compactMap { groupe in
            guard let e = groupe.first, let m = e.manifeste, m.connecteurs.contains(id.rawValue) else { return nil }
            switch e.approbation {
            case .approuve, .desactive: break
            case .nonApprouve, .refuse, .suspendu: return nil
            }
            return Usager(id: "plugin:\(e.pluginId)", nom: TextePlugin.assainir(PlanApprobationPlugin.calculer(e).nom, max: 64),
                          usage: L("déclaré dans son manifeste"))
        }
    }

    /// Les jetons propres aux plugins du dossier : une ligne par jeton et par exemplaire (reprise de l'ancienne page).
    private static func jetonsDesPlugins(_ plugins: [[EntreePlugin]]) -> [Jeton] {
        var sortie: [Jeton] = []
        for groupe in plugins {
            for entree in groupe {
                guard let m = entree.manifeste, !m.secrets.isEmpty else { continue }
                switch entree.approbation {
                case .approuve, .desactive: break
                case .nonApprouve, .refuse, .suspendu: continue
                }
                let plugin = TextePlugin.assainir(PlanApprobationPlugin.calculer(entree).nom, max: 64)
                let x = entree.exemplaire
                let exemplaire = (x.id == ExemplairePlugin.principal && x.nom.isEmpty) ? ""
                    : " (« \(TextePlugin.assainir(x.nomAffiche, max: 40)) »)"
                for s in m.secrets {
                    let pose = entree.jetonsPoses.contains(s.nom)
                    let sites: String = switch s.hotes {
                    case .liste(let l): l.map { TextePlugin.assainir($0, max: 80) }.joined(separator: ", ")
                    case .adresse: "l'adresse que tu choisis"
                    }
                    let qui = L("utilisée par \(plugin)\(exemplaire)")
                    // Une connexion OAuth d'exemplaire se fait dans son formulaire : la ligne dit chez qui.
                    let chez = s.oauth2.map { " · connexion chez \(PlanApprobationPlugin.site($0.autorisation))" } ?? ""
                    let manque = s.oauth2 == nil ? L("Pas de jeton posé") : L("Pas connecté")
                    sortie.append(Jeton(id: "jeton:\(entree.id):\(s.nom)", nom: TextePlugin.assainir(s.libelle, max: 80),
                                        sous: "\(sites) · \(qui)\(chez)",
                                        probleme: pose ? nil : "\(manque) : \(qui)", pluginId: entree.pluginId))
                }
            }
        }
        return sortie
    }

    /// La précision lue sous les champs de « Connecter » (reprise de l'ancienne page).
    private static func note(_ c: Connecteur) -> String? {
        switch c.id {
        case .spotify: L("Le device contrôlé est ce Mac (Spotify doit y jouer). L'identifiant (client id) est celui de ton application, sur developer.spotify.com › Dashboard.")
        case .telegram: L("Le jeton du bot ne vit qu'ici, dans le trousseau (jamais dans les préférences). L'identifiant de la conversation et les événements à notifier se règlent dans Notifications.")
        case .square: L("Un jeton d'accès en lecture suffit (ventes et rendez-vous). L'identifiant de la boutique est sur developer.squareup.com › Locations.")
        default: nil
        }
    }

    /// Le connecteur RETIRÉ qui coupe une unité livrée, s'il y en a un : sa tuile dit « Connexion à Square retirée » au lieu
    /// d'une panne (jamais d'alerte : rien n'est en panne, la personne a retiré le compte).
    public static func connecteurRetire(pourUnite id: String, besoins: [String: [BesoinConnecteur]] = DeclarationsUnites.besoins,
                                 retires: Set<IdConnecteur>, registre: [Connecteur] = RegistreConnecteurs.livres) -> Connecteur? {
        guard !retires.isEmpty else { return nil }
        for b in besoins[id] ?? [] where retires.contains(b.connecteur) {
            if let c = registre.first(where: { $0.id == b.connecteur }) { return c }
        }
        return nil
    }

    static func phraseRetire(_ c: Connecteur) -> String { L("Connexion à \(c.nom) retirée") }

    /// « A », « A et B », « A, B et C ».
    static func enumeration(_ noms: [String]) -> String {
        switch noms.count {
        case 0: ""
        case 1: noms[0]
        default: noms.dropLast().joined(separator: ", ") + L(" et ") + noms[noms.count - 1]
        }
    }
}
