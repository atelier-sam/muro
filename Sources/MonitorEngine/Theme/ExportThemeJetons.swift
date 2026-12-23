// ExportThemeJetons.swift
//
// Un thème rendu en FICHIER (PLAN §1.10, D-R8 : « Dupliquer pour modifier »). Les thèmes livrés sont des points de départ : la
// personne en copie un dans son dossier, sous son nom, et le retouche dans l'éditeur qu'elle veut. Le fichier est celui que
// `ThemeJetons.lire` accepte, le même que les exemples du SDK (`plugin-sdk/exemples/themes`) : un test relit ce qu'on écrit.
//
// Seule la FORME est écrite ici ; ce qui est écrit vient du thème (jamais d'un texte libre non vérifié) : le nom passe par la
// même règle que `lire` (1 à 40 caractères, ni retour à la ligne ni blanc aux bords), et la version est celle de la copie,
// SemVer strict, ou aucune.

import Foundation

extension ThemeJetons {

    /// Le nom d'une copie est refusé quand il ne passerait pas la lecture (vide, trop long, caractère de contrôle, blanc au bord).
    public static func nomValide(_ nom: String) -> Bool {
        let s = nom.unicodeScalars
        guard (1...borneNom).contains(s.count) else { return false }
        if s.contains(where: { $0.properties.generalCategory == .control }) { return false }
        return !(s.first?.properties.isWhitespace ?? true) && !(s.last?.properties.isWhitespace ?? true)
    }

    /// Le fichier d'une COPIE de ce thème : le même jeu de couleurs et de polices, sous un autre nom, avec la version donnée
    /// (`nil` = non versionné). Rend `nil` si le nom ou la version ne passeraient pas la lecture.
    public func documentDeCopie(nom: String, version: String?) -> Data? {
        guard Self.nomValide(nom) else { return nil }
        if let version, (try? VersionSemVer.lireFacultative(version)) == nil { return nil }
        var porte: [String: Any] = ["theme": Self.versionTheme]
        if let version { porte["version"] = version }
        let racine: [String: Any] = [
            "$description": nom,
            "$extensions": [Self.extensionCle: porte],
            "clair": mode(.clair),
            "sombre": mode(.sombre),
            "typo": [
                "titres": ["$type": "fontFamily", "$value": titres],
                "corps": ["$type": "fontFamily", "$value": corps],
            ],
        ]
        return try? JSONSerialization.data(withJSONObject: racine, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private func mode(_ m: ModeTheme) -> [String: Any] {
        var jetons: [String: Any] = [:]
        for jeton in JetonTheme.allCases {
            let c = couleur(jeton, m)
            var valeur: [String: Any] = [
                "colorSpace": "srgb",
                "components": [Double(c.r) / 255, Double(c.g) / 255, Double(c.b) / 255],
            ]
            // Seuls `trait` et `ombre` peuvent être translucides : l'opacité n'est écrite que quand elle n'est pas pleine.
            if c.a != 255 { valeur["alpha"] = Double(c.a) / 255 }
            jetons[jeton.rawValue] = ["$type": "color", "$value": valeur]
        }
        return jetons
    }
}
