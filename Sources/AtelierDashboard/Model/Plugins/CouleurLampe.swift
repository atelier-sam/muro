// CouleurLampe.swift
//
// La couleur d'une lampe, en composantes pures (aucun SwiftUI : se teste). Une lampe dit `rgb` ou `kelvin` (jamais les
// deux : le contrat refuse une réponse qui se contredit) ; sans rien, c'est le blanc chaud d'une ampoule ordinaire,
// 2 700 K. La teinte de la lampe est la SEULE couleur libre de la page Maison (PLAN §1.7) : tout le reste vient des
// jetons du thème.

import Foundation
import MonitorEngine

/// Une couleur sRGB, composantes de 0 à 1.
struct TeinteLampe: Equatable, Sendable {
    var rouge: Double
    var vert: Double
    var bleu: Double

    /// Mélange linéaire de `self` vers `autre` (t borné à 0…1).
    func melange(vers autre: TeinteLampe, _ t: Double) -> TeinteLampe {
        let k = min(max(t.isFinite ? t : 0, 0), 1)
        return TeinteLampe(rouge: rouge + (autre.rouge - rouge) * k,
                           vert: vert + (autre.vert - vert) * k,
                           bleu: bleu + (autre.bleu - bleu) * k)
    }

    /// Chaque composante poussée loin (k > 1) ou ramenée vers (k < 1) le gris de même luminance : la teinte garde sa
    /// couleur, elle gagne ou perd en saturation. Bornée à 0…1.
    func saturee(_ k: Double) -> TeinteLampe {
        let facteur = k.isFinite ? max(k, 0) : 1
        // Un facteur de 1 est l'identité EXACTE : gris + (c - gris) dérive d'un ulp, et une teinte inchangée doit se comparer égale.
        guard facteur != 1 else { return self }
        let gris = 0.299 * rouge + 0.587 * vert + 0.114 * bleu
        func pousse(_ c: Double) -> Double { min(max(gris + (c - gris) * facteur, 0), 1) }
        return TeinteLampe(rouge: pousse(rouge), vert: pousse(vert), bleu: pousse(bleu))
    }

    /// La teinte du HALO : telle quelle sur fond sombre ; sur fond clair, plus saturée (`HaloLampe.saturationClair`), car une
    /// lueur pâle sur une page claire ne se voit pas.
    func halo(claire: Bool) -> TeinteLampe { claire ? saturee(HaloLampe.saturationClair) : self }

    /// La teinte de l'AMPOULE d'une lampe allumée : sa couleur, un peu assombrie sur une surface claire (un blanc froid y
    /// disparaîtrait), un peu éclaircie sur une surface sombre.
    func icone(claire: Bool) -> TeinteLampe {
        claire ? melange(vers: TeinteLampe(rouge: 0, vert: 0, bleu: 0), 0.12)
               : melange(vers: TeinteLampe(rouge: 1, vert: 1, bleu: 1), 0.10)
    }
}

enum LampeCouleur {

    /// Le blanc d'une ampoule ordinaire : ce que dessine une lampe qui ne dit pas sa couleur.
    static let kelvinParDefaut = 2700

    /// La teinte d'une lampe : `rgb` tel quel, `kelvin` converti, sinon le blanc chaud par défaut.
    static func teinte(_ couleur: CouleurRiche?) -> TeinteLampe {
        switch couleur {
        case .rgb(let r, let v, let b)?:
            return TeinteLampe(rouge: borne01(Double(r) / 255), vert: borne01(Double(v) / 255), bleu: borne01(Double(b) / 255))
        case .kelvin(let k)?:
            return depuisKelvin(k)
        case nil:
            return depuisKelvin(kelvinParDefaut)
        }
    }

    /// Une température de couleur en sRGB (approximation de Tanner Helland, juste à quelques pour cent sur 1 000-10 000 K :
    /// la teinte d'un halo, pas une mesure). Hors de l'intervalle le contrat borne déjà ; ici on borne encore.
    static func depuisKelvin(_ kelvin: Int) -> TeinteLampe {
        let t = Double(min(max(kelvin, RichePlugin.kelvinMin), RichePlugin.kelvinMax)) / 100
        let rouge = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let vert = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let bleu: Double
        if t >= 66 { bleu = 255 } else if t <= 19 { bleu = 0 } else { bleu = 138.5177312231 * log(t - 10) - 305.0447927307 }
        return TeinteLampe(rouge: borne255(rouge) / 255, vert: borne255(vert) / 255, bleu: borne255(bleu) / 255)
    }

    private static func borne255(_ x: Double) -> Double { x.isFinite ? min(max(x, 0), 255) : 0 }
    private static func borne01(_ x: Double) -> Double { x.isFinite ? min(max(x, 0), 1) : 0 }

    /// Le texte de la température sous le nom d'une lampe (variante détaillée) : « 2 700 K » (espace fine insécable),
    /// ou rien quand la lampe est réglée en rgb.
    static func libelleTemperature(_ couleur: CouleurRiche?) -> String? {
        switch couleur {
        case .kelvin(let k)?: return "\(groupes(k)) K"
        case .rgb?: return nil
        case nil: return "\(groupes(kelvinParDefaut)) K"
        }
    }

    /// 2700 → « 2 700 » (espace insécable fine, comme le reste du mur).
    private static func groupes(_ n: Int) -> String {
        guard n >= 1000 else { return String(n) }
        return "\(n / 1000)\u{202F}\(String(format: "%03d", n % 1000))"
    }
}

// MARK: - Le thermostat : du frais au chaud

/// Où la consigne se situe entre le frais et le chaud, en trois étapes de JETONS (jamais une couleur libre) :
/// `succes` (frais) → `alerte` (tiède) → `accent` (chaud). `fraction` est la place de la consigne dans ses bornes.
enum ThermostatCouleur {
    /// Les poids des trois jetons pour une fraction 0…1 : somme 1, au plus deux non nuls.
    struct Poids: Equatable, Sendable {
        var frais: Double
        var tiede: Double
        var chaud: Double
    }

    static func poids(fraction: Double) -> Poids {
        let f = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        if f <= 0.5 { return Poids(frais: 1 - f * 2, tiede: f * 2, chaud: 0) }
        return Poids(frais: 0, tiede: 2 - f * 2, chaud: f * 2 - 1)
    }

    /// La place d'une consigne dans ses bornes (0 sur le minimum, 1 sur le maximum) ; 0,5 quand les bornes sont dégénérées.
    static func fraction(consigne: Double, min bas: Double, max haut: Double) -> Double {
        guard consigne.isFinite, bas.isFinite, haut.isFinite, haut > bas else { return 0.5 }
        return Swift.min(Swift.max((consigne - bas) / (haut - bas), 0), 1)
    }
}
