import SwiftUI
import AppKit
import os
import MonitorEngine

/// Garde du rendu du texte : l'app se répare seule quand ses textes sortent vides.
///
/// Symptôme (28/09 et 12/10) : heure, titres, paroles, capsules VIDES, leur place réservée, les données
/// justes. Cause mesurée le 12/10 : la police perdait son fichier (cf. `Fonts`). La lecture en
/// mémoire supprime cette cause ; cette garde couvre ce qu'on n'a pas mesuré (le 28/09, une purge du
/// cache de rastérisation sous pression mémoire avait été supposée, jamais prouvée). 12/10 :
/// « je veux au moins que ça puisse automatiquement se réparer s'il faut ».
///
/// Chaque minute, un texte témoin est dessiné hors écran, à une taille qui change à chaque tour
/// (tracé neuf, pas un glyphe déjà en cache), dans la police de l'app. S'il sort sans un seul pixel
/// d'encre : 1er échec → réenregistrer les polices (CoreText rouvre leurs fichiers) ; 2e d'affilée → quitter
/// proprement, le relanceur du produit rouvre l'app en 30 s au plus (c'est
/// ce qui a réparé le 28/09 et le 12/10). Sans relanceur actif (pause de dev, agent absent), on ne
/// quitte jamais : un mur vide vaut mieux qu'un mur noir.
///
/// ÉCRAN EN VEILLE (08/11) : la garde a relancé l'app cinq fois en une nuit pour rien. `ImageRenderer` rend
/// un texte vide pendant que l'écran dort, et les polices n'ont rien perdu (le témoin revient seul à la
/// première mesure après le réveil). Mesure sur `pmset -g log` et `rendu.log` du 02 au 08/11 : 31 des 33
/// témoins vides tombent écran ÉTEINT, alors que l'écran n'est éteint que 63 % du temps. Donc, pendant la
/// veille des écrans et 120 s après le réveil, la garde NE MESURE PAS : une mesure sautée n'est ni un échec
/// ni un succès, et le compte d'échecs d'affilée repart à zéro. Un vrai échec écran allumé relance toujours.
enum GardeRendu {
    enum Geste: Equatable { case rien, reenregistrer, relancer }

    /// Ce qu'a donné un tour de garde.
    enum Issue: Equatable {
        /// Pas de mesure : écran en veille ou réveil récent. Ni échec ni succès.
        case suspendue
        /// Rendu impossible (`nil`) : pas une preuve de texte vide, le compte ne bouge pas.
        case illisible
        case dessine
        case vide
    }

    struct Bilan: Equatable {
        var echecs: Int
        var geste: Geste
        var issue: Issue
    }

    /// Délai après le réveil de l'écran pendant lequel on ne mesure pas encore (le rendu se rétablit).
    static let graceApresReveil: Duration = .seconds(120)

    /// PUR : la garde doit-elle mesurer maintenant ? `depuisReveil` = temps écoulé depuis le dernier réveil
    /// de l'écran observé par la garde, `nil` si l'écran n'a pas dormi depuis son lancement.
    static func doitMesurer(ecranEndormi: Bool, depuisReveil: Duration?, grace: Duration = graceApresReveil) -> Bool {
        if ecranEndormi { return false }
        guard let depuisReveil else { return true }
        return depuisReveil >= grace
    }

    /// PUR : un tour complet de la garde. Le témoin (`temoin`) n'est évalué QUE si l'on mesure : pendant la
    /// veille on ne dessine rien du tout. Une mesure sautée remet le compte d'échecs à zéro (le premier
    /// échec après le réveil est un premier échec, pas le second d'une série interrompue par la nuit).
    static func tour(echecs: Int, ecranEndormi: Bool, depuisReveil: Duration?,
                     temoin: () -> Bool?, relanceurActif: () -> Bool) -> Bilan {
        guard doitMesurer(ecranEndormi: ecranEndormi, depuisReveil: depuisReveil) else {
            return Bilan(echecs: 0, geste: .rien, issue: .suspendue)
        }
        switch temoin() {
        case nil:
            return Bilan(echecs: echecs, geste: .rien, issue: .illisible)
        case true?:
            return Bilan(echecs: 0, geste: .rien, issue: .dessine)
        case false?:
            let n = echecs + 1
            return Bilan(echecs: n, geste: decider(echecsConsecutifs: n, relanceurActif: relanceurActif()), issue: .vide)
        }
    }

    /// PUR : que faire après `echecs` témoins vides d'affilée.
    static func decider(echecsConsecutifs echecs: Int, relanceurActif: Bool) -> Geste {
        switch echecs {
        case ...0: return .rien
        case 1:    return .reenregistrer
        default:   return relanceurActif ? .relancer : .reenregistrer
        }
    }

    /// Tailles parcourues tour à tour : jamais deux fois la même d'affilée, pour que le témoin
    /// demande un tracé neuf plutôt qu'un glyphe déjà rastérisé (le défaut épargnait ceux-là).
    static let tailles: [CGFloat] = [19, 23, 29, 37, 47, 61]

    /// Nombre de pixels portant de l'encre (alpha non nul).
    static func pixelsEncres(_ image: CGImage) -> Int {
        let l = image.width, h = image.height
        guard l > 0, h > 0 else { return 0 }
        var octets = [UInt8](repeating: 0, count: l * h * 4)
        let dessine = octets.withUnsafeMutableBytes { tampon -> Bool in
            guard let ctx = CGContext(data: tampon.baseAddress, width: l, height: h, bitsPerComponent: 8,
                                      bytesPerRow: l * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: l, height: h))
            return true
        }
        guard dessine else { return 0 }
        return stride(from: 3, to: octets.count, by: 4).reduce(0) { $0 + (octets[$1] > 0 ? 1 : 0) }
    }

    /// Le témoin se dessine-t-il ? `nil` = rendu impossible (pas une preuve de texte vide : on ne
    /// compte pas d'échec, on ne relance jamais l'app sur une absence de mesure).
    @MainActor static func texteSeDessine(taille: CGFloat) -> Bool? {
        let temoin = Text("Hg 08:42 é").font(Typo.sans(taille, weight: .semibold))
            .foregroundStyle(Color.black).fixedSize().padding(4)
        let r = ImageRenderer(content: temoin)
        r.scale = 1
        guard let image = r.cgImage else { return nil }
        return pixelsEncres(image) > 0
    }

    /// Le relanceur rouvrira-t-il l'app si elle quitte ?
    static func relanceurActif(maison: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let fm = FileManager.default
        // Le relanceur du PRODUIT (`<identifiant>-watch`, P4) : le produit public n'en installe aucun, il ne quitte donc jamais.
        let agent = maison.appending(path: "Library/LaunchAgents/\(IdentiteProduit.courante.identifiantPaquet)-watch.plist")
        let pause = maison.appending(path: ".atelier-dashboard-nowatch")
        return fm.fileExists(atPath: agent.path) && !fm.fileExists(atPath: pause.path)
    }

    /// Tous les écrans en ligne dorment-ils ? Les notifications donnent l'instant exact, mais une app
    /// RELANCÉE pendant la veille (c'est ce qu'a fait la garde cinq fois le 08/11) n'a jamais reçu
    /// `screensDidSleep` : sans cette relecture elle repartirait en croyant l'écran allumé. Aucun écran
    /// listé ou liste illisible : faux, on mesure (une garde aveugle par erreur est pire qu'une mesure en trop).
    static func tousLesEcransDorment() -> Bool {
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &n) == .success, n > 0 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        guard CGGetOnlineDisplayList(n, &ids, &n) == .success, n > 0 else { return false }
        return ids.prefix(Int(n)).allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }

    private static let journal = IdentiteProduit.journal("rendu")

    /// Trace durable (une ligne par événement) pour mesurer la fréquence du défaut.
    static func journaliser(_ message: String) {
        journal.error("\(message, privacy: .public)")
        let dossier = IdentiteProduit.courante.dossierJournaux
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let fichier = dossier.appending(path: "rendu.log")
        let ligne = Data("\(Date().ISO8601Format()) \(message)\n".utf8)
        if let h = try? FileHandle(forWritingTo: fichier) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: ligne)
        } else {
            try? ligne.write(to: fichier)
        }
    }

    @MainActor static func boucle(intervalle: Duration = .seconds(60), veille: SuiviVeille = SuiviVeille()) async {
        var echecs = 0
        var tour = 0
        veille.demarrer()
        defer { veille.arreter() }
        while !Task.isCancelled {
            try? await Task.sleep(for: intervalle)
            veille.relire()
            let taille = tailles[tour % tailles.count]
            let bilan = Self.tour(echecs: echecs, ecranEndormi: veille.etat.endormi, depuisReveil: veille.depuisReveil(),
                                  temoin: { texteSeDessine(taille: taille) }, relanceurActif: { relanceurActif() })
            if bilan.issue != .suspendue { tour += 1 }   // la taille ne tourne qu'aux vraies mesures
            if bilan.issue == .dessine && echecs > 0 { journaliser("texte témoin revenu après \(echecs) échec(s)") }
            echecs = bilan.echecs
            let fenetre = " ; fenêtre visible : " + ((NSApp?.occlusionState.contains(.visible) ?? true) ? "oui" : "non")
            switch bilan.geste {
            case .rien:
                break
            case .reenregistrer:
                journaliser("texte témoin VIDE (\(Int(taille)) pt, échec \(echecs)) : réenregistrement des polices"
                            + (echecs > 1 ? " — relanceur inactif, pas de relance" : "") + fenetre)
                Fonts.reenregistrer()
            case .relancer:
                journaliser("texte témoin VIDE (\(Int(taille)) pt, échec \(echecs)) : l'app quitte, le relanceur la rouvre" + fenetre)
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

/// PUR : l'état de veille des écrans tel que la garde le voit. Il est nourri par deux sources (les
/// notifications, puis la relecture du système à chaque tour) qui disent la même chose : `observer` est
/// idempotent et ne renvoie une transition que quand l'état change, donc une seule ligne de journal par
/// veille et par réveil.
struct VeilleEcran: Equatable {
    enum Transition: Equatable { case veille, reveil }

    private(set) var endormi = false
    private(set) var reveilA: ContinuousClock.Instant?

    mutating func observer(endormi nouveau: Bool, a instant: ContinuousClock.Instant) -> Transition? {
        guard nouveau != endormi else { return nil }
        endormi = nouveau
        if nouveau {
            reveilA = nil
            return .veille
        }
        reveilA = instant
        return .reveil
    }

    /// Temps écoulé depuis le dernier réveil observé (horloge monotone : un changement d'heure ne bloque
    /// pas la garde), `nil` si l'écran n'a pas dormi depuis le lancement de l'app.
    func depuisReveil(a instant: ContinuousClock.Instant) -> Duration? {
        reveilA.map { instant - $0 }
    }
}

/// Suit la veille des écrans pour la garde : notifications `NSWorkspace` (même schéma que
/// `SleepObserver`, qui suit la veille du SYSTÈME), plus la relecture de `GardeRendu.tousLesEcransDorment`.
@MainActor final class SuiviVeille {
    private(set) var etat = VeilleEcran()
    private var observateurs: [NSObjectProtocol] = []
    private let horloge = ContinuousClock()
    private let lire: @MainActor () -> Bool
    private let noter: @MainActor (String) -> Void

    init(lire: @escaping @MainActor () -> Bool = { GardeRendu.tousLesEcransDorment() },
         noter: @escaping @MainActor (String) -> Void = { GardeRendu.journaliser($0) }) {
        self.lire = lire
        self.noter = noter
    }

    func demarrer() {
        let centre = NSWorkspace.shared.notificationCenter
        observateurs = [
            centre.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.observer(endormi: true) }
            },
            centre.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.observer(endormi: false) }
            },
        ]
        relire()
    }

    func arreter() {
        let centre = NSWorkspace.shared.notificationCenter
        for o in observateurs { centre.removeObserver(o) }
        observateurs.removeAll()
    }

    /// Relit l'état réel du système (sert aussi à rattraper une notification manquée).
    func relire() { observer(endormi: lire()) }

    func depuisReveil() -> Duration? { etat.depuisReveil(a: horloge.now) }

    func observer(endormi: Bool) {
        switch etat.observer(endormi: endormi, a: horloge.now) {
        case .veille?: noter("mesure suspendue : écran en veille")
        case .reveil?: noter("mesure reprise dans \(Int(GardeRendu.graceApresReveil.components.seconds)) s")
        case nil: break
        }
    }
}
