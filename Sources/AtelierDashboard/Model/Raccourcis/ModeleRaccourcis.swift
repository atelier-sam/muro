import Foundation
import Observation
import os
import MonitorEngine

private let journalRaccourcis = IdentiteProduit.journal("raccourcis")

// MARK: - La rangée de raccourcis vivante : lue du fichier, éditée par les Réglages
//
// Un seul modèle pour l'EN-TÊTE du mur ET la fenêtre de Réglages (`partage`) : une modification faite dans les
// Réglages apparaît dans l'en-tête sans relancer. Le fichier reste la source : le mur le relit quand il
// change (`recharger`, appelé par la boucle de relevé), qu'il ait été édité à la main ou par un agent.
//
// Écrire est la seule action de ce modèle sur le disque, et il n'écrit que `raccourcis.json`.

@MainActor
@Observable
final class ModeleRaccourcis {
    static let partage = ModeleRaccourcis()

    /// La rangée, de gauche à droite : le gestionnaire de secrets d'abord, au premier lancement.
    private(set) var raccourcis: [Raccourci] = []
    /// Même liste pour la rangée, sa carte et l'aperçu. Les ajouts implicites restent hors du fichier.
    var pourAffichage: [Raccourci] {
        RangeeRaccourcisPlan.completer(raccourcis, destinations: PageInterne.declarees)
    }
    /// Ce qui a été laissé de côté à la lecture, ou pourquoi le fichier est illisible. `nil` = rien à dire.
    private(set) var avertissement: String?
    /// Dernière écriture ratée (disque plein, droits) : dite dans les Réglages, jamais avalée.
    private(set) var erreurEcriture: String?

    @ObservationIgnored private let magasin: MagasinRaccourcis
    @ObservationIgnored private var signatureLue: String?
    /// Le fichier sur disque est mis de côté avant d'être écrasé : lu avec des réserves ou illisible
    /// (`.illisible`), ou en tuiles (`.v1`, migré).
    @ObservationIgnored private var copieAvantEcriture: URL?
    /// Les migrations de contenu déjà jouées (`FichierRaccourcis.migrations`), réécrites avec la rangée à chaque
    /// enregistrement : sans elles dans le fichier, « Tout relancer » reviendrait après que l'utilisateur l'a retiré.
    @ObservationIgnored private var migrations: [String] = []
    /// Où se disent les décisions de migration (le journal du Dashboard ; un faux dans les tests).
    @ObservationIgnored private let journal: @MainActor (String) -> Void

    init(magasin: MagasinRaccourcis = .parDefaut,
         journal: @escaping @MainActor (String) -> Void = { journalRaccourcis.notice("\($0, privacy: .public)") }) {
        self.magasin = magasin
        self.journal = journal
        charger()
    }

    // MARK: Lecture

    /// Ce que la dernière lecture du fichier a trouvé.
    private enum EtatLu { case absent, lu, illisible }

    @discardableResult
    private func charger() -> EtatLu {
        let (lecture, jouees) = magasin.lireDetaille()
        switch lecture {
        case .absent:
            // Premier lancement : le gestionnaire de secrets, puis « Tout relancer » (posé d'office, 16/11) : par la MÊME
            // migration que pour un fichier existant, donc avec son drapeau, sans quoi le premier relevé la
            // rejouerait. Écrit tout de suite pour que le fichier existe, se lise et s'édite ; retiré ensuite par
            // la personne, un raccourci ne revient PAS (le fichier existe, sans lui, et le drapeau le dit).
            var rangee = RegistreUnites.rangeeDeDepart(fixe: false)
            var jouees: [String] = []
            for migration in RegistreUnites.migrationsRaccourcis {
                let issue = migration.jouer(rangee, jouees)
                rangee = issue.rangee
                jouees = issue.migrations
                dire(issue)
            }
            raccourcis = rangee
            migrations = jouees
            avertissement = nil
            copieAvantEcriture = nil
            enregistrer()
            return .absent
        case .lu(let lus, let avertissements, let migre):
            raccourcis = lus
            avertissement = avertissements.isEmpty ? nil : avertissements.joined(separator: " ")
            signatureLue = magasin.signature()
            // Les drapeaux du fichier, plus ceux que ce modèle connaît déjà : un fichier réécrit dehors SANS la clé
            // `migrations` (un agent, la main) ne fait pas rejouer pendant que l'app tourne ce qui a été joué.
            migrations = jouees + migrations.filter { !jouees.contains($0) }
            // Le fichier de tuiles (P2/P3) devient la rangée de l'en-tête : copié en `.v1`, puis réécrit
            // tout de suite (sans quoi chaque relevé le migrerait de nouveau).
            var ecrire = migre
            copieAvantEcriture = migre ? magasin.fichierV1 : (avertissements.isEmpty ? nil : magasin.fichierIllisible)
            if avertissements.isEmpty || migre {
                // Un fichier qu'on ne lit qu'à moitié n'est pas réécrit de notre initiative : sans `migre`, la
                // pose attend qu'il soit propre (le drapeau n'est pas écrit, elle se jouera alors).
                for migration in RegistreUnites.migrationsRaccourcis {
                    let issue = migration.jouer(raccourcis, migrations)
                    if !issue.dejaJouee {
                        raccourcis = issue.rangee
                        migrations = issue.migrations
                        dire(issue)
                        ecrire = true   // le drapeau doit être dans le fichier, posé ou non
                    }
                }
            } else {
                for migration in RegistreUnites.migrationsRaccourcis where !migrations.contains(migration.drapeau) {
                    journal("Migration \(migration.drapeau) reportée : raccourcis.json a des raccourcis "
                            + "illisibles, rien n'est écrit de notre initiative tant qu'il n'est pas propre.")
                }
            }
            if ecrire { enregistrer() }
            return .lu
        case .illisible(let raison):
            raccourcis = []
            avertissement = L("raccourcis.json est illisible (\(raison)). La rangée est vide ; le fichier est gardé tel quel.")
            copieAvantEcriture = magasin.fichierIllisible
            signatureLue = magasin.signature()
            // Aucune migration ici : on ne pose rien dans ce qu'on n'a pas su lire. `migrations` garde ce que ce
            // modèle savait ; la rangée que la personne rebâtira sera complétée, UNE fois, à la lecture suivante.
            return .illisible
        }
    }

    /// Dit au journal ce qu'une migration a décidé (jamais à l'utilisateur : c'est un réglage de départ). La phrase est celle de
    /// son unité.
    private func dire(_ issue: MigrationRaccourcisUnite.Issue) {
        if let phrase = issue.phrase { journal(phrase) }
    }

    /// À appeler AVANT tout geste : si le fichier a changé dehors (la personne, un agent) depuis la dernière lecture ou
    /// écriture de ce modèle, on le RELIT d'abord, sans quoi la rangée en mémoire l'écraserait (revue Codex du
    /// 09/11, MED 3, `ModificationExterne`). Rend `true` si la relecture a changé la rangée, donc s'il y a une
    /// phrase à dire : un fichier retouché à l'identique, supprimé ou illisible ne l'est pas (la relecture dit
    /// déjà ce qu'elle a fait).
    private func adopterLeFichierDuDehors() -> Bool {
        guard magasin.signature() != signatureLue else { return false }
        let avant = raccourcis
        guard charger() == .lu else { return false }
        return raccourcis != avant
    }

    /// Relit le fichier s'il a changé depuis la dernière lecture ou écriture. Léger : un `stat`.
    func recharger() {
        guard magasin.signature() != signatureLue else { return }
        charger()
    }

    // MARK: Édition (les Réglages)
    //
    // Chaque geste est une fonction de la rangée COURANTE (`appliquer`), jamais une position d'écran : il parle des
    // raccourcis par IDENTIFIANT, donc il se rejoue sur la version relue si le fichier a changé dehors.

    func ajouter(_ raccourci: Raccourci) {
        appliquer { rangee in
            rangee.append(raccourci)
            return .fait
        }
    }

    func retirer(_ raccourci: UUID) {
        appliquer { rangee in
            rangee.removeAll { $0.id == raccourci }
            return .fait
        }
    }

    func renommer(_ raccourci: UUID, libelle: String) {
        let net = libelle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !net.isEmpty else { return }
        modifier(raccourci) { $0.libelle = net }
    }

    /// Change le pictogramme d'un raccourci. L'icône d'une application (`.app`) n'est permise que pour LE
    /// raccourci qui ouvre cette application : on ne met pas l'icône de Safari sur une page du Dashboard.
    func changerIcone(_ raccourci: UUID, icone: Icone) {
        modifier(raccourci) { r in
            if case .app(let id) = icone, r.applicationRequise != id { return }
            r.icone = icone
        }
    }

    /// Même convention que `Array.move(fromOffsets:toOffset:)` (la liste des Réglages). Les indices sont ceux de
    /// l'écran : ils sont traduits en identifiants AVANT une éventuelle relecture, puis retraduits sur la rangée
    /// relue (sans quoi le geste déplacerait un autre raccourci que celui que la personne a pris).
    func deplacer(de depart: IndexSet, vers arrivee: Int) {
        let deplaces = depart.compactMap { raccourcis.indices.contains($0) ? raccourcis[$0].id : nil }
        // `nil` : à la fin de la rangée.
        let devant = raccourcis.indices.contains(arrivee) ? raccourcis[arrivee].id : nil
        appliquer { rangee in
            let indices = deplaces.compactMap { id in rangee.firstIndex { $0.id == id } }
            guard indices.count == deplaces.count else { return .conflit(L("un de ces raccourcis n'est plus dans le fichier")) }
            var cible = rangee.count
            if let devant {
                guard let i = rangee.firstIndex(where: { $0.id == devant }) else {
                    return .conflit(L("le raccourci devant lequel tu le posais n'est plus dans le fichier"))
                }
                cible = i
            }
            rangee.move(fromOffsets: IndexSet(indices), toOffset: cible)
            return .fait
        }
    }

    private func modifier(_ id: UUID, _ f: @escaping (inout Raccourci) -> Void) {
        appliquer { rangee in
            guard let i = rangee.firstIndex(where: { $0.id == id }) else { return .conflit(L("ce raccourci n'est plus dans le fichier")) }
            f(&rangee[i])
            return .fait
        }
    }

    /// Ce qu'un geste a fait de la rangée.
    private enum Issue {
        case fait
        /// Le geste ne s'applique plus à cette rangée (le raccourci visé a disparu). Sur une rangée que rien n'a
        /// changée dehors, c'est un geste sans objet : rien n'est écrit, rien n'est dit.
        case conflit(String)
    }

    /// Un geste est une fonction de la rangée courante : si le fichier a changé dehors, il est relu d'abord et le
    /// geste se rejoue sur CETTE version. Ne s'y appliquant plus, il n'est pas fait et la version du dehors est
    /// gardée à côté.
    private func appliquer(_ geste: (inout [Raccourci]) -> Issue) {
        let dit = adopterLeFichierDuDehors()
        var neuve = raccourcis
        switch geste(&neuve) {
        case .fait:
            if dit { avertissement = ModificationExterne.ajouter(ModificationExterne.rejoue("raccourcis.json"), a: avertissement) }
            raccourcis = neuve
            enregistrer()
        case .conflit(let raison):
            guard dit else { return }
            let copie = ModificationExterne.garder(magasin.fichier, vers: magasin.fichierExterne)
            avertissement = ModificationExterne.ajouter(
                ModificationExterne.conflit("raccourcis.json", raison: raison, copie: copie ? magasin.fichierExterne.lastPathComponent : nil),
                a: avertissement)
        }
    }

    private func enregistrer() {
        do {
            let copie = copieAvantEcriture
            try magasin.ecrire(raccourcis, migrations: migrations, copierAvant: copie)
            // L'ancien fichier (illisible, lu avec des réserves, ou en tuiles) est copié à côté AVANT d'être
            // écrasé : la réserve devient cette phrase, qui dit où il est.
            if let copie { avertissement = L("L'ancien fichier est gardé à côté : \(copie.lastPathComponent).") }
            copieAvantEcriture = nil
            erreurEcriture = nil
            signatureLue = magasin.signature()
        } catch {
            erreurEcriture = L("Les raccourcis n'ont pas pu être enregistrés : \(error.localizedDescription)")
        }
    }
}
