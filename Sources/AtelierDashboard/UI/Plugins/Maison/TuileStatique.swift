import SwiftUI
import MonitorEngine

// MARK: - Une tuile, SANS geste ni état (V1.7)
//
// L'aiguillage unique « élément + emplacement → dessin ». Les tuiles vives (`TuilesMaisonVives`) l'appellent avec ce que
// leur séance sait du doigt ; les captures et les planches de film l'appellent avec ce que l'INSTANT d'un mouvement dit
// (niveau à 37 %, tuile levée, onde de scène à mi-course). Une seule aiguille : ce que la capture montre est ce que le mur
// dessine, pas une copie.

/// Ce que le doigt ou le temps ajoutent à l'élément au moment dessiné. Tout est facultatif : vide, la tuile montre
/// l'élément tel que le plugin l'a dit.
struct AffichageTuile: Equatable {
    /// Remplace le niveau (lampe, volet) : celui que le doigt montre, ou l'instant d'un ressort.
    var niveau: Double?
    /// Remplace « allumée » (le doigt tire une lampe éteinte : elle s'allume avant la réponse du plugin).
    var allume: Bool?
    /// Remplace la consigne d'un thermostat.
    var consigne: Double?
    /// 0 (posée) à 1 (levée : échelle 1,04, ombre, bulle « réglage »).
    var elevation: Double = 0
    /// L'opacité d'une voisine d'une tuile levée (0,8), 1 sinon.
    var attenuee: Double = 1
    /// Remplace la phrase dite sous l'élément (l'échec d'un envoi, 8 s).
    var phrase: String?
    /// Scène : le remplissage (0 à 1) de chaque bouton, par commande, et le point du toucher (0 à 1, dans le bouton) d'où
    /// l'onde part. Un bouton sans entrée reste vide, onde au centre.
    var remplissagesScene: [String: Double] = [:]
    var originesScene: [String: CGPoint] = [:]
    /// Scène : les couleurs dont chaque bouton se peint, par commande (déclarées ou mémorisées : `CouleursScene.resoudre`).
    /// Un bouton sans entrée, ou à l'entrée vide, garde son dessin neutre.
    var couleursScene: [String: [TeinteLampe]] = [:]
    /// Accessoire : la commande d'action armée (« Confirmer ? ») et la valeur que le doigt tient sur le curseur de chaque commande.
    var armee: String?
    var glisse: [String: Double] = [:]
}

struct TuileStatique: View {
    let p: Palette
    let element: ElementRiche
    let emplacement: PlanMaison.Emplacement
    let taille: CGSize
    var affichage = AffichageTuile()
    /// Thermostat : les deux boutons − et + (rien = pas de geste, les boutons se dessinent sans action).
    var pas: (haut: () -> Void, bas: () -> Void)? = nil
    /// Accessoire : les gestes de ses contrôles (rien = les contrôles se dessinent sans geste).
    var actionsAccessoire: ActionsAccessoire? = nil

    var body: some View {
        let lieu: String? = emplacement.pieceSousLeNom ? element.piece : nil
        let phrase = emplacement.phrase ?? affichage.phrase
        switch (emplacement.dessin, element.genre) {
        case (.lampeDetaillee, .variateur(_, let allume, let niveau, let couleur)):
            DessinLampeDetaillee(p: p, taille: taille, nom: element.libelle, lieu: lieu,
                                 temperature: LampeCouleur.libelleTemperature(couleur),
                                 niveau: affichage.niveau ?? Double(niveau), allume: affichage.allume ?? allume,
                                 teinte: LampeCouleur.teinte(couleur), elevation: affichage.elevation,
                                 attenuee: affichage.attenuee, phrase: phrase)
        case (.lampeInterrupteur, .variateur(_, let allume, _, let couleur)):
            DessinInterrupteur(p: p, taille: taille, nom: element.libelle, lieu: lieu, allume: affichage.allume ?? allume,
                               ampoule: true, teinte: LampeCouleur.teinte(couleur), elevation: affichage.elevation,
                               attenuee: affichage.attenuee, phrase: phrase)
        case (.lampeRemplissage, .variateur(_, let allume, let niveau, let couleur)):
            DessinLampeRemplissage(p: p, taille: taille, nom: element.libelle, lieu: lieu,
                                   niveau: affichage.niveau ?? Double(niveau), allume: affichage.allume ?? allume,
                                   teinte: LampeCouleur.teinte(couleur), elevation: affichage.elevation,
                                   attenuee: affichage.attenuee, phrase: phrase)
        case (.volet, .volet(let ouverture)):
            DessinVolet(p: p, taille: taille, nom: element.libelle, lieu: lieu, ouverture: affichage.niveau ?? Double(ouverture),
                        elevation: affichage.elevation, attenuee: affichage.attenuee, phrase: phrase)
        case (.interrupteur, .interrupteur(let allume)):
            DessinInterrupteur(p: p, taille: taille, nom: element.libelle, lieu: lieu, allume: affichage.allume ?? allume,
                               elevation: affichage.elevation, attenuee: affichage.attenuee, phrase: phrase)
        case (.scene, .scene(let boutons, let active)):
            DessinScene(p: p, taille: taille, nom: element.libelle,
                        boutons: boutons.map { b in
                            BoutonSceneDessin(commande: b.commande, libelle: b.libelle ?? b.commande,
                                              remplissage: affichage.remplissagesScene[b.commande] ?? (active == b.commande ? 1 : 0),
                                              origine: affichage.originesScene[b.commande] ?? CGPoint(x: 0.5, y: 0.5),
                                              maille: CouleursScene.maille(affichage.couleursScene[b.commande] ?? []))
                        },
                        elevation: affichage.elevation, attenuee: affichage.attenuee, phrase: phrase)
        case (.thermostat, .thermostat(let consigne, let mesure, let bornes)):
            DessinThermostat(p: p, taille: taille, nom: element.libelle, lieu: lieu, consigne: affichage.consigne ?? consigne,
                             mesure: mesure, bornes: bornes, pas: pas, elevation: affichage.elevation,
                             attenuee: affichage.attenuee, phrase: phrase)
        case (.accessoire, .accessoire(let a)):
            DessinAccessoire(p: p, taille: taille, nom: element.libelle, lieu: lieu, accessoire: a, armee: affichage.armee,
                             glisse: affichage.glisse, actions: actionsAccessoire, elevation: affichage.elevation,
                             attenuee: affichage.attenuee, phrase: phrase)
        case (.inconnu(let nom), _):
            DessinInconnu(p: p, taille: taille, nom: nom, phrase: phrase ?? L("Ce composant n'existe pas dans cette app."),
                          attenuee: affichage.attenuee)
        default:
            // Un dessin que le genre de l'élément ne porte pas (ou « N autres », qui n'a pas d'élément : la mise en page le
            // dessine elle-même) : le plan ne produit jamais ce couple. Une phrase, pas un trou.
            DessinInconnu(p: p, taille: taille, nom: element.libelle,
                          phrase: L("Cet élément ne peut pas être dessiné ainsi."), attenuee: affichage.attenuee)
        }
    }
}
