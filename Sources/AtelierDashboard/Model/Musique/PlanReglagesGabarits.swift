import Foundation
import MonitorEngine

/// Ce que Réglages › Musique dit des GABARITS (V1.7 étape 4), calculé à part de la vue pour être testé sans écran.
///
/// Un gabarit se choisit parmi : celui du Dashboard (toujours là, il ne dépend d'aucun fichier), puis ceux du dossier des
/// gabarits qui se lisent. Un fichier REFUSÉ n'est pas caché : il est listé avec la phrase de son refus, pour que la
/// personne sache pourquoi son gabarit n'est pas proposé. Le choix qui ne peut pas servir (fichier disparu, refusé, qui
/// ne tient pas) n'est pas effacé : la phrase de repli le dit, et un fichier réparé reprend sa place au prochain « Relire ».
struct PlanReglagesGabarits: Equatable {
    struct Choix: Equatable, Identifiable {
        /// Vide = le gabarit du Dashboard ; sinon le nom du fichier sans le suffixe.
        let id: String
        let libelle: String
        /// « tuile et ambient », « tuile seulement »… ; nil pour celui du Dashboard.
        let detail: String?
    }

    struct Refus: Equatable, Identifiable {
        let id: String
        let fichier: String
        let phrase: String
    }

    let choix: [Choix]
    let refuses: [Refus]
    /// Les fichiers au-delà de la limite du dossier, jamais lus.
    let ignores: Int
    /// Le gabarit choisi est-il proposé dans la liste ? Faux quand il a disparu ou qu'il est refusé : la liste ne le
    /// connaît pas, mais le réglage le garde (le sélecteur le montre comme « indisponible »).
    let choixPropose: Bool
    /// La phrase de repli, quand le choisi n'a pas pu servir sur toutes ses surfaces ; nil sinon.
    let phrase: String?
    /// Le dossier ne contient aucun gabarit (ni lisible ni refusé) : la vue dit où en poser.
    let dossierVide: Bool

    static func calculer(selection: String, liste: DossierGabarits.Liste, resolution: ResolutionGabaritMusique) -> PlanReglagesGabarits {
        var choix = [Choix(id: "", libelle: L("Gabarit de l'app"), detail: nil)]
        var refuses: [Refus] = []
        for e in liste.entrees {
            switch e.issue {
            case .gabarit(let g):
                choix.append(Choix(id: e.id, libelle: g.nom, detail: Self.detail(g)))
            case .refuse(let phrase):
                refuses.append(Refus(id: e.id, fichier: e.fichier, phrase: phrase))
            }
        }
        return PlanReglagesGabarits(
            choix: choix, refuses: refuses, ignores: liste.ignores,
            choixPropose: selection.isEmpty || choix.contains { $0.id == selection },
            phrase: resolution.phrase, dossierVide: liste.entrees.isEmpty)
    }

    /// Les surfaces qu'un gabarit décrit ; l'autre garde le dessin du Dashboard.
    static func detail(_ g: GabaritMusique) -> String {
        switch (g.tuile != nil, g.ambient != nil) {
        case (true, true): L("tuile et ambient")
        case (true, false): L("tuile seulement, l'ambient garde celui de l'app")
        case (false, true): L("ambient seulement, la tuile garde celle de l'app")
        case (false, false): "rien"   // inatteignable : le lecteur refuse un gabarit vide
        }
    }
}

extension MusiquePlan {
    /// Un fournisseur de musique, PRÉSENTÉ comme un plugin (V1.7 : « fournisseurs présentés comme des plugins, techniquement
    /// intégrés ») : un nom, une icône, ce qu'il sait faire, et la mention qu'il est livré avec le Dashboard. Les écrans qui
    /// parlent de plugins (Réglages › Plugins) disent la même chose d'un plugin du dehors ; ici, rien n'est à approuver.
    struct Fournisseur: Equatable, Identifiable {
        /// Le réglage que pose un toucher sur cette ligne (Automatique, ou la source forcée).
        let choix: ChoixSourceMusique
        /// Le nom que la personne lit, avec sa majuscule.
        let nom: String
        let icone: String
        /// Ce que le fournisseur sait faire, en une phrase.
        let capacites: String
        /// « non livrée dans cette version du Dashboard », « n'est plus une source de musique », ou nil.
        let mention: String?
        let enService: Bool
        /// Livré avec le Dashboard (« Plugin intégré ») ou plugin du dossier des plugins (V2 §2.4d).
        let integre: Bool
        var id: String { choix.valeurStockee }
    }

    /// Un exemplaire de plugin qui remplit `musique.source@1`, tel que Réglages › Musique le propose.
    struct SourcePluginProposee: Equatable, Sendable {
        let cle: String
        /// « Radio · Salon ».
        let nom: String
        let gestes: Set<CommandeMusique>
    }

    /// Automatique d'abord (le défaut, M3), puis les sources intégrées à forcer, puis les plugins qui sont des sources.
    ///
    /// « Le Mac seulement » n'est PAS proposé quand il ne peut pas marcher (adaptateur absent ou en panne sur ce Mac) :
    /// Automatique le dit à sa place. Il reste listé, avec sa mention, s'il est déjà choisi : la personne voit ce qui est en
    /// service et pourquoi rien ne joue. De même pour une source plugin CHOISIE qui n'en est plus une.
    static func fournisseurs(choix: ChoixSourceMusique, adaptateurLivre: Bool, santeMac: SanteSource = .inconnue,
                             macOS: String = PhraseSourceMusique.versionDeCeMac(),
                             plugins: [SourcePluginProposee] = []) -> [Fournisseur] {
        let santeMac = adaptateurLivre ? santeMac : .indisponible(.adaptateurAbsent)
        let raisonMac = MusiquePlan.raisonMac(adaptateurLivre: adaptateurLivre, santeMac: santeMac, macOS: macOS)
        var liste = [Fournisseur(
            choix: .automatique, nom: L("Automatique"), icone: "wand.and.stars",
            capacites: raisonMac == nil
                ? L("Ce qui joue : Spotify quand il joue, avec toutes ses commandes ; sinon ce que le Mac annonce (une vidéo, ")
                    + L("Apple Music), avec lecture, pause, morceau suivant et précédent.")
                : L("La source « ce qui joue sur le Mac » est \(raisonMac ?? "") : le mur montre Spotify seulement."),
            mention: raisonMac.map { _ in L("Spotify seulement") }, enService: choix == .automatique, integre: true)]
        for source in IdentifiantSource.integrees {
            guard source != .macSysteme || raisonMac == nil || choix == .macSysteme else { continue }
            liste.append(Fournisseur(
                choix: .forcee(source),
                nom: source == .spotify ? L("Spotify seulement") : L("Le Mac seulement"),
                icone: source == .spotify ? "music.note" : "laptopcomputer",
                capacites: source.accepteTousLesGestes
                    // La playlist et la file viennent de la plateforme de Spotify, que l'app vendue n'appelle pas.
                    ? (ProduitDashboard.spotify == nil
                        ? L("Lecture, pause, morceau suivant et précédent, volume, position, aléatoire et répétition.")
                        : L("Lecture, pause, morceau suivant et précédent, volume, position, aléatoire, répétition, la playlist et la file d'attente."))
                    : L("Lecture, pause, morceau suivant et précédent, pour l'application qui joue. Ni volume, ni playlist, ni file d'attente."),
                mention: source == .macSysteme ? raisonMac : nil,
                enService: choix == .forcee(source), integre: true))
        }
        for p in plugins {
            liste.append(Fournisseur(choix: .forcee(.plugin(p.cle)), nom: p.nom, icone: "puzzlepiece.extension",
                                     capacites: capacites(gestes: p.gestes), mention: nil,
                                     enService: choix == .forcee(.plugin(p.cle)), integre: false))
        }
        if let choisie = choix.forcee, let cle = choisie.clePlugin, !plugins.contains(where: { $0.cle == cle }) {
            // Son nom n'est plus lisible (manifeste retiré ou modifié) : celui de son dossier, jamais la clé brute.
            liste.append(Fournisseur(choix: choix, nom: L("Plugin « \(IdentifiantSource.nomDeRepli(cle: cle)) »"),
                                     icone: "puzzlepiece.extension",
                                     capacites: L("Choisi, mais le mur ne lit plus rien de lui."),
                                     mention: L("n'est plus une source de musique"), enService: true, integre: false))
        }
        return liste
    }

    /// Ce qu'un plugin source sait faire, dit par ses gestes déclarés, dans l'ordre du lecteur.
    static func capacites(gestes: Set<CommandeMusique>) -> String {
        let noms: [(CommandeMusique, String)] = [(.lecture, L("lecture")), (.pause, L("pause")),
                                                 (.suivant, L("morceau suivant")), (.precedent, L("morceau précédent"))]
        let dits = noms.filter { gestes.contains($0.0) }.map(\.1)
        guard let premier = dits.first else { return L("Montre ce qui joue, sans commande depuis le mur.") }
        var phrase = dits.count == 1 ? premier : dits.dropLast().joined(separator: ", ") + L(" et ") + (dits.last ?? "")
        phrase = phrase.prefix(1).uppercased() + phrase.dropFirst()
        return L("\(phrase), par ce plugin. Ni volume, ni playlist, ni file d'attente.")
    }
}
