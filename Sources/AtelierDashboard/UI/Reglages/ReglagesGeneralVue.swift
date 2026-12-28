import SwiftUI
import AppKit
import MonitorEngine

// Réglages > Général : démarrage et écran du mur. Le thème, le mode clair/sombre et le fond de l'ambiance sont dans Réglages >
// Thèmes : un réglage, un seul endroit.
//
// La planche montre ici d'autres lignes (le résumé du réveil, la ville) que le code n'a pas : elles ne sont PAS
// inventées. Cette page ne pose que ce que l'ancienne page réglait, dans la grammaire de la planche (PLAN §1.10, D-R2).

struct ReglagesGeneralVue: View {
    @Bindable var settings: SettingsStore
    /// L'ouverture à la connexion : ce que macOS a retenu (relu après chaque geste), jamais le dernier clic.
    @State private var demarrage: ModeleDemarrage
    @State private var ecrans: [EcranBranche]
    @State private var choixEcran: ChoixEcran
    private let ecransInjectes: Bool

    /// `serviceOuverture` et `ecrans` : macOS dans la vraie fenêtre, des faux dans les tests et les captures.
    init(settings: SettingsStore, serviceOuverture: (any ServiceOuverture)? = nil, ecrans: [EcranBranche]? = nil) {
        self.settings = settings
        _demarrage = State(initialValue: ModeleDemarrage(service: serviceOuverture ?? ServiceOuvertureSysteme()))
        _ecrans = State(initialValue: ecrans ?? EcranBranche.branches())
        _choixEcran = State(initialValue: ecrans == nil ? .lire() : .auto)
        ecransInjectes = ecrans != nil
    }

    private func choisirLEcran(_ id: String) {
        choixEcran = .depuis(idDOption: id, branches: ecrans)
        guard !ecransInjectes else { return }
        choixEcran.ecrire()
        NotificationCenter.default.post(name: ChoixEcran.change, object: nil)
    }

    var body: some View {
        PageReglages(titre: SectionReglages.general.titre, sousTitre: SectionReglages.general.resume) {
            HStack(alignment: .top, spacing: 18) {
                CarteReglages {
                    EtiquetteReglage(titre: L("Démarrage"))
                    let plan = demarrage.plan
                    LigneReglage(premiere: true) {
                        // La phrase dit ce que macOS retient quand ce n'est pas ce qu'on a demandé : un refus, un accord en
                        // attente, une copie hors application. Sinon, rien.
                        NomSousReglage(nom: L("Lancer au démarrage de la session"), sous: plan.phrase, ambre: plan.ambre, point: plan.ambre)
                    } droite: {
                        HStack(spacing: 8) {
                            if plan.ouvrirReglages {
                                BoutonReglage(titre: L("Ouvrir les Réglages Système")) { demarrage.ouvrirReglagesSysteme() }
                            }
                            InterrupteurReglage(estAllume: Binding(get: { plan.allume }, set: { demarrage.basculer($0) }),
                                                libelle: L("Lancer au démarrage de la session"))
                                .disabled(!plan.actif)
                        }
                    }
                    .reglage("general.autostart")
                    LigneReglage {
                        NomSousReglage(nom: L("Écran du mur"), sous: L("Le mur s'y met tout seul, en plein écran."))
                    } droite: {
                        MenuReglage(options: choixEcran.options(ecrans), choix: Binding(get: { choixEcran.idDOption }, set: choisirLEcran),
                                    libelle: L("Écran du mur"))
                    }
                    .reglage("general.ecran")
                    LigneReglage {
                        NomSousReglage(nom: L("Garder l'écran du mur allumé"), sous: L("L'écran ne se met jamais en veille."))
                    } droite: {
                        InterrupteurReglage(estAllume: $settings.keepDisplayAwake, libelle: L("Garder l'écran du mur allumé"))
                    }
                    .reglage("general.keepDisplayAwake")
                }
            }
        }
        // Revenir des Réglages Système (l'accord vient d'y être donné) : l'interrupteur relit macOS.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in demarrage.relire() }
        // Un écran branché ou débranché pendant que la page est ouverte.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            if !ecransInjectes { ecrans = EcranBranche.branches(); choixEcran = .lire() }
        }
    }
}
