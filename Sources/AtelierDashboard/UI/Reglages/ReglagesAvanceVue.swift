import SwiftUI
import AppKit
import MonitorEngine

// MARK: - Réglages > Avancé : la régénération horaire de services.yaml
//
// Un LaunchAgent (`regen-watchdog-yaml`) relance `regen_yaml.py` toutes les heures pour découvrir les nouveaux
// conteneurs et URL (NPM, Docker). Ce script Python vit HORS du dépôt, comme l'ancien helper de visibilité : il reste ici
// faute de remplaçant, et c'est dit. Depuis P4, l'étiquette et le script sont ceux du PRODUIT (`DecouverteServices`,
// déclarée par l'exécutable de l'atelier) : le cœur ne nomme plus ni l'un ni l'autre.
//
// Tout passe par `ProcessusBorne` (asynchrone, délai dur, environnement explicite). L'ancienne version lançait
// `launchctl list` en SYNCHRONE dans l'initialiseur d'état de la vue : un processus à chaque réévaluation du
// parent, avec une attente `waitUntilExit` sur le fil de l'interface (et un plantage constaté dans une
// capture hors écran).

struct ReglagesAvanceVue: View {
    /// `launchctl` et le script ; un test y met un faux exécuteur (aucun processus réel).
    var pilotage = PilotageRegeneration()
    /// `nil` tant que `launchctl` n'a pas répondu.
    @State private var charge: Bool?
    @State private var journal = ""
    /// Pourquoi le dernier geste sur l'interrupteur n'a pas été pris par launchd ; `nil` quand il l'a été.
    @State private var raisonBascule: String?
    @State private var enCours = false
    /// Recopié du service au premier affichage : Sparkle n'est pas observable.
    @State private var majAutomatiques = false
    /// Le montant dont on attend la page de paiement : ses boutons se grisent en attendant.
    @State private var donEnCours: Int?
    @State private var refusDon: String?

    var body: some View {
        PageReglages(titre: SectionReglages.avance.titre, sousTitre: SectionReglages.avance.resume) {
            if PilotageRegeneration.decouverte == nil {
                VStack(spacing: 18) {
                    if let service = MisesAJour.service { carteMisesAJour(service) }
                    carteListe
                    if let soutien = Soutien.courant { carteSoutien(soutien) }
                }
            } else {
                HStack(alignment: .top, spacing: 18) {
                    carteDecouverte
                    Spacer(minLength: 0)
                }
            }
        }
        // Le sablier de la régénération et la ligne de journal arrivent et repartent en fondu (audit H5), au-dessus des `if`.
        .porte(.reglagesBlocs, value: [enCours, !journal.isEmpty, raisonBascule != nil, refusDon != nil])
        .task { if PilotageRegeneration.decouverte != nil { charge = await pilotage.estCharge() } }
    }

    /// Un produit sans découverte (le produit public, P4) : la liste est son fichier, et c'est dit.
    private var carteListe: some View {
        let dossier = (IdentiteProduit.courante.dossierEtat.path as NSString).abbreviatingWithTildeInPath
        return CarteReglages {
            EtiquetteReglage(titre: L("Liste des services"))
            NoteReglage(texte: L("Les services à surveiller se lisent dans le fichier services.yaml du dossier \(dossier)."), dansCarte: true)
        }
    }

    private func carteMisesAJour(_ service: any ServiceMisesAJour) -> some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Mises à jour"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Version \(MisesAJour.version)"),
                               sous: MisesAJour.phrase(disponible: service.disponible, derniere: service.derniereRecherche))
            } droite: {
                BoutonReglage(titre: L("Rechercher")) { service.chercher() }.disabled(!service.disponible)
            }
            .reglage("avance.rechercherMaj")
            LigneReglage {
                NomSousReglage(nom: L("Rechercher automatiquement"), sous: L("Une fois par jour. Rien ne s'installe sans ton accord."))
            } droite: {
                InterrupteurReglage(estAllume: Binding(get: { majAutomatiques },
                                                       set: { majAutomatiques = $0; service.automatiques = $0 }),
                                    libelle: L("Rechercher automatiquement"))
                    .disabled(!service.disponible)
            }
            .reglage("avance.majAutomatiques")
        }
        .onAppear { majAutomatiques = service.automatiques }
    }

    private func carteSoutien(_ soutien: SoutienProduit) -> some View {
        let nom = IdentiteProduit.courante.nomAffiche
        return CarteReglages {
            EtiquetteReglage(titre: L("Soutenir \(nom)"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Faire un don"),
                               sous: refusDon ?? L("Une seule fois, pour aider à continuer. Paiement par Stripe, dans le navigateur."))
            } droite: {
                HStack(spacing: 8) {
                    ForEach(SoutienProduit.montants, id: \.self) { euros in
                        BoutonReglage(titre: "\(euros) €") {
                            donEnCours = euros
                            Task { refusDon = await soutien.donner(euros: euros); donEnCours = nil }
                        }
                        .disabled(donEnCours != nil)
                        .accessibilityLabel(L("Donner \(euros) €"))
                    }
                }
            }
            .reglage("avance.don")
        }
    }

    private var carteDecouverte: some View {
                CarteReglages {
                    EtiquetteReglage(titre: L("Liste des services"))
                    LigneReglage(premiere: true) {
                        // Grisé tant que launchd n'a pas répondu : la phrase le dit. Un geste que launchd n'a pas pris le dit aussi.
                        NomSousReglage(nom: L("Découvrir les nouveaux services toutes les heures"),
                                       sous: raisonBascule ?? (charge == nil
                                           ? L("Lecture de l'état de launchd…")
                                           : L("Relit le proxy et Docker, et ajoute à la liste les conteneurs et les adresses apparus.")),
                                       ambre: raisonBascule != nil, point: raisonBascule != nil)
                    } droite: {
                        InterrupteurReglage(estAllume: Binding(
                            get: { charge ?? false },
                            set: { nouveau in Task { await basculer(nouveau) } }
                        ), libelle: L("Découvrir les nouveaux services toutes les heures"))
                        .disabled(charge == nil || enCours)
                    }
                    .reglage("avance.regeneration")
                    LigneReglage {
                        NomSousReglage(nom: L("Découvrir maintenant"), sous: journal.isEmpty ? nil : journal)
                    } droite: {
                        HStack(spacing: 10) {
                            if enCours { ProgressView().controlSize(.small).apparition(.fondu) }
                            BoutonReglage(titre: L("Lancer")) { Task { await lancerMaintenant() } }
                                .disabled(enCours)
                        }
                    }
                    .reglage("avance.lancerMaintenant")
                    // Le chemin du script reste dit (c'est la page Avancé), mais en note, sous les gestes. La carte « À venir »
                    // qui listait des réglages inexistants est retirée : une promesse n'est pas un réglage.
                    NoteReglage(texte: L("Le script de découverte vit hors de l'application : \(PilotageRegeneration.decouverte?.script ?? "")."),
                                dansCarte: true)
                }
    }

    // MARK: Les gestes (la décision et les processus vivent dans `PilotageRegeneration`)

    private func basculer(_ actif: Bool) async {
        enCours = true
        defer { enCours = false }
        let issue = await pilotage.basculer(actif)
        charge = issue.charge
        raisonBascule = issue.raison
    }

    private func lancerMaintenant() async {
        enCours = true
        journal = L("Lancement…")
        defer { enCours = false }
        journal = await pilotage.lancerMaintenant()
    }
}

/// La découverte horaire des services d'un PRODUIT (P4) : l'étiquette de son LaunchAgent et son script (chemin tel qu'on le
/// dit, `~` compris). L'atelier déclare la sienne (`regen_yaml.py`, hors du dépôt) ; un produit sans découverte n'en déclare
/// pas, et la page Avancé dit que la liste est son fichier.
public struct DecouverteServices: Sendable, Equatable {
    public let etiquette: String
    public let script: String

    public init(etiquette: String, script: String) { self.etiquette = etiquette; self.script = script }
}

/// Ce qu'un produit déclare pour la découverte de ses services. Même branchement que `ListeDesUnites`.
public protocol DecouverteDuProduit {
    static var decouverteServices: DecouverteServices { get }
}

extension ProduitDashboard {
    /// La découverte du produit, nil = aucune.
    static var decouverteDuProduit: DecouverteServices? {
        ((ProduitDashboard.self as Any.Type) as? any DecouverteDuProduit.Type)?.decouverteServices
    }
}

/// La régénération horaire de services.yaml : `launchctl` (le LaunchAgent) et le script. Les processus passent par `executer`,
/// injecté : un test y met un faux (aucun `launchctl` réel, aucun script lancé).
struct PilotageRegeneration: Sendable {
    typealias Executeur = @Sendable (_ executable: URL, _ arguments: [String], _ environnement: [String: String],
                                     _ delai: TimeInterval) async throws -> SortieProcessus

    /// La découverte du PRODUIT (P4), nil = il n'en a pas (le produit public) : la page le dit au lieu de ses gestes.
    static let decouverte: DecouverteServices? = ProduitDashboard.decouverteDuProduit
    static var etiquette: String { decouverte?.etiquette ?? "" }
    static var plist: String { NSString(string: "~/Library/LaunchAgents/\(etiquette).plist").expandingTildeInPath }
    static var script: String { decouverte.map { NSString(string: $0.script).expandingTildeInPath } ?? "" }

    var executer: Executeur = { try await ProcessusBorne.executer(executable: $0, arguments: $1, environnement: $2, delai: $3) }

    private static var environnement: [String: String] {
        let parent = ProcessInfo.processInfo.environment
        return ["PATH": parent["PATH"] ?? "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "HOME": parent["HOME"] ?? NSHomeDirectory()]
    }

    func estCharge() async -> Bool {
        guard let sortie = try? await executer(URL(fileURLWithPath: "/bin/launchctl"), ["list", Self.etiquette],
                                               Self.environnement, 5) else { return false }
        return sortie.statut == 0
    }

    /// Charge ou décharge le LaunchAgent, puis relit ce que launchd a RETENU. `raison` dit pourquoi quand ce n'est pas ce qui a
    /// été demandé.
    func basculer(_ actif: Bool) async -> (charge: Bool, raison: String?) {
        var sortie: SortieProcessus?
        var erreur: String?
        do {
            sortie = try await executer(URL(fileURLWithPath: "/bin/launchctl"), [actif ? "load" : "unload", Self.plist],
                                        Self.environnement, 10)
        } catch {
            erreur = "\(error)"
        }
        let charge = await estCharge()
        return (charge, Self.raison(demande: actif, charge: charge, sortie: sortie, erreur: erreur))
    }

    /// WHY : `launchctl load` peut répondre 0 et écrire son échec sur stderr (« Load failed: 5 ») ; l'ancienne page ne parlait
    /// que d'un code non nul, et l'interrupteur revenait en arrière sans un mot. On compare ce qui est demandé à ce qui est relu.
    static func raison(demande: Bool, charge: Bool, sortie: SortieProcessus?, erreur: String?) -> String? {
        guard demande != charge else { return nil }
        if let ligne = sortie?.derniereLigneStderr { return "launchctl : \(ligne)" }
        if let erreur { return L("launchctl n'a pas pu être lancé : \(erreur)") }
        if !FileManager.default.fileExists(atPath: plist) {
            return L("Le fichier du LaunchAgent est absent : ~/Library/LaunchAgents/\(etiquette).plist.")
        }
        return demande ? L("launchd n'a pas chargé la découverte horaire.") : L("launchd n'a pas arrêté la découverte horaire.")
    }

    /// Lance le script une fois ; rend la phrase du journal (ses deux dernières lignes, ou la raison de l'échec).
    func lancerMaintenant() async -> String {
        do {
            // `env python3` : le Python de la personne a pyyaml, pas /usr/bin/python3.
            let sortie = try await executer(URL(fileURLWithPath: "/usr/bin/env"), ["python3", Self.script], Self.environnement, 120)
            let lignes = (sortie.texteStdout + sortie.texteStderr).split(separator: "\n").suffix(2)
            return lignes.isEmpty ? L("Terminé (code \(sortie.statut)).") : lignes.joined(separator: " · ")
        } catch ErreurProcessus.delai(let s) {
            return L("La régénération n'a pas fini en \(Int(s)) s : elle est arrêtée.")
        } catch {
            return L("Erreur : \(error)")
        }
    }
}
