// HotKey.swift
//
// Raccourci GLOBAL ⌥⌘P → « chercher un projet » sur le mur (page Agents, champ actif), par Carbon
// `RegisterEventHotKey`. Il n'y a plus de fenêtre Projets (06/11 : « Je ne veux pas de fenêtre ! »).
// Choix : pas de droit « Accessibilité » (contrairement à `NSEvent.addGlobalMonitorForEvents`) et
// pas de dépendance (KeyboardShortcuts) pour ~40 lignes.
//
// Le gestionnaire de secrets n'a PAS de raccourci ici : son application possède déjà le sien (⌃⌥⌘C, dépôt du gestionnaire,
// `RaccourciGlobal`) ; un second pour la même action se disputerait la touche. Le mur a son bouton.
//
// Un échec d'enregistrement (combinaison déjà prise par une autre app) ne se tait JAMAIS : phrase
// dans le journal, en bandeau de la page Agents et dans un toast — sinon la personne presserait un raccourci
// qui ne répond pas, sans savoir pourquoi.

import AppKit
import SwiftUI
import Carbon.HIToolbox
import OSLog
import MonitorEngine

struct ErreurRaccourci: Error, Equatable {
    let statut: OSStatus
    /// La combinaison (« ⌥⌘P ») et ce qu'elle fait, déclarés par l'unité qui la demande (`RaccourciGlobalUnite`).
    let combinaison: String
    let effet: String

    /// Phrase affichable. -9878 (`eventHotKeyExistsErr`) est de loin le cas réel : une autre
    /// application a déjà pris la combinaison.
    var phrase: String {
        switch statut {
        case OSStatus(eventHotKeyExistsErr):
            L("Le raccourci \(combinaison) est déjà utilisé par une autre application : \(effet).")
        case OSStatus(eventHotKeyInvalidErr):
            L("Le raccourci \(combinaison) est refusé par macOS (combinaison invalide).")
        default:
            L("Le raccourci \(combinaison) n'a pas pu être enregistré (code macOS \(statut)).")
        }
    }
}

/// Le raccourci clavier global que demande une unité (`UniteDashboard.raccourciGlobal`, ⌥⌘P aujourd'hui) : un seul,
/// enregistré par Carbon. Sans unité qui le demande, rien n'est enregistré.
@MainActor
enum RaccourciGlobalDuMur {
    private static var reference: EventHotKeyRef?
    private static var gestionnaire: EventHandlerRef?
    private static let journal = IdentiteProduit.journal("raccourci")

    /// 'ASDP' — signature propre à l'app, pour ne pas confondre nos événements avec d'autres.
    private static let signature: OSType = 0x4153_4450

    /// Idempotent : un second appel (la scène peut réapparaître) ne ré-enregistre pas.
    static func enregistrer() -> Result<Void, ErreurRaccourci> {
        if reference != nil { return .success(()) }
        guard let demande = RegistreUnites.raccourciGlobal else { return .success(()) }
        let combinaison = demande.combinaison
        func erreur(_ statut: OSStatus) -> ErreurRaccourci {
            ErreurRaccourci(statut: statut, combinaison: combinaison, effet: demande.effet)
        }

        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Callback C : pas de capture possible, on repasse par le thread principal (et par le registre : l'action de
        // l'unité ne se capture pas non plus).
        let installation = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in RegistreUnites.raccourciGlobal?.action() }
            return noErr
        }, 1, &type, nil, &gestionnaire)
        guard installation == noErr else {
            journal.error("InstallEventHandler a échoué : \(installation)")
            return .failure(erreur(installation))
        }

        let id = EventHotKeyID(signature: signature, id: 1)
        let statut = RegisterEventHotKey(demande.touche, demande.modificateurs, id,
                                         GetApplicationEventTarget(), 0, &reference)
        guard statut == noErr else {
            if let g = gestionnaire { RemoveEventHandler(g); gestionnaire = nil }
            reference = nil
            journal.error("RegisterEventHotKey(\(combinaison, privacy: .public)) a échoué : \(statut)")
            return .failure(erreur(statut))
        }
        journal.info("Raccourci \(combinaison, privacy: .public) enregistré.")
        return .success(())
    }
}

// MARK: - Amener le mur devant, sur une page (⌥⌘P « chercher un projet », bouton « Projets » de la barre des menus)

/// Amène le mur devant et sur `page`, par une notification que le carrousel écoute pour changer de page. Ce que l'unité
/// prépare (le clavier dans son champ) est posé par elle AVANT, dans son modèle : le mur neuf le consomme en apparaissant
/// (`PageDuCarrousel.demandeeEnAttente`).
/// `package` depuis P2d : « Chercher un projet » (l'unité agents, module privé des sessions) amène le mur sur sa page.
@MainActor
public enum AmenerLeMur {
    public static func surLaPage(_ page: DashPage, geste: String) {
        NSApp.activate(ignoringOtherApps: true)
        if let mur = FenetreMurale.fenetre, mur.isVisible || mur.isMiniaturized {
            if mur.isMiniaturized { mur.deminiaturize(nil) }
            Fenetres.montrer(mur)
        } else if let rouvrir = FenetreMurale.rouvrir {
            // Fenêtre fermée (⌘W, l'app vit par la barre des menus) : avant la fenêtre Projets, ⌥⌘P
            // montrait toujours quelque chose ; le mur se rouvre donc (revue 25ff250, MED 1).
            rouvrir()
        } else {
            IdentiteProduit.journal("raccourci")
                .error("\(geste, privacy: .public) : fenêtre du mur absente et rien pour la rouvrir.")
        }
        NotificationCenter.default.post(name: .pageDemandeeParUnRaccourciGlobal, object: page)
    }
}

extension Notification.Name {
    /// Un raccourci GLOBAL (⌥⌘P) : le carrousel ferme une carte éventuelle et va à la page (`object` : la `DashPage`).
    /// (Notifications DANS le processus seulement : leur nom n'a pas à porter l'identifiant du produit, P4.)
    static let pageDemandeeParUnRaccourciGlobal = Notification.Name("dashboard.rechercheProjetsDemandee")
    /// Un raccourci de la tuile de raccourcis mène à une page du carrousel (`object` : la `DashPage`).
    static let pageDuMurDemandee = Notification.Name("dashboard.pageDuMurDemandee")
}

/// La fenêtre du mur, retenue par `WindowConfigurator` (la seule fenêtre qu'il configure) : jamais
/// `NSApp.windows.first`, qui peut être le popover de la barre des menus ou une fenêtre de réglages.
@MainActor
enum FenetreMurale {
    static weak var fenetre: NSWindow?
    /// Identifiant de la scène du mur (`WindowGroup`), pour la rouvrir par `openWindow(id:)`.
    static let idScene = "mur"
    /// Rouvre le mur fermé. Posé par une vue TOUJOURS vivante (l'étiquette de la barre des menus) : une
    /// action prise dans la fenêtre du mur mourrait avec elle.
    static var rouvrir: (@MainActor () -> Void)?
}

/// Pose `FenetreMurale.rouvrir` depuis la vue qui le porte (l'étiquette de la barre des menus).
struct PoseRouvrirMur: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear {
            let ouvrir = openWindow
            FenetreMurale.rouvrir = { ouvrir(id: FenetreMurale.idScene) }
        }
    }
}
