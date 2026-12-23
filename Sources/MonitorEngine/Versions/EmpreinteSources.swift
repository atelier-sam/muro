// EmpreinteSources.swift
//
// L'EMPREINTE des sources d'une unité native : de quoi dire, par un test, « ce widget a changé, sa version n'a pas
// monté » (PLAN §1.9, D-V3). Pur et sans état : lit des fichiers sous une racine, ne rend que des valeurs.
//
// Le calcul, à l'octet près identique à `Scripts/monter-version.py` (qui l'écrit dans le registre) :
//   1. développer la liste `declare` : un fichier tel quel ; un dossier (terminé par `/`) pris en profondeur ; les noms
//      cachés (`.DS_Store`…) ne comptent pas, ni dans un dossier ni dans un fichier ;
//   2. sha256 de chaque fichier ;
//   3. empreinte de l'unité = sha256 des lignes `chemin<TAB>sha<LF>`, triées par chemin (octets UTF-8).
//
// Ce que cette empreinte ne voit PAS, dit une fois : un fichier qu'aucune liste ne déclare (une primitive partagée,
// `Tokens.swift` lu par tout le mur) ; et le bruit de forme (un espace, un commentaire) change l'empreinte aussi,
// parce qu'on empreinte des OCTETS, pas du sens. Le premier cas est une limite assumée (on ne devine pas
// l'architecture) ; le second est le prix d'une garde sans faux négatif : on monte un correctif, c'est un geste.

import Foundation

/// Un écart entre ce que le registre dit d'une unité et ce que le disque contient.
public struct EcartSource: Equatable, Sendable {
    public enum Genre: Equatable, Sendable {
        /// Le fichier existe, son contenu n'est plus celui de la dernière montée.
        case modifie
        /// Un fichier que la liste déclare (dans un dossier) et que le registre ne connaît pas.
        case ajoute
        /// Un fichier que le registre connaît et que la liste ne trouve plus.
        case retire
        /// Un fichier ou un dossier de la liste `declare` n'existe pas, ou ne se lit pas.
        case declareIntrouvable
        /// L'empreinte du registre n'est pas celle de ses propres fichiers : le registre a été retouché à la main.
        case empreinteIncoherente
    }

    public let uniteId: String
    public let nomUnite: String
    public let version: String
    public let fichier: String
    public let genre: Genre

    public init(uniteId: String, nomUnite: String, version: String, fichier: String, genre: Genre) {
        self.uniteId = uniteId; self.nomUnite = nomUnite; self.version = version; self.fichier = fichier
        self.genre = genre
    }

    /// Une phrase qui nomme le widget ET le fichier, et dit quoi faire. Jamais « la garde a échoué ».
    public var phrase: String {
        let qui = "« \(nomUnite) » (\(uniteId), \(version))"
        let geste = "Si le changement est voulu : python3 Scripts/monter-version.py monter \(uniteId) --niveau correctif|mineure|majeure."
        switch genre {
        case .modifie: return "\(qui) : « \(fichier) » a changé sans que la version monte. \(geste)"
        case .ajoute: return "\(qui) : « \(fichier) » est maintenant lu par l'unité sans que la version monte. \(geste)"
        case .retire: return "\(qui) : « \(fichier) » n'est plus lu par l'unité sans que la version monte. \(geste)"
        case .declareIntrouvable: return "\(qui) : « \(fichier) » est déclaré par le registre et n'existe pas ou ne se lit pas. Corrige la liste `declare`."
        case .empreinteIncoherente: return "\(qui) : l'empreinte du registre n'est pas celle de ses propres fichiers (registre retouché à la main ?). Rejoue `monter`."
        }
    }
}

public enum EmpreinteSources {

    /// Le résultat d'un calcul sur le disque.
    public struct Calcul: Equatable, Sendable {
        /// Chemin (depuis la racine) → sha256.
        public var fichiers: [String: String]
        /// Les éléments de `declare` qui n'existent pas ou ne se lisent pas.
        public var introuvables: [String]
        public var empreinte: String { EmpreinteSources.empreinte(de: fichiers) }
    }

    /// sha256 des lignes `chemin<TAB>sha<LF>` triées par chemin (ordre des octets UTF-8, comme Python trie un `str`).
    public static func empreinte(de fichiers: [String: String]) -> String {
        let lignes = fichiers.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            .map { "\($0)\t\(fichiers[$0] ?? "")\n" }
            .joined()
        return EmpreintesPlugin.sha256(Data(lignes.utf8))
    }

    /// Développe `declare` sous `racine` et empreinte chaque fichier. Ne lève jamais : ce qui manque est DIT dans
    /// `introuvables`, pour qu'une garde le nomme au lieu de planter.
    public static func calculer(racine: URL, declare: [String]) -> Calcul {
        var fichiers: [String: String] = [:]
        var introuvables: [String] = []
        let fm = FileManager.default

        func ajouter(_ chemin: String) {
            guard let octets = try? Data(contentsOf: racine.appendingPathComponent(chemin)) else {
                introuvables.append(chemin)
                return
            }
            fichiers[chemin] = EmpreintesPlugin.sha256(octets)
        }

        for d in declare {
            if d.hasSuffix("/") {
                let dossier = String(d.dropLast())
                var estDossier: ObjCBool = false
                guard fm.fileExists(atPath: racine.appendingPathComponent(dossier).path, isDirectory: &estDossier),
                      estDossier.boolValue,
                      let parcours = fm.enumerator(atPath: racine.appendingPathComponent(dossier).path) else {
                    introuvables.append(d)
                    continue
                }
                for case let relatif as String in parcours {
                    // Un nom caché, à n'importe quel niveau, ne compte pas (même règle que le script).
                    if relatif.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                    let chemin = "\(dossier)/\(relatif)"
                    var dossierSuite: ObjCBool = false
                    guard fm.fileExists(atPath: racine.appendingPathComponent(chemin).path, isDirectory: &dossierSuite),
                          !dossierSuite.boolValue else { continue }
                    ajouter(chemin)
                }
            } else {
                var estDossier: ObjCBool = false
                guard fm.fileExists(atPath: racine.appendingPathComponent(d).path, isDirectory: &estDossier),
                      !estDossier.boolValue else {
                    introuvables.append(d)
                    continue
                }
                ajouter(d)
            }
        }
        return Calcul(fichiers: fichiers, introuvables: introuvables)
    }

    /// Les écarts d'UNE unité : vide quand le disque est celui que le registre a noté. Trié, pour des messages stables.
    public static func ecarts(racine: URL, unite: UniteNative) -> [EcartSource] {
        func ecart(_ fichier: String, _ genre: EcartSource.Genre) -> EcartSource {
            EcartSource(uniteId: unite.id, nomUnite: unite.nom, version: unite.version.texte, fichier: fichier, genre: genre)
        }
        let calcul = calculer(racine: racine, declare: unite.declare)
        var ecarts = calcul.introuvables.sorted().map { ecart($0, .declareIntrouvable) }
        for chemin in Set(calcul.fichiers.keys).union(unite.fichiers.keys)
            .sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            switch (calcul.fichiers[chemin], unite.fichiers[chemin]) {
            case (nil, _?): ecarts.append(ecart(chemin, .retire))
            case (_?, nil): ecarts.append(ecart(chemin, .ajoute))
            case (let a?, let b?) where a != b: ecarts.append(ecart(chemin, .modifie))
            default: break
            }
        }
        // Le registre doit être cohérent avec LUI-MÊME : une empreinte retouchée à la main passerait sinon, car la
        // garde ne compare que les fichiers. Dit seulement quand rien d'autre n'est en écart (une seule cause à la fois).
        if ecarts.isEmpty, empreinte(de: unite.fichiers) != unite.empreinte {
            ecarts.append(ecart("(registre)", .empreinteIncoherente))
        }
        return ecarts
    }
}
