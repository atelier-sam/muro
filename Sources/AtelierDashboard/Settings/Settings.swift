import Foundation
import MonitorEngine
import UserNotifications

enum ThemeMode: String, CaseIterable, Sendable, Identifiable {
    case auto, clair, sombre
    var id: String { rawValue }
    var label: String { switch self { case .auto: L("Auto (heure)"); case .clair: L("Clair"); case .sombre: L("Sombre") } }
}

// L'ouverture à la connexion vit dans `ModeleDemarrage` (elle dit ce que macOS a retenu), l'accord des notifications dans
// `ModeleNotificationsMac` (il dit ce que macOS permet) : audit des réglages du 30/11.

// Notifications (incident service down).
enum Notifier {
    static func incident(_ name: String) {
        let c = UNMutableNotificationContent()
        c.title = L("Service hors-ligne")
        c.body = L("\(name) ne répond plus.")
        c.sound = .default
        let req = UNNotificationRequest(identifier: "incident-\(name)", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    /// La dernière alerte d'un essai terminé.
    static func pause(_ phrase: String) {
        let c = UNMutableNotificationContent()
        c.title = IdentiteProduit.courante.nomAffiche
        c.body = phrase
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alertes-en-pause", content: c, trigger: nil))
    }
}

@MainActor
@Observable
public final class SettingsStore {
    /// Injecté par les tests (une suite jetable : un essai n'écrit jamais dans les préférences de l'app).
    private let ud: UserDefaults

    var themeMode: ThemeMode { didSet { ud.set(themeMode.rawValue, forKey: "themeMode") } }
    /// Le thème choisi : le nom d'un fichier du dossier des thèmes, sans « .theme.json » ; VIDE = l'Atelier embarqué
    /// (jamais un fichier : il marche même si le dossier est vide, illisible ou absent).
    var themeId: String { didSet { ud.set(themeId, forKey: "themeId"); appliquerTheme() } }
    /// Le dossier des thèmes tel qu'il a été lu la dernière fois (vide tant que personne n'a choisi ni ouvert Apparence).
    private(set) var themes: DossierThemes.Liste = .vide
    /// Pourquoi le thème choisi n'est PAS celui que le mur peint (fichier disparu, refusé) ; nil quand tout va bien.
    private(set) var refusThemeChoisi: String?
    /// Compte les mises en service d'un thème : lu par `theme(hour:)`, il fait redessiner les vues quand le thème
    /// change, y compris quand le fichier choisi a été retouché et relu sans que son nom change.
    private(set) var versionTheme = 0
    /// D'où se lisent les thèmes ; injecté par les tests (jamais le dossier de la personne).
    let dossierThemes: URL
    /// Le réglage Musique du mur (M3) : Automatique (défaut, ce qui joue gagne), ou une source forcée. Relu avec la
    /// migration de l'ancien choix exclusif (`ChoixSourceMusique.relire`) ; écrit sous la clé de M3 seulement.
    var choixMusique: ChoixSourceMusique { didSet { ud.set(choixMusique.valeurStockee, forKey: ChoixSourceMusique.cle) } }
    /// Chercher les paroles de chaque morceau chez LRCLIB et AMLL (GitHub) : le titre et l'artiste partent d'ici. Coupé, rien ne part.
    var chercherLesParoles: Bool {
        didSet { ud.set(chercherLesParoles, forKey: Self.cleParoles); parolesAChoisir = false }
    }
    static let cleParoles = "chercherLesParoles"
    /// Sans réponse de la personne : éteintes dans un produit qui les propose sur choix, cherchées ailleurs.
    static func parolesPermises(_ ud: UserDefaults = .standard, surChoix: Bool = ProduitDashboard.parolesSurChoix) -> Bool {
        ud.object(forKey: cleParoles) as? Bool ?? !surChoix
    }
    /// La question « Afficher les paroles ? » reste à poser. Toute réponse, ici ou dans les Réglages, la ferme pour de bon.
    private(set) var parolesAChoisir: Bool
    func repondreAuxParoles(_ oui: Bool) {
        chercherLesParoles = oui
        if oui { showLyrics = true }
    }
    /// Le gabarit de musique choisi (V1.7 étape 4) : le nom d'un fichier du dossier des gabarits, sans « .gabarit.json » ;
    /// VIDE = le gabarit du Dashboard (jamais un fichier : il marche même si le dossier est vide, illisible ou absent).
    var gabaritMusique: String { didSet { ud.set(gabaritMusique, forKey: "gabaritMusique"); resoudreGabarit() } }
    /// Le dossier des gabarits tel qu'il a été lu la dernière fois (vide tant que personne n'a choisi ni ouvert Musique).
    private(set) var gabarits: DossierGabarits.Liste = .vide
    /// Ce que chaque surface de musique dessine, et la phrase quand le gabarit choisi n'a pas pu servir. Lu par la racine,
    /// qui le pose en environnement : le mur se redessine quand il change.
    private(set) var resolutionGabarit: ResolutionGabaritMusique = .dashboard
    /// D'où se lisent les gabarits ; injecté par les tests (jamais le dossier de la personne).
    let dossierGabarits: URL
    var notifyIncidents: Bool { didSet { ud.set(notifyIncidents, forKey: "notifyIncidents") } }
    var keepDisplayAwake: Bool { didSet { ud.set(keepDisplayAwake, forKey: "keepDisplayAwake") } }
    /// Intensité du dynamisme du fond Ambient (glow réactif au son). 0 = statique
    /// (aucune capture audio), 1 = pulsation maximale sur les basses.
    var glowDynamism: Double { didSet { ud.set(glowDynamism, forKey: "glowDynamism") } }
    /// Afficher les paroles synchronisées en mode Ambient (basculable aussi via le bouton).
    var showLyrics: Bool { didSet { ud.set(showLyrics, forKey: "showLyrics") } }
    /// Décalage manuel des paroles (s) — corrige une source mal calée (LRCLIB).
    var lyricsOffset: Double { didSet { ud.set(lyricsOffset, forKey: "lyricsOffset") } }
    /// Objectif de CA mensuel (€) — jauge « point mort » du widget Caisse.
    public var monthlyGoal: Double { didSet { ud.set(monthlyGoal, forKey: "monthlyGoal") } }
    /// Profil Chrome pour les liens atelier (reçus Square) — pro, pas perso.
    public var atelierChromeProfile: String { didSet { ud.set(atelierChromeProfile, forKey: "atelierChromeProfile") } }
    /// Le lieu de la météo (Réglages › Plugins › Météo › Lieu, P3). nil = aucun : la météo le dit, jamais une ville devinée.
    /// « Aucun » s'écrit aussi (une donnée vide) : sans quoi le lancement suivant rejouerait la migration du lieu de départ.
    public var lieuMeteo: LieuMeteo? {
        didSet { ud.set(lieuMeteo?.donnee() ?? Data(), forKey: LieuMeteo.cle) }
    }
    /// Les unités facultatives (Maison…) que la personne a AJOUTÉES (PLAN §1.10, D-R10). `nil` = jamais choisi = tout ce qui est
    /// livré compte comme ajouté. Le mur le lit : une unité retirée n'y est plus (`UnitesDuMur`, `RootView`), sa pose gardée.
    private(set) var unitesAjoutees: Set<String>? {
        didSet {
            if let u = unitesAjoutees { ud.set(u.sorted(), forKey: UnitesAjoutees.cle) } else { ud.removeObject(forKey: UnitesAjoutees.cle) }
        }
    }

    func ajouterUnite(_ id: String) { unitesAjoutees = UnitesAjoutees.ajouter(id, a: unitesAjoutees) }
    func retirerUnite(_ id: String, facultatives: [String]) {
        unitesAjoutees = UnitesAjoutees.retirer(id, de: unitesAjoutees, facultatives: facultatives)
    }

    init(dossierThemes: URL = DossierThemes.dossierParDefaut(),
         dossierGabarits: URL = DossierGabarits.dossierParDefaut(),
         defaults: UserDefaults = .standard, parolesSurChoix: Bool = ProduitDashboard.parolesSurChoix) {
        self.dossierThemes = dossierThemes
        self.dossierGabarits = dossierGabarits
        ud = defaults
        gabaritMusique = ud.string(forKey: "gabaritMusique") ?? ""
        chercherLesParoles = Self.parolesPermises(defaults, surChoix: parolesSurChoix)
        parolesAChoisir = parolesSurChoix && ud.object(forKey: Self.cleParoles) == nil
        themeMode = ThemeMode(rawValue: ud.string(forKey: "themeMode") ?? "") ?? .auto
        themeId = ud.string(forKey: "themeId") ?? ""
        choixMusique = ChoixSourceMusique.relire(nouvelle: ud.string(forKey: ChoixSourceMusique.cle),
                                                 ancienne: ud.string(forKey: ChoixSourceMusique.ancienneCle))
        notifyIncidents = ud.object(forKey: "notifyIncidents") as? Bool ?? true
        keepDisplayAwake = ud.object(forKey: "keepDisplayAwake") as? Bool ?? false
        glowDynamism = ud.object(forKey: "glowDynamism") as? Double ?? 0.6
        showLyrics = ud.object(forKey: "showLyrics") as? Bool ?? false
        lyricsOffset = ud.object(forKey: "lyricsOffset") as? Double ?? 0
        monthlyGoal = ud.object(forKey: "monthlyGoal") as? Double ?? 2000
        // Le profil par défaut est celui que l'unité qui s'en sert DÉCLARE (P1d) : le cœur n'en connaît aucun.
        atelierChromeProfile = ud.string(forKey: "atelierChromeProfile") ?? DeclarationsUnites.defaut("atelierChromeProfile") ?? ""
        unitesAjoutees = UnitesAjoutees.lire(ud.object(forKey: UnitesAjoutees.cle))
        // Le lieu de la météo : celui que la personne a choisi, sinon (jamais rien d'écrit) le lieu de départ du PRODUIT, écrit
        // une fois (`MigrationLieuMeteo`). Le cœur n'en connaît aucun : une build publique part sans lieu.
        let migration = MigrationLieuMeteo.jouer(cleEcrite: ud.object(forKey: LieuMeteo.cle) != nil,
                                                 donnee: ud.data(forKey: LieuMeteo.cle),
                                                 depart: ProduitDashboard.lieuDeDepartDuProduit)
        lieuMeteo = migration.lieu
        if let ecrire = migration.aEcrire?.donnee() { ud.set(ecrire, forKey: LieuMeteo.cle) }
        appliquerTheme()
        resoudreGabarit()
    }

    // MARK: Gabarit de musique

    /// Relit le dossier des gabarits (le geste « Relire le dossier » de Musique) et remet en service le gabarit choisi, au
    /// cas où son fichier ait changé.
    func rechargerGabarits() {
        gabarits = DossierGabarits.lister(dossierGabarits)
        resoudreGabarit(relire: false)
    }

    /// Décide ce que chaque surface dessine. Le choix de la personne n'est JAMAIS effacé par un refus : un fichier réparé
    /// reprend sa place au prochain « Relire ». Rien n'est lu sur le disque tant qu'aucun gabarit n'est choisi.
    private func resoudreGabarit(relire: Bool = true) {
        guard !gabaritMusique.isEmpty else { resolutionGabarit = .dashboard; return }
        if relire { gabarits = DossierGabarits.lister(dossierGabarits) }
        resolutionGabarit = ChoixGabaritMusique.resoudre(
            selection: gabaritMusique, liste: gabarits, tailles: PlanGabaritMusique.tailleReference)
    }

    // MARK: Thème en jetons

    /// Relit le dossier des thèmes (le geste « Relire le dossier » d'Apparence) et remet en service le thème choisi, au
    /// cas où son fichier ait changé.
    func rechargerThemes() {
        themes = DossierThemes.lister(dossierThemes)
        appliquerTheme(relire: false)
    }

    /// Met en service le thème choisi ; sinon l'Atelier, et `refusThemeChoisi` dit pourquoi. Le choix de la personne n'est
    /// JAMAIS effacé par un refus : un fichier réparé reprend sa place au prochain « Relire ».
    private func appliquerTheme(relire: Bool = true) {
        refusThemeChoisi = nil
        defer { versionTheme += 1 }
        guard !themeId.isEmpty else { ThemeActif.reinitialiser(); return }
        if relire { themes = DossierThemes.lister(dossierThemes) }
        switch themes.entree(themeId)?.issue {
        case .theme(let t)?:
            ThemeActif.activer(t)
        case .refuse(let phrase)?:
            refusThemeChoisi = L("Le thème « \(themeId) » ne peut pas servir : \(phrase) L'Atelier est utilisé en attendant.")
            ThemeActif.reinitialiser()
        case nil:
            refusThemeChoisi = L("Le fichier du thème « \(themeId) » n'est plus dans le dossier des thèmes. L'Atelier est utilisé en attendant.")
            ThemeActif.reinitialiser()
        }
    }

    // Secrets (Keychain via SecretStore)
    /// Dernier état « renseigné » lu par `rafraichirPose`, pour quand le cache n'est plus frais.
    private(set) var poses: [SecretKey: Bool] = [:]

    /// Pour une vue : ne bloque JAMAIS (cache frais, sinon dernier état lu, sinon « non »). Le body
    /// d'une vue appelait `SecretStore.isSet`, qui relançait le gestionnaire de secrets sur le fil principal à
    /// l'expiration du cache (revue du 06/11). La vue appelle `rafraichirPose` en `.task`.
    func isSet(_ k: SecretKey) -> Bool { SecretStore.estPose(k) ?? poses[k] ?? false }

    func rafraichirPose(_ k: SecretKey) async {
        let pose = (await SecretStore.valeur(k))?.isEmpty == false
        if poses[k] != pose { poses[k] = pose }
    }

    func save(_ k: SecretKey, _ value: String) {
        SecretStore.set(k, value.trimmingCharacters(in: .whitespacesAndNewlines))
        Task { await rafraichirPose(k) }
    }

    /// Thème effectif selon le mode + l'heure.
    func theme(hour: Int) -> Theme {
        // Lire `versionTheme` inscrit la dépendance : la vue qui peint avec la palette se redessine quand le thème change.
        _ = versionTheme
        return switch themeMode {
        case .auto: Theme.current(hour: hour)
        case .clair: .day
        case .sombre: .night
        }
    }
}
