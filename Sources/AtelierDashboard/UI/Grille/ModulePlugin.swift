import CryptoKit
import Foundation
import SwiftUI
import MonitorEngine

// MARK: - Le module d'un plugin de données
//
// Un plugin approuvé est un widget comme un autre pour la grille : même contrat (`WidgetParFormes`), même
// disposition rangée par la personne (`DispositionMur`), mêmes alertes. Ce qui le distingue tient en quatre
// décisions, toutes testées :
//
//  1. IDENTITÉ : `WidgetRef.plugin(id, exemplaire:)`, jamais un natif. Un plugin ne peut pas se faire passer pour
//     la caisse ou les services. Un même plugin peut être posé plusieurs fois, un exemplaire par réglage (V1 §1.1).
//  2. PLACE : il n'en choisit aucune (D7). Il déclare ses formes (le manifeste, la préférée d'abord), la
//     personne le range ; il arrive hors du mur (« Hors du mur »), jamais en page 2. Pas de note d'importance, pas de signal.
//  3. TOUCHER : le fond ouvre la carte détaillée que le plugin DÉCRIT (`CartePlugin`, tâche #82), seulement si sa
//     dernière réponse FRAÎCHE en décrit une ; sinon il ne fait rien (`detail = .aucune`). Les boutons d'action gagnent
//     toujours sur le fond, et chacun refait le filtre AU TOUCHER (`ModelePlugins.autoriserAction`).
//  4. TEXTE : tout ce que le plugin écrit est une donnée (`CartePluginVue`).

struct ModulePlugin: WidgetParFormes {
    let entree: EntreePlugin
    let modele: ModelePlugins
    var ouvreur: OuvreurRaccourci = .systeme
    /// L'instant de la présentation dessinée (injecté : une capture est reproductible).
    var maintenant: Date = Date()

    var ref: WidgetRef { entree.ref }

    /// Le fond ouvre la carte que la réponse FRAÎCHE décrit ; sans carte (ou réponse périmée), il ne fait rien.
    var detail: DetailDecision { entree.decritUneCarte(maintenant: maintenant) ? .carte(entree.kindCarte) : .aucune }

    var rendus: RendusParForme {
        guard let presentation = entree.presentation(maintenant: maintenant) else { return RendusParForme([]) }
        // V1.7 : une réponse FRAÎCHE qui décrit des commandes riches est la page Maison (lampes, volets, scènes…). Muette ou
        // sans commande riche, la carte reste celle de V1.
        if case .donnees(let reponse) = presentation.affichage, !reponse.commandesRiches.isEmpty {
            let (etat, envoyeur) = modele.maison(pour: entree.id)
            let elements = reponse.commandesRiches
            let epoque = presentation.epoch ?? 0
            let preferee = modele.variantesMaison.preferee(pour: entree.id)
            let id = entree.id
            // V1.7 bis : seule une carte dont le manifeste déclare un `abonnement` dit sa présence ; les autres n'ouvrent rien.
            let abonne = entree.manifeste?.abonnement != nil
            return RendusParForme(entree.formes.map { forme in
                (forme, { @MainActor c in
                    AnyView(MaisonVue(p: c.p, elements: elements, epoque: epoque, forme: forme, grille: c.grille, preferee: preferee,
                                      etat: etat, envoyeur: envoyeur, pasDe: { modele.pasDeCommande($0, pour: id) },
                                      presence: abonne ? { jeton, dit in modele.presenceMaison(id, jeton: jeton, dit) } : nil))
                })
            })
        }
        let actions = entree.actionsAccordees(maintenant: maintenant)
        let kind = entree.kindCarte
        let ouvre = detail != .aucune
        return RendusParForme(entree.formes.map { forme in
            (forme, { @MainActor c in
                let carte = CartePluginVue(p: c.p, presentation: presentation, forme: forme, grille: c.grille,
                                           actions: actions, onAction: { a, siEchec in Task { await ouvrirAction(a, siEchec: siEchec) } })
                guard ouvre else { return AnyView(carte) }
                // Comme une tuile native (`WidgetView`) : la carte grandit depuis le CADRE de la tuile (`sourceDeCarte`), le
                // point touché ne sert que de repli. Un bouton d'action, geste d'un enfant, passe avant ce toucher du fond.
                return AnyView(carte
                    .sourceDeCarte(.tuile(kind), rayon: Radius.widget)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .named("canvas")) { loc in
                        c.onOpen(SourceCarte(kind: kind, id: .tuile(kind), point: loc))
                    })
            })
        })
    }

    // MARK: Gestes (le filtre est refait au toucher)

    /// Le geste d'un bouton d'action. Interne (et non privé) pour que les tests le jouent avec un ouvreur factice :
    /// c'est lui qui refait le filtre AU TOUCHER. `async` : l'état d'approbation est relu hors du fil principal.
    @MainActor func ouvrirAction(_ a: ActionPluginAffichee, siEchec: @escaping @MainActor (String) -> Void) async {
        // Une commande n'ouvre rien : elle envoie la requête que le manifeste déclare (le modèle refait le filtre).
        if case .commande(let commande) = a.demandee {
            if let phrase = await modele.lancerCommande(id: commande, pour: entree.id).phrase { siEchec(phrase) }
            return
        }
        switch await modele.autoriserAction(a.demandee, pour: entree.id) {
        case .failure(let refus):
            siEchec(refus.phrase)
        case .success(.musique(let geste)):
            // V2 §2.4e : accordé au seul manifeste qui COMMANDE `musique.source@1`. Le geste va à la source choisie par la
            // garde des boutons du mur ; il n'ouvre rien.
            if let phrase = await modele.lancerGesteMusique(geste) { siEchec(phrase) }
        case .success(let ouverture):
            guard let r = Self.raccourci(libelle: a.libelle, ouverture: ouverture) else {
                siEchec("L'adresse demandée n'a pas pu être ouverte.")
                return
            }
            ouvreur.ouvrir(r, siEchec: siEchec)
        }
    }

    // MARK: Fabrication du geste

    /// L'action que l'ouverture accordée ouvrirait, ou `nil` si l'adresse ne se lit pas comme `URL`.
    nonisolated static func action(_ ouverture: OuvertureAutorisee) -> ActionRaccourci? {
        switch ouverture {
        case .url(let brut): URL(string: brut).map(ActionRaccourci.adresse)
        case .app(let id): .app(id)
        case .commande: nil   // une commande n'ouvre rien : `ouvrirAction` la lance par le modèle
        case .musique: nil    // un geste n'ouvre rien : `ouvrirAction` le passe à la musique en cours
        }
    }

    /// Le raccourci qui ouvre `ouverture` : le même ouvreur que les boutons de l'en-tête (NSWorkspace seulement,
    /// jamais un shell). Une chaîne pour une adresse, l'icône de l'application pour une application.
    nonisolated static func raccourci(libelle: String, ouverture: OuvertureAutorisee) -> Raccourci? {
        guard let action = action(ouverture) else { return nil }
        let icone: Icone
        if case .app(let bundle) = action { icone = .app(bundle) } else { icone = .symbole("link") }
        return Raccourci(id: identifiant("action|\(libelle)"), libelle: libelle, icone: icone, action: action)
    }

    /// Un identifiant DÉTERMINISTE : la même action garde la même identité d'une lecture à l'autre.
    nonisolated static func identifiant(_ graine: String) -> UUID {
        let h = Array(SHA256.hash(data: Data(graine.utf8)).prefix(16))
        return UUID(uuid: (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]))
    }
}

extension EntreePlugin {
    /// L'identité de la carte détaillée de CET exemplaire : sa clé de mur (`plugin.<id>#<exemplaire>`), qu'aucun natif ne
    /// porte. Hors du registre des unités : `RegistreModules.module` ne la connaît pas, la carte vient de `DetailOverlay.cartePlugin`.
    var kindCarte: WidgetKind { WidgetKind(id: ref.cle) }

    /// Vrai si la dernière réponse est FRAÎCHE et décrit une carte (`FraicheurPlugin` : une réponse périmée n'ouvre rien).
    func decritUneCarte(maintenant: Date) -> Bool {
        guard case .donnees(let r)? = presentation(maintenant: maintenant)?.affichage else { return false }
        return r.carte != nil
    }

    /// Les actions de la dernière réponse que le filtre accorde MAINTENANT.
    func actionsAccordees(maintenant: Date) -> [ActionPluginAffichee] {
        guard let m = manifeste, case .donnees(let r)? = presentation(maintenant: maintenant)?.affichage else { return [] }
        let (accordees, _) = ModelePlugins.trierActions(r.actions, manifeste: m, approbation: approbation)
        return accordees.enumerated().map {
            ActionPluginAffichee(id: $0.offset, libelle: $0.element.0.libelleDuBouton(manifeste: m), demandee: $0.element.0)
        }
    }
}

// MARK: - L'aperçu d'un plugin dans l'éditeur du mur
//
// La fenêtre de Réglages se capture, se partage : l'aperçu du mur y est dessiné sur une situation FICTIVE, et
// les données d'un plugin n'y passent pas. Le plugin y est une carte au nom du plugin, dans la forme où la
// personne l'a rangé ; ses vraies données sont sur le mur.

struct ModulePluginApercu: WidgetParFormes {
    let id: String
    let exemplaire: String
    let nom: String
    let composant: ComposantPlugin
    let formes: [Forme]
    /// Son prix (#72, A4), lu de son manifeste : le bac de l'éditeur des Réglages le dit comme celui du mur.
    let prix: String?

    var ref: WidgetRef { .plugin(id, exemplaire: exemplaire) }
    var detail: DetailDecision { .aucune }

    init(entree: EntreePlugin) {
        id = entree.pluginId
        exemplaire = entree.exemplaire.id
        nom = entree.nomComplet
        composant = entree.manifeste?.composant ?? .text
        formes = entree.formes
        prix = entree.prix
    }

    /// Depuis le seul manifeste (la capture hors écran du mur, `CaptureBanc --capture-mur`) : ni approbation ni lecture.
    init(id: String, exemplaire: String, nom: String, composant: ComposantPlugin, formes: [Forme], prix: String? = nil) {
        self.id = id; self.exemplaire = exemplaire; self.nom = nom; self.composant = composant; self.formes = formes
        self.prix = prix
    }

    var rendus: RendusParForme {
        RendusParForme(formes.map { forme in
            (forme, { @MainActor c in AnyView(CarteApercuPlugin(p: c.p, nom: nom, composant: composant, forme: forme, grille: c.grille)) })
        })
    }
}

struct CarteApercuPlugin: View {
    let p: Palette
    let nom: String
    let composant: ComposantPlugin
    let forme: Forme
    var grille: GeometrieGrille = .mur

    var body: some View {
        let taille = forme.taille(grille: grille)
        let petit = forme == .small
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: nom.uppercased())
                .font(Typo.sans(12, weight: .semibold)).tracking(1.0).foregroundStyle(p.textDim).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: TitresWidgets.symbole(composant: composant))
                .font(.system(size: petit ? 26 : 40)).foregroundStyle(p.textDim)
            Text(verbatim: petit ? "Plugin" : "Plugin : ses données sont sur le mur")
                .font(Typo.sans(petit ? 13 : 16, weight: .medium)).foregroundStyle(p.textMuted).lineLimit(2)
            Spacer(minLength: 0)
        }
        .cardFill(p, padding: PlanCartePlugin.marge(forme))
        .frame(width: taille.width, height: taille.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Plugin \(nom)"))
    }
}
