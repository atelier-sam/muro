import AppKit
import Observation

/// L'app est-elle regardée ? Une seule réponse pour tout le mur, et la seule porte des boucles qui l'alimentent.
///
/// Pourquoi (23/11, banc `cache` : l'app cachée tenait 2,9 % de processeur en moyenne, pic de 10,8 % sur 10 s, pour un
/// budget de 0,5 %, §1.8) : seules les ANIMATIONS lisaient l'occlusion (`animationsVivantes`). Les boucles de DONNÉES du
/// mur (le lecteur toutes les 3 s avec son `osascript` et la capture audio, les sources toutes les 10 s, les plugins
/// toutes les 5 s, le relevé des agents toutes les 10 s, le battement des alertes à 1 s) ne la lisaient pas : elles
/// lançaient des processus et réveillaient le fil principal pour un écran que personne ne voit.
///
/// Règle : une boucle du mur passe par `boucler`. Occultée, elle s'arrête sans minuterie (aucune échéance en attente, pas
/// de réveil), ou, quand son travail doit continuer pour une raison qu'on nomme, elle passe à une veille lente.
/// Au retour à l'écran elle repart AUSSITÔT par un tour, sans attendre la fin d'une période. `GardeCpuMurTests` garde
/// qu'aucune boucle du mur ne dort sans passer par ici.
///
/// Ce qui ne passe PAS par ici, et continue caché : le moteur de surveillance (`MonitorEngine` : sondes, machine à
/// états, alertes Telegram), la lecture du drapeau d'ouverture du gestionnaire de secrets et la garde du rendu, qui sont des tâches de l'app
/// (`AtelierDashboardApp`) et non du mur. L'alerte vit dans le moteur, jamais dans une vue.
/// `package` depuis P2d (la présence partagée et `boucler`) : les boucles des sessions (module privé des sessions) passent par la
/// même porte que celles du mur.
@MainActor
@Observable
public final class PresenceApp {
    /// Le même pour tout le mur : un seul abonné à la notification du système.
    public static let partage = PresenceApp()

    /// Vrai tant que la fenêtre est (en partie) visible. Vrai au départ : l'app qui se lance dessine, et la première
    /// notification d'occlusion corrige (c'est le comportement de `PagedDashboard` avant ce fichier).
    public private(set) var visible: Bool

    /// Ce que fait une boucle quand l'app est occultée.
    public enum Cache: Equatable, Sendable {
        /// Rien : pas de tour, pas de minuterie. Le défaut, pour tout ce qui ne sert qu'à l'affichage.
        case suspendu
        /// Un tour tous les `Duration` : un travail qui garde un effet hors de l'écran (une notification d'incident).
        case veille(Duration)
    }

    @ObservationIgnored private var attentes: [Int: (visible: Bool, suite: CheckedContinuation<Void, Never>)] = [:]
    /// Les minuteries des attentes qui en ont une (`auPlus`), par numéro d'attente.
    @ObservationIgnored private var echeances: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var suivante = 0
    @ObservationIgnored private var abonnement: NSObjectProtocol?

    init(visible: Bool = true) { self.visible = visible }

    // MARK: Source de vérité

    /// Branche la notification d'occlusion de l'app (idempotent). `lire` est la porte de test.
    func surveiller(centre: NotificationCenter = .default,
                    lire: @escaping @MainActor () -> Bool = { NSApp?.occlusionState.contains(.visible) ?? true }) {
        guard abonnement == nil else { return }
        abonnement = centre.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.poser(visible: lire()) }
        }
    }

    /// Pose l'état. Idempotent : une valeur identique ne réveille rien. Réveille les boucles qui attendent CETTE valeur.
    func poser(visible nouveau: Bool) {
        guard nouveau != visible else { return }
        visible = nouveau
        for (id, attente) in attentes where attente.visible == nouveau {
            attentes[id] = nil
            attente.suite.resume()
        }
    }

    // MARK: Attendre

    /// Rend la main aussitôt si la visibilité est déjà `etat`, sinon attend qu'elle le devienne. Sans `auPlus`, aucune
    /// minuterie : la tâche dort sur une continuation, que seul `poser` ou l'annulation réveille. Avec `auPlus`, une
    /// échéance (UNE minuterie, retirée dès que la tâche repart) la réveille au plus tard à ce délai.
    /// `package` depuis P2e : la carte Serveur (unité privée) y dort app occultée.
    public func attendre(visible etat: Bool, auPlus delai: Duration? = nil) async {
        guard visible != etat else { return }
        let id = suivante
        suivante += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { (suite: CheckedContinuation<Void, Never>) in
                if visible == etat || Task.isCancelled { suite.resume(); return }
                attentes[id] = (etat, suite)
                if let delai {
                    echeances[id] = Task { [weak self] in
                        try? await Task.sleep(for: delai)
                        self?.annuler(id)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.annuler(id) }
        }
        echeances.removeValue(forKey: id)?.cancel()
    }

    /// Réveille l'attente `id` si elle dort encore (échéance atteinte, ou tâche annulée).
    private func annuler(_ id: Int) {
        guard let attente = attentes.removeValue(forKey: id) else { return }
        attente.suite.resume()
    }

    /// Dort `duree`, et se réveille AVANT si la visibilité devient `jusqua` (retour à l'écran, ou occultation).
    private func dormir(_ duree: Duration, jusqua: Bool) async {
        await attendre(visible: jusqua, auPlus: duree)
    }

    /// Nombre de tâches endormies sur une continuation en attendant un changement de visibilité (porte de test : une
    /// boucle occultée dort ici, et nulle part ailleurs).
    var attendants: Int { attentes.count }

    /// Nombre d'échéances (minuteries) en cours. Zéro quand toutes les boucles sont suspendues : c'est la preuve qu'une
    /// app occultée n'a aucune minuterie du mur en attente.
    var echeancesEnCours: Int { echeances.count }

    // MARK: La boucle du mur

    /// Une boucle du mur : `travail`, puis `periode` de sommeil, tant que la tâche n'est pas annulée.
    ///
    /// - Visible : un tour toutes les `periode`.
    /// - Occultée, `.suspendu` : le sommeil en cours est coupé, la tâche s'endort sur une continuation (aucune minuterie)
    ///   et `auCache` est appelé UNE fois pour rendre ce que le tour tenait (la capture audio, par exemple).
    /// - Occultée, `.veille(d)` : un tour toutes les `d` seulement.
    /// - Retour à l'écran : le sommeil est coupé et le tour part aussitôt (l'état est relu une fois, tout de suite).
    public func boucler(periode: Duration, cache: Cache = .suspendu, auCache: @MainActor () -> Void = {},
                 travail: @MainActor () async -> Void) async {
        var cacheSignale = false
        while !Task.isCancelled {
            if !visible {
                if !cacheSignale { cacheSignale = true; auCache() }
                if case .suspendu = cache {
                    await attendre(visible: true)
                    continue
                }
            } else {
                cacheSignale = false
            }
            await travail()
            guard !Task.isCancelled else { return }
            if visible {
                await dormir(periode, jusqua: false)           // coupé net si l'app est occultée pendant ce temps
            } else if case .veille(let veille) = cache {
                await dormir(veille, jusqua: true)             // coupé net au retour à l'écran
            }
            // Occultée et `.suspendu` (occultation PENDANT le tour) : le haut de la boucle endort la tâche.
        }
    }
}
