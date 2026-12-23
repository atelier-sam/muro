// CouleursScene.swift
//
// Les COULEURS d'un bouton de scène (V1.7 bis) : PUR, testé sans SwiftUI. Un bouton « Soirée » qui se peint à la couleur de ce que
// la scène fait aux lampes dit ce qu'il va faire avant qu'on le touche.
//
// D'où viennent les couleurs, dans cet ordre (PLAN §1.7 bis) :
//   1. DÉCLARÉES par le plugin (`couleurs`, six au plus) ;
//   2. MÉMORISÉES : les couleurs que les lampes MEMBRES avaient à la relecture qui a suivi la dernière activation de la scène ;
//   3. aucune : le bouton reste neutre (la teinte d'accent du thème).
//
// Rien ici ne suppose ce que l'API du serveur laisse lire à un compte qui n'est pas administrateur : la mémoire se remplit de ce
// que la RÉPONSE DU PLUGIN a montré (des lampes allumées, leur couleur), jamais d'une requête de plus. Une scène dont aucun membre
// n'est dans la réponse ne mémorise rien.

import Foundation
import MonitorEngine

enum CouleursScene {

    enum Source: Equatable, Sendable { case declaree, memorisee, neutre }

    struct Resolution: Equatable, Sendable {
        let couleurs: [TeinteLampe]
        let source: Source
    }

    /// Combien de secondes après son activation une scène relève encore les couleurs de ses membres : la requête part, le
    /// serveur l'applique, la relecture immédiate la voit parfois à moitié, celle de 2 s la voit entière.
    static let fenetreReleve: TimeInterval = 6

    // MARK: Résoudre

    /// Les couleurs que le bouton peint : déclarées, sinon mémorisées, sinon aucune.
    static func resoudre(bouton: BoutonSceneRiche, memorisees: [CouleurRGB]) -> Resolution {
        if !bouton.couleurs.isEmpty { return Resolution(couleurs: bouton.couleurs.map(teinte), source: .declaree) }
        if !memorisees.isEmpty { return Resolution(couleurs: memorisees.map(teinte), source: .memorisee) }
        return Resolution(couleurs: [], source: .neutre)
    }

    static func teinte(_ c: CouleurRGB) -> TeinteLampe {
        TeinteLampe(rouge: Double(min(max(c.r, 0), 255)) / 255, vert: Double(min(max(c.g, 0), 255)) / 255,
                    bleu: Double(min(max(c.b, 0), 255)) / 255)
    }

    static func couleurRGB(_ t: TeinteLampe) -> CouleurRGB {
        func octet(_ x: Double) -> Int { Int((min(max(x.isFinite ? x : 0, 0), 1) * 255).rounded()) }
        return CouleurRGB(octet(t.rouge), octet(t.vert), octet(t.bleu))
    }

    // MARK: Relever

    /// Les couleurs des lampes MEMBRES allumées de la réponse, dans l'ordre des membres, sans doublon, six au plus. Une lampe qui
    /// ne dit pas sa couleur compte pour ce que sa tuile montre : le blanc chaud par défaut.
    ///
    /// `nil` : aucun membre n'est dans la réponse (rien n'est connu, la mémoire reste telle quelle). `[]` : des membres sont là
    /// mais aucun n'est allumé (la scène éteint : le bouton redevient neutre).
    static func relever(membres: [String], elements: [ElementRiche]) -> [CouleurRGB]? {
        let parId = Dictionary(elements.map { ($0.id, $0) }, uniquingKeysWith: { premier, _ in premier })
        var trouves = false
        var couleurs: [CouleurRGB] = []
        for m in membres {
            guard let e = parId[m] else { continue }
            guard case .variateur(_, let allume, let niveau, let couleur) = e.genre else { continue }
            trouves = true
            guard allume, niveau > 0 else { continue }
            let c = couleurRGB(LampeCouleur.teinte(couleur))
            if !couleurs.contains(c) { couleurs.append(c) }
            if couleurs.count == RichePlugin.maxCouleurs { break }
        }
        return trouves ? couleurs : nil
    }

    // MARK: Peindre

    /// La maille 3 × 3 du bouton (neuf couleurs, ligne par ligne) : une teinte seule se déploie en lumière (éclaircie en haut à
    /// gauche, assombrie en bas à droite) ; plusieurs se répartissent en diagonales. Vide quand il n'y a rien à peindre.
    static func maille(_ couleurs: [TeinteLampe]) -> [TeinteLampe] {
        guard !couleurs.isEmpty else { return [] }
        let blanc = TeinteLampe(rouge: 1, vert: 1, bleu: 1), noir = TeinteLampe(rouge: 0, vert: 0, bleu: 0)
        if couleurs.count == 1 {
            let b = couleurs[0]
            return [b.melange(vers: blanc, 0.28), b.melange(vers: blanc, 0.12), b,
                    b.melange(vers: blanc, 0.12), b, b.melange(vers: noir, 0.12),
                    b, b.melange(vers: noir, 0.12), b.melange(vers: noir, 0.26)]
        }
        return (0..<9).map { i in couleurs[((i / 3) + (i % 3)) % couleurs.count] }
    }

    /// La luminance perçue d'une teinte, de 0 (noir) à 1 (blanc).
    static func luminance(_ t: TeinteLampe) -> Double { 0.2126 * t.rouge + 0.7152 * t.vert + 0.0722 * t.bleu }

    /// Le texte d'un bouton PLEIN (actif) se lit en sombre sur une maille claire, en clair sur une maille sombre.
    static func texteSombre(sur maille: [TeinteLampe]) -> Bool {
        guard !maille.isEmpty else { return false }
        return maille.map(luminance).reduce(0, +) / Double(maille.count) > 0.58
    }

    /// La couleur de la lueur d'un bouton actif : la teinte la plus lumineuse de la maille (une lueur de couleur sombre ne se voit pas).
    static func lueur(_ couleurs: [TeinteLampe]) -> TeinteLampe? {
        couleurs.max { luminance($0) < luminance($1) }
    }

    /// L'opacité de la maille d'un bouton INACTIF : assez pour dire les couleurs, assez peu pour que le bouton ne se lise pas
    /// comme actif. Plus forte en thème clair, où une teinte transparente sur un fond clair disparaît.
    static func opaciteRepos(claire: Bool) -> Double { claire ? 0.52 : 0.40 }

    /// La lueur d'un bouton actif : son rayon de flou (points) et son opacité pleine. Un flou statique, jamais recalculé.
    static let rayonLueur: CGFloat = 9
    static let opaciteLueur: Double = 0.55
}

// MARK: - La mémoire (hors de `state.json`)

/// Les couleurs mémorisées d'une instance : élément → commande de la scène → couleurs. Bornée : vingt-quatre éléments, douze
/// commandes chacun, six couleurs chacune.
typealias CouleursMemorisees = [String: [String: [CouleurRGB]]]

/// Le fichier `couleurs-scenes.json` à côté de `exemplaires.json` : un CACHE (jamais une vérité : le supprimer ne perd que des
/// couleurs que la prochaine activation reremplit). Lecture tolérante (illisible = vide), écriture atomique. Jamais `state.json` :
/// le Dashboard n'écrit pas celui du watchdog.
struct MagasinCouleursScenes: Sendable {
    static let versionCourante = 1
    static let maxInstances = 64

    let fichier: URL

    init(fichier: URL) { self.fichier = fichier }

    static var parDefaut: MagasinCouleursScenes {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return MagasinCouleursScenes(fichier: base.appendingPathComponent("\(IdentiteProduit.courante.nomCourt)/couleurs-scenes.json"))
    }

    /// L'instance `cle` (`plugin#id`) telle qu'elle est écrite ; vide si le fichier manque ou ne se lit pas.
    func lire(instance cle: String) -> CouleursMemorisees {
        guard let donnees = try? Data(contentsOf: fichier),
              let racine = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any],
              racine["version"] as? Int == Self.versionCourante,
              let instances = racine["instances"] as? [String: Any],
              let brute = instances[cle] as? [String: Any] else { return [:] }
        return Self.lireInstance(brute)
    }

    /// Une instance brute, bornée et nettoyée : ce qui n'est pas une couleur sRGB entière de 0 à 255 est laissé.
    static func lireInstance(_ brute: [String: Any]) -> CouleursMemorisees {
        var sortie: CouleursMemorisees = [:]
        for (element, v) in brute.sorted(by: { $0.key < $1.key }).prefix(RichePlugin.maxElements) {
            guard let commandes = v as? [String: Any] else { continue }
            var parCommande: [String: [CouleurRGB]] = [:]
            for (commande, liste) in commandes.sorted(by: { $0.key < $1.key }).prefix(RichePlugin.maxMembres) {
                guard let triplets = liste as? [[Any]] else { continue }
                var couleurs: [CouleurRGB] = []
                for t in triplets.prefix(RichePlugin.maxCouleurs) {
                    guard t.count == 3, let r = t[0] as? Int, let g = t[1] as? Int, let b = t[2] as? Int,
                          (0...255).contains(r), (0...255).contains(g), (0...255).contains(b) else { continue }
                    couleurs.append(CouleurRGB(r, g, b))
                }
                parCommande[commande] = couleurs
            }
            if !parCommande.isEmpty { sortie[element] = parCommande }
        }
        return sortie
    }

    /// Réécrit l'instance `cle` en gardant les autres. Un échec d'écriture ne plante rien : la mémoire reste en mémoire.
    @discardableResult
    func ecrire(instance cle: String, _ memoire: CouleursMemorisees) -> Bool {
        var instances: [String: Any] = [:]
        if let donnees = try? Data(contentsOf: fichier),
           let racine = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any],
           racine["version"] as? Int == Self.versionCourante, let existantes = racine["instances"] as? [String: Any] {
            instances = existantes
        }
        instances[cle] = memoire.mapValues { $0.mapValues { $0.map { [$0.r, $0.g, $0.b] } } }
        if instances.count > Self.maxInstances {
            // Un trop-plein se règle en gardant l'instance qu'on vient d'écrire et les plus petites clés : un cache n'a pas de mémoire longue.
            for autre in instances.keys.sorted().reversed() where autre != cle && instances.count > Self.maxInstances {
                instances[autre] = nil
            }
        }
        do {
            try FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
            let donnees = try JSONSerialization.data(withJSONObject: ["version": Self.versionCourante, "instances": instances],
                                                     options: [.sortedKeys])
            try donnees.write(to: fichier, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
