import Foundation
import MonitorEngine

// MARK: - Réglages > Plugins : une liste, une fiche (PLAN §1.10, D-R5 à D-R9 ; pur, testé)
//
// Il n'y a plus de page Versions : la version d'une unité est DANS sa fiche. Une seule liste, trois groupes, dans cet ordre :
//
//   - « À régler » : ce qui attend une décision de la personne (un plugin jamais approuvé, suspendu parce qu'il a changé, plus
//     ancien que ce qu'elle avait approuvé, ou dont le manifeste est refusé). Le badge ambre du rail compte ces lignes.
//   - « Ajoutés par toi » : les plugins de son dossier qui tournent ou qu'elle a coupés ou refusés, et les unités de
//     l'installation privée (la caisse Square, le serveur, les agents… : jamais livrées avec le Dashboard).
//   - « Officiels » : ce que tout Dashboard publié a (horloge, météo, musique, rendez-vous iCal, santé des services) et Maison,
//     publique mais qu'on ajoute.
//
// Les unités natives passent par le MÊME calcul que les plugins du dossier : même ligne, même fiche, mêmes réglages. Ce fichier
// ne dessine rien et ne touche à aucun modèle ; il dit seulement quoi montrer. `ReglagesPluginsVue` le pose.
//
// ⚠ « Retirer » agit AUSSI sur le mur. `SettingsStore.unitesAjoutees` (absent = tout est ajouté) dit si une unité facultative montre
// « Ajouter » ou ses réglages, et le mur le lit (`UnitesDuMur`, `ModeleDispositionMur.declarer(unitesRetirees:)`) : une unité retirée
// n'a plus ses widgets sur le mur ni dans « Hors du mur » ; sa pose est gardée, « Ajouter » la ramène à sa place. Seuls les widgets
// posés du mur sont concernés (caisse, agents, pages Maison) ; un panneau, une fenêtre ou un bouton d'en-tête n'est pas une tuile.
// Un Dashboard publié posera l'ensemble au premier lancement (V4).
//
// Tout texte qui vient d'un plugin ou d'un fichier de la personne passe par `TextePlugin.assainir` (déjà fait par
// `PlanApprobationPlugin` et `PlanVersions`) : la vue le pose en `Text(verbatim:)`.

struct PlanPlugins: Equatable, Sendable {

    enum IdGroupe: String, CaseIterable, Sendable {
        case aRegler, ajoutes, officiels

        var titre: String {
            switch self {
            case .aRegler: L("À régler")
            case .ajoutes: L("Ajoutés par toi")
            case .officiels: L("Officiels")
            }
        }
    }

    /// Une ligne de la liste.
    struct Ligne: Identifiable, Equatable, Sendable {
        /// Celui de `PlanVersions` (`plugin:lampe`, `natif:musique`) : l'identifiant ne change pas parce qu'on le range.
        let id: String
        let nom: String
        /// La phrase sous le nom (« Attend ton accord », « Square · un widget »).
        let sous: String
        /// Un PROBLÈME : le point ambre précède le nom et la phrase est ambre.
        let probleme: Bool
        /// À droite : la version, ou « refusé » quand le manifeste n'est pas lisible (il n'a alors pas de version).
        let version: String
        /// Le manifeste est refusé : `version` dit « refusé » et la vue le peint en ambre, pas comme un numéro.
        let versionRefusee: Bool

        /// Ce que la liste montre à droite : RIEN d'ordinaire, « refusé » seulement (30/11 : trop d'étiquettes sur la
        /// plupart des plugins). Le numéro de version est un détail de la fiche, où il est en grand : treize numéros alignés
        /// dans la liste ne disaient rien à personne.
        var droite: String? { versionRefusee ? version : nil }
    }

    struct Groupe: Identifiable, Equatable, Sendable {
        let id: IdGroupe
        let lignes: [Ligne]
        var titre: String { id.titre }
    }

    struct Avis: Equatable, Sendable {
        let titre: String
        let phrase: String
    }

    /// Un geste de la fiche. Le style (plein / doux) est dans `estPrincipal` : un seul bouton plein par fiche.
    enum Geste: Equatable, Sendable {
        case approuver(libelle: String)
        case refuser
        case desactiver
        case activer
        case revenirSurRefus
        case oublier
        case relire
        case ajouter
        case retirer

        var estPrincipal: Bool {
            switch self {
            case .approuver, .activer, .ajouter: true
            default: false
            }
        }

        var libelle: String {
            switch self {
            case .approuver(let l): l
            case .refuser: L("Refuser")
            case .desactiver: L("Désactiver")
            case .activer: L("Activer")
            case .revenirSurRefus: L("Revenir sur ce refus")
            case .oublier: L("Oublier mon accord")
            case .relire: L("Relire maintenant")
            case .ajouter: L("Ajouter")
            case .retirer: L("Retirer")
            }
        }
    }

    enum Genre: Equatable, Sendable {
        /// Un plugin du dossier de la personne.
        case dossier(pluginId: String)
        /// Une unité du registre.
        case natif(uniteId: String, optionnelle: Bool, ajoutee: Bool)
    }

    struct Fiche: Equatable, Sendable {
        let id: String
        let nom: String
        let genre: Genre
        /// Sous le nom : d'où elle vient.
        let origine: String
        /// La version, en grand ; `nil` quand il n'y en a pas (manifeste refusé).
        let version: String?
        /// Le mot à côté de la version (« installée »).
        let legende: String
        let avis: Avis?
        /// « Approuvée / Apporte / Utilise ».
        let duo: [FicheVersion.Ligne]
        /// Les phrases de repli ou d'erreur de CETTE unité (celles de `PlanVersions`), hors l'avis.
        let phrases: [String]
        /// Les pages de réglages que la fiche ouvre.
        let reglages: [SousPageReglages]
        let gestes: [Geste]
        /// Une case à cocher avant d'approuver une version plus ancienne (`PlanApprobationPlugin.phraseCaseDescente`).
        let caseDescente: String?
        /// Sous le dépliant fermé « Détails pour le développement ».
        let details: [FicheVersion.Ligne]
        /// « Utilise : Square (connecté) » : les connecteurs de la bibliothèque que l'unité ou le plugin déclare, chacun un lien
        /// vers sa fiche dans Connexions.
        var connecteurs: [LienConnecteur] = []
    }

    /// Un connecteur utilisé, dit avec son état (« Square (connecté) »). `id` nil : un identifiant que le manifeste cite et que
    /// ce Dashboard ne livre pas (dit tel quel, sans lien).
    struct LienConnecteur: Equatable, Sendable {
        let id: IdConnecteur?
        let libelle: String
    }

    /// Les connecteurs d'une unité ou d'un plugin, avec l'état que la bibliothèque leur voit. Sans bibliothèque (un appel qui
    /// ne la calcule pas), le nom seul. PURE.
    static func liens(_ ids: [IdConnecteur], bibliotheque: PlanBibliotheque?,
                      registre: [Connecteur] = RegistreConnecteurs.livres) -> [LienConnecteur] {
        var vus = Set<IdConnecteur>()
        return ids.compactMap { id in
            guard vus.insert(id).inserted else { return nil }
            guard let c = registre.first(where: { $0.id == id }) else {
                return LienConnecteur(id: nil, libelle: L("« \(TextePlugin.assainir(id.rawValue, max: 40)) » (pas livré avec cette app)"))
            }
            guard let etat = bibliotheque?.fiche(id)?.etat else { return LienConnecteur(id: id, libelle: c.nom) }
            return LienConnecteur(id: id, libelle: "\(c.nom) (\(etat.libelle.lowercased()))")
        }
    }

    let groupes: [Groupe]
    let fiches: [String: Fiche]

    /// Ce qui attend une décision : le compte du badge du rail.
    var aRegler: Int { groupes.first { $0.id == .aRegler }?.lignes.count ?? 0 }
    var lignes: [Ligne] { groupes.flatMap(\.lignes) }
    func fiche(_ id: String?) -> Fiche? { id.flatMap { fiches[$0] } }

    // MARK: Calcul

    /// - Parameters:
    ///   - natifs: le registre (`RegistreVersionsNatives.unites`).
    ///   - plugins: les entrées groupées par plugin (`ModelePlugins.groupes`).
    ///   - ajoutees: `SettingsStore.unitesAjoutees` ; `nil` = tout est ajouté.
    ///   - bibliotheque: l'état des connecteurs (« Utilise : Square (connecté) ») ; `nil` = les noms seuls.
    static func calculer(natifs: [UniteNative], plugins: [[EntreePlugin]], ajoutees: Set<String>?,
                         bibliotheque: PlanBibliotheque? = nil) -> PlanPlugins {
        // Le thème Atelier est un thème : il est dans la page Thèmes, pas ici.
        let unites = natifs.filter { $0.id != PlanVersions.idThemeAtelier }
        let versions = PlanVersions.calculer(natifs: natifs, plugins: plugins, themes: .vide, gabarits: .vide)

        var lignes: [IdGroupe: [Ligne]] = [:]
        var fiches: [String: Fiche] = [:]

        for u in unites {
            let ajoutee = estAjoutee(u, ajoutees)
            let (ligne, ficheSeule) = natif(u, ajoutee: ajoutee, version: versions.fiche("natif:\(u.id)"))
            var fiche = ficheSeule
            fiche.connecteurs = liens(DeclarationsUnites.besoins(pourUnite: u.id).map(\.connecteur), bibliotheque: bibliotheque)
            lignes[u.portee == .atelier ? .ajoutes : .officiels, default: []].append(ligne)
            fiches[ligne.id] = fiche
        }
        for groupe in plugins where !groupe.isEmpty {
            let idVersion = "plugin:\(groupe[0].pluginId)"
            let (ligne, ficheSeule, groupeId) = dossier(groupe, version: versions.fiche(idVersion),
                                                        attention: versions.lignes.first { $0.id == idVersion }?.attention ?? false)
            var fiche = ficheSeule
            fiche.connecteurs = liens((groupe[0].manifeste?.connecteurs ?? []).map(IdConnecteur.init(rawValue:)),
                                      bibliotheque: bibliotheque)
            lignes[groupeId, default: []].append(ligne)
            fiches[ligne.id] = fiche
        }
        let groupes = IdGroupe.allCases.compactMap { id -> Groupe? in
            guard let l = lignes[id], !l.isEmpty else { return nil }
            return Groupe(id: id, lignes: ordonner(l))
        }
        return PlanPlugins(groupes: groupes, fiches: fiches)
    }

    /// Une unité d'office est toujours ajoutée ; une facultative l'est sauf si l'ensemble est connu et ne la nomme pas.
    static func estAjoutee(_ u: UniteNative, _ ajoutees: Set<String>?) -> Bool {
        if u.dOffice { return true }
        guard let ajoutees else { return true }
        return ajoutees.contains(u.id)
    }

    /// Les problèmes d'abord ; parmi eux, ceux sur lesquels la personne peut agir (approuver, refuser) avant le manifeste refusé, dont la
    /// fiche n'offre aucun geste (on corrige le fichier, c'est tout) : la planche les range ainsi, et la première ligne, celle que la
    /// fiche montre à l'ouverture, est une décision à prendre. Puis l'ordre alphabétique (français : casse et accents ignorés, « 2 »
    /// avant « 10 »).
    static func ordonner(_ lignes: [Ligne]) -> [Ligne] {
        let fr = Locale(identifier: "fr_FR")
        return lignes.sorted { a, b in
            if a.probleme != b.probleme { return a.probleme }
            if a.versionRefusee != b.versionRefusee { return b.versionRefusee }
            let c = a.nom.compare(b.nom, options: [.caseInsensitive, .diacriticInsensitive, .numeric], range: nil, locale: fr)
            if c != .orderedSame { return c == .orderedAscending }
            return a.id < b.id
        }
    }

    // MARK: Une unité du registre

    private static func natif(_ u: UniteNative, ajoutee: Bool, version: FicheVersion?) -> (Ligne, Fiche) {
        let id = "natif:\(u.id)"
        let nom = TextePlugin.assainir(Traduction.mot(u.nom), max: 64)
        let apporte = DeclarationsUnites.apporte(u.id)
        let origine = u.origine.map { TextePlugin.assainir($0, max: 64) }
        let v = u.version.texte
        var sous: String
        // UNE information sous le nom : d'où il lit (« Square », « Netdata, sur le serveur »), ou à défaut ce qu'il apporte. « · un
        // widget » collé à la source était la deuxième étiquette de presque chaque ligne ; il reste dans la fiche (« Apporte »).
        if !ajoutee {
            sous = L("Pas encore ajouté")
        } else if let origine {
            sous = origine
        } else {
            sous = apporte.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
        }
        let ligne = Ligne(id: id, nom: nom, sous: sous, probleme: false, version: v, versionRefusee: false)

        var duo: [FicheVersion.Ligne] = []
        if let apporte { duo.append(.init(libelle: L("Apporte"), valeur: apporte)) }
        // « Utilise » : les connecteurs déclarés (`DeclarationsUnites.besoins`), posés par `calculer` avec leur état et un lien.

        let optionnelle = !u.dOffice
        var gestes: [Geste] = []
        if optionnelle { gestes = [ajoutee ? .retirer : .ajouter] }
        let legende: String = !ajoutee ? L("pas encore ajoutée") : (u.dOffice ? L("livrée") : (u.portee == .atelier ? L("installée") : L("ajoutée")))
        let source = u.dOffice ? L("Plugin officiel, livré avec l'app")
            : u.portee == .atelier ? [L("Plugin de l'atelier"), origine].compactMap { $0 }.joined(separator: " · ")
            : L("Plugin officiel, à ajouter si tu le veux")
        let fiche = Fiche(
            id: id, nom: nom, genre: .natif(uniteId: u.id, optionnelle: optionnelle, ajoutee: ajoutee), origine: source, version: v,
            legende: legende, avis: nil, duo: duo, phrases: version?.phrases ?? [],
            // Une unité qu'on n'a pas ajoutée montre « Ajouter » AU LIEU de ses réglages.
            reglages: ajoutee ? DeclarationsUnites.pages(pourUnite: u.id) : [], gestes: gestes, caseDescente: nil,
            details: (version?.lignes ?? []) + (version?.details ?? []))
        return (ligne, fiche)
    }

    // MARK: Un plugin du dossier

    /// « une jauge, dans les formes petite, moyenne » → « Une jauge » : la forme, sans la liste des tailles (dans la fiche).
    /// Pur, testé. `nil` sans affichage déclaré.
    static func ceQuIlMontre(_ affichage: String?) -> String? {
        guard let a = affichage?.trimmingCharacters(in: .whitespaces), !a.isEmpty else { return nil }
        let tete = a.components(separatedBy: L(", dans ")).first ?? a
        return tete.prefix(1).uppercased() + tete.dropFirst()
    }

    /// - Parameter attention: `PlanVersions` a vu un problème que l'état d'approbation ne dit pas (un exemplaire écrit par une
    ///   version plus récente du plugin que celle qui est installée).
    private static func dossier(_ groupe: [EntreePlugin], version: FicheVersion?, attention: Bool) -> (Ligne, Fiche, IdGroupe) {
        let premiere = groupe[0]
        let plan = PlanApprobationPlugin.calculer(premiere)
        let id = "plugin:\(premiere.pluginId)"
        let nom = TextePlugin.assainir(plan.nom, max: 64)
        let v = plan.version
        let versionDite = v ?? L("refusé")

        var avis: Avis?
        var sous = ""
        var probleme = false
        var versionRefusee = false
        var groupeId = IdGroupe.ajoutes
        var gestes: [Geste] = []

        switch plan.etat {
        case .aApprouver:
            sous = L("Attend ton accord"); probleme = true; groupeId = .aRegler
            avis = Avis(titre: L("Attend ton accord"), phrase: L("Ce plugin demande à tourner sur ce Mac. Lis ce qu'il fera avant de répondre."))
            gestes = [.approuver(libelle: v.map { L("Approuver la \($0)") } ?? L("Approuver")), .refuser]
        case .suspendu:
            probleme = true; groupeId = .aRegler
            if let d = plan.descente {
                sous = L("Plus ancienne que la version approuvée")
                avis = Avis(titre: L("Version plus ancienne que celle approuvée"),
                            phrase: L("Tu avais approuvé la \(d.de). Revenir à la \(d.a) demande ton accord à part."))
                gestes = [.approuver(libelle: L("Approuver la \(d.a)")), .refuser, .oublier]
            } else {
                sous = L("A changé depuis ton accord")
                avis = Avis(titre: L("Ce plugin a changé depuis ton accord"),
                            phrase: L("Il ne tourne plus tant que tu n'as pas dit oui. ") + plan.changements.joined(separator: " "))
                gestes = [.approuver(libelle: L("Approuver ce qui a changé")), .refuser, .oublier]
            }
        case .invalide:
            sous = L("Manifeste refusé"); probleme = true; versionRefusee = true; groupeId = .aRegler
            avis = Avis(titre: L("Manifeste refusé"), phrase: plan.problemes.first ?? L("Le fichier plugin.json de ce dossier n'est pas lisible."))
        case .refuse:
            sous = L("Refusé par toi")
            avis = Avis(titre: L("Refusé"), phrase: L("Rien n'est lancé ni lu. Un autre manifeste redemandera ton accord."))
            gestes = [.revenirSurRefus]
        case .approuve:
            // L'état normal ne se dit pas (« Actif » sous chaque plugin qui marche) : la ligne dit ce qu'il montre.
            sous = Self.ceQuIlMontre(plan.affichage) ?? L("Actif")
            gestes = [.desactiver, .relire, .oublier]
        case .desactive:
            sous = L("Désactivé")
            gestes = [.activer, .oublier]
        case .retire:
            sous = L("Retiré de la bibliothèque"); probleme = true; groupeId = .aRegler
            avis = Avis(titre: L("Arrêté par la bibliothèque"),
                        phrase: plan.changements.joined(separator: " ") + " " + L("Il ne tourne plus. Rien n'est supprimé : ses réglages l'attendent."))
        }
        // Un exemplaire écrit par une version plus récente (`PlanVersions`) est un problème de plus : la phrase est dans la fiche.
        if attention, plan.etat == .approuve {
            probleme = true; groupeId = .aRegler; sous = L("Un exemplaire est plus récent que le plugin")
        }

        let ligne = Ligne(id: id, nom: nom, sous: sous, probleme: probleme, version: versionDite, versionRefusee: versionRefusee)

        var duo: [FicheVersion.Ligne] = []
        switch premiere.approbation {
        case .approuve, .desactive, .suspendu, .retire:
            if let notee = premiere.versionApprouvee { duo.append(.init(libelle: L("Approuvée"), valeur: TextePlugin.assainir(notee, max: 64))) }
        case .nonApprouve, .refuse: break
        }
        // « un widget » : ce que le contrat d'un plugin du dossier fournit toujours (un composant, dans des formes). Le détail (« Montre un
        // chiffre sur le mur, dans les formes… ») est dans le bloc « Ce qu'il montre » de la fiche, sous l'avis : le redire ici faisait
        // quatre lignes dans une cellule de la grille.
        if plan.affichage != nil { duo.append(.init(libelle: L("Apporte"), valeur: L("un widget"))) }
        if !plan.utilise.isEmpty { duo.append(.init(libelle: L("Utilise"), valeur: plan.utilise.joined(separator: ", "))) }

        var reglages: [SousPageReglages] = []
        if plan.etat == .approuve, let m = premiere.manifeste, !m.reglages.isEmpty || !m.secrets.isEmpty {
            reglages = [SousPageReglages.exemplaires(pluginId: premiere.pluginId)]
        }
        // Les phrases de `PlanVersions` qui répètent l'avis ne sont pas redites.
        // Un plugin SUSPENDU : l'avis dit déjà ce qui a changé et la fiche en liste le détail (`FichePluginVue`) ; les mêmes phrases en
        // puces ambre les diraient une troisième fois (capture du 23/11 : « Version plus ancienne que… » en boîte, en puce, en texte).
        let phrases = plan.etat == .suspendu ? [] :
            (version?.phrases ?? []).filter { p in avis.map { !$0.phrase.contains(p) && !p.contains($0.phrase) } ?? true }
        // C'est ici que la personne donne son accord : elle doit savoir à qui.
        let origine = premiere.provenance.parQui
        let fiche = Fiche(
            id: id, nom: nom, genre: .dossier(pluginId: premiere.pluginId), origine: origine,
            version: v, legende: L("installée"), avis: avis, duo: duo, phrases: phrases, reglages: reglages, gestes: gestes,
            caseDescente: plan.phraseCaseDescente, details: (version?.lignes ?? []) + (version?.details ?? []))
        return (ligne, fiche, groupeId)
    }
}
