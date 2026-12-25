import SwiftUI

// Le REGISTRE des surfaces animées : une entrée par affichage que l'audit du chantier « Animations de base »
// (`audit-avant.md`) a trouvé SEC (apparition ou départ sans mouvement). 09/11 : « il ne peut pas y avoir d'affichage
// de page sans animation ».
//
// POURQUOI un registre et pas seulement des `.animationMouvement` posés au bon endroit : la preuve que la porte est
// là. Une `.transition` sans `.animation` couvrante ne joue jamais (C1, la recherche murale : transition écrite,
// modificateur posé sur un frère de l'`if`, rien ne bougeait). Chaque surface a donc :
//   - un identifiant (`SurfaceId`), l'ÉNUMÉRATION des surfaces : un cas neuf sans entrée ne compile pas (le `switch` de
//     `SurfacesAnimees.entree` est exhaustif) ;
//   - une entrée : la ligne d'audit, le style attendu, le JETON (c'est le registre qui le porte, jamais la vue : la porte
//     lit le jeton ici, et le test lit le même) ;
//   - une porte dans la vue : `.porte(.surface, value:)`, au-dessus du `if` qui monte la vue, qui pose l'animation du
//     jeton ET note dans `Mouvement.journal` que la porte a joué ;
//   - un test (`SurfacesAnimeesTests`) qui monte la VRAIE vue sur des données fictives, change la valeur qui pilote
//     l'affichage et lit le journal : « cette surface a joué le jeton attendu ». Un `switch` exhaustif côté test
//     refuse qu'une surface reste sans preuve.
// Les surfaces déjà animées avant le chantier (lignes « OK » de l'audit) gardent leurs `.animationMouvement` et leurs
// `Mouvement.changer` : elles n'ont pas de défaut à prouver.

/// Une surface que le chantier a rendue animée.
public enum SurfaceId: String, CaseIterable, Sendable {
    // Page Agents (audit C1-C3).
    /// La recherche murale qui prend la place du bandeau et des tuiles.
    case agentsRecherche
    /// Les bandeaux d'alerte (raccourci refusé, dérive du registre, lecture ratée) : la page descend d'autant.
    case agentsBandeaux
    /// Les états pleins (« Lecture des agents… », « Lanceur introuvable », « Lecture impossible ») ↔ le corps mural.
    case agentsContenu

    // Scènes Dashboard et Ambient (audit E1, E3, E4, E5).
    /// L'onde d'amplitude du Dashboard, sous la grille, tant que ça joue.
    case dashboardOnde
    /// Le fond Ambient (glow de la pochette ↔ fond du thème) ET la palette lisible dessus.
    case ambientFond
    /// Les capsules Agents et Services du haut de l'Ambient.
    case ambientCapsules
    /// Ambient : paroles ↔ lecteur, la pochette glisse d'une disposition à l'autre.
    case ambientParoles

    // Carte « Qui charge le serveur ? » (audit D10).
    /// « Lecture du serveur… » → chiffres → panne, dans la carte ouverte.
    case serveurEtat

    // Le mur : carrousel, grille, pastille du flux (audit A5, A6, B1, E2).
    /// Une page du carrousel (la page 2 du mur) arrive ou s'en va : la page regardée ne bouge pas.
    case murPages
    /// Les points de pagination : un point de plus ou de moins, le point actif qui change de largeur.
    case murPoints
    /// Un widget arrive sur une page ou la quitte (disposition, échange d'alerte) : les voisins se recalent en glissant.
    case murWidgets
    /// La pastille des services de l'en-tête, qui dit l'état du flux (surveillance en pause, sondes en défaut…) à la place du
    /// compte : son contenu change en place, la grille ne bouge pas (elle descendait avec l'ancien bandeau).
    case murPastilleFlux

    // Page Serveur (audit F2, F3, F4).
    /// Les bandeaux « déconnecté » et « saturation CPU » : le contenu perd ou reprend ses 78 pt en glissant.
    case serveurBandeaux
    /// « Connexion au serveur… » → les données.
    case serveurContenu
    /// Le bandeau d'une opération de l'array (resync, vérification de la parité) qui démarre ou finit.
    case serveurOperation

    // Raccourcis (audit I1).
    /// La rangée de boutons ronds de l'en-tête : un bouton ou le « … » qui arrive ou part, la rangée se recale en glissant.
    case raccourcisRangee

    // Réglages (audit H4, H5).
    /// Le changement de section (liste de gauche) : le contenu cède à l'autre en fondu.
    case reglagesSection
    /// Les blocs internes d'une section : phrase d'avertissement, état vide, « enregistré », sablier, panneau du widget choisi.
    case reglagesBlocs
    /// Plugins (V1 §1.1) : le formulaire « Ajouter un exemplaire » qui s'ouvre sous la liste, et un exemplaire qui s'ajoute ou se retire.
    case pluginsExemplaires

    // Cartes de plugin (audit V1b-V1d, 17/12 : « le loading des tâches lourdes n'est pas animé »). L'animation est
    // garantie par l'HÔTE pour tout plugin : l'auteur ne fournit que des données (`UI/Plugins/SurfacesPlugin.swift` associe
    // chaque type de donnée ou de pièce à sa surface, `switch` exhaustif).
    /// La tuile d'un plugin sur le mur : jauge qui se remplit, chiffres qui défilent, lignes et ronds de places qui arrivent,
    /// partent ou changent d'état, textes qui se relaient.
    case pluginTuile
    /// La carte détaillée d'un plugin (en-tête, frise, colonnes) : places et lignes qui arrivent, partent, glissent ou changent
    /// d'état ; durées qui défilent ; phrases qui se relaient.
    case pluginDetail
    /// Le pied de la carte détaillée d'un plugin : barres dont la hauteur suit la valeur, chiffres qui défilent.
    case pluginDetailPied
    /// Le panneau de détail d'une place ou d'une ligne de carte de plugin (17/12) : ouvert et fermé par un GESTE
    /// (`Mouvement.changer(.petit)`) ; la porte joue quand la DONNÉE le change : ses valeurs suivent l'élément, ou l'élément
    /// quitte la réponse et le panneau part.
    case pluginDetailPanneau

    // Caisse (audit I5).
    /// Le CA qui arrive ou se perd (« CA indisponible » ↔ chiffres), dans la tuile et dans la carte.
    case caisseDonnees

    // Carte Services (audit D11, D12).
    /// Le toast du bas de la carte (« URL copiée », « échec restart »).
    case servicesToast
    /// Le sablier, la boîte de logs et la confirmation du restart d'un service ouvert.
    case servicesActions
    /// La phrase du flux (« Surveillance en pause ») en tête de la carte, quand elle arrive ou repart carte ouverte.
    case servicesFlux

    // Essai terminé (produit vendu seulement).
    /// La carte de fin d'essai prend la place du mur, et la rend quand une licence s'active.
    case finEssai
}

/// Comment une surface apparaît et repart (le vocabulaire d'AGENTS.md, « Animations »).
enum StyleSurface: Equatable, Sendable {
    /// Sans élément d'origine : remontée + fondu (`Mouvement.Apparition.remontee`). Sous « Réduire » : fondu seul.
    case remontee
    /// Fondu seul : une surface qui change de contenu sur place.
    case fondu
    /// L'élément partagé glisse d'une disposition à l'autre (`matchedGeometryEffect`) : le morph de l'Ambient.
    case partage
}

/// Une ligne du registre.
struct SurfaceAnimee: Equatable, Sendable {
    let id: SurfaceId
    /// La ligne de l'audit (`audit-avant.md`, §1) : « C1 », « E5 »…
    let audit: String
    /// Ce que la personne voit (une phrase, pour le rapport et les messages d'échec).
    let quoi: String
    let style: StyleSurface
    let jeton: Mouvement.Jeton
}

enum SurfacesAnimees {

    /// L'entrée d'une surface. Le `switch` est EXHAUSTIF : une surface neuve sans entrée ne compile pas.
    static func entree(_ id: SurfaceId) -> SurfaceAnimee {
        switch id {
        case .agentsRecherche:
            SurfaceAnimee(id: id, audit: "C1", quoi: "Recherche murale à la place des tuiles de la page Agents",
                          style: .remontee, jeton: .carte)
        case .agentsBandeaux:
            SurfaceAnimee(id: id, audit: "C2", quoi: "Bandeaux d'alerte de la page Agents",
                          style: .remontee, jeton: .carte)
        case .agentsContenu:
            SurfaceAnimee(id: id, audit: "C3", quoi: "États pleins de la page Agents (lecture, lanceur, échec) et corps mural",
                          style: .remontee, jeton: .carte)
        case .dashboardOnde:
            SurfaceAnimee(id: id, audit: "E1", quoi: "Onde d'amplitude sous la grille du Dashboard : entre avec le morceau, part à l'arrêt (assoupie en pause, tâche #73)",
                          style: .fondu, jeton: .decor)
        case .ambientFond:
            SurfaceAnimee(id: id, audit: "E3", quoi: "Fond Ambient : glow de la pochette ↔ fond du thème, palette lisible comprise",
                          style: .fondu, jeton: .fondu)
        case .ambientCapsules:
            SurfaceAnimee(id: id, audit: "E4", quoi: "Capsules Agents et Services du haut de l'Ambient",
                          style: .fondu, jeton: .petit)
        case .ambientParoles:
            SurfaceAnimee(id: id, audit: "E5", quoi: "Ambient : paroles ↔ lecteur, la pochette glisse d'une disposition à l'autre",
                          style: .partage, jeton: .carte)
        case .serveurEtat:
            SurfaceAnimee(id: id, audit: "D10", quoi: "Carte du serveur : lecture en cours, panne ou chiffres",
                          style: .fondu, jeton: .fondu)
        case .murPages:
            SurfaceAnimee(id: id, audit: "A5", quoi: "Page 2 du mur ajoutée ou retirée du carrousel : la page regardée ne bouge pas",
                          style: .fondu, jeton: .page)
        case .murPoints:
            SurfaceAnimee(id: id, audit: "A6", quoi: "Points de pagination du carrousel (nombre, point actif)",
                          style: .fondu, jeton: .petit)
        case .murWidgets:
            SurfaceAnimee(id: id, audit: "B1", quoi: "Widget qui arrive sur une page du mur ou la quitte, voisins recalés en glissant",
                          style: .fondu, jeton: .carte)
        case .murPastilleFlux:
            SurfaceAnimee(id: id, audit: "E2", quoi: "Pastille des services de l'en-tête : le compte cède la place à l'état du flux (et revient), sans bouger la grille",
                          style: .fondu, jeton: .petit)
        case .serveurBandeaux:
            SurfaceAnimee(id: id, audit: "F2", quoi: "Bandeaux « déconnecté » et « saturation CPU » de la page Serveur, le contenu glisse avec eux",
                          style: .remontee, jeton: .petit)
        case .serveurContenu:
            SurfaceAnimee(id: id, audit: "F3", quoi: "« Connexion… » puis les données de la page Serveur",
                          style: .fondu, jeton: .fondu)
        case .serveurOperation:
            SurfaceAnimee(id: id, audit: "F4", quoi: "Bandeau d'une opération de l'array (resync, vérification de la parité)",
                          style: .remontee, jeton: .petit)
        case .raccourcisRangee:
            SurfaceAnimee(id: id, audit: "I1", quoi: "Un bouton rond (ou le « … ») qui arrive ou part dans la rangée de l'en-tête",
                          style: .fondu, jeton: .petit)
        case .reglagesSection:
            SurfaceAnimee(id: id, audit: "H4", quoi: "Changement de section dans la fenêtre des Réglages",
                          style: .fondu, jeton: .fonduCourt)
        case .reglagesBlocs:
            SurfaceAnimee(id: id, audit: "H5", quoi: "Blocs internes d'une section de Réglages (phrases, états vides, « enregistré », sablier)",
                          style: .fondu, jeton: .fonduCourt)
        case .pluginsExemplaires:
            SurfaceAnimee(id: id, audit: "V1a", quoi: "Réglages > Plugins : formulaire d'ajout d'un exemplaire, exemplaire qui arrive ou part de la liste",
                          style: .remontee, jeton: .petit)
        case .pluginTuile:
            SurfaceAnimee(id: id, audit: "V1b", quoi: "Tuile d'un plugin : jauge, chiffres, lignes, ronds de places et textes qui changent",
                          style: .fondu, jeton: .fondu)
        case .pluginDetail:
            SurfaceAnimee(id: id, audit: "V1c", quoi: "Carte détaillée d'un plugin : place ou ligne qui arrive, part, glisse ou change d'état, durées et phrases",
                          style: .remontee, jeton: .petit)
        case .pluginDetailPied:
            SurfaceAnimee(id: id, audit: "V1d", quoi: "Pied de la carte d'un plugin : barres qui montent ou baissent, chiffres qui défilent",
                          style: .fondu, jeton: .fondu)
        case .pluginDetailPanneau:
            SurfaceAnimee(id: id, audit: "V1e", quoi: "Panneau de détail d'une place, d'une ligne, d'une barre (survol) ou de ce qu'une colonne cache : valeurs qui suivent l'élément, glisse d'une barre à sa voisine, part avec lui",
                          style: .fondu, jeton: .petit)
        case .caisseDonnees:
            SurfaceAnimee(id: id, audit: "I5", quoi: "Caisse : le CA arrive ou se perd, dans la tuile et dans la carte",
                          style: .fondu, jeton: .fondu)
        case .servicesToast:
            SurfaceAnimee(id: id, audit: "D11", quoi: "Toast du bas de la carte Services",
                          style: .remontee, jeton: .petit)
        case .servicesActions:
            SurfaceAnimee(id: id, audit: "D12", quoi: "Sablier, logs et confirmation du restart d'un service ouvert",
                          style: .fondu, jeton: .fonduCourt)
        case .servicesFlux:
            SurfaceAnimee(id: id, audit: "D13", quoi: "Phrase du flux en tête de la carte Services (arrivée, départ)",
                          style: .remontee, jeton: .petit)
        case .finEssai:
            SurfaceAnimee(id: id, audit: "V2", quoi: "Carte de fin d'essai à la place du mur, et le mur qui revient à l'activation",
                          style: .remontee, jeton: .carte)
        }
    }

    /// Toutes les entrées, dans l'ordre de l'énumération.
    static var toutes: [SurfaceAnimee] { SurfaceId.allCases.map(entree) }
}

extension View {

    /// La PORTE d'une surface pilotée par les DONNÉES : l'animation de son jeton quand `value` change, et une ligne dans
    /// `Mouvement.journal` (`.porte(surface, jeton)`) pour que le test dise « cette surface a joué ». À poser AU-DESSUS du
    /// `if`/`switch` qui monte la vue (jamais sur un frère : l'animation ne couvre que son sous-arbre), `value` étant une
    /// valeur DÉRIVÉE qui change exactement quand l'affichage change.
    public func porte<V: Equatable>(_ surface: SurfaceId, value: V) -> some View {
        let jeton = SurfacesAnimees.entree(surface).jeton
        return animationMouvement(jeton, value: value)
            .onChange(of: value) { Mouvement.notePorte(surface, jeton) }
    }
}
