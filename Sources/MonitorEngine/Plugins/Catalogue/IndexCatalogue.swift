// IndexCatalogue.swift
//
// L'index du catalogue public (PLAN §5, V5) : `index.json`, produit par `dashboard-plugin catalogue indexer` et signé par
// `catalogue signer` (signature détachée `index.json.sig`, `SignatureCatalogue`). Lu ici STRICTEMENT, avec les mêmes règles
// que le SDK Rust (`dashboard_plugin::catalogue`), prouvées par les mêmes vecteurs (`plugin-sdk/vecteurs/catalogue.json`).
//
//     { "schema": 1, "genere": 1764670000,
//       "plugins": [ { "id", "version", "auteur", "source", "commit", "wasm", "sha256", "manifeste": { …plugin.json… } } ] }
//
// Pourquoi le manifeste COMPLET dans l'index : la personne lit ce que le plugin pourra faire AVANT tout téléchargement, et
// ce qu'elle lit est signé. Le `.wasm` téléchargé porte le même manifeste (section `dashboard-plugin/manifeste`,
// `SectionManifesteWasm`) : un module qui en porte un autre est refusé (`InstallationCatalogue`).
//
// Seulement des modules WebAssembly : un plugin `exec` lancerait un programme du Mac que le catalogue ne peut pas
// empreindre d'avance ; `http` et `file` n'ont rien à télécharger.
//
// Lecture stricte : clé inconnue refusée (un document signé n'a aucune raison d'en porter), clé dupliquée refusée
// (`LecteurJSON`), identifiant en double refusé (deux fiches pour un même plugin, laquelle croire ?).

import Foundation

/// Un refus du catalogue, avec son code stable (vecteurs partagés avec Rust) et sa phrase.
public struct ErreurCatalogue: Error, Equatable, Sendable {
    public enum Code: String, Sendable, CaseIterable {
        case jsonIllisible = "json_illisible"
        case tailleExcessive = "taille_excessive"
        case champInconnu = "champ_inconnu"
        case schemaInvalide = "schema_invalide"
        case schemaTropRecent = "schema_trop_recent"
        case genereInvalide = "genere_invalide"
        case pluginsInvalides = "plugins_invalides"
        case ficheInvalide = "fiche_invalide"
        case idInvalide = "id_invalide"
        case idEnDouble = "id_en_double"
        case versionInvalide = "version_invalide"
        case auteurInvalide = "auteur_invalide"
        case sourceInvalide = "source_invalide"
        case commitInvalide = "commit_invalide"
        case wasmInvalide = "wasm_invalide"
        case sha256Invalide = "sha256_invalide"
        case manifesteInvalide = "manifeste_invalide"
        case manifesteDifferent = "manifeste_different"
        case transportNonWasm = "transport_non_wasm"
        // Signature et copie gardée.
        case signatureIllisible = "signature_illisible"
        case signatureInvalide = "signature_invalide"
        case indexPlusAncien = "index_plus_ancien"
        // Téléchargement et installation d'un module.
        case reseau = "reseau"
        case archive = "archive"
        case pasUnModule = "pas_un_module"
        case empreinteDifferente = "empreinte_differente"
        case sectionManifesteAbsente = "section_manifeste_absente"
        case sectionManifesteEnDouble = "section_manifeste_en_double"
        case pasDuCatalogue = "pas_du_catalogue"
        case ecriture = "ecriture"
    }

    public let code: Code
    /// Le champ ou la valeur en cause, déjà borné (jamais un secret : c'est ce que l'index ou le module ont écrit).
    public let detail: String?

    public init(_ code: Code, _ detail: String? = nil) {
        self.code = code; self.detail = detail
    }

    public var phrase: String {
        let d = detail.map { " (\($0))" } ?? ""
        switch code {
        case .jsonIllisible: return "L'index du catalogue n'est pas du JSON lisible\(d)."
        case .tailleExcessive: return "L'index du catalogue dépasse la taille permise\(d)."
        case .champInconnu: return "L'index du catalogue porte un champ inconnu\(d)."
        case .schemaInvalide: return "Le champ « schema » de l'index doit être un entier à partir de 1\(d)."
        case .schemaTropRecent: return "Cet index demande une version plus récente de l'app\(d)."
        case .genereInvalide: return "Le champ « genere » de l'index doit être un instant en secondes\(d)."
        case .pluginsInvalides: return "Le champ « plugins » de l'index doit être une liste\(d)."
        case .ficheInvalide: return "Une fiche de l'index n'est pas lisible\(d)."
        case .idInvalide: return "Une fiche porte un identifiant invalide\(d)."
        case .idEnDouble: return "Deux fiches de l'index portent le même identifiant\(d)."
        case .versionInvalide: return "Une fiche porte une version qui n'est pas du SemVer 2.0\(d)."
        case .auteurInvalide: return "Une fiche ne dit pas son auteur\(d)."
        case .sourceInvalide: return "La source d'une fiche doit être une adresse https\(d)."
        case .commitInvalide: return "Le commit d'une fiche doit être une empreinte git (40 ou 64 caractères hexadécimaux)\(d)."
        case .wasmInvalide: return "Le module d'une fiche doit être une adresse https d'un fichier .wasm\(d)."
        case .sha256Invalide: return "L'empreinte d'une fiche doit faire 64 caractères hexadécimaux en minuscules\(d)."
        case .manifesteInvalide: return "Le manifeste d'une fiche est refusé\(d)."
        case .manifesteDifferent: return "Le manifeste ne correspond pas à la fiche\(d)."
        case .transportNonWasm: return "Le catalogue ne publie que des modules WebAssembly\(d)."
        case .signatureIllisible: return "La signature du catalogue n'est pas lisible\(d)."
        case .signatureInvalide: return "La signature du catalogue ne correspond à aucune clé de confiance : l'index est ignoré\(d)."
        case .indexPlusAncien: return "L'index reçu est plus ancien que la copie gardée : il est ignoré\(d)."
        case .reseau: return "Le catalogue n'a pas pu être joint\(d)."
        case .archive: return "Le catalogue n'accepte pas d'archive : seulement un fichier .wasm et son plugin.json\(d)."
        case .pasUnModule: return "Le fichier téléchargé n'est pas un module WebAssembly\(d)."
        case .empreinteDifferente: return "Le module téléchargé n'a pas l'empreinte annoncée par le catalogue : rien n'est installé\(d)."
        case .sectionManifesteAbsente: return "Le module ne porte pas son manifeste (section dashboard-plugin/manifeste)\(d)."
        case .sectionManifesteEnDouble: return "Le module porte deux manifestes\(d)."
        case .pasDuCatalogue: return "Un plugin de même identifiant, ajouté par toi, existe déjà : le catalogue ne le remplace pas\(d)."
        case .ecriture: return "Le plugin n'a pas pu être écrit dans ton dossier\(d)."
        }
    }
}

/// Une fiche de l'index : un plugin, une version.
public struct FicheCatalogue: Equatable, Sendable {
    public let id: String
    public let version: String
    public let auteur: String
    /// L'adresse `https` du dépôt du code source.
    public let source: String
    /// Le commit du dépôt d'où le module a été construit (40 ou 64 hexadécimaux).
    public let commit: String
    /// L'adresse `https` du `.wasm` publié.
    public let wasm: String
    /// Le SHA-256 du `.wasm`, en minuscules.
    public let sha256: String
    /// Le manifeste du plugin, lu par les règles du contrat.
    public let manifeste: ManifestePlugin

    public init(id: String, version: String, auteur: String, source: String, commit: String, wasm: String, sha256: String,
                manifeste: ManifestePlugin) {
        self.id = id; self.version = version; self.auteur = auteur; self.source = source; self.commit = commit
        self.wasm = wasm; self.sha256 = sha256; self.manifeste = manifeste
    }
}

public struct IndexCatalogue: Equatable, Sendable {
    /// Le format de l'index que ce Dashboard comprend.
    public static let schemaCompris = 1
    /// 8 Mio : cent fiches de manifestes pleins (64 Kio chacun au plus) y tiennent largement.
    public static let tailleMax = 8 * 1024 * 1024
    /// Fiches au plus.
    public static let fichesMax = 1000
    static let auteurMax = 80
    static let adresseMax = 500

    public let schema: Int
    /// L'instant de génération (secondes depuis 1970) : une copie plus ancienne que celle gardée est refusée (un index signé
    /// ancien, rejoué, figerait les mises à jour de sécurité).
    public let genere: Int
    public let fiches: [FicheCatalogue]

    public init(schema: Int = schemaCompris, genere: Int, fiches: [FicheCatalogue]) {
        self.schema = schema; self.genere = genere; self.fiches = fiches
    }

    public func fiche(_ id: String) -> FicheCatalogue? { fiches.first { $0.id == id } }

    // MARK: Lecture

    public static func depuis(json data: Data) throws(ErreurCatalogue) -> IndexCatalogue {
        if data.count > tailleMax { throw ErreurCatalogue(.tailleExcessive, "\(data.count) octets") }
        let arbre: Any
        do { arbre = try JSONLu.parser(data, tailleMax: tailleMax) } catch {
            throw ErreurCatalogue(.jsonIllisible, error.detail)
        }
        guard let o = JSONLu.objet(arbre) else { throw ErreurCatalogue(.jsonIllisible, "la racine n'est pas un objet") }
        try champsConnus(o, ["schema", "genere", "plugins"], ou: "racine")

        guard let schema = JSONLu.entier(o["schema"]), schema >= 1 else { throw ErreurCatalogue(.schemaInvalide) }
        guard schema <= schemaCompris else { throw ErreurCatalogue(.schemaTropRecent, "schéma \(schema)") }
        guard let genere = JSONLu.entier(o["genere"]), genere >= 0 else { throw ErreurCatalogue(.genereInvalide) }
        guard let liste = JSONLu.tableau(o["plugins"]) else { throw ErreurCatalogue(.pluginsInvalides) }
        guard liste.count <= fichesMax else { throw ErreurCatalogue(.pluginsInvalides, "\(liste.count) fiches, \(fichesMax) au plus") }

        var fiches: [FicheCatalogue] = []
        var vus: Set<String> = []
        for (i, brute) in liste.enumerated() {
            let f = try fiche(brute, rang: i)
            guard vus.insert(f.id).inserted else { throw ErreurCatalogue(.idEnDouble, f.id) }
            fiches.append(f)
        }
        return IndexCatalogue(schema: schema, genere: genere, fiches: fiches)
    }

    static func fiche(_ brute: Any, rang i: Int) throws(ErreurCatalogue) -> FicheCatalogue {
        guard let o = JSONLu.objet(brute) else { throw ErreurCatalogue(.ficheInvalide, "fiche \(i)") }
        try champsConnus(o, ["id", "version", "auteur", "source", "commit", "wasm", "sha256", "manifeste"], ou: "fiche \(i)")
        guard let id = JSONLu.chaine(o["id"]), ManifestePlugin.idValide(id) else {
            throw ErreurCatalogue(.idInvalide, extrait(JSONLu.chaine(o["id"]) ?? "fiche \(i)"))
        }
        guard let version = JSONLu.chaine(o["version"]), VersionSemVer.lireOuNil(version) != nil else {
            throw ErreurCatalogue(.versionInvalide, "\(id) : \(extrait(JSONLu.chaine(o["version"]) ?? "absente"))")
        }
        guard let auteurBrut = JSONLu.chaine(o["auteur"]) else { throw ErreurCatalogue(.auteurInvalide, id) }
        let auteur = TextePlugin.assainir(auteurBrut, max: auteurMax)
        guard !auteur.isEmpty else { throw ErreurCatalogue(.auteurInvalide, id) }
        guard let source = JSONLu.chaine(o["source"]), adresseHttps(source) else {
            throw ErreurCatalogue(.sourceInvalide, "\(id) : \(extrait(JSONLu.chaine(o["source"]) ?? "absente"))")
        }
        guard let commit = JSONLu.chaine(o["commit"]), commit.count == 40 || commit.count == 64, hexMinuscule(commit) else {
            throw ErreurCatalogue(.commitInvalide, id)
        }
        guard let wasm = JSONLu.chaine(o["wasm"]), adresseHttps(wasm), cheminWasm(wasm) else {
            throw ErreurCatalogue(.wasmInvalide, "\(id) : \(extrait(JSONLu.chaine(o["wasm"]) ?? "absente"))")
        }
        guard let sha = JSONLu.chaine(o["sha256"]), sha.count == 64, hexMinuscule(sha) else {
            throw ErreurCatalogue(.sha256Invalide, id)
        }
        guard let objet = JSONLu.objet(o["manifeste"]) else { throw ErreurCatalogue(.manifesteInvalide, "\(id) : absent") }
        let manifeste: ManifestePlugin
        do { manifeste = try ManifestePlugin.depuis(objet: objet) } catch {
            throw ErreurCatalogue(.manifesteInvalide, "\(id) : \(error.code.rawValue)")
        }
        guard manifeste.id == id else { throw ErreurCatalogue(.manifesteDifferent, "\(id) : le manifeste dit « \(manifeste.id) »") }
        guard manifeste.version == version else {
            throw ErreurCatalogue(.manifesteDifferent, "\(id) : la fiche dit \(extrait(version)), le manifeste \(extrait(manifeste.version))")
        }
        guard case .wasm = manifeste.transport else { throw ErreurCatalogue(.transportNonWasm, "\(id) : \(manifeste.transport.nom)") }
        return FicheCatalogue(id: id, version: version, auteur: auteur, source: source, commit: commit, wasm: wasm, sha256: sha,
                              manifeste: manifeste)
    }

    // MARK: Règles partagées

    private static func champsConnus(_ o: [String: Any], _ permis: Set<String>, ou lieu: String) throws(ErreurCatalogue) {
        if let inconnu = o.keys.filter({ !permis.contains($0) }).sorted().first {
            throw ErreurCatalogue(.champInconnu, "\(lieu) : \(extrait(inconnu))")
        }
    }

    /// Une adresse `https://site/…` : ASCII visible seulement (ni espace, ni contrôle, ni `#`, ni `\`), 500 octets au plus, un
    /// site non vide et sans identifiants (`user@`). Règle écrite à la main, octet par octet, et pas confiée à `URLComponents` :
    /// le SDK (`adresse_https`) applique EXACTEMENT la même, et deux analyseurs d'adresses différents sont la recette d'un
    /// différentiel (une adresse que l'un lit sur un site, l'autre sur un autre).
    static func adresseHttps(_ s: String) -> Bool {
        let o = Array(s.utf8)
        guard o.count <= adresseMax, s.hasPrefix("https://") else { return false }
        guard o.allSatisfy({ (0x21...0x7E).contains($0) && $0 != UInt8(ascii: "#") && $0 != UInt8(ascii: "\\") }) else { return false }
        let reste = o.dropFirst("https://".utf8.count)
        let site = reste.prefix { $0 != UInt8(ascii: "/") && $0 != UInt8(ascii: "?") }
        return !site.isEmpty && !site.contains(UInt8(ascii: "@"))
    }

    /// Le chemin (avant `?`) finit par `.wasm`, casse ignorée.
    static func cheminWasm(_ s: String) -> Bool {
        let avant = s.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        return avant.lowercased().hasSuffix(".wasm")
    }

    static func hexMinuscule(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    static func extrait(_ s: String) -> String { TextePlugin.assainir(s, max: 60) }
}
