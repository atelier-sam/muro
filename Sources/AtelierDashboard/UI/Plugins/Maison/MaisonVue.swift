import SwiftUI
import MonitorEngine

// MARK: - La page Maison (V1.7)
//
// Les commandes riches d'un plugin, rangées PAR PIÈCE dans la forme que la personne a donnée à la carte : un titre Playfair en
// italique au-dessus des tuiles de la pièce, la lampe principale en hauteur, chaque tuile à son geste. Dans l'ordre de
// l'empilement : les halos des lampes allumées (derrière TOUT, ils débordent de leur tuile), les titres, les tuiles. La
// teinte d'une lampe est la seule couleur libre de la page ; tout le reste vient des jetons du thème.
//
// La mise en page (`PlanMaison`) et les nombres des effets (`EffetsMaisonPlan`) sont purs et testés. Deux vues :
//  - `MaisonMiseEnPage` pose halos, titres et tuiles, SANS rien savoir du geste : on lui donne les éléments à dessiner
//    (déjà projetés) et ce qui dessine une tuile. Les captures l'appellent avec des tuiles sans état ;
//  - `MaisonVue` est la page VIVANTE : elle projette les éléments par l'état optimiste et donne à chaque tuile son geste.
// Les lueurs de la page remontent par préférence (`LueursPageCle`) jusqu'à la scène, qui éclaire son fond.

struct MaisonMiseEnPage<Tuile: View>: View {
    let p: Palette
    /// Les éléments à dessiner, DÉJÀ projetés (valeur demandée comprise).
    let elements: [ElementRiche]
    let forme: Forme
    var grille: GeometrieGrille = .mur
    /// La variante que la personne préfère pour les lampes de cette carte (Réglages, par exemplaire).
    var preferee: VarianteRiche? = nil
    /// Le niveau que le DOIGT montre, par élément : le halo et le fond le suivent, pas la dernière réponse du plugin.
    var niveauxMontres: [String: Int] = [:]
    /// La tuile soulevée : elle passe au-dessus de ses voisines, dont elle projette l'ombre (sans quoi une voisine peinte
    /// après elle la recouvrirait).
    var levee: String? = nil
    /// Dessine UNE tuile : son emplacement, son élément (`nil` pour « N autres ») et sa taille.
    @ViewBuilder let tuile: (PlanMaison.Emplacement, ElementRiche?, CGSize) -> Tuile

    var body: some View {
        // Empilée (écran en hauteur), la page suit la case qu'elle reçoit ; ailleurs, la taille de sa forme.
        if PlanMaison.empileDebout(forme: forme, grille: grille) {
            GeometryReader { geo in page(geo.size) }
        } else {
            page(forme.taille(grille: grille))
        }
    }

    private func page(_ taille: CGSize) -> some View {
        let plan = PlanMaison.plan(elements: elements, forme: forme, preferee: preferee, grille: grille, taille: taille)
        let mesures = plan.mesures(grille: grille)
        let parId = Dictionary(elements.map { ($0.id, $0) }, uniquingKeysWith: { premier, _ in premier })
        let hautDesTitres: CGFloat = plan.avecEntete ? PlanMaison.bandeEnTete : 0

        return ZStack(alignment: .topLeading) {
            // 1. Les halos, sous tout : une lampe allumée éclaire autour d'elle, pas seulement dans sa tuile.
            ForEach(plan.emplacements) { e in
                if let l = lueur(e, parId: parId) {
                    let cadre = e.cadre ?? mesures.cadre(colonne: e.colonne, ligne: e.ligne, colonnes: e.colonnes, lignes: e.lignes)
                    HaloNeon(teinte: l.teinte.halo(claire: p.estClair).couleur,
                             intensite: HaloLampe.intensite(allume: true, niveau: l.niveau, claire: p.estClair))
                        .frame(width: cadre.width, height: cadre.height)
                        .offset(x: cadre.minX, y: cadre.minY)
                }
            }
            // 2. L'en-tête de la page (comme les autres pages du mur) : « Maison » et son résumé calculé.
            if plan.avecEntete {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    Text(verbatim: L("Maison"))
                        .font(Self.fonteEnTete)
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(verbatim: PlanMaison.resume(elements: elements))
                        .font(Typo.sans(13.5, weight: .medium))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }
                .frame(width: taille.width, height: PlanMaison.bandeEnTete - 6, alignment: .bottom)
            }
            // 3. Les titres de pièce.
            ForEach(plan.titres, id: \.titre) { titre in
                let cadre = titre.cadre ?? mesures.cadre(colonne: titre.colonne, ligne: 0, colonnes: titre.colonnes, lignes: 1)
                Text(verbatim: titre.titre)
                    .font(Self.fonteTitre)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .frame(width: cadre.width, height: PlanMaison.bandeTitres - 6, alignment: .bottomLeading)
                    .offset(x: cadre.minX, y: titre.cadre?.minY ?? hautDesTitres)
                    .accessibilityAddTraits(.isHeader)
            }
            // 4. Les tuiles.
            ForEach(plan.emplacements) { e in
                let cadre = e.cadre ?? mesures.cadre(colonne: e.colonne, ligne: e.ligne, colonnes: e.colonnes, lignes: e.lignes)
                tuile(e, parId[e.id], cadre.size)
                    .frame(width: cadre.width, height: cadre.height)
                    .anchorPreference(key: LueursPageCle.self, value: .bounds) { ancre in
                        guard let l = lueur(e, parId: parId) else { return [] }
                        return [LueurPage(id: e.id, teinte: l.teinte, niveau: l.niveau, cadre: ancre)]
                    }
                    .offset(x: cadre.minX, y: cadre.minY)
                    // Une tuile qui change de taille ou de dessin repart d'un geste neuf (la hauteur du geste en dépend).
                    // Une tuile dont l'ENTITÉ change aussi : le geste commencé (ou l'action armée) valait pour l'appareil que la
                    // personne voyait, jamais pour celui qui prend sa place sous le même identifiant.
                    .id("\(e.id)|\(parId[e.id]?.entite ?? "")|\(Int(cadre.width))x\(Int(cadre.height))|\(e.dessin)")
                    .zIndex(e.id == levee ? 1 : 0)
            }
        }
        .frame(width: taille.width, height: taille.height, alignment: .topLeading)
    }

    /// Le titre d'une pièce : Playfair en italique (la maquette que la personne a validée, et non la famille « titres » du thème : voir
    /// `docs/DESIGN.md`, « Typographie ») ; la police système en italique sans elle.
    static var fonteTitre: Font { playfairItalique(20) }
    /// Le titre de la page, plus grand que celui d'une pièce.
    static var fonteEnTete: Font { playfairItalique(26) }

    /// La déclaration est dans `Typo.playfairItalique` : les Réglages parlent la même langue de titres.
    private static func playfairItalique(_ taille: CGFloat) -> Font { Typo.playfairItalique(taille) }

    // MARK: Une lampe allumée

    private struct Lueur {
        let teinte: TeinteLampe
        let niveau: Int
    }

    /// La lueur d'une tuile de lampe allumée (halo et fond de page), au niveau que le doigt montre ou, sinon, celui de
    /// l'élément. `nil` : pas une lampe, éteinte, ou niveau nul.
    private func lueur(_ e: PlanMaison.Emplacement, parId: [String: ElementRiche]) -> Lueur? {
        switch e.dessin {
        case .lampeRemplissage, .lampeDetaillee, .lampeInterrupteur: break
        default: return nil
        }
        guard let src = parId[e.id], case .variateur(_, let allume, let niveau, let couleur) = src.genre else { return nil }
        let montre = niveauxMontres[e.id]
        let n = montre ?? niveau
        guard (montre != nil ? n > 0 : allume && n > 0) else { return nil }
        return Lueur(teinte: LampeCouleur.teinte(couleur), niveau: n)
    }
}

// MARK: - La page vivante

struct MaisonVue: View {
    let p: Palette
    let elements: [ElementRiche]
    /// `generatedAtEpoch` de la réponse montrée.
    let epoque: Int
    let forme: Forme
    var grille: GeometrieGrille = .mur
    var preferee: VarianteRiche? = nil
    let etat: EtatMaison
    let envoyeur: EnvoyeurMaison
    var pasDe: (String) -> Int = { _ in 1 }
    /// L'instant de la présentation (injecté : une capture est reproductible). `nil` = maintenant.
    var maintenant: Date? = nil
    /// V1.7 bis : dit au modèle que cette page est regardée (ou ne l'est plus) et quelles entités elle affiche, pour que
    /// l'abonnement ne suive que cela et seulement tant qu'on la regarde. `nil` : pas d'abonnement (captures, essais).
    var presence: ((UUID, PresenceMaison) -> Void)? = nil
    /// La page est-elle regardée ? Posé par le carrousel (page courante ET application visible) ; vrai ailleurs.
    @Environment(\.animationsVivantes) private var regardee
    @State private var jeton = UUID()

    /// Ce que la page dit d'elle-même au modèle : regardée ou non, et les entités des éléments DESSINÉS.
    private var etatPresence: PresenceMaison {
        guard presence != nil else { return .absente }
        // Empilée, la hauteur reçue n'est connue qu'à la mise en page : on suit tout ce qu'elle pourrait montrer.
        let haute = PlanMaison.empileDebout(forme: forme, grille: grille)
            ? CGSize(width: forme.taille(grille: grille).width, height: 4000) : nil
        let plan = PlanMaison.plan(elements: elements, forme: forme, preferee: preferee, grille: grille, taille: haute)
        return PresenceMaison(visible: regardee, entites: PlanMaison.entitesAffichees(plan: plan, elements: elements))
    }

    var body: some View {
        let t = maintenant ?? Date()
        let projetes = elements.map { etat.elementProjete($0, epoqueCourante: epoque, maintenant: t) }
        let c = ContexteMaison(p: p, etat: etat, envoyeur: envoyeur, epoque: epoque, pasDe: pasDe)

        MaisonMiseEnPage(p: p, elements: projetes, forme: forme, grille: grille, preferee: preferee,
                         niveauxMontres: etat.niveauxMontres, levee: etat.tuileLevee) { e, el, taille in
            tuile(e, el, taille, c)
        }
        // Une réponse du plugin qui arrive change les valeurs au ressort `reglage` ; un geste, lui, a SA transaction.
        .animationMouvement(.reglage, value: epoque)
        .onChange(of: epoque) { _, nouvelle in etat.purger(epoqueCourante: nouvelle) }
        .onChange(of: etatPresence, initial: true) { _, dit in presence?(jeton, dit) }
        .onDisappear { presence?(jeton, .absente) }
    }

    @ViewBuilder
    private func tuile(_ e: PlanMaison.Emplacement, _ el: ElementRiche?, _ taille: CGSize, _ c: ContexteMaison) -> some View {
        if case .autres(let n) = e.dessin {
            DessinAutres(p: p, taille: taille, nombre: n, attenuee: etat.attenuation(de: e.id))
        } else if let el {
            switch e.dessin {
            case .lampeRemplissage, .lampeDetaillee, .lampeInterrupteur, .volet:
                TuileNiveauVive(c: c, element: el, emplacement: e, taille: taille)
            case .interrupteur:
                TuileInterrupteurVive(c: c, element: el, emplacement: e, taille: taille)
            case .scene:
                TuileSceneVive(c: c, element: el, emplacement: e, taille: taille)
            case .thermostat:
                TuileThermostatVive(c: c, element: el, emplacement: e, taille: taille)
            case .accessoire:
                TuileAccessoireVive(c: c, element: el, emplacement: e, taille: taille)
            case .inconnu:
                // Le composant inconnu n'a pas de geste : une phrase, et le Dashboard ne devine rien.
                TuileStatique(p: p, element: el, emplacement: e, taille: taille,
                              affichage: AffichageTuile(attenuee: etat.attenuation(de: e.id)))
            case .autres:
                EmptyView()
            }
        }
    }
}
