// ParametrePlugin.swift
//
// Les PARAMÈTRES d'une commande à valeur (contrat v2, phase V1.7) : « luminosité = 63 % », « consigne = 20,5 ° ».
// Même contrat que `plugin-sdk/crates/dashboard-plugin/src/parametre.rs` : mêmes vecteurs d'or
// (`valeurs-commande.json`, `manifestes-v2.json`), mêmes codes.
//
// Une commande ordinaire est un bouton : elle part telle que le manifeste l'écrit. Une commande À VALEUR porte un
// nombre que la PERSONNE donne avec son geste (glisser sur une lampe, appuyer sur « + » d'un thermostat). Le manifeste
// ne déclare que la forme de ce nombre (`parametres`) et l'endroit où il tombe (`{valeur.nom}` dans le corps) ; la
// valeur elle-même ne vient JAMAIS de la réponse du plugin.
//
// La valeur est bornée et arrondie au pas PAR L'HÔTE, pas par le plugin ni par le geste : un geste qui dépasse, un
// nombre infini ou une valeur absurde ne sortent jamais tels quels.
//
// Arithmétique : bornes et pas sont gardés en ENTIERS (l'unité pour un `entier`, le millième pour un `decimal`), de
// sorte que le résultat est exact (`20,5` et non `20,500000000000004`) et identique à celui du Rust. Le seul calcul
// flottant est `floor((v × échelle − min) / pas + 0,5)`, dans cet ordre, sur des doubles IEEE : arrondi « moitié vers
// le haut », même résultat partout.

import Foundation

/// Le type d'un paramètre.
public enum TypeParametrePlugin: String, Equatable, Sendable {
    /// Un entier (luminosité en %, ouverture d'un volet).
    case entier
    /// Un nombre au millième (consigne d'un thermostat, pas de 0,5).
    case decimal

    /// Le nombre d'unités gardées pour 1 : 1 pour un entier, 1 000 pour un décimal.
    var echelle: Int {
        switch self {
        case .entier: 1
        case .decimal: ParametrePlugin.echelleDecimale
        }
    }
}

/// Une valeur BORNÉE : le résultat de `ParametrePlugin.borner`, exacte (un entier de l'échelle du type).
public struct ValeurCommande: Equatable, Sendable {
    let brut: Int
    let echelle: Int

    /// La valeur, en nombre ordinaire.
    public var enDouble: Double { Double(brut) / Double(echelle) }

    /// Le texte de la valeur, point décimal, sans zéro inutile : `63`, `20.5`, `-0.25`.
    public var enTexte: String {
        if echelle == 1 { return String(brut) }
        let signe = brut < 0 ? "-" : ""
        let absolu = brut.magnitude
        let (entiere, reste) = absolu.quotientAndRemainder(dividingBy: UInt(echelle))
        if reste == 0 { return "\(signe)\(entiere)" }
        var decimales = String(reste)
        while decimales.count < 3 { decimales = "0" + decimales }
        while decimales.hasSuffix("0") { decimales.removeLast() }
        return "\(signe)\(entiere).\(decimales)"
    }

    /// La valeur comme nombre JSON : un entier pour un `entier`, un nombre exact au millième pour un `decimal`.
    public var json: Any { echelle == 1 ? brut as Any : enDouble as Any }
}

/// Un paramètre déclaré : sa forme, ses bornes et son pas. Les trois nombres sont gardés en unités de l'échelle du type.
public struct ParametrePlugin: Equatable, Sendable {
    public let type: TypeParametrePlugin
    private let bas: Int
    private let haut: Int
    private let pasBrut: Int

    /// Paramètres permis dans une commande : un seul, la valeur d'UN geste.
    public static let maxParametres = 1
    /// Un `decimal` s'écrit au millième : ses bornes et son pas sont des multiples de 0,001.
    public static let echelleDecimale = 1000
    /// La plus grande borne, en valeur absolue (1 000 000) : ni débordement entier, ni nombre que la vue ne saurait écrire.
    public static let borneAbsolue = 1_000_000
    /// Le gabarit d'une valeur dans le corps d'une commande : `{valeur.nom}`.
    public static let prefixeValeur = "{valeur."

    /// La plus petite valeur, en nombre ordinaire.
    public var minimum: Double { versDouble(bas) }
    /// La plus grande valeur, en nombre ordinaire.
    public var maximum: Double { versDouble(haut) }
    /// Le pas, en nombre ordinaire.
    public var pas: Double { versDouble(pasBrut) }

    private func versDouble(_ n: Int) -> Double { Double(n) / Double(type.echelle) }

    /// Est-ce un entier de 0 à 100, la forme que demandent un variateur et un volet (`RichePlugin`) ?
    public var estUnPourcentageEntier: Bool { type == .entier && bas == 0 && haut == 100 }

    /// Ce que l'écran d'approbation dit de la valeur : « de 0 à 100, par pas de 5 ». Les mêmes chiffres que ceux que
    /// l'hôte appliquera, écrits par la même primitive que la valeur envoyée.
    public var phrase: String {
        let e = type.echelle
        return "de \(ValeurCommande(brut: bas, echelle: e).enTexte) à \(ValeurCommande(brut: haut, echelle: e).enTexte), "
            + "par pas de \(ValeurCommande(brut: pasBrut, echelle: e).enTexte)"
    }

    /// Ramène une valeur donnée par un geste à une valeur permise : bornée à `[min, max]`, posée sur la grille du pas
    /// (`min + k × pas`), jamais au-delà de la dernière marche entière. `nil` pour une valeur non finie.
    public func borner(_ v: Double) -> ValeurCommande? {
        guard v.isFinite else { return nil }
        let echelle = type.echelle
        // Toujours dans cet ordre : multiplier, retrancher, diviser, ajouter 0,5, puis arrondir vers le bas.
        let marches = ((v * Double(echelle) - Double(bas)) / Double(pasBrut) + 0.5).rounded(.down)
        let derniere = (haut - bas) / pasBrut
        let k = Int(Swift.min(Swift.max(marches, 0), Double(derniere)))
        return ValeurCommande(brut: bas + k * pasBrut, echelle: echelle)
    }

    /// L'arbre canonique des vecteurs d'or : un entier reste un entier, un décimal s'écrit en nombre ordinaire.
    var normalise: [String: Any] {
        switch type {
        case .entier: ["type": type.rawValue, "min": bas, "max": haut, "pas": pasBrut]
        case .decimal: ["type": type.rawValue, "min": minimum, "max": maximum, "pas": pas]
        }
    }

    /// Lit la déclaration d'un paramètre (`{type, min, max, pas}`) : ce que les vecteurs d'or `valeurs-commande.json`
    /// jugent, avant de borner un geste.
    public static func depuis(json brut: Any) throws(ErreurContrat) -> ParametrePlugin {
        try lire(nom: "valeur", brut)
    }

    private static func lire(nom: String, _ brut: Any) throws(ErreurContrat) -> ParametrePlugin {
        func mauvais(_ raison: String) -> ErreurContrat {
            ErreurContrat(.commandeInvalide, "parametres : \(nom) : \(raison)")
        }
        guard let o = JSONLu.objet(brut) else { throw mauvais("un objet {type, min, max, pas}") }
        guard let type = JSONLu.chaine(o["type"]).flatMap(TypeParametrePlugin.init(rawValue:)) else {
            throw mauvais("type (entier ou decimal)")
        }
        func lireNombre(_ cle: String) -> Int? {
            switch type {
            case .entier:
                return JSONLu.entier(o[cle])
            case .decimal:
                guard let x = JSONLu.nombre(o[cle]) else { return nil }
                let milliemes = (x * 1000.0).rounded()
                // Plus de trois décimales : refusé, jamais arrondi en silence.
                if Swift.abs(x * 1000.0 - milliemes) > 1e-6 || Swift.abs(milliemes) > 1e9 { return nil }
                return Int(milliemes)
            }
        }
        guard let bas = lireNombre("min"), let haut = lireNombre("max"), let pas = lireNombre("pas") else {
            switch type {
            case .entier: throw mauvais("min, max et pas sont des entiers")
            case .decimal: throw mauvais("min, max et pas sont des nombres à trois décimales au plus")
            }
        }
        // Une plage et non `abs()` : `Int.min.magnitude` ne déborde pas, mais le calcul des bornes ne doit jamais s'y fier.
        let permis = (-borneAbsolue * type.echelle)...(borneAbsolue * type.echelle)
        guard permis.contains(bas), permis.contains(haut) else {
            throw mauvais("les bornes ne dépassent pas 1 000 000 en valeur absolue")
        }
        guard bas < haut else { throw mauvais("min doit être strictement inférieur à max") }
        guard pas > 0, pas <= haut - bas else { throw mauvais("pas strictement positif, au plus max - min") }
        return ParametrePlugin(type: type, bas: bas, haut: haut, pasBrut: pas)
    }

    /// Lit `parametres` d'une commande (absent = aucun) : un objet dont la clé est le nom cité par `{valeur.nom}`.
    static func lireTous(id: String, _ brut: Any?) throws(ErreurContrat) -> [String: ParametrePlugin] {
        guard let brut else { return [:] }
        func refus(_ raison: String) -> ErreurContrat { ErreurContrat(.commandeInvalide, "\(id) : \(raison)") }
        guard let o = JSONLu.objet(brut) else { throw refus("parametres doit être un objet") }
        if o.count > maxParametres { throw refus("parametres : \(maxParametres) au plus (la valeur d'un seul geste)") }
        var sortie: [String: ParametrePlugin] = [:]
        for (nom, valeur) in o.map({ ($0.key.texte, $0.value) }) {
            guard ReglagePlugin.cleValide(nom) else { throw refus("parametres : nom : \(ReglagePlugin.extrait(nom, 40))") }
            do { sortie[nom] = try lire(nom: nom, valeur) }
            catch { throw ErreurContrat(error.code, "\(id) : \(error.detail ?? "")") }
        }
        return sortie
    }
}
