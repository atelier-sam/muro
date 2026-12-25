// OrigineCatalogue.swift
//
// QUI publie un plugin de la bibliothèque, et ce que la personne en a vu en donnant son accord. Les capacités n'en disent rien : à
// capacités égales, un identifiant peut changer de main, et une mise à jour peut demander un « mot de passe » de plus à saisir.

import Foundation

/// La marque d'un dossier posé par la bibliothèque : la fiche dont il vient.
public struct OrigineCatalogue: Codable, Equatable, Sendable {
    public let version: String
    public let sha256: String
    public let source: String
    public let auteur: String
    public let commit: String
    /// Ses noms par langue : le manifeste porte les deux, sans dire lequel est l'anglais. `nil` : une marque d'avant ce champ.
    public let nom: TextesPublies?

    public init(version: String, sha256: String, source: String, auteur: String, commit: String, nom: TextesPublies? = nil) {
        self.version = version; self.sha256 = sha256; self.source = source; self.auteur = auteur; self.commit = commit
        self.nom = nom
    }

    init(_ f: FicheCatalogue) {
        self.init(version: f.version, sha256: f.sha256, source: f.source, auteur: f.auteur, commit: f.commit, nom: f.nom)
    }
}

/// D'où vient un dossier de plugin. Une marque illisible n'est PAS une absence de marque : la prendre pour telle ferait d'un plugin
/// de la bibliothèque un plugin de la personne, que plus aucun retrait n'atteint.
public enum MarqueCatalogue: Equatable, Sendable {
    /// La personne l'a posé elle-même.
    case absente
    case lue(OrigineCatalogue)
    /// La bibliothèque l'a posé, on ne sait plus de qui il venait. `version` : celle de son manifeste, s'il se lit.
    case illisible(version: String?)

    public var origine: OrigineCatalogue? {
        if case .lue(let o) = self { o } else { nil }
    }

    public var version: String? {
        switch self {
        case .absente: nil
        case .lue(let o): o.version
        case .illisible(let v): v
        }
    }
}

extension ManifestePlugin {
    /// Le nom de la langue en service, le même dans la galerie, l'accord, le mur et les Réglages. Sans fiche pour dire quel nom est
    /// l'anglais (un plugin posé à la main) : `nom`. La marque ne peut montrer que des noms du manifeste approuvé.
    public func nom(pour origine: OrigineCatalogue?) -> String {
        guard let noms = origine?.nom, PublicationCatalogue.nomsDuManifeste(noms, self) else { return nom }
        return noms.enService
    }
}

/// Noté dans l'accord. La marque du dossier ne suffit pas : elle est celle de la dernière version POSÉE, que la personne n'a pas
/// forcément acceptée.
public struct PublicationApprouvee: Codable, Equatable, Sendable {
    /// Un champ que la personne remplit (la clé du réglage, ou le nom du jeton), tel qu'elle l'a lu : un libellé changé est une autre
    /// demande.
    public struct Champ: Codable, Equatable, Sendable {
        public let cle: String
        public let libelle: String
    }

    public let auteur: String
    public let source: String
    /// Les réglages où elle tape ce qu'elle veut : un texte, ou un nombre (un code se tape aussi en chiffres).
    public let saisies: [Champ]
    /// Les capacités disent où part un jeton, pas comment le formulaire l'appelle.
    public let jetons: [Champ]

    public init(auteur: String, source: String, manifeste: ManifestePlugin) {
        self.auteur = auteur; self.source = source
        saisies = Self.saisies(manifeste)
        jetons = manifeste.secrets.map { Champ(cle: $0.nom, libelle: $0.libelle) }
    }

    private static func saisies(_ m: ManifestePlugin) -> [Champ] {
        m.reglages.filter { $0.type == .texte || $0.type == .nombre }.map { Champ(cle: $0.cle, libelle: $0.libelle) }
    }

    /// Le même auteur, et le même dépôt.
    public func memeOrigine(que autre: PublicationApprouvee) -> Bool {
        TexteExact(auteur) == TexteExact(autre.auteur) && TexteExact(source) == TexteExact(autre.source)
    }

    /// Ce qui a changé depuis l'accord, pour une version de cet auteur, de ce dépôt, avec ce manifeste.
    public func changements(auteur: String, source: String, manifeste: ManifestePlugin) -> [ChangementPublication] {
        var c: [ChangementPublication] = []
        if TexteExact(auteur) != TexteExact(self.auteur) { c.append(.auteur(de: self.auteur, a: auteur)) }
        if TexteExact(source) != TexteExact(self.source) { c.append(.source(de: self.source, a: source)) }
        // Un jeton d'un nom neuf est déjà une capacité de plus.
        for s in manifeste.secrets {
            guard let avant = jetons.first(where: { TexteExact($0.cle) == TexteExact(s.nom) }),
                  TexteExact(avant.libelle) != TexteExact(s.libelle) else { continue }
            c.append(.jeton(de: avant.libelle, a: s.libelle))
        }
        let vus = Set(saisies.map { [TexteExact($0.cle), TexteExact($0.libelle)] })
        return c + Self.saisies(manifeste).filter { !vus.contains([TexteExact($0.cle), TexteExact($0.libelle)]) }.map { .reglage($0.libelle) }
    }
}

public enum ChangementPublication: Equatable, Sendable {
    case auteur(de: String, a: String)
    case source(de: String, a: String)
    /// La marque du dossier est illisible : rien à comparer.
    case origineInconnue
    /// Un jeton qui part au même endroit, demandé sous un autre nom : « Clé météo » devenu « Mot de passe ».
    case jeton(de: String, a: String)
    /// Un réglage à taper de plus : le plugin verra ce que la personne y écrit, et peut l'envoyer à ses sites.
    case reglage(String)

    /// L'accord d'avant ne vaut plus, la personne relit tout : on ne sait plus qui répond de ce plugin, ou un secret se demande
    /// autrement, et c'est l'approbation complète qui montre les secrets.
    public var toutRelire: Bool {
        if case .reglage = self { false } else { true }
    }

    /// Une autre personne, ou un autre dépôt.
    public var autreOrigine: Bool {
        switch self {
        case .auteur, .source: true
        case .origineInconnue, .jeton, .reglage: false
        }
    }

    public var phrase: String {
        switch self {
        case .auteur(let de, let a): L("Ce plugin a changé d'auteur : \(a), avant \(de).")
        case .source(let de, let a): L("Ce plugin a changé de dépôt : \(a), avant \(de).")
        case .origineInconnue: L("On ne sait plus qui a publié la version que tu as.")
        case .jeton(let de, let a): L("Le jeton « \(de) » s'appelle maintenant « \(a) ».")
        case .reglage(let libelle): L("Demande un nouveau réglage : « \(libelle) »")
        }
    }
}
