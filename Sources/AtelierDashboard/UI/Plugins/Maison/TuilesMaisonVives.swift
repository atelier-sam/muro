import SwiftUI
import MonitorEngine

// MARK: - Les tuiles de la page Maison, VIVANTES (V1.7)
//
// Une tuile vive = un `Dessin…` (sans état, `TuilesMaison.swift`) + le geste qui la règle (`SeancesMaison.swift`) + la
// secousse d'un échec. Elle ne décide rien : le dessin dit CE QUI est montré (lu dans l'élément PROJETÉ, valeur demandée
// comprise), la séance dit CE QUE le doigt fait.

/// Ce que toutes les tuiles vives partagent.
struct ContexteMaison {
    let p: Palette
    let etat: EtatMaison
    let envoyeur: EnvoyeurMaison
    /// `generatedAtEpoch` de la réponse montrée.
    let epoque: Int
    /// Le pas d'une commande de réglage (celui de son paramètre au manifeste) ; 1 si on ne le sait pas.
    let pasDe: (String) -> Int
}

/// Ce que l'élément projeté dit de son niveau.
enum LectureNiveau {
    struct Etat: Equatable {
        let niveau: Int
        let allume: Bool
        let couleur: CouleurRiche?
    }

    static func lire(_ e: ElementRiche) -> Etat? {
        switch e.genre {
        case .variateur(_, let allume, let niveau, let couleur): Etat(niveau: niveau, allume: allume, couleur: couleur)
        case .volet(let ouverture): Etat(niveau: ouverture, allume: ouverture > 0, couleur: nil)
        default: nil
        }
    }
}

/// Ce qui, en changeant, remet la séance d'aplomb sur la réponse du plugin.
private struct SynchroNiveau: Equatable {
    let niveau: Int
    let allume: Bool
    let epoque: Int
    let basculer: String?
    let regler: String?
}

// MARK: - Lampe et volet

struct TuileNiveauVive: View {
    let c: ContexteMaison
    /// L'élément PROJETÉ.
    let element: ElementRiche
    let emplacement: PlanMaison.Emplacement
    let taille: CGSize
    @State private var seance: SeanceNiveau

    init(c: ContexteMaison, element: ElementRiche, emplacement: PlanMaison.Emplacement, taille: CGSize) {
        self.c = c
        self.element = element
        self.emplacement = emplacement
        self.taille = taille
        let lu = LectureNiveau.lire(element)
        let volet: Bool = { if case .volet = element.genre { return true } else { return false } }()
        let pas = element.regler.map { c.pasDe($0) } ?? 1
        _seance = State(initialValue: SeanceNiveau(id: element.id, entite: element.entite, hauteur: Double(taille.height), pas: pas,
                                                   niveau: lu?.niveau ?? 0, volet: volet, envoyeur: c.envoyeur))
    }

    private var reglable: Bool { emplacement.geste && emplacement.dessin != .lampeInterrupteur }

    var body: some View {
        let lu = LectureNiveau.lire(element) ?? LectureNiveau.Etat(niveau: 0, allume: false, couleur: nil)
        let niveau = seance.niveauAffiche(projete: lu.niveau)
        let enGeste = seance.geste.phase != .repos || seance.curseurNiveau != nil
        let allume = enGeste ? niveau > 0 : lu.allume
        let affichage = AffichageTuile(niveau: Double(niveau), allume: allume, elevation: seance.geste.estEnReglage ? 1 : 0,
                                       attenuee: c.etat.attenuation(de: element.id), phrase: c.etat.phrasePour(element.id))

        TuileStatique(p: c.p, element: element, emplacement: emplacement, taille: taille, affichage: affichage)
            .secousse(c.etat.secousses[element.id] ?? 0)
            .contentShape(Rectangle())
            .modifier(GesteNiveau(actif: emplacement.geste, reglable: reglable, detaillee: emplacement.dessin == .lampeDetaillee,
                                  seance: seance, taille: taille, pas: element.regler.map { c.pasDe($0) } ?? 1))
            .onHover { dedans in
                guard reglable else { return }
                RelaisMaison.partage.survol(element.id, entre: dedans, cible: RelaisMaison.Cible(
                    molette: { seance.molette($0) }, fleche: { seance.fleche(haut: $0) }, echap: { seance.echap() }))
            }
            .onDisappear {
                RelaisMaison.partage.survol(element.id, entre: false, cible: RelaisMaison.Cible(molette: { _ in }, fleche: { _ in }, echap: { false }))
                c.etat.lever(element.id, false)
                c.etat.montrer(element.id, niveau: nil)
            }
            .task(id: seance.geste.echeance) {
                guard let e = seance.geste.echeance else { return }
                let reste = e - SeanceNiveau.maintenant
                if reste > 0 { try? await Task.sleep(for: .seconds(reste)) }
                guard !Task.isCancelled else { return }
                seance.battement()
            }
            .onChange(of: SynchroNiveau(niveau: lu.niveau, allume: lu.allume, epoque: c.epoque, basculer: element.basculer, regler: element.regler),
                      initial: true) { _, s in
                seance.synchroniser(commandes: (s.basculer, s.regler), niveau: s.niveau, allume: s.allume, epoque: s.epoque)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: element.libelle))
            .accessibilityValue(Text(verbatim: "\(niveau) %"))
            .accessibilityAdjustableAction { sens in
                if reglable { seance.fleche(haut: sens == .increment) }
            }
    }

}

/// Le doigt sur une tuile qui se règle : appui court = basculer, appui long = réglage, glisser = le niveau suit.
private struct GesteNiveau: ViewModifier {
    let actif: Bool
    let reglable: Bool
    let detaillee: Bool
    let seance: SeanceNiveau
    let taille: CGSize
    let pas: Int

    func body(content: Content) -> some View {
        if !actif {
            content
        } else if !reglable {
            // La variante « interrupteur » d'une lampe : un toucher, rien d'autre.
            content.onTapGesture { seance.toucherCourt() }
        } else {
            content.gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { v in
                        if detaillee, MesuresTuile.rectCurseur(taille: taille).insetBy(dx: -4, dy: -10).contains(v.startLocation) {
                            let r = MesuresTuile.rectCurseur(taille: taille)
                            seance.curseur(x: Double(v.location.x - r.minX), largeur: Double(r.width), pas: pas)
                        } else {
                            seance.doigt(y: Double(v.location.y))
                        }
                    }
                    .onEnded { _ in
                        seance.doigtLeve()
                        seance.curseurFini()
                    })
        }
    }
}

// MARK: - Interrupteur

struct TuileInterrupteurVive: View {
    let c: ContexteMaison
    let element: ElementRiche
    let emplacement: PlanMaison.Emplacement
    let taille: CGSize
    @State private var seance: SeanceBouton

    init(c: ContexteMaison, element: ElementRiche, emplacement: PlanMaison.Emplacement, taille: CGSize) {
        self.c = c
        self.element = element
        self.emplacement = emplacement
        self.taille = taille
        _seance = State(initialValue: SeanceBouton(id: element.id, entite: element.entite, envoyeur: c.envoyeur))
    }

    var body: some View {
        let allume: Bool = { if case .interrupteur(let a) = element.genre { return a } else { return false } }()
        TuileStatique(p: c.p, element: element, emplacement: emplacement, taille: taille,
                      affichage: AffichageTuile(attenuee: c.etat.attenuation(de: element.id), phrase: c.etat.phrasePour(element.id)))
            .secousse(c.etat.secousses[element.id] ?? 0)
            .contentShape(Rectangle())
            .onTapGesture {
                guard emplacement.geste, let cmd = element.basculer else { return }
                seance.basculer(commande: cmd, allume: allume, epoque: c.epoque)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: element.libelle))
            .accessibilityValue(Text(verbatim: allume ? L("Allumée") : L("Éteinte")))
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Scène

struct TuileSceneVive: View {
    let c: ContexteMaison
    let element: ElementRiche
    let emplacement: PlanMaison.Emplacement
    let taille: CGSize
    @State private var seance: SeanceBouton

    init(c: ContexteMaison, element: ElementRiche, emplacement: PlanMaison.Emplacement, taille: CGSize) {
        self.c = c
        self.element = element
        self.emplacement = emplacement
        self.taille = taille
        _seance = State(initialValue: SeanceBouton(id: element.id, entite: element.entite, envoyeur: c.envoyeur))
    }

    private var boutons: [BoutonSceneRiche] { if case .scene(let b, _) = element.genre { return b } else { return [] } }
    private var active: String? { if case .scene(_, let a) = element.genre { return a } else { return nil } }

    var body: some View {
        // L'onde part d'où le doigt a touché le bouton ; les autres boutons gardent leur centre.
        let onde = c.etat.ondes[element.id]
        // Les couleurs de chaque bouton : déclarées par la réponse, sinon mémorisées au dernier relevé, sinon aucune.
        let couleurs = Dictionary(boutons.map { ($0.commande, c.etat.couleurs(scene: element.id, bouton: $0).couleurs) },
                                  uniquingKeysWith: { premier, _ in premier })
        let affichage = AffichageTuile(attenuee: c.etat.attenuation(de: element.id), phrase: c.etat.phrasePour(element.id),
                                       originesScene: onde.map { [$0.commande: $0.origine] } ?? [:], couleursScene: couleurs)
        TuileStatique(p: c.p, element: element, emplacement: emplacement, taille: taille, affichage: affichage)
            .secousse(c.etat.secousses[element.id] ?? 0)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture(coordinateSpace: .local).onEnded { v in
                guard emplacement.geste else { return }
                let cadres = DessinScene.cadres(taille: taille, nombre: boutons.count)
                guard let i = cadres.firstIndex(where: { $0.insetBy(dx: -4, dy: -4).contains(v.location) }) else { return }
                let r = cadres[i]
                let origine = CGPoint(x: min(max((v.location.x - r.minX) / max(r.width, 1), 0), 1),
                                      y: min(max((v.location.y - r.minY) / max(r.height, 1), 0), 1))
                seance.lancerScene(commande: boutons[i].commande, origine: origine, epoque: c.epoque)
            })
    }
}

// MARK: - Thermostat

struct TuileThermostatVive: View {
    let c: ContexteMaison
    let element: ElementRiche
    let emplacement: PlanMaison.Emplacement
    let taille: CGSize
    @State private var seance: SeanceConsigne

    init(c: ContexteMaison, element: ElementRiche, emplacement: PlanMaison.Emplacement, taille: CGSize) {
        self.c = c
        self.element = element
        self.emplacement = emplacement
        self.taille = taille
        _seance = State(initialValue: SeanceConsigne(id: element.id, entite: element.entite, envoyeur: c.envoyeur))
    }

    var body: some View {
        if case .thermostat(let consigne, let mesure, let bornes) = element.genre {
            let pas: (haut: () -> Void, bas: () -> Void)? = {
                guard emplacement.geste, let b = bornes else { return nil }
                return (haut: { seance.pas(haut: true, courante: consigne, bornes: b) },
                        bas: { seance.pas(haut: false, courante: consigne, bornes: b) })
            }()
            TuileStatique(p: c.p, element: element, emplacement: emplacement, taille: taille,
                          affichage: AffichageTuile(attenuee: c.etat.attenuation(de: element.id), phrase: c.etat.phrasePour(element.id)),
                          pas: pas)
                .secousse(c.etat.secousses[element.id] ?? 0)
                .onChange(of: element.regler, initial: true) { _, cmd in seance.synchroniser(commande: cmd, epoque: c.epoque) }
                .onChange(of: c.epoque) { _, e in seance.synchroniser(commande: element.regler, epoque: e) }
        }
    }
}
