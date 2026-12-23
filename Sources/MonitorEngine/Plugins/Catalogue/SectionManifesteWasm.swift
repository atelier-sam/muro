// SectionManifesteWasm.swift
//
// Le manifeste qu'un module publié porte EN LUI (PLAN §5, V5 ; décision 4 du brief : « le manifeste du .wasm doit égaler
// celui de la fiche »). `dashboard-plugin build` ajoute au composant une section PERSONNALISÉE (identifiant 0) nommée
// `dashboard-plugin/manifeste`, dont le contenu est le `plugin.json` de l'auteur, octet pour octet. Une section
// personnalisée ne change rien à l'exécution (le format WebAssembly l'ignore), mais elle est couverte par le SHA-256 du
// module : la fiche signée dit l'empreinte, l'empreinte lie le code ET le manifeste qui l'accompagne.
//
// Pourquoi pas un `plugin.json` téléchargé à côté : deux fichiers, deux empreintes, et la tentation d'en vérifier un seul.
// Un seul fichier publié, une seule empreinte.
//
// Lecture : l'en-tête (`\0asm` + 4 octets de version : module 1, composant 0x0d), puis les sections du NIVEAU SUPÉRIEUR,
// chacune sautée par sa taille (jamais descendue : un module cœur imbriqué dans le composant n'est pas lu). Les entiers
// LEB128 sont bornés à 32 bits. Un fichier qui commence comme une archive (zip, gzip, tar, xz, bzip2, 7z, zstd) est refusé
// avec SA phrase : le catalogue ne publie que des modules, jamais un paquet à déballer.
//
// Même lecteur dans le SDK (`dashboard_plugin::catalogue::section_manifeste`), mêmes vecteurs (`catalogue.json`, « sections »).

import Foundation

public enum SectionManifesteWasm {
    public static let nom = "dashboard-plugin/manifeste"

    /// Le contenu de la section du manifeste, ou le refus.
    public static func lire(_ module: Data) -> Result<Data, ErreurCatalogue> {
        let o = [UInt8](module)
        if let a = archive(o) { return .failure(ErreurCatalogue(.archive, a)) }
        guard o.count >= 8, Array(o[0..<4]) == [0x00, 0x61, 0x73, 0x6D] else {
            return .failure(ErreurCatalogue(.pasUnModule, "en-tête absent"))
        }
        var i = 8
        var trouvee: Data?
        while i < o.count {
            let id = o[i]; i += 1
            guard let (taille, apresTaille) = leb128(o, i), apresTaille + Int(taille) <= o.count else {
                return .failure(ErreurCatalogue(.pasUnModule, "section tronquée"))
            }
            let fin = apresTaille + Int(taille)
            if id == 0 {
                guard let (longueur, apresNom) = leb128(o, apresTaille), apresNom + Int(longueur) <= fin else {
                    return .failure(ErreurCatalogue(.pasUnModule, "nom de section tronqué"))
                }
                let nomLu = o[apresNom..<(apresNom + Int(longueur))]
                if Array(nomLu) == Array(nom.utf8) {
                    guard trouvee == nil else { return .failure(ErreurCatalogue(.sectionManifesteEnDouble)) }
                    trouvee = Data(o[(apresNom + Int(longueur))..<fin])
                }
            }
            i = fin
        }
        guard let trouvee else { return .failure(ErreurCatalogue(.sectionManifesteAbsente)) }
        return .success(trouvee)
    }

    /// Un entier LEB128 non signé de 32 bits au plus (5 octets), et la position qui le suit.
    static func leb128(_ o: [UInt8], _ debut: Int) -> (UInt32, Int)? {
        var valeur: UInt64 = 0, decalage: UInt64 = 0, i = debut
        while i < o.count, i - debut < 5 {
            let b = o[i]; i += 1
            valeur |= UInt64(b & 0x7F) << decalage
            if b & 0x80 == 0 { return valeur <= UInt64(UInt32.max) ? (UInt32(valeur), i) : nil }
            decalage += 7
        }
        return nil
    }

    /// Le nom de l'archive que ces octets commencent, ou nil.
    static func archive(_ o: [UInt8]) -> String? {
        func commence(_ p: [UInt8], a decalage: Int = 0) -> Bool {
            o.count >= decalage + p.count && Array(o[decalage..<(decalage + p.count)]) == p
        }
        if commence([0x50, 0x4B, 0x03, 0x04]) || commence([0x50, 0x4B, 0x05, 0x06]) { return "zip" }
        if commence([0x1F, 0x8B]) { return "gzip" }
        if commence([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return "xz" }
        if commence([0x42, 0x5A, 0x68]) { return "bzip2" }
        if commence([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return "7z" }
        if commence([0x28, 0xB5, 0x2F, 0xFD]) { return "zstd" }
        if commence(Array("ustar".utf8), a: 257) { return "tar" }
        return nil
    }
}
