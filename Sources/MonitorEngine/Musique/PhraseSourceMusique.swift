import Foundation

/// Les phrases d'une source qui ne répond pas (V1 §1.5). Pures et testées : une source muette ne se montre jamais
/// comme un bloc vide qui ressemble à un silence, elle DIT ce qui se passe et propose l'autre source.
public enum PhraseSourceMusique {

    /// « 15.4 », « 26 », « 15.4.1 » : la version dite à la personne, sans zéro qui ne sert à rien.
    public static func version(major: Int, minor: Int, patch: Int) -> String {
        if patch != 0 { return "\(major).\(minor).\(patch)" }
        if minor != 0 { return "\(major).\(minor)" }
        return "\(major)"
    }

    public static func versionDeCeMac() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return version(major: v.majorVersion, minor: v.minorVersion, patch: v.patchVersion)
    }

    /// La phrase d'une source qui ne répond pas, ou nil quand elle va bien (ou n'a pas encore été sondée : une
    /// source qu'on n'a jamais interrogée n'a rien à dire).
    ///
    /// `macOS` est la version DE CE MAC, pas celle où la panne a commencé : on ne sait pas depuis quand, on dit
    /// donc « sous macOS X » et jamais « depuis ».
    /// `nom` : celui du manifeste quand la source est un plugin (« Le plugin « Radio · Salon » ne répond plus. ») ; sans
    /// lui (manifeste retiré ou illisible), celui de son dossier (`IdentifiantSource.nomDeRepli`). Ignoré pour une source
    /// intégrée.
    public static func phrase(source: IdentifiantSource, sante: SanteSource, macOS: String, nom: String? = nil) -> String? {
        guard case .indisponible(let cause) = sante else { return nil }
        // Musique n'est plus une page des Réglages : c'est le plugin officiel, ouvert depuis Plugins (refonte du 23/11).
        let autre = "Choisis « \(source.autre.libelle) » dans Réglages › Plugins › Musique."
        let nomDit = nom ?? source.clePlugin.map { IdentifiantSource.nomDeRepli(cle: $0) }
        let lePlugin = nomDit.map { "Le plugin « \($0) »" } ?? "Le plugin choisi"
        switch (source, cause) {
        case (.plugin, .pluginAbsent):
            return "\(lePlugin) n'est plus une source de musique : retiré, suspendu, à régler ou modifié depuis son approbation. \(autre)"
        case (.plugin, .illisible):
            return "\(lePlugin) ne dit plus ce qui joue : sa réponse n'a pas de partie musique. \(autre)"
        case (.plugin, _):
            return "\(lePlugin) ne répond plus. \(autre)"
        case (.macSysteme, .adaptateurAbsent):
            return "La source « ce qui joue sur le Mac » n'est pas livrée dans cette version de l'app. \(autre)"
        case (.macSysteme, _):
            return "La source « ce qui joue sur le Mac » ne répond plus sous macOS \(macOS). \(autre)"
        case (.spotify, _):
            return "Spotify ne répond plus. \(autre)"
        }
    }

    /// Une ligne d'état pour Réglages › Musique : « fonctionne », ou la phrase d'échec.
    public static func etat(source: IdentifiantSource, sante: SanteSource, macOS: String, nom: String? = nil) -> String {
        switch sante {
        case .inconnue: "Pas encore vérifiée."
        case .saine: "Fonctionne."
        case .indisponible:
            phrase(source: source, sante: sante, macOS: macOS, nom: nom) ?? ""
        }
    }
}
