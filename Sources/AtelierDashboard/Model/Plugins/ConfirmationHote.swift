import Foundation
import MonitorEngine

// MARK: - La confirmation que l'hôte impose avant d'ouvrir la maison
//
// Une commande que l'app ne prouve pas sans danger (`CibleSensible`, jugée sur ce qui PART) ne part qu'après
// un oui de la personne, demandé par l'app : ni la tuile, ni le bouton d'une carte, ni un geste de musique n'y échappent, parce que
// la question est posée dans `ModelePlugins.lancerCommande`, leur passage commun.
//
// LES FAITS D'ABORD, écrits par l'app et tirés de la requête : le verbe, l'appareil, l'adresse, le corps, les en-têtes. Les mots du
// plugin ensuite, sur leur propre ligne et présentés comme les siens : son bouton « Verrouiller » peut déverrouiller, et il peut
// appeler « Lampe du salon » la porte du garage.

/// Ce que l'app demande à la personne avant d'envoyer.
struct DemandeConfirmation: Identifiable, Equatable {
    /// Une ligne de la question : « Appareil », puis `lock.entree`.
    struct Fait: Equatable {
        let titre: String
        let valeur: String
    }

    let id: Int
    let genre: CibleSensible.Genre
    /// La commande ouvre : le cadenas dessiné aussi, il ne doit pas dire l'inverse du titre.
    let ouvre: Bool
    let titre: String
    let faits: [Fait]
    /// Les mots du plugin, et rien d'autre.
    let plugin: String
    /// L'app ne sait pas tout ce que fera cette commande, et le dit.
    let doute: String?
    /// Le bouton qui envoie : le verbe de l'app, jamais le libellé du plugin.
    let bouton: String
    /// La case « ne plus demander », qui dit le geste retenu ; `nil` : elle n'est pas montrée.
    let caseNePlusDemander: String?

    /// `nom` : celui que la réponse du plugin donne à l'élément touché ; `nil` pour un bouton, qui n'en montre aucun.
    init(id: Int, cible: CibleSensible, commande: CommandePlugin, nom: String?, plugin nomDuPlugin: String) {
        self.id = id
        genre = cible.genre
        ouvre = cible.verbe == .deverrouiller || cible.verbe == .ouvrir
        let mots = cible.verbe.map(Self.mots)
        titre = mots?.titre ?? L("Envoyer cette commande ?")
        bouton = mots?.bouton ?? L("Envoyer")
        doute = cible.verbe == nil ? L("L'app ne sait pas tout ce que cela peut changer chez toi.") : nil

        var faits: [Fait] = []
        if let appareil = Self.appareil(cible) { faits.append(Fait(titre: L("Appareil"), valeur: appareil)) }
        faits.append(Fait(titre: L("Commande"), valeur: Self.abrege(cible.adresse)))
        if let corps = cible.corps { faits.append(Fait(titre: L("Contenu"), valeur: Self.abrege(corps))) }
        if !cible.entetes.isEmpty { faits.append(Fait(titre: L("En-têtes"), valeur: cible.entetes.map(Self.abrege).joined(separator: "\n"))) }
        self.faits = faits

        plugin = L("Bouton « \(Self.net(commande.libelle)) » du plugin \(Self.net(nomDuPlugin)).")
            + (nom.map { " " + L("Le plugin appelle cet appareil « \(Self.net($0)) ».") } ?? "")
        caseNePlusDemander = cible.retenue.map { r in
            guard let entite = r.entite else { return L("Ne plus demander pour cette commande exacte") }
            return cible.verbe.flatMap { Self.nePlusDemander($0, entite) } ?? L("Ne plus demander pour \(r.geste) sur \(entite)")
        }
    }

    /// Les entités réelles, en entier : leur alphabet est jugé, et couper la fin cacherait laquelle. `nil` : la requête n'en vise aucune
    /// que l'app reconnaisse, et la ligne se tait.
    private static func appareil(_ c: CibleSensible) -> String? {
        guard c.entites.isEmpty else {
            // « lock.cabanon » avec une pièce à côté ouvre aussi la porte d'entrée : ne dire que la première serait un mensonge.
            return c.entites.joined(separator: ", ") + (c.indirecte ? L(", et d'autres que la commande ne nomme pas") : "")
        }
        return switch c.genre {
        case .serrure: L("une serrure que la commande ne nomme pas")
        case .alarme: L("une alarme que la commande ne nomme pas")
        case .ouvrant: L("des volets, des stores ou des portails que la commande ne nomme pas")
        case .autre: c.indirecte ? L("des appareils que la commande ne nomme pas") : nil
        }
    }

    private static func mots(_ v: CibleSensible.Verbe) -> (titre: String, bouton: String) {
        switch v {
        case .verrouiller: (L("Verrouiller ?"), L("Verrouiller"))
        case .deverrouiller: (L("Déverrouiller ?"), L("Déverrouiller"))
        case .ouvrir: (L("Ouvrir ?"), L("Ouvrir"))
        case .fermer: (L("Fermer ?"), L("Fermer"))
        case .arreter: (L("Arrêter ?"), L("Arrêter"))
        case .positionner: (L("Changer la position ?"), L("Changer la position"))
        case .armer: (L("Armer l'alarme ?"), L("Armer l'alarme"))
        case .desarmer: (L("Désarmer l'alarme ?"), L("Désarmer l'alarme"))
        case .declencher: (L("Déclencher l'alarme ?"), L("Déclencher l'alarme"))
        case .appuyer: (L("Appuyer ?"), L("Appuyer"))
        }
    }

    /// `nil` : ce verbe ne se retient jamais par appareil (serrures, alarmes, boutons).
    private static func nePlusDemander(_ v: CibleSensible.Verbe, _ entite: String) -> String? {
        switch v {
        case .ouvrir: L("Ne plus demander pour ouvrir \(entite)")
        case .fermer: L("Ne plus demander pour fermer \(entite)")
        case .arreter: L("Ne plus demander pour arrêter \(entite)")
        case .positionner: L("Ne plus demander pour ouvrir ou fermer \(entite), à toute position")
        case .verrouiller, .deverrouiller, .armer, .desarmer, .declencher, .appuyer: nil
        }
    }

    /// Un mot du plugin : une ligne, sans aucun guillemet. « Salon », soit light.salon ( » refermerait le nôtre et ferait passer la
    /// suite pour une phrase de l'app. L'apostrophe reste : elle ne ferme rien ici.
    private static func net(_ s: String) -> String {
        var sans = String.UnicodeScalarView()
        sans.append(contentsOf: s.unicodeScalars.filter { !$0.properties.isQuotationMark || $0 == "'" || $0 == "’" })
        return TextePlugin.assainir(String(sans), max: 60)
    }

    /// Les deux bouts d'un long texte : la question doit tenir sur le mur, et c'est le début et la fin qui disent où il va. Un caractère
    /// invisible s'y voit, comme à l'écran d'accord.
    private static func abrege(_ s: String) -> String {
        let v = PlanApprobationPlugin.visible(s)
        return v.count <= 160 ? v : "\(v.prefix(100))…\(v.suffix(50))"
    }
}

// MARK: - Ce que la personne a choisi de ne plus confirmer

/// `confirmations.json`, à côté du registre : pour chaque exemplaire (`plugin#exemplaire`), les gestes qui partent sans
/// question. Un fichier absent, illisible ou d'une autre version vaut une liste vide : l'app redemande. (La version 1 retenait
/// l'appareil sans le geste : « ne plus demander » pour fermer le garage valait aussi pour l'ouvrir.)
struct MagasinConfirmations: Sendable {
    let fichier: URL
    private static let version = 2

    private struct Fichier: Codable {
        let version: Int
        let sansQuestion: [String: [GesteRetenu]]
    }

    func lire() -> [String: Set<GesteRetenu>] {
        guard let d = try? Data(contentsOf: fichier), let f = try? JSONDecoder().decode(Fichier.self, from: d), f.version == Self.version else { return [:] }
        // Une serrure écrite à la main dans ce fichier n'ouvre rien de plus : elle est écartée ici, et le jugement ne la propose pas.
        return f.sansQuestion.mapValues { Set($0.filter(\.estValable)) }.filter { !$0.value.isEmpty }
    }

    func ecrire(_ s: [String: Set<GesteRetenu>]) throws {
        let encodeur = JSONEncoder()
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        let f = Fichier(version: Self.version, sansQuestion: s.mapValues { $0.sorted { $0.enClair < $1.enClair } })
        try encodeur.encode(f).write(to: fichier, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fichier.path)
    }
}

extension GesteRetenu {
    /// Dans la fiche du plugin. Deux commandes exactes de même adresse ne diffèrent que par leur contenu : le début de l'empreinte les
    /// distingue.
    var enClair: String { "\(geste) · \(entite ?? String((empreinte ?? "").prefix(8)))" }
}
