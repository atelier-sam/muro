import SwiftUI
import MonitorEngine
import AppKit

// MARK: - Réglages > Notifications : UNE seule section (l'ancien onglet et l'ancienne section se
// doublaient). Les notifications macOS d'abord, puis le bot Telegram : destinataire, événements, essai.
//
// Le TOKEN du bot n'est PAS ici : il n'a qu'une maison, la ligne « Telegram » de Réglages > Connexions (Keychain, puis
// environnement, puis source de secrets). Un champ ici l'aurait écrit dans UserDefaults, un plist en clair (règle : jamais un
// secret en clair dans un fichier). Cette vue ne manie que l'identifiant du chat (pas un secret), les événements et l'essai.

struct ReglagesNotificationsVue: View {
    @Bindable var reglages: SettingsStore
    /// L'identifiant du chat à montrer. Par défaut : le vrai (UserDefaults, environnement, source de secrets).
    /// Les captures y mettent une valeur FICTIVE : le gestionnaire de secrets n'est jamais lancé pour une capture.
    var identifiantChat: @Sendable () async -> String = { await TelegramSettings.lireChatId() }
    /// Ce que macOS permet ; le vrai centre dans la fenêtre, un faux dans les tests et les captures.
    @State private var notifsMac: ModeleNotificationsMac
    @State private var settings = TelegramSettings.shared
    @State private var chatDraft: String = ""
    @State private var saveMsg: String?
    @State private var testInFlight = false
    @State private var testResult: (Bool, String)?

    init(reglages: SettingsStore, identifiantChat: (@Sendable () async -> String)? = nil,
         centreNotifications: (any CentreNotificationsMac)? = nil) {
        self.reglages = reglages
        if let identifiantChat { self.identifiantChat = identifiantChat }
        _notifsMac = State(initialValue: ModeleNotificationsMac(centre: centreNotifications ?? CentreNotificationsSysteme()))
    }

    var body: some View {
        PageReglages(titre: SectionReglages.notifications.titre, sousTitre: SectionReglages.notifications.resume) {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) {
                    surCeMac
                    destinataire
                }
                evenements
            }
        }
        // « enregistré » et le résultat du message test arrivent et repartent en fondu (audit H5) : la porte est sur la
        // page, au-dessus des `if`.
        .porte(.reglagesBlocs, value: [saveMsg != nil, testResult != nil, testInFlight])
        .task { await loadChatId() }
        .task { await notifsMac.lire() }
        // Allumer sans l'accord de macOS ne notifierait rien : l'accord est demandé tout de suite (`notifierAllume`).
        .onChange(of: reglages.notifyIncidents) { _, on in if on { Task { await notifsMac.notifierAllume() } } }
        // Revenir des Réglages Système (l'accord vient d'y être rendu) : la ligne relit macOS.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await notifsMac.lire() }
        }
    }

    // MARK: Sur ce Mac

    private var surCeMac: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Sur ce Mac"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Notifier quand un service tombe"))
            } droite: {
                InterrupteurReglage(estAllume: $reglages.notifyIncidents, libelle: L("Notifier quand un service tombe"))
            }
            .reglage("notifications.incidents")
            let plan = notifsMac.plan(notifier: reglages.notifyIncidents)
            LigneReglage {
                NomSousReglage(nom: L("Notifications macOS"), sous: plan.phrase, ambre: plan.ambre, point: plan.ambre)
            } droite: {
                switch plan.bouton {
                case .autoriser?:
                    BoutonReglage(titre: L("Autoriser…")) { Task { await notifsMac.autoriser() } }
                case .ouvrirReglagesSysteme?:
                    BoutonReglage(titre: L("Ouvrir les Réglages Système")) { Task { await notifsMac.autoriser() } }
                case nil:
                    EmptyView()
                }
            }
            .reglage("notifications.autoriser")
        }
    }

    // MARK: Le destinataire Telegram

    private var destinataire: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Destinataire des alertes Telegram"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Identifiant du chat"))
            } droite: {
                ChampReglage(indication: L("Donné par @userinfobot"), texte: $chatDraft, chasseFixe: true, largeur: 230) { saveChatId() }
            }
            .reglage("notifications.chatId")
            LigneReglage {
                if let phrase = phraseEtat {
                    NomSousReglage(nom: phrase.nom, sous: phrase.texte, ambre: phrase.probleme, point: phrase.probleme)
                } else {
                    Color.clear.frame(height: 1)
                }
            } droite: {
                HStack(spacing: 8) {
                    if testInFlight { ProgressView().controlSize(.small).apparition(.fondu) }
                    BoutonReglage(titre: L("Envoyer un message test")) { envoyerLeTest() }
                        .disabled(testInFlight)
                        .reglage("notifications.test")
                    BoutonReglage(titre: L("Enregistrer"), style: .plein) { saveChatId() }
                        .reglage("notifications.enregistrer")
                }
            }
            LigneReglage {
                NomSousReglage(nom: L("Où se règle le reste"),
                               sous: L("L'identifiant compte dès l'enregistrement, sans rien relancer. Le jeton du bot se saisit dans Connexions, ligne Telegram : il reste dans le trousseau du Mac."))
            } droite: { EmptyView() }
        }
    }

    /// Ce que le dernier geste a dit : le résultat de l'essai prime sur « enregistré ».
    private var phraseEtat: (nom: String, texte: String, probleme: Bool)? {
        if let (ok, msg) = testResult { return (L("Message test"), msg, !ok) }
        if let msg = saveMsg { return (L("Identifiant du chat"), msg, false) }
        return nil
    }

    // MARK: Les événements

    private var evenements: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Événements à notifier"))
            LignesReglage(elements: EvenementsAlertes.proposes) { event, premiere, _ in
                let _ = settings.version  // re-render sur toggle
                LigneReglage(premiere: premiere) {
                    NomSousReglage(nom: event.label)
                } droite: {
                    InterrupteurReglage(estAllume: Binding(
                        get: { settings.isEnabled(event) },
                        set: { settings.setEnabled(event, $0) }
                    ), libelle: event.label)
                }
                .reglage(ReglageId("notifications.evenement.\(event.id)"))
            }
            LigneReglage {
                NomSousReglage(nom: L("Ce que ça change"),
                               sous: L("Un événement éteint n'est plus envoyé sur Telegram. Le reste ne change pas : une même alerte n'est jamais répétée trop tôt, et plusieurs services tombés ensemble font un seul message."))
            } droite: { EmptyView() }
        }
    }

    // MARK: Les gestes

    /// Asynchrone : l'identifiant vient parfois du gestionnaire de secrets, jamais lu sur le fil principal.
    private func loadChatId() async {
        chatDraft = await identifiantChat()
    }

    private func saveChatId() {
        let net = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.chatId = net
        saveMsg = Self.phraseEnregistrement(saisie: net, heure: Date().formatted(date: .omitted, time: .shortened))
        // Vidé : c'est l'identifiant du gestionnaire de secrets (ou de l'environnement) qui sert désormais ; le champ le montre.
        if net.isEmpty { Task { await loadChatId() } }
    }

    /// WHY (audit des réglages du 30/11) : un champ vidé disait « Sauvegardé » alors que les alertes partaient toujours vers
    /// l'identifiant du gestionnaire de secrets (le vide en préférences n'efface rien, cette source prend le relais). La phrase dit ce qui sert.
    static func phraseEnregistrement(saisie: String, heure: String) -> String {
        saisie.isEmpty
            ? L("Effacé ici · \(heure). Celui du gestionnaire de secrets sert à la place, s'il y en a un.")
            : L("Sauvegardé · \(heure)")
    }

    private func envoyerLeTest() {
        testInFlight = true
        testResult = nil
        Task {
            // Sauve d'abord si l'utilisateur a tapé sans valider
            saveChatId()
            let res = await settings.sendTestMessage()
            await MainActor.run {
                testResult = res
                testInFlight = false
            }
        }
    }
}
