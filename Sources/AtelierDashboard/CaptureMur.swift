import AppKit
import Foundation
import SwiftUI
import MonitorEngine

// MARK: - `<binaire> --capture-mur <mur.json> <dossier>` : le mur par priorité, PAGE ENTIÈRE, avant de toucher au vrai fichier
//
// Pourquoi (BRIEF 14/12, §9) : le vrai `mur.json` n'est ni migré ni remplacé avant que la personne ait validé un aperçu de la page
// entière rendu hors écran AVEC SES DONNÉES (son rangement). Ce mode lit une COPIE de son fichier, la recopie dans un dossier
// temporaire (le fichier donné n'est jamais ouvert en écriture), la migre comme l'app le ferait (`ModeleDispositionMur`,
// `rangementActif`), puis dessine 1 280 × 720 px :
//  - la page du mur dans les six situations de la maquette (◷ maintenant, ♪, ⏰, ⚠, ✋, ☾), `mur-<situation>.png` ;
//  - l'arrangeur sur la situation « maintenant », `arrangeur.png`.
// `--taille 2560x1080` : la même chose à la forme d'un autre écran (`PlanCanevas`), en pixels.
// Mêmes règles que `--capture-banc` : rien à l'écran, ni réseau ni moteur, PNG écrits puis sortie (64 usage, 70 dessin, 73
// écriture). Les plugins sont déclarés par leurs MANIFESTES (lus, jamais écrits) ; sans leurs données (aucune lecture), une
// carte de plugin est son aperçu, et elle est comptée comme ayant à dire (sinon une carte ◐ n'apparaîtrait jamais).
// « Maintenant » est une démonstration (la musique, les rendez-vous de la démo), jamais l'état vivant de la personne.

@MainActor
enum CaptureMur {
    static let drapeau = "--capture-mur"

    struct Demande: Equatable { let fichier: URL; let dossier: URL; var taille = CaptureBanc.tailleMur }

    /// nil = pas ce mode ; `.failure` = mode demandé sans ses deux chemins (pur).
    static func analyser(_ argv: [String]) -> Result<Demande, ErreurRenduPlugin>? {
        guard let i = argv.firstIndex(of: drapeau) else { return nil }
        guard i + 2 < argv.count, !argv[i + 1].hasPrefix("--"), !argv[i + 2].hasPrefix("--") else {
            return .failure(.usage("\(drapeau) attend la copie de mur.json puis le dossier où écrire les captures."))
        }
        guard let taille = CaptureBanc.tailleDemandee(argv) else { return .failure(.usage(CaptureBanc.phraseTaille)) }
        return .success(Demande(fichier: URL(fileURLWithPath: argv[i + 1]), dossier: URL(fileURLWithPath: argv[i + 2], isDirectory: true),
                                taille: taille))
    }

    static func siDemande(_ argv: [String]) -> Int32? {
        guard let analyse = analyser(argv) else { return nil }
        func dire(_ e: ErreurRenduPlugin) -> Int32 {
            FileHandle.standardError.write(Data((e.phrase + "\n").utf8))
            return e.codeSortie
        }
        switch analyse {
        case .failure(let e): return dire(e)
        case .success(let demande):
            do { return try capturer(demande) } catch let e as ErreurRenduPlugin { return dire(e) } catch {
                return dire(.ecriture(chemin: demande.dossier.path, raison: error.localizedDescription))
            }
        }
    }

    private static func capturer(_ demande: Demande) throws -> Int32 {
        let fm = FileManager.default
        try fm.createDirectory(at: demande.dossier, withIntermediateDirectories: true)
        // La copie de travail : le fichier donné n'est que LU.
        let travail = fm.temporaryDirectory.appending(path: "capture-mur-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: travail, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: travail) }
        let copie = travail.appending(path: "mur.json")
        guard let donnees = try? Data(contentsOf: demande.fichier) else {
            throw ErreurRenduPlugin.usage("\(demande.fichier.path) est illisible.")
        }
        try donnees.write(to: copie)

        _ = NSApplication.shared
        Fonts.register()
        let plugins = pluginsDuMac()
        // Leurs noms (« Tâches lourdes »), comme `ModelePlugins` les fait connaître dans l'app.
        TitresWidgets.connaitre(plugins: Dictionary(uniqueKeysWithValues: plugins.map {
            ($0.ref.cle.replacingOccurrences(of: "plugin.", with: ""), TitresWidgets.FichePlugin(nom: $0.nom, composant: $0.composant))
        }))
        let mur = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: copie), preferencesP3: nil, murNeuf: .parDefaut,
                                       rangementActif: true)
        mur.declarer(plugins: Dictionary(uniqueKeysWithValues: plugins.map { ($0.ref, $0.formes) }),
                     plafonds: Dictionary(uniqueKeysWithValues: plugins.map { ($0.ref, $0.plafond) }))
        guard let rangement = mur.rangement else { throw ErreurRenduPlugin.usage("le mur ne s'est pas rangé (fichier illisible ?)") }
        print("RANGEMENT :")
        for (i, c) in rangement.enumerated() {
            print("  \(i + 1). \(c.ref.cle) \(c.presence.symbole)\(c.verrou ? " verrou" : "") [\(c.formes.map(\.rawValue).joined(separator: ","))]")
        }

        let modules: [any WidgetModule] = RegistreWidgets.natifs + plugins
        let pluginsADire = Set(plugins.map(\.ref))
        let now = Date()
        let demos = Dictionary(ScenariosDemo.tous().map { ($0.nom, $0.etat) }, uniquingKeysWith: { a, _ in a })
        // « Maintenant » : la musique qui joue et un rendez-vous plus tard dans la journée (celui de la démo, déplacé à +2 h : les
        // rendez-vous de la démo n'ont pas de date, ils ne comptent jamais pour « aujourd'hui »).
        var maintenant = demos["musique"] ?? .mock
        if var a = demos["rdv-imminent"]?.appointments.first {
            let plusTard = now.addingTimeInterval(2 * 3600)
            a.start = Calendar.current.isDate(plusTard, inSameDayAs: now) ? plusTard : now.addingTimeInterval(45 * 60)
            a.end = a.start.addingTimeInterval(3600)
            a.time = a.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            maintenant.appointments = [a] + maintenant.appointments
        }
        let plan = PlanCanevas.pour(demande.taille)
        for s in SituationsMur.toutes(maintenant: maintenant) + extremes(now: now) {
            let vu = mur.affichage(plan, aDire: SituationsMur.aDire(s.etat, now: now, plugins: pluginsADire),
                                   urgentes: SituationsMur.urgentes(s.etat, now: now), vides: SituationsMur.vides(s.etat))
            guard let r = vu.composition else { continue }
            print("\(s.symbole) \(s.nom) : " + vu.premiere.placements.map { "\($0.ref.cle) \($0.forme.rawValue) (\($0.colonne),\($0.ligne))" }
                .joined(separator: " · ") + (r.attendent.isEmpty ? "" : " — attendent : " + r.attendent.map(\.cle).joined(separator: ", ")))
            let vue = AnyView(CaptureBanc.poser(PageMurApercu(p: .day, d: s.etat, modules: modules, affichage: vu), taille: demande.taille))
            try ecrire(vue, nom: "mur-\(s.id)", demande)
        }
        let arrangeur = ArrangerRangementVue(p: .day, d: maintenant, modules: modules, mur: mur, pluginsADire: pluginsADire, taille: plan.canevas, ecran: plan)
        try ecrire(AnyView(CaptureBanc.poser(arrangeur, taille: demande.taille)), nom: "arrangeur", demande)
        return 0
    }

    /// Les cas que la démonstration (quatre services, une panne) ne montre pas. Le 14/12 l'aperçu validé n'avait qu'une panne ;
    /// à 00:42 six services sur 39 sont tombés ensemble et la carte est montée sur « Bonjour ».
    static func extremes(now: Date) -> [SituationMur] {
        func pannes(_ n: Int) -> DisplayState {
            var d = DisplayState.mock
            d.services = (0..<39).map { i in
                ServiceItem(name: "service-\(i + 1).exemple.fr", status: i < n ? .down : .ok, meta: i < n ? "hors-ligne" : "120 ms",
                            log: i < n ? "ECONNREFUSED :8787, nouvel essai dans 30 s" : nil)
            }
            return d
        }
        var deuxAlertes = pannes(6)
        let rdv = ScenariosDemo.tous().first(where: { $0.nom == "rdv-imminent" })?.etat.appointments
        if let rdv { deuxAlertes.appointments = rdv }
        // Le mur de référence le 15/12 à midi : la musique joue, un collecteur en panne, des agents qui attendent, des tâches lourdes
        // en cours. La musique doit rétrécir pour tout montrer (15/12), sans disparaître.
        var toutALaFois = ScenariosDemo.tous().first(where: { $0.nom == "agent-attend" })?.etat ?? .mock
        toutALaFois.services = pannes(1).services
        if let rdv { toutALaFois.appointments = rdv }
        return [SituationMur(id: "tout-a-la-fois", symbole: "✦", nom: "Panne, agents, RDV et tâches", etat: toutALaFois),
                SituationMur(id: "pannes-2", symbole: "⚠", nom: "2 pannes sur 39", etat: pannes(2)),
                SituationMur(id: "pannes-6", symbole: "⚠", nom: "6 pannes sur 39", etat: pannes(6)),
                SituationMur(id: "pannes-39", symbole: "⚠", nom: "Tout est tombé", etat: pannes(39)),
                SituationMur(id: "pannes-6-rdv", symbole: "⚠", nom: "6 pannes et un RDV", etat: deuxAlertes)]
    }

    private static func ecrire(_ vue: AnyView, nom: String, _ demande: Demande) throws {
        guard let png = CaptureBanc.dessiner(vue, taille: demande.taille, sombre: false) else { throw ErreurRenduPlugin.dessin }
        let url = demande.dossier.appending(path: "\(nom).png")
        do { try png.write(to: url, options: .atomic) }
        catch { throw ErreurRenduPlugin.ecriture(chemin: url.path, raison: error.localizedDescription) }
        print(url.path)
    }

    /// Les plugins installés sur ce Mac, par leurs manifestes (lus seulement), exemplaire principal.
    private static func pluginsDuMac() -> [ModulePluginApercu] {
        let racine = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/AtelierDashboard/plugins", directoryHint: .isDirectory)
        let dossiers = ((try? FileManager.default.contentsOfDirectory(atPath: racine.path)) ?? []).sorted()
        return dossiers.compactMap { nom in
            let dossier = racine.appending(path: nom, directoryHint: .isDirectory)
            guard let data = try? Data(contentsOf: dossier.appending(path: "plugin.json")),
                  let m = try? ManifestePlugin.depuis(json: data) else { return nil }
            let formes = m.formes.compactMap { Forme(rawValue: $0.rawValue) }
            guard !formes.isEmpty else { return nil }
            return ModulePluginApercu(id: m.id, exemplaire: ExemplairePlugin.principal,
                                      nom: m.nom(pour: InstallationCatalogue.lireMarque(dossier: dossier).origine),
                                      composant: m.composant, formes: formes)
        }
    }
}
