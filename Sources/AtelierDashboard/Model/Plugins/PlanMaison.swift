// PlanMaison.swift
//
// La mise en page d'une carte de plugin qui décrit des COMMANDES RICHES (V1.7) : PURE, testée sans SwiftUI, comme
// `PlanCartePlugin`. Elle décide où va chaque tuile (lampe, interrupteur, scène, thermostat, volet), quelle variante de
// lampe se dessine, quelles pièces ont un titre et ce qui ne tient pas. La vue (`MaisonVue`) ne fait que peindre.
//
// Le principe (maquette validée par la personne, PLAN §1.7) : la forme que la personne a choisie est une petite grille de tuiles
// (1 x 1 pour la petite forme, jusqu'à 4 x 2 pour le plein mur, le « page Maison » de la maquette). Les tuiles sont
// REGROUPÉES PAR PIÈCE, dans l'ordre, colonne après colonne, SANS TROU : une pièce reprend la colonne où la précédente s'est
// arrêtée au lieu d'en ouvrir une neuve. Son titre se pose au-dessus de ses tuiles de la première ligne ; une tuile qui n'est
// pas sous son titre dit sa pièce sous son nom. La lampe principale d'une pièce et le volet prennent la forme haute quand
// la grille a deux lignes ET que toutes les tuiles tiennent ainsi : sinon ils redeviennent des tuiles simples, l'un après
// l'autre, avant qu'un seul élément soit replié. On ne replie en « N autres » QUE ce qui ne tient réellement pas, jamais un
// trou ni une coupure muette.
//
// Les formes à deux lignes et trois colonnes au moins (grande, plein mur) portent aussi l'EN-TÊTE de page, comme les autres
// pages du mur : « Maison » et une ligne de résumé calculée (`resume`).
//
// Aucun texte venu du plugin ne passe ici autrement qu'en donnée : le plan ne l'interprète jamais.

import CoreGraphics
import Foundation
import MonitorEngine

enum PlanMaison {

    // MARK: Mesures

    /// L'écart entre deux tuiles : celui des cases du mur.
    static let gouttiere: CGFloat = 16
    /// La bande des titres de pièce (titre + son écart avec les tuiles).
    static let bandeTitres: CGFloat = 34
    /// La bande de l'en-tête de page (« Maison » + son résumé, et son écart avec ce qui suit).
    static let bandeEnTete: CGFloat = 40
    /// Largeur minimale d'une tuile pour dessiner une lampe « détaillée » (nom, curseur, température) sans l'écraser.
    static let largeurDetaillee: CGFloat = 200

    /// Combien de tuiles de large et de haut une forme porte (le plein mur en a QUATRE de large, comme la maquette, pas
    /// cinq : une tuile y mesure 216 pt, assez pour la lampe détaillée).
    struct Grille: Equatable, Sendable {
        let colonnes: Int
        let lignes: Int
        var cases: Int { colonnes * lignes }
    }

    static func grille(_ forme: Forme) -> Grille {
        switch forme {
        case .small: Grille(colonnes: 1, lignes: 1)
        case .medium: Grille(colonnes: 2, lignes: 1)
        case .wide: Grille(colonnes: 3, lignes: 1)
        case .tall: Grille(colonnes: 2, lignes: 2)
        case .large: Grille(colonnes: 3, lignes: 2)
        case .full: Grille(colonnes: 4, lignes: 2)
        // Jamais servie à un plugin (`FormesPlugin` ne produit pas `colonne`) : la réponse suit les cases, pour qu'un switch
        // exhaustif ne cache pas une forme de l'hôte.
        case .colonne: Grille(colonnes: 1, lignes: 2)
        }
    }

    /// Les titres de pièce se lisent quand la forme a deux lignes et au moins deux colonnes : en dessous, la pièce est
    /// dite sous le nom de la tuile (« Lampe / Salon »), comme dans la maquette.
    static func titresPossibles(_ forme: Forme) -> Bool {
        let g = grille(forme)
        return g.lignes == 2 && g.colonnes >= 2
    }

    /// L'en-tête de page (« Maison » et son résumé) demande deux lignes et trois colonnes au moins : plus petite, la forme n'a
    /// pas la place d'une bande de plus sans écraser les tuiles.
    static func entetePossible(_ forme: Forme) -> Bool {
        let g = grille(forme)
        return g.lignes == 2 && g.colonnes >= 3
    }

    /// Ce que mesure une case de la grille, et où commence la première ligne.
    struct Mesures: Equatable, Sendable {
        let largeurCase: CGFloat
        let hauteurCase: CGFloat
        /// Le décalage vertical de la première ligne (l'en-tête et la bande des titres, ou 0).
        let decalage: CGFloat
        let grille: Grille

        /// Le cadre d'une tuile qui occupe `colonnes` x `lignes` cases à partir de (`colonne`, `ligne`), dans le repère de la carte.
        func cadre(colonne: Int, ligne: Int, colonnes: Int, lignes: Int) -> CGRect {
            let g = PlanMaison.gouttiere
            return CGRect(x: CGFloat(colonne) * (largeurCase + g),
                          y: decalage + CGFloat(ligne) * (hauteurCase + g),
                          width: CGFloat(colonnes) * largeurCase + CGFloat(max(0, colonnes - 1)) * g,
                          height: CGFloat(lignes) * hauteurCase + CGFloat(max(0, lignes - 1)) * g)
        }
    }

    /// Les cases de la forme : la hauteur utile est TOUTE la hauteur de la forme moins les bandes (en-tête, titres) et les
    /// gouttières ; les lignes la remplissent, sans bande vide en haut ni en bas.
    static func mesures(forme: Forme, avecTitres: Bool, avecEntete: Bool = false, grille mur: GeometrieGrille = .mur) -> Mesures {
        let g = grille(forme)
        let t = forme.taille(grille: mur)
        let decalage = (avecEntete ? bandeEnTete : 0) + (avecTitres ? bandeTitres : 0)
        let l = (t.width - gouttiere * CGFloat(g.colonnes - 1)) / CGFloat(g.colonnes)
        let h = (t.height - decalage - gouttiere * CGFloat(g.lignes - 1)) / CGFloat(g.lignes)
        return Mesures(largeurCase: l, hauteurCase: h, decalage: decalage, grille: g)
    }

    // MARK: Ce qui se dessine

    enum Dessin: Equatable, Sendable {
        case lampeRemplissage
        case lampeDetaillee
        case lampeInterrupteur
        case interrupteur
        case scene
        case thermostat
        case volet
        /// Un accessoire universel (V1.7 bis) : icône, état court, teinte, zéro à deux contrôles d'une liste fermée.
        case accessoire
        /// Un composant que ce Dashboard ne dessine pas : son nom (assaini par le contrat), la phrase est dans l'emplacement.
        case inconnu(String)
        /// Les éléments qui ne tiennent pas : leur nombre, tuile qui remplace la dernière.
        case autres(Int)
    }

    struct Emplacement: Identifiable, Equatable, Sendable {
        /// L'identifiant de l'élément (`autres` : « autres »).
        let id: String
        let colonne: Int
        let ligne: Int
        let colonnes: Int
        let lignes: Int
        let dessin: Dessin
        /// Faux : la tuile s'affiche sans geste (le manifeste refuse une commande citée, ou le plugin n'en cite aucune).
        let geste: Bool
        /// La phrase dite sous l'élément : le refus du manifeste, ou le composant inconnu. Jamais un texte du plugin.
        let phrase: String?
        /// La pièce se lit sous le nom de la tuile (aucun titre de pièce au-dessus).
        let pieceSousLeNom: Bool
        /// Debout, la tuile a son cadre propre (les pièces s'empilent) ; `nil` : la case de la grille.
        var cadre: CGRect? = nil
    }

    struct TitrePiece: Equatable, Sendable {
        let titre: String
        let colonne: Int
        let colonnes: Int
        /// Debout : le cadre du titre ; `nil` : au-dessus de ses colonnes.
        var cadre: CGRect? = nil
    }

    struct Plan: Equatable, Sendable {
        let forme: Forme
        let grille: Grille
        let emplacements: [Emplacement]
        /// Vide : pas de bande de titres.
        let titres: [TitrePiece]
        /// Les éléments qui ne tiennent pas (la tuile « autres » les compte, le dernier élément montré compris).
        let reste: Int
        var avecTitres: Bool { !titres.isEmpty }
        /// La forme porte l'en-tête de page (« Maison » et son résumé).
        var avecEntete: Bool { debout || PlanMaison.entetePossible(forme) }
        /// La page empilée d'un écran en hauteur.
        var debout = false
        /// Les mesures des cases de ce plan : en-tête et titres déduits de la hauteur.
        func mesures(grille mur: GeometrieGrille = .mur) -> Mesures {
            PlanMaison.mesures(forme: forme, avecTitres: avecTitres, avecEntete: avecEntete, grille: mur)
        }
    }

    // MARK: Les variantes d'une lampe

    /// La variante dessinée : la PRÉFÉRENCE de la personne (Réglages, par exemplaire) si le plugin l'accepte et si la tuile la
    /// porte, sinon la première que le plugin accepte et qui tient. `nil` : le plugin n'en accepte aucune (aucune commande
    /// citée ne tient) : la lampe se montre sans geste, en remplissage.
    static func variante(acceptees: [VarianteRiche], preferee: VarianteRiche?, detailleePossible: Bool) -> VarianteRiche? {
        let ordre = (preferee.map { [$0] } ?? []) + acceptees
        return ordre.first { v in
            acceptees.contains(v) && (v != .detaillee || detailleePossible)
        }
    }

    // MARK: Ce que la page montre vraiment (abonnement, V1.7 bis)

    /// Les entités des éléments DESSINÉS par ce plan : un élément replié dans « N autres » n'est pas affiché, donc pas suivi
    /// (l'abonnement ne reçoit que ce que la page montre). Un élément sans `entite` n'en apporte pas.
    static func entitesAffichees(plan: Plan, elements: [ElementRiche]) -> Set<String> {
        let parId = Dictionary(elements.map { ($0.id, $0) }, uniquingKeysWith: { premier, _ in premier })
        var entites = Set<String>()
        for e in plan.emplacements {
            if case .autres = e.dessin { continue }
            if let entite = parId[e.id]?.entite { entites.insert(entite) }
        }
        return entites
    }

    // MARK: La page empilée (écran en hauteur)

    static let hauteurTuileDebout: CGFloat = 96
    static let bandeTitreDebout: CGFloat = 36

    /// Sur un écran en hauteur, une carte qui prend au moins deux lignes et l'essentiel de la largeur empile ses pièces : des
    /// tuiles à hauteur fixe, sur deux colonnes, au lieu d'une grille étirée.
    static func empileDebout(forme: Forme, grille mur: GeometrieGrille) -> Bool {
        mur.debout && grille(forme).lignes == 2 && grille(forme).colonnes >= 2
            && forme.taille(grille: mur).width >= mur.zone.width * 0.9
    }

    /// Les pièces l'une sous l'autre, chacune sur deux colonnes. Une tuile ne grandit jamais : la place en plus montre une
    /// pièce de plus, et ce qui ne tient pas se compte dans « N autres ».
    static func planDebout(elements: [ElementRiche], forme: Forme, preferee: VarianteRiche?, taille: CGSize) -> Plan {
        let largeur = (taille.width - gouttiere) / 2
        var pieces: [(titre: String?, elements: [ElementRiche])] = []
        for e in elements {
            if let i = pieces.firstIndex(where: { $0.titre == e.piece }) { pieces[i].elements.append(e) }
            else { pieces.append((e.piece, [e])) }
        }
        let g = Grille(colonnes: 2, lignes: 1)
        var places: [Emplacement] = []
        var titres: [TitrePiece] = []
        var y = bandeEnTete
        var colonne = 0
        var perdus = 0
        for piece in pieces {
            if colonne > 0 { y += hauteurTuileDebout + gouttiere; colonne = 0 }
            let bande = piece.titre == nil ? 0 : bandeTitreDebout
            // Un titre ne reste jamais seul : il lui faut la place d'une rangée dessous.
            guard perdus == 0, y + bande + hauteurTuileDebout <= taille.height else { perdus += piece.elements.count; continue }
            if let titre = piece.titre {
                titres.append(TitrePiece(titre: titre, colonne: 0, colonnes: 2,
                                         cadre: CGRect(x: 0, y: y, width: taille.width, height: bande - 6)))
                y += bande
            }
            for e in piece.elements {
                var (dessin, gabarit) = choisir(e, preferee: preferee, premierDeLaPiece: false, grille: g,
                                                detailleePossible: true, largeurUnite: largeur)
                // La hauteur est fixe : le volet, haut ailleurs, prend une tuile comme les autres.
                gabarit.1 = 1
                if colonne + gabarit.0 > 2 { y += hauteurTuileDebout + gouttiere; colonne = 0 }
                guard perdus == 0, y + hauteurTuileDebout <= taille.height else { perdus += 1; continue }
                var place = emplacement(e, dessin: dessin, colonne, 0, gabarit, pieceSousLeNom: false)
                place.cadre = CGRect(x: CGFloat(colonne) * (largeur + gouttiere), y: y,
                                     width: gabarit.0 == 2 ? taille.width : largeur, height: hauteurTuileDebout)
                places.append(place)
                colonne += gabarit.0
                if colonne >= 2 { y += hauteurTuileDebout + gouttiere; colonne = 0 }
            }
        }
        // « N autres » remplace la dernière tuile posée et la compte.
        var reste = perdus
        if perdus > 0, let derniere = places.last {
            reste = perdus + 1
            places[places.count - 1] = Emplacement(id: "autres", colonne: derniere.colonne, ligne: 0, colonnes: derniere.colonnes,
                                                   lignes: 1, dessin: .autres(reste), geste: false, phrase: nil,
                                                   pieceSousLeNom: false, cadre: derniere.cadre)
        }
        var plan = Plan(forme: forme, grille: g, emplacements: places, titres: titres, reste: reste)
        plan.debout = true
        return plan
    }

    // MARK: Le plan

    /// - `preferee` : la variante de lampe que la personne a choisie pour CET exemplaire (nil : celle du plugin).
    /// `taille` : la case réellement reçue, lue par la page empilée seule (sa case peut être plus haute que la forme).
    static func plan(elements: [ElementRiche], forme: Forme, preferee: VarianteRiche? = nil,
                     grille mur: GeometrieGrille = .mur, taille: CGSize? = nil) -> Plan {
        if empileDebout(forme: forme, grille: mur) {
            return planDebout(elements: elements, forme: forme, preferee: preferee, taille: taille ?? forme.taille(grille: mur))
        }
        let g = grille(forme)
        let largeurUnite = mesures(forme: forme, avecTitres: titresPossibles(forme), grille: mur).largeurCase
        let detailleePossible = largeurUnite >= largeurDetaillee || g.colonnes >= 2

        // Les pièces, dans l'ordre de leur première apparition ; les éléments sans pièce forment la leur.
        var pieces: [(titre: String?, elements: [ElementRiche])] = []
        for e in elements {
            if let i = pieces.firstIndex(where: { $0.titre == e.piece }) { pieces[i].elements.append(e) }
            else { pieces.append((e.piece, [e])) }
        }

        // Ce que chaque élément veut, dans l'ordre des pièces (la première lampe d'une pièce et le volet veulent la hauteur).
        var voulus: [Voulu] = []
        for (i, piece) in pieces.enumerated() {
            var premier = true
            for e in piece.elements {
                let (dessin, gabarit) = choisir(e, preferee: preferee, premierDeLaPiece: premier, grille: g,
                                                detailleePossible: detailleePossible, largeurUnite: largeurUnite)
                premier = false
                voulus.append(Voulu(element: e, piece: i, dessin: dessin, gabarit: gabarit))
            }
        }

        // On essaie d'abord avec TOUTES les hauteurs voulues, puis une de moins (la dernière demandée perd la sienne la
        // première), jusqu'à ce que tout tienne : un élément n'est replié que si, même sans aucune hauteur, il ne tient pas.
        let veulentLaHauteur = voulus.indices.filter { voulus[$0].gabarit.1 == 2 }
        var meilleure: Pose?
        for k in stride(from: veulentLaHauteur.count, through: 0, by: -1) {
            let pose = poser(voulus, hauts: Set(veulentLaHauteur.prefix(k)), grille: g)
            if meilleure == nil || pose.nonMontres < (meilleure?.nonMontres ?? Int.max) { meilleure = pose }
            if pose.nonMontres == 0 { break }
        }
        var posees = meilleure?.posees ?? []
        let nonMontres = meilleure?.nonMontres ?? 0

        // La tuile « autres » remplace la dernière tuile posée, à sa place et de sa taille (aucun trou) : elle compte les
        // éléments perdus ET celui qu'elle recouvre.
        var reste = nonMontres
        if nonMontres > 0, g.cases >= 2, let derniere = posees.last {
            reste = nonMontres + 1
            posees[posees.count - 1] = Posee(element: nil, piece: -1, dessin: .autres(reste), colonne: derniere.colonne,
                                             ligne: derniere.ligne, colonnes: derniere.colonnes, lignes: derniere.lignes)
        }

        // À qui appartient chaque case : le titre d'une pièce se pose sur ses tuiles de la PREMIÈRE ligne.
        var proprietaire: [Int: Int] = [:]
        for t in posees where t.piece >= 0 {
            for c in t.colonne..<(t.colonne + t.colonnes) { for l in t.ligne..<(t.ligne + t.lignes) { proprietaire[l * g.colonnes + c] = t.piece } }
        }
        let titresAutorises = titresPossibles(forme)
        var titres: [TitrePiece] = []
        var colonnesDuTitre: [Int: Range<Int>] = [:]
        if titresAutorises {
            for (i, piece) in pieces.enumerated() {
                guard let titre = piece.titre, let premiere = (0..<g.colonnes).first(where: { proprietaire[$0] == i }) else { continue }
                var fin = premiere + 1
                while fin < g.colonnes, proprietaire[fin] == i { fin += 1 }
                titres.append(TitrePiece(titre: titre, colonne: premiere, colonnes: fin - premiere))
                colonnesDuTitre[i] = premiere..<fin
            }
            titres.sort { $0.colonne < $1.colonne }
        }

        let places: [Emplacement] = posees.map { t in
            guard let e = t.element else {
                return Emplacement(id: "autres", colonne: t.colonne, ligne: t.ligne, colonnes: t.colonnes, lignes: t.lignes,
                                   dessin: t.dessin, geste: false, phrase: nil, pieceSousLeNom: false)
            }
            // Une tuile qui n'est pas sous le titre de SA pièce (sans titre possible, sans titre, ou dans la colonne d'une autre
            // pièce) dit sa pièce sous son nom.
            let sousSonTitre = colonnesDuTitre[t.piece]?.contains(t.colonne) == true && proprietaire[t.colonne] == t.piece
            return emplacement(e, dessin: t.dessin, t.colonne, t.ligne, (t.colonnes, t.lignes), pieceSousLeNom: !sousSonTitre)
        }
        return Plan(forme: forme, grille: g, emplacements: places, titres: titres, reste: reste)
    }

    // MARK: Poser les tuiles

    /// Un élément et ce que le plan en veut : son dessin, et sa taille de préférence (colonnes, lignes).
    private struct Voulu {
        let element: ElementRiche
        let piece: Int
        let dessin: Dessin
        let gabarit: (Int, Int)
    }

    /// Une tuile posée (`element` nil : la tuile « autres »).
    private struct Posee {
        let element: ElementRiche?
        let piece: Int
        let dessin: Dessin
        let colonne: Int
        let ligne: Int
        let colonnes: Int
        let lignes: Int
    }

    private struct Pose {
        var posees: [Posee] = []
        var nonMontres = 0
    }

    /// Pose les éléments, dans l'ordre, sur la grille : chacun à la première place libre en lisant colonne après colonne, de
    /// haut en bas, à partir de la première colonne qui a encore une case libre au début de SA pièce (une pièce reprend donc la
    /// colonne où la précédente s'est arrêtée, ou comble un creux, jamais un trou entre deux pièces). `hauts` : les rangs des
    /// éléments qui gardent la hauteur qu'ils voulaient ; les autres prennent une case. Un gabarit qui ne trouve pas de place se
    /// replie sur la case seule avant que l'élément soit abandonné.
    private static func poser(_ voulus: [Voulu], hauts: Set<Int>, grille g: Grille) -> Pose {
        var pris = Set<Int>()
        var pose = Pose()

        func libre(_ c: Int, _ l: Int, _ w: Int, _ h: Int) -> Bool {
            guard c + w <= g.colonnes, l + h <= g.lignes else { return false }
            for cc in c..<(c + w) { for ll in l..<(l + h) where pris.contains(ll * g.colonnes + cc) { return false } }
            return true
        }
        func occuper(_ c: Int, _ l: Int, _ w: Int, _ h: Int) {
            for cc in c..<(c + w) { for ll in l..<(l + h) { pris.insert(ll * g.colonnes + cc) } }
        }
        func premiereColonneLibre() -> Int {
            (0..<g.colonnes).first { c in (0..<g.lignes).contains { !pris.contains($0 * g.colonnes + c) } } ?? g.colonnes
        }
        func trouver(depuis debut: Int, _ w: Int, _ h: Int) -> (Int, Int)? {
            guard debut < g.colonnes else { return nil }
            for c in debut..<g.colonnes { for l in 0..<g.lignes where libre(c, l, w, h) { return (c, l) } }
            return nil
        }

        var pieceCourante = -1
        var debut = 0
        for (rang, v) in voulus.enumerated() {
            if v.piece != pieceCourante { pieceCourante = v.piece; debut = premiereColonneLibre() }
            let gabarit = v.gabarit.1 == 2 && !hauts.contains(rang) ? (v.gabarit.0, 1) : v.gabarit
            let essais = gabarit == (1, 1) ? [gabarit] : [gabarit, (1, 1)]
            var place: (Int, Int, (Int, Int))?
            for essai in essais {
                if let (c, l) = trouver(depuis: debut, essai.0, essai.1) { place = (c, l, essai); break }
            }
            guard let (c, l, taille) = place else { pose.nonMontres += 1; continue }
            occuper(c, l, taille.0, taille.1)
            pose.posees.append(Posee(element: v.element, piece: v.piece, dessin: v.dessin, colonne: c, ligne: l,
                                     colonnes: taille.0, lignes: taille.1))
        }
        return pose
    }

    // MARK: Le résumé de la page

    /// La ligne de résumé de l'en-tête, CALCULÉE des éléments (jamais écrite par le plugin) : combien de lumières sont allumées,
    /// et la température du premier thermostat avec sa pièce. « 3 lumières allumées · 19,5° dans la chambre ».
    static func resume(elements: [ElementRiche]) -> String {
        var parties: [String] = []
        var lampes = 0, allumees = 0
        for e in elements {
            if case .variateur(_, let allume, let niveau, _) = e.genre {
                lampes += 1
                if allume && niveau > 0 { allumees += 1 }
            }
        }
        if lampes > 0 {
            parties.append(allumees == 0 ? L("Aucune lumière allumée")
                           : allumees == 1 ? L("1 lumière allumée") : L("\(allumees) lumières allumées"))
        }
        for e in elements {
            guard case .thermostat(let consigne, let mesure, _) = e.genre else { continue }
            let valeur = mesure ?? consigne
            guard valeur.isFinite else { continue }
            let texte = mesure == nil ? L("consigne \(texteTemperature(valeur))") : texteTemperature(valeur)
            parties.append(temperature(texte, piece: e.piece))
            break
        }
        if parties.isEmpty { return elements.isEmpty ? L("Rien à montrer") : (elements.count == 1 ? L("1 élément") : L("\(elements.count) éléments")) }
        return parties.joined(separator: " · ")
    }

    /// « 19,5° dans la chambre » pour les pièces dont l'article est sûr ; « 19,5° (Chambre) » pour les autres : le Dashboard ne
    /// devine jamais le genre d'un nom qu'un plugin a choisi.
    static func temperature(_ texte: String, piece: String?) -> String {
        guard let piece, !piece.isEmpty else { return texte }
        let bas = piece.lowercased()
        // Le nom entier d'abord (« sous-sol »), puis son premier mot (« chambre d'amis »).
        let mot = bas.split(separator: " ").first.map(String.init) ?? bas
        let candidats = [bas, mot]
        let feminin = candidats.contains { feminines.contains($0) }
        let masculin = candidats.contains { masculines.contains($0) }
        let elide = "aeiouyéèêâîôû".contains(bas.first ?? "x")
        if elide && (feminin || masculin) { return L("\(texte) dans l'\(bas)") }
        if feminin { return L("\(texte) dans la \(bas)") }
        if masculin { return L("\(texte) dans le \(bas)") }
        return "\(texte) (\(piece))"
    }

    private static let feminines: Set<String> = [
        "chambre", "cuisine", "salle", "cave", "véranda", "terrasse", "cour", "buanderie", "mezzanine", "suite", "pièce",
        "bibliothèque", "entrée", "toilette", "serre", "remise", "cabane", "loggia",
    ]
    private static let masculines: Set<String> = [
        "salon", "bureau", "garage", "jardin", "couloir", "grenier", "sous-sol", "séjour", "balcon", "dressing", "atelier",
        "cellier", "hall", "palier", "patio", "étage", "escalier", "studio", "wc",
    ]

    // MARK: Un élément, une tuile

    private static func emplacement(_ e: ElementRiche, dessin: Dessin, _ c: Int, _ l: Int, _ taille: (Int, Int),
                                    pieceSousLeNom: Bool) -> Emplacement {
        var phrase = e.refus?.phrase
        if case .inconnu(let nom) = dessin {
            phrase = nom.isEmpty ? L("Ce composant n'existe pas dans cette app.")
                                 : L("Le composant « \(nom) » n'existe pas dans cette app.")
        }
        let aUnGeste: Bool
        switch e.genre {
        case .scene(let boutons, _): aUnGeste = !boutons.isEmpty
        case .accessoire(let a): aUnGeste = !a.controles.isEmpty
        case .inconnu: aUnGeste = false
        default: aUnGeste = e.basculer != nil || e.regler != nil
        }
        return Emplacement(id: e.id, colonne: c, ligne: l, colonnes: taille.0, lignes: taille.1, dessin: dessin,
                           geste: aUnGeste && e.refus == nil, phrase: phrase, pieceSousLeNom: pieceSousLeNom)
    }

    /// Le dessin d'un élément et le nombre de cases (colonnes, lignes) qu'il demande.
    private static func choisir(_ e: ElementRiche, preferee: VarianteRiche?, premierDeLaPiece: Bool, grille g: Grille,
                                detailleePossible: Bool, largeurUnite: CGFloat) -> (Dessin, (Int, Int)) {
        let haute = g.lignes == 2
        switch e.genre {
        case .variateur(let acceptees, _, _, _):
            let v = variante(acceptees: acceptees, preferee: preferee, detailleePossible: detailleePossible) ?? .remplissage
            switch v {
            case .remplissage:
                // La lampe principale d'une pièce prend toute la hauteur (maquette : « Lampe · Salon »).
                return (.lampeRemplissage, premierDeLaPiece && haute ? (1, 2) : (1, 1))
            case .detaillee:
                return (.lampeDetaillee, largeurUnite >= largeurDetaillee ? (1, 1) : (min(2, g.colonnes), 1))
            case .interrupteur:
                return (.lampeInterrupteur, (1, 1))
            }
        case .interrupteur:
            return (.interrupteur, (1, 1))
        case .scene(let boutons, _):
            // Quatre boutons ou moins tiennent en deux colonnes dans une tuile de 216 pt ; au-delà, ou dans une tuile plus
            // étroite, la scène prend deux cases de large quand la grille les a.
            let etroit = largeurUnite < largeurDetaillee || boutons.count > 4
            return (.scene, (etroit && g.colonnes >= 2 ? 2 : 1, 1))
        case .thermostat:
            return (.thermostat, (1, 1))
        case .volet:
            // Un volet est une fenêtre : il prend la hauteur quand la grille en a deux (comme la lampe principale).
            return (.volet, (1, haute ? 2 : 1))
        case .accessoire:
            return (.accessoire, (1, 1))
        case .inconnu(let nom):
            return (.inconnu(nom), (1, 1))
        }
    }

    // MARK: Textes

    /// « 63 % » ; « Éteinte » à zéro pour une lampe (un volet fermé dit « 0 % »).
    static func texteNiveau(_ niveau: Int, lampe: Bool) -> String {
        lampe && niveau <= 0 ? L("Éteinte") : "\(niveau) %"
    }

    /// La consigne ou la mesure d'un thermostat : « 20,5° » (virgule française, une décimale seulement si elle compte).
    static func texteTemperature(_ t: Double) -> String {
        guard t.isFinite else { return "–" }
        let arrondi = (t * 10).rounded() / 10
        if arrondi == arrondi.rounded() { return "\(Int(arrondi))°" }
        return String(format: "%.1f", arrondi).replacingOccurrences(of: ".", with: ",") + "°"
    }

    /// Le niveau qu'un doigt posé à `x` sur un curseur de `largeur` point désigne (grille du pas, 0…100).
    static func niveauSurCurseur(x: Double, largeur: Double, pas: Int = 1) -> Int {
        guard x.isFinite, largeur.isFinite, largeur > 0 else { return 0 }
        let p = max(1, min(pas, 100))
        let brut = min(max(x / largeur, 0), 1) * 100
        let k = (brut / Double(p) + 0.5).rounded(.down)
        return min(Int(k) * p, (100 / p) * p)
    }
}
