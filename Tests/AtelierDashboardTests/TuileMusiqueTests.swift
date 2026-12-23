// TuileMusiqueTests.swift
//
// La tuile héros de la musique refaite (maquette « Retenu, groupé », 1/12) : le fond flouté et son voile CALCULÉ (le
// blanc se lit sur toutes les pochettes), la grille (pochette, bloc, commandes,
// titre réduit doucement) et les mots de la tuile (ligne de source, temps restant). Tout est pur : aucune vue, aucun
// réseau.

import CoreGraphics
import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

@Suite("Tuile musique : fond, voile, grille et mots")
struct TuileMusiqueTests {

    typealias Couleur = FondPochette.Couleur

    // MARK: Fabriques

    /// Une image RGBA de `cote` × `cote` : `fond` partout, `plage` sur les `part` premières lignes, `pastille` sur un carré.
    private func image(cote: Int = 24, fond: (UInt8, UInt8, UInt8), plage: (UInt8, UInt8, UInt8)? = nil, part: Double = 0,
                       pastille: (UInt8, UInt8, UInt8)? = nil, cotePastille: Int = 0, alpha: UInt8 = 255) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: cote * cote * 4)
        let lignesPlage = Int(Double(cote) * part)
        for y in 0..<cote { for x in 0..<cote {
            var c = fond
            if let plage, y < lignesPlage { c = plage }
            if let pastille, x < cotePastille, y >= cote - cotePastille { c = pastille }
            let i = (y * cote + x) * 4
            px[i] = c.0; px[i + 1] = c.1; px[i + 2] = c.2; px[i + 3] = alpha
        }}
        return px
    }

    /// Les pochettes de la maquette : nuit (bleu nuit sur 58 %, brun dessous, pastille orange), crème (crème sur 66 %,
    /// bande dorée, disque blanc).
    private var nuit: [UInt8] { image(fond: (0x8A, 0x65, 0x53), plage: (0x2B, 0x35, 0x60), part: 0.58,
                                      pastille: (0xE0, 0x92, 0x4E), cotePastille: 5) }
    private var creme: [UInt8] { image(fond: (0xE7, 0xC2, 0x7A), plage: (0xF4, 0xE9, 0xCC), part: 0.66,
                                       pastille: (0xFF, 0xFF, 0xFF), cotePastille: 5) }

    private func cgImage(_ px: [UInt8], cote: Int = 24) -> CGImage? {
        var octets = px
        return octets.withUnsafeMutableBytes { tampon in
            CGContext(data: tampon.baseAddress, width: cote, height: cote, bitsPerComponent: 8, bytesPerRow: cote * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .makeImage()
        }
    }

    private func c(_ hex: UInt32) -> Couleur {
        Couleur(r: Double(hex >> 16 & 0xFF) / 255, g: Double(hex >> 8 & 0xFF) / 255, b: Double(hex & 0xFF) / 255)
    }

    private func now(joue: Bool = true, appareil: String = "", source: String = "Spotify", playlist: String? = nil,
                     enPanne: Bool = false) -> NowPlaying {
        var n = NowPlaying(title: "T", artist: "A", album: "", progress: 0, elapsed: "0:00", duration: "0:00",
                           isPlaying: joue, device: appareil)
        n.sourceNom = source; n.playlist = playlist; n.sourceEnPanne = enPanne
        return n
    }

    // MARK: Le voile

    /// Le blanc sur la couleur sous le voile calculé pour elle.
    private func contrasteSousVoile(_ couleur: Couleur) -> Double {
        let v = FondPochette.voile(plusClaire: couleur)
        return FondPochette.contrasteBlanc(sur: couleur.sous(FondPochette.couleurVoile, opacite: v))
    }

    @Test("le blanc tient 4,5:1 sur toute pochette, de la nuit au blanc pur, voile au-dessus du texte")
    func contrasteToujours() {
        for hex: UInt32 in [0x2B3560, 0x8A6553, 0xE0924E, 0xF4E9CC, 0xE7C27A, 0xFFFFFF, 0xFFE600, 0x7FFF00, 0x00FFFF, 0x000000] {
            #expect(contrasteSousVoile(c(hex)) >= 4.5, "pochette #\(String(hex, radix: 16))")
        }
        for g in stride(from: 0.0, through: 1.0, by: 0.05) {
            #expect(contrasteSousVoile(Couleur(r: g, g: g, b: g)) >= 4.5, "gris \(g)")
        }
    }

    @Test("repères de la maquette : 0,34 pour la nuit (jamais moins), environ 0,52 pour la crème (assez pour 4,5:1)")
    func reperes() {
        #expect(FondPochette.voile(plusClaire: c(0x2B3560)) == FondPochette.voileMinimal)
        #expect(FondPochette.voileMinimal == 0.34)
        #expect(FondPochette.voile(plusClaire: .init(r: 0, g: 0, b: 0)) == 0.34, "même un noir garde le voile léger")
        let v = FondPochette.voile(plusClaire: c(0xF4E9CC))
        // La maquette pose 0,52 à l'œil ; il en faut un peu plus pour tenir 4,5:1 sur la crème la plus claire.
        #expect(v > 0.48 && v < 0.62, "crème : \(v)")
        #expect(FondPochette.voile(plusClaire: c(0xFFFFFF)) <= FondPochette.voileMaximal)
    }

    @Test("le voile s'épaissit avec la clarté de la pochette, jamais l'inverse")
    func voileMonotone() {
        var avant = 0.0
        for g in stride(from: 0.0, through: 1.0, by: 0.02) {
            let v = FondPochette.voile(plusClaire: Couleur(r: g, g: g, b: g))
            #expect(v >= avant - 1e-9, "gris \(g) : \(v) < \(avant)")
            avant = v
        }
    }

    @Test("la zone lue sur l'image floutée : la carte centrée dans le carré peint, débord compris")
    func zoneImage() {
        let carte = CGSize(width: 540.8, height: 364)
        let z = FondPochette.zoneImage(carte: carte, debord: FondPochette.debord, zone: CGRect(origin: .zero, size: carte))
        #expect(abs(z.minX + z.maxX - 1) < 1e-9 && abs(z.minY + z.maxY - 1) < 1e-9, "centrée")
        #expect(z.minX > 0 && z.minY > 0 && z.maxX < 1 && z.maxY < 1, "le débord reste hors de la carte")
        #expect(z.width > z.height, "la carte est plus large que haute")
    }

    @Test("le pixel le plus clair de la zone, et rien d'autre ; rien pour une zone vide ou une image tronquée")
    func plusClaire() {
        // Gris sombre partout, un carré clair en haut à gauche (la première ligne du tampon est le haut de l'image).
        let px = image(fond: (40, 40, 40), plage: (240, 240, 240), part: 0.25)
        let haut = FondPochette.plusClaire(rgba: px, largeur: 24, hauteur: 24, zone: CGRect(x: 0, y: 0, width: 1, height: 0.2))
        let bas = FondPochette.plusClaire(rgba: px, largeur: 24, hauteur: 24, zone: CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
        #expect(abs((haut?.r ?? 0) - 240.0 / 255) < 1e-9)
        #expect(abs((bas?.r ?? 1) - 40.0 / 255) < 1e-9)
        #expect(FondPochette.plusClaire(rgba: px, largeur: 24, hauteur: 24, zone: .zero) == nil)
        #expect(FondPochette.plusClaire(rgba: [1, 2, 3], largeur: 24, hauteur: 24, zone: CGRect(x: 0, y: 0, width: 1, height: 1)) == nil)
    }

    @Test("une vraie pochette : floutée une fois, voile léger sur la nuit, plus épais sur la crème, blanc lisible")
    func preparer() throws {
        let carte = TuileHerosMusique.carteReference
        let imNuit = try #require(cgImage(nuit))
        let imCreme = try #require(cgImage(creme))
        let fNuit = try #require(FondPochette.preparer(imNuit, carte: carte))
        let fCreme = try #require(FondPochette.preparer(imCreme, carte: carte))
        #expect(fNuit.image.width == FondPochette.coteImage)
        #expect(fNuit.voile == FondPochette.voileMinimal)
        #expect(fCreme.voile > fNuit.voile + 0.1, "crème \(fCreme.voile)")
        // Sur la crème floutée, le plus clair est au plus la crème elle-même : son voile la couvre.
        #expect(fCreme.voile >= FondPochette.voile(plusClaire: c(0xE7C27A)) - 1e-9)
    }

    // MARK: Grille

    @Test("la tuile héros du mur (540,8 × 364, marges 36) : pochette de 222, le bloc garde sa largeur et tient en hauteur")
    func grilleMur() {
        let tuile = Forme.large.taille(grille: .mur)
        let G = PlanTuileMusique.self
        let interieur = CGSize(width: tuile.width - 2 * G.marge, height: tuile.height - 2 * G.marge)
        let cote = G.cotePochette(interieur: interieur)
        #expect(cote == 222)
        #expect(interieur.width - cote - G.ecartColonne >= G.blocMinimal)
        // Le pire bloc : source, titre sur deux lignes au corps plein, artiste, barre, heures, commandes, et la phrase
        // d'un gabarit qui n'a pas pu servir.
        let bloc = G.corpsSource * 1.3 + G.ecartTitre + 2 * G.corpsTitre * 1.3 + G.hauteurSousTitre + G.ecartCommandes
            + G.hauteurPhrase
        #expect(bloc <= interieur.height, "bloc de \(bloc) pour \(interieur.height)")
        #expect(G.cotePochette(interieur: .zero) == 0, "jamais négatif")
    }

    @Test("les commandes se touchent sur 44 pt, le disque fait 48, la barre double sous le doigt")
    func commandes() {
        let G = PlanTuileMusique.self
        #expect(G.cible >= 44 && G.disque >= 44)
        #expect(G.icone < G.cible, "le dessin est plus petit que la zone de toucher")
        #expect(G.barreGlissee == 2 * G.barre)
    }

    @Test("la zone du texte : le bloc, à droite de la pochette, dans la carte")
    func zonesTexte() throws {
        let carte = TuileHerosMusique.carteReference
        let z = try #require(PlanTuileMusique.zonesTexte(carte: carte).first)
        #expect(z.minX == PlanTuileMusique.marge + 222 + PlanTuileMusique.ecartColonne)
        #expect(z.maxX <= carte.width && z.maxY <= carte.height && z.minY >= 0)
    }

    @Test("titre : le plus grand corps qui tient en deux lignes, réduit doucement, jamais un mot coupé, plancher sinon")
    func corpsTitre() {
        // Une règle écrite : le titre fait 10 « unités » de large par point de corps ; la colonne en fait 600 par ligne.
        func regle(largeurTexte: CGFloat, mot: CGFloat) -> (CGFloat) -> PlanTuileMusique.MesureTitre {
            { c in PlanTuileMusique.MesureTitre(lignes: Int((largeurTexte * c / 600).rounded(.up)), motTropLarge: mot * c > 600) }
        }
        // Court : une ligne au corps plein.
        #expect(PlanTuileMusique.corpsTitre(largeur: 600, mesure: regle(largeurTexte: 10, mot: 3)) == PlanTuileMusique.corpsTitre)
        // Long : 50 unités → 2 lignes jusqu'à 24 pt ; le premier corps qui tient en 2 lignes (28,5 → 24 par pas de 1,5).
        let c = PlanTuileMusique.corpsTitre(largeur: 600, mesure: regle(largeurTexte: 50, mot: 3))
        #expect(c == 24)
        // Un mot trop large au corps plein : on réduit jusqu'à ce qu'il tienne.
        let m = PlanTuileMusique.corpsTitre(largeur: 600, mesure: regle(largeurTexte: 10, mot: 25))
        #expect(m <= 24 && m >= PlanTuileMusique.corpsTitreMinimal)
        // Rien ne tient : le plancher.
        #expect(PlanTuileMusique.corpsTitre(largeur: 600, mesure: regle(largeurTexte: 500, mot: 3)) == PlanTuileMusique.corpsTitreMinimal)
        #expect(PlanTuileMusique.corpsTitre(largeur: 0, mesure: regle(largeurTexte: 1, mot: 1)) == PlanTuileMusique.corpsTitreMinimal)
    }

    // MARK: Les mots

    @Test("ligne de source : « Sur Spotify, depuis Nuit », sans capitales espacées ni point médian")
    func ligneSourceSpotify() {
        #expect(LibelleLecture.ligneSource(now: now(playlist: "Nuit")) == "Sur Spotify, depuis Nuit")
        #expect(LibelleLecture.ligneSource(now: now()) == "Sur Spotify")
        #expect(LibelleLecture.ligneSource(now: now(playlist: "  ")) == "Sur Spotify", "une playlist blanche n'est pas une playlist")
        #expect(LibelleLecture.ligneSource(now: now(appareil: "Salon", playlist: "Nuit")) == "Sur Salon, depuis Nuit")
    }

    @Test("ligne de source : le Mac, une application du Mac, un plugin, Spotify vu par le Mac")
    func ligneSourceAutres() {
        #expect(LibelleLecture.ligneSource(now: now(source: LibelleLecture.nomDeSource(.macSysteme))) == "Sur le Mac")
        #expect(LibelleLecture.ligneSource(now: now(source: "Musique")) == "Sur Musique")
        #expect(LibelleLecture.ligneSource(now: now(source: "Radio du salon")) == "Sur Radio du salon")
        #expect(LibelleLecture.ligneSource(now: now(source: ArbitreMusique.libelleSpotifyEnPanne))
                == "Sur le Mac, Spotify ne répond pas")
    }

    @Test("ligne de source : pause, panne, rien à nommer ; jamais « Sur » ni une virgule suivie de rien")
    func ligneSourceEtats() {
        #expect(LibelleLecture.ligneSource(now: now(joue: false, playlist: "Nuit")) == "En pause sur Spotify")
        #expect(LibelleLecture.ligneSource(now: now(enPanne: true)) == "Musique")
        #expect(LibelleLecture.ligneSource(now: now(source: " ")) == "En lecture")
        #expect(LibelleLecture.ligneSource(now: now(joue: false, source: "")) == "En pause")
        for joue in [true, false] { for src in ["", " ", "Spotify", "Le Mac"] { for app in ["", "Salon"] {
            for pl in [nil, "", "Nuit"] { for panne in [true, false] {
                let l = LibelleLecture.ligneSource(now: now(joue: joue, appareil: app, source: src, playlist: pl, enPanne: panne))
                #expect(!l.contains("·") && l != l.uppercased(), "« \(l) »")
                #expect(!l.hasSuffix(",") && !l.hasSuffix(" ") && !l.hasSuffix("Sur") && !l.isEmpty, "« \(l) »")
            } }
        } } }
    }

    @Test("temps restant : « −2:37 » pour 1:24 sur 4:01, écoulé + restant = durée, rien pour un flux")
    func tempsRestant() {
        var n = now(); n.durationSeconds = 241; n.progress = 84.0 / 241
        #expect(LibelleLecture.tempsRestant(now: n) == "−2:37")
        n.progress = 0; #expect(LibelleLecture.tempsRestant(now: n) == "−4:01")
        n.progress = 1; #expect(LibelleLecture.tempsRestant(now: n) == "−0:00")
        n.progress = 1.4; #expect(LibelleLecture.tempsRestant(now: n) == "−0:00", "jamais un temps négatif")
        for s in stride(from: 0.0, through: 241, by: 7) {
            n.progress = s / 241
            let reste = LibelleLecture.tempsRestant(now: n)!.dropFirst().split(separator: ":").compactMap { Int($0) }
            #expect(Int(s) + reste[0] * 60 + reste[1] == 241, "à \(s) s")
        }
        n.durationSeconds = 0; #expect(LibelleLecture.tempsRestant(now: n) == nil)
        n.durationSeconds = .nan; #expect(LibelleLecture.tempsRestant(now: n) == nil)
    }
}
