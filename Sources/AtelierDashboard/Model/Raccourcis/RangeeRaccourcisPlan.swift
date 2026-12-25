import CoreGraphics
import Foundation
import MonitorEngine

// MARK: - La rangée de raccourcis de l'en-tête : PURE, testée sans SwiftUI
//
// Les raccourcis sont des boutons RONDS à droite de l'en-tête, comme le bouton clé du gestionnaire de secrets (qui en est le
// premier). Combien en tiennent est une MESURE, pas une supposition : `RangeeRaccourcisMesureTests` prend la
// largeur IDÉALE des trois vrais en-têtes (celle qu'ils prendraient si rien ne les coupait), dans leur pire
// état, et refuse un nombre d'emplacements qui les ferait déborder, comme un nombre trop prudent. Quand une
// pastille grossit, ce banc rougit : on ne découvre pas le débordement sur le mur.
//
// Mesuré le 09/11 sur le canevas 960 × 540 (la Wokyis 1280 × 720 en est l'agrandissement exact ×4/3), la ligne
// des Agents remesurée le 25/11 avec le rond « Conversation jetable » (la capsule « Tous les projets » a perdu son
// icône et son nombre pour lui faire place) :
//
//   page        largeur utile   sans la rangée   1 bouton   2 boutons   3 boutons   4 boutons   emplacements
//   Dashboard   912 pt          744 pt            788        844         900         956         3 (base)
//   + 2 anneaux 912 pt          862 pt            906        962        1018        1074         1
//   + 3 anneaux 912 pt          878 pt            912        968        1024        1080         1
//   Serveur     912 pt          803 pt            847        903         959         1015        2
//   Agents      896 pt          750 pt            804        870         936         1002        2
//
// Lignes Quotas calculées hors capsule à partir de la base du 18/12, à confirmer au banc. Le trio reprend
// 10 pt sur le séparateur dès le premier bouton. La capsule réserve 56 pt et l'accueil s'adapte si nécessaire.
// (largeurs IDÉALES du pire état, boutons de 44 pt, 54 pt aux Agents, écart de 12 pt ; le tableau se refait par
// `RACCOURCIS_MESURE=1 swift test --filter RangeeRaccourcisMesureTests/testTableauDesLargeurs`.) Marges à la
// capacité : 12 pt au Dashboard, 9 pt sur la page Serveur, 26 pt aux Agents.
//
// Aux Agents, le champ « Chercher un projet » est compté à sa largeur IDÉALE (258 pt : le mot en entier), pas à son
// plancher (200 pt) : un nombre de boutons qui couperait « projet » à mi-lettre est refusé. Les éléments de cet
// en-tête sont espacés de 16 pt (l'écart des tuiles), pas de 20.
//
// Le pire état du Dashboard : la date la plus longue (« mercredi 29 septembre · 23:59 »), un compteur de
// services à cinq signes (« 68/68 » : 68 services surveillés), la pastille du serveur la plus large. Celui de la page Serveur :
// « Array Stopped », un badge de conteneurs arrêtés et la pastille d'activité de Netdata.
//
// Au-delà des emplacements, le dernier est un bouton « … » qui ouvre la carte de TOUS les raccourcis
// (`RaccourcisCarte`). Aucun libellé sous les boutons (rien sous 22 pt ne tiendrait sous un rond de 44 pt) :
// le libellé est dans l'aide au survol, et en toutes lettres dans la carte et dans les Réglages.

/// `package` depuis P2d (le type, l'en-tête d'une page et son initialiseur, les emplacements) : la page Agents
/// (module privé des sessions) déclare son en-tête mesuré.
public enum RangeeRaccourcisPlan {
    public protocol PastilleVariable {
        @MainActor var largeurPastille: CGFloat { get }
    }

    /// Le diamètre d'un bouton : celui du bouton clé du Dashboard et de la page Serveur (la hauteur des pastilles).
    public static let diametre: CGFloat = 44
    /// L'écart entre deux boutons : celui qui sépare les pastilles de l'en-tête.
    static let ecart: CGFloat = 12

    /// Un en-tête qui porte la rangée : celui du Dashboard, et ceux des pages des unités (`PageDuCarrousel.entete`,
    /// déclarés dans leurs fichiers : P1c, le cœur ne les nomme plus).
    public struct PageEntete: Hashable, Sendable, CaseIterable {
        /// Son nom dans la phrase des Réglages.
        let nom: String
        /// Emplacements de la rangée (boutons, « … » compris). MESURÉ : voir ci-dessus.
        public let emplacements: Int
        /// Le diamètre des boutons : la hauteur de l'en-tête qui les accueille (le champ de recherche des
        /// Agents fait 54 pt).
        var diametre: CGFloat = RangeeRaccourcisPlan.diametre
        /// La police de la phrase d'échec, celle des textes de l'en-tête.
        var police: CGFloat = 20
        /// La largeur que l'en-tête a pour lui : le canevas de 960 pt moins les deux marges (24 pt au
        /// Dashboard et sur la page Serveur, 32 pt aux Agents).
        var largeurUtile: CGFloat = 912

        /// La signature de l'initialiseur membre à membre, qui reste interne (les appelants du cœur ne changent pas).
        public init(nom: String, emplacements: Int, diametre: CGFloat = RangeeRaccourcisPlan.diametre, police: CGFloat = 20,
                     largeurUtile: CGFloat = 912) {
            self.nom = nom; self.emplacements = emplacements; self.diametre = diametre; self.police = police
            self.largeurUtile = largeurUtile
        }

        /// Ce que le salut et la date prennent dans les 744 pt mesurés ci-dessus : le reste est aux pastilles. Les pastilles passées
        /// sous le salut (canevas en hauteur) récupèrent cette place, moins un bouton de marge pour la pastille la plus large d'une
        /// unité (« déconnecté » : la rangée débordait de 20 pt).
        static let largeurDuSalut: CGFloat = 452
        /// La place du salut seul, mesurée le 24/12 dans le pire état : les pastilles laissent 223 pt, un salut de quatorze lettres en demande 244.
        static let largeurDuNom: CGFloat = 220
        /// Sur un canevas plus large que la référence, la rangée peut porter plus de boutons, jusqu'à celui-ci.
        static let emplacementsMaximum = 10

        static let dashboard = PageEntete(nom: "Dashboard", emplacements: 3)

        /// Tous les en-têtes : le Dashboard, puis ceux des pages des unités dans l'ordre du carrousel.
        static var toutes: [PageEntete] { [.dashboard] + RegistreUnites.pages.compactMap(\.entete) }
        public static var allCases: [PageEntete] { toutes }

        /// Le produit sans module conserve ses trois places. La capsule de flux réserve un pas de bouton.
        @MainActor func emplacements(capsuleDeFlux: Bool) -> Int {
            guard nom == Self.dashboard.nom else { return emplacements }
            let libre = largeurDisponible(capsuleDeFlux: capsuleDeFlux)
            // Le dernier bouton garde l'accès à la carte même si l'accueil doit se resserrer.
            let plafond = largeurUtile > Self.dashboard.largeurUtile ? Self.emplacementsMaximum : emplacements
            return (1...plafond).last { RangeeRaccourcisPlan.largeur(boutons: $0) <= libre } ?? 1
        }

        @MainActor func largeurDisponible(capsuleDeFlux: Bool) -> CGFloat {
            let supplement = RegistreUnites.toutes.compactMap { ($0 as? any PastilleVariable)?.largeurPastille }
                .filter { $0 > 0 }.reduce(CGFloat.zero) { $0 + $1 + RangeeRaccourcisPlan.ecart }
            return largeurUtile - 744 - supplement
                - (capsuleDeFlux ? diametre + RangeeRaccourcisPlan.ecart : 0)
        }
    }

    /// Minimum pour afficher ensemble le premier raccourci et « … » avant d'autoriser l'engrenage.
    public static let emplacementsMin = 2

    /// L'engrenage des Réglages (14/12 : « On ne voit toujours pas de logo, paramètres ») prend UNE place de la
    /// rangée, et seulement s'il en reste au moins `emplacementsMin` après lui : au Dashboard (3 places), pas sur la page Serveur ni
    /// aux Agents (2), ni au Dashboard quand la capsule d'un flux douteux lui en prend une. L'engrenage ne masque jamais le bouton du gestionnaire de secrets.
    /// Moins de raccourcis que ce minimum : rien à protéger. Sur un mur neuf (aucun raccourci), l'engrenage restait caché dès que la
    /// capsule prenait sa place, au moment où la personne cherche justement les Réglages (24/12).
    static func reglagesTient(emplacements: Int, raccourcis: Int = .max) -> Bool {
        emplacements - 1 >= min(raccourcis, emplacementsMin)
    }

    /// Les emplacements du Dashboard : la référence des Réglages (leur aperçu montre l'en-tête du mur).
    static var emplacements: Int { PageEntete.dashboard.emplacements }

    /// Ce que la rangée montre pour `raccourcis`, avec `emplacements` places.
    struct Repartition: Equatable, Sendable {
        var visibles: [Raccourci]
        /// Combien de raccourcis ne sont pas dans la rangée (derrière « … »). 0 = pas de bouton « … ».
        var caches: Int

        var avecPlus: Bool { caches > 0 }
        /// Les boutons dessinés, « … » compris.
        var boutons: Int { visibles.count + (avecPlus ? 1 : 0) }
    }

    static func completer(_ rangee: [Raccourci], destinations: [DestinationDeclaree]) -> [Raccourci] {
        rangee + destinations.compactMap { d in
            guard let id = d.dansPlus,
                  !rangee.contains(where: { $0.action == .page(d.page) || $0.id == id }) else { return nil }
            return .page(d.page, id: id)
        }
    }

    /// Tout tient et rien n'est réservé à « … » : tous les raccourcis. Sinon au plus `emplacements - 1`, puis « … » qui compte les
    /// autres. À zéro place les raccourcis restent disponibles sur les autres pages.
    static func repartir(_ raccourcis: [Raccourci], emplacements: Int = RangeeRaccourcisPlan.emplacements) -> Repartition {
        guard emplacements > 0 else { return Repartition(visibles: [], caches: 0) }
        let reserves = Set(PageInterne.declarees.compactMap(\.dansPlus))
        let directs = raccourcis.filter { !reserves.contains($0.id) }
        guard raccourcis.count > emplacements || directs.count < raccourcis.count else {
            return Repartition(visibles: raccourcis, caches: 0)
        }
        let visibles = Array(directs.prefix(emplacements - 1))
        return Repartition(visibles: visibles, caches: raccourcis.count - visibles.count)
    }

    /// La largeur de `boutons` boutons côte à côte (la rangée seule, sans l'écart qui la sépare des pastilles).
    static func largeur(boutons: Int, diametre: CGFloat = RangeeRaccourcisPlan.diametre,
                        ecart: CGFloat = RangeeRaccourcisPlan.ecart) -> CGFloat {
        guard boutons > 0 else { return 0 }
        return CGFloat(boutons) * diametre + CGFloat(boutons - 1) * ecart
    }

    /// La phrase des Réglages sous l'aperçu : combien de boutons tiennent dans l'en-tête du Dashboard, et ce qui
    /// passe derrière « … ».
    static func phrase(_ r: Repartition) -> String {
        if r.visibles.isEmpty && r.caches == 0 { return L("Aucun bouton dans l'en-tête.") }
        if r.caches == 0 {
            return r.visibles.count == 1
                ? L("Le raccourci tient dans l'en-tête.")
                : L("Les \(r.visibles.count) raccourcis tiennent dans l'en-tête.")
        }
        if r.caches == 1 { return L("Un raccourci est rangé derrière le bouton « … ».") }
        return L("\(r.visibles.count) raccourcis tiennent dans l'en-tête ; les \(r.caches) autres passent derrière le bouton « … », ")
            + L("qui ouvre la carte de tous les raccourcis.")
    }

    /// Ce que les deux autres pages offrent, quand elles offrent moins que le Dashboard (leur en-tête est plus
    /// chargé). Vide si elles offrent autant.
    static func phrasePages() -> String {
        let reference = PageEntete.dashboard.emplacements
        let moins = PageEntete.toutes.dropFirst().filter { $0.emplacements < reference }
        guard !moins.isEmpty else { return "" }
        let details = moins.map { "\($0.nom) : \($0.emplacements)" }.joined(separator: ", ")
        return L("L'app offre \(reference) emplacements ; les pages plus chargées en offrent moins (\(details)), « … » compris.")
    }
}
