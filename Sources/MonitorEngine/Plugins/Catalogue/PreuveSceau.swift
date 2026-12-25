// PreuveSceau.swift
//
// « Vérifié et signé par Muro » : ce que l'app doit avoir constaté elle-même avant de l'écrire. La marque `.catalogue` n'y compte pas,
// n'importe quel programme sait l'écrire dans le dossier d'un plugin.

import Foundation

public enum PreuveSceau {
    /// Le plugin de ce dossier est-il, à l'octet, celui que cette fiche annonce ? `fiche` vient d'un index signé qu'on vient de vérifier.
    /// Relit et hache le module : hors du fil principal.
    ///
    /// L'index ne porte pas l'empreinte de `plugin.json`, le module si : il contient le manifeste octet pour octet
    /// (`SectionManifesteWasm`), et c'est à ces octets que le fichier se compare. `empreinte` : celle de ce que la personne a sous les
    /// yeux ; le sceau ne vaut que pour cela, pas pour un fichier remplacé depuis.
    public static func tient(_ fiche: FicheCatalogue, dossier: URL, empreinte: EmpreintePlugin?) -> Bool {
        guard let empreinte, !empreinte.fichiers.isEmpty, empreinte.fichiers.values.allSatisfy({ $0 == fiche.sha256 }),
              let chemin = fiche.manifeste.cheminModule(dossier: dossier.path),
              let manifeste = lire(dossier.appending(path: DecouvertePlugins.nomManifeste).path, max: ManifestePlugin.tailleMax),
              EmpreintesPlugin.sha256(manifeste) == empreinte.manifeste,
              let module = lire(chemin, max: EmpreintesPlugin.moduleMax),
              case .success(let verifie) = InstallationCatalogue.verifier(module, fiche: fiche) else { return false }
        return verifie.manifeste == manifeste
    }

    /// Un fichier ordinaire, dans son plafond.
    private static func lire(_ chemin: String, max: Int) -> Data? {
        var infos = stat()
        guard stat(chemin, &infos) == 0, (infos.st_mode & S_IFMT) == S_IFREG, infos.st_size <= max else { return nil }
        return FileManager.default.contents(atPath: chemin)
    }
}
