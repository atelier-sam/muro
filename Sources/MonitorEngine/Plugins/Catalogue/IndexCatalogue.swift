// IndexCatalogue.swift
//
// L'index du catalogue public (PLAN §5, V5) : `index.json`, produit par `dashboard-plugin catalogue indexer` et signé par
// `catalogue signer` (signature détachée `index.json.sig`, `SignatureCatalogue`). Lu ici STRICTEMENT, avec les mêmes règles
// que le SDK Rust (`dashboard_plugin::catalogue`), prouvées par les mêmes vecteurs (`plugin-sdk/vecteurs/catalogue.json`).
//
//     { "schema": 2, "genere": 1764670000,
//       "plugins": [ { "type", "id", "version", "auteur", "source", "commit", "wasm", "sha256", "publie_le",
//                      "nom": { "fr", "en" }, "description": { "fr", "en" }, "mots_cles": { "fr": [], "en": [] }, "categorie",
//                      "nouveautes": { "fr", "en" }, "exemple": { …une réponse… }, "controles": { "reconstruit", "failles", "relu" },
//                      "manifeste": { …plugin.json… } } ],
//       "retraits": [ { "id", "versions": [] ou "toutes", "modules": [ des SHA-256 ], "modules_inconnus": true ou absent,
//                       "raison": { "fr", "en" }, "le" } ] }
//
// Un index d'un autre schéma est refusé EN ENTIER, retraits compris : un index 3 se publiera donc à une autre adresse, et
// celui-ci continuera d'être signé pour les apps qui le lisent.
//
// Pourquoi le manifeste COMPLET dans l'index : la personne lit ce que le plugin pourra faire AVANT tout téléchargement, et
// ce qu'elle lit est signé. Le `.wasm` téléchargé porte le même manifeste (section `dashboard-plugin/manifeste`,
// `SectionManifesteWasm`) : un module qui en porte un autre est refusé (`InstallationCatalogue`).
//
// Seulement des modules WebAssembly : un plugin `exec` lancerait un programme du Mac que le catalogue ne peut pas
// empreindre d'avance ; `http` et `file` n'ont rien à télécharger.
//
// Lecture stricte : clé inconnue refusée (un document signé n'a aucune raison d'en porter), clé dupliquée refusée
// (`LecteurJSON`), identifiant en double refusé (deux fiches pour un même plugin, laquelle croire ?). Le refus d'une fiche n'écarte
// qu'elle (`ecartees`) ; celui de la forme de l'index ou d'un retrait refuse l'index, et l'app garde le précédent.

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
        case typeInvalide = "type_invalide"
        case nomInvalide = "nom_invalide"
        case nouveautesInvalides = "nouveautes_invalides"
        case exempleIncomplet = "exemple_incomplet"
        case descriptionInvalide = "description_invalide"
        case motsClesInvalides = "mots_cles_invalides"
        case categorieInvalide = "categorie_invalide"
        case exempleInvalide = "exemple_invalide"
        case dateInvalide = "date_invalide"
        case controlesInvalides = "controles_invalides"
        case retraitsInvalides = "retraits_invalides"
        case retraitInvalide = "retrait_invalide"
        case retraitEnDouble = "retrait_en_double"
        case ficheRetiree = "fiche_retiree"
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
        case .jsonIllisible: return L("L'index de la bibliothèque n'est pas du JSON lisible\(d).")
        case .tailleExcessive: return L("L'index de la bibliothèque dépasse la taille permise\(d).")
        case .champInconnu: return L("L'index de la bibliothèque porte un champ inconnu\(d).")
        case .schemaInvalide: return L("Le champ « schema » de l'index doit être un entier à partir de \(IndexCatalogue.schemaCompris)\(d).")
        case .schemaTropRecent: return L("Cet index demande une version plus récente de l'app\(d).")
        case .genereInvalide: return L("Le champ « genere » de l'index doit être un instant en secondes\(d).")
        case .pluginsInvalides: return L("Le champ « plugins » de l'index doit être une liste\(d).")
        case .ficheInvalide: return L("Une fiche de l'index n'est pas lisible\(d).")
        case .idInvalide: return L("Une fiche porte un identifiant invalide\(d).")
        case .idEnDouble: return L("Deux fiches de l'index portent le même identifiant\(d).")
        case .versionInvalide: return L("Une fiche porte une version qui n'est pas du SemVer 2.0\(d).")
        case .auteurInvalide: return L("L'auteur d'une fiche doit être un compte GitHub\(d).")
        case .sourceInvalide: return L("La source d'une fiche doit être une adresse https\(d).")
        case .commitInvalide: return L("Le commit d'une fiche doit être une empreinte git (40 ou 64 caractères hexadécimaux)\(d).")
        case .wasmInvalide: return L("Le module d'une fiche doit être une adresse https d'un fichier .wasm\(d).")
        case .sha256Invalide: return L("L'empreinte d'une fiche doit faire 64 caractères hexadécimaux en minuscules\(d).")
        case .manifesteInvalide: return L("Le manifeste d'une fiche est refusé\(d).")
        case .manifesteDifferent: return L("Le manifeste ne correspond pas à la fiche\(d).")
        case .transportNonWasm: return L("La bibliothèque ne publie que des modules WebAssembly\(d).")
        case .typeInvalide: return L("Le type d'une fiche est refusé\(d).")
        case .nomInvalide: return L("Le nom d'une fiche est refusé\(d).")
        case .nouveautesInvalides: return L("Les nouveautés d'une fiche sont refusées\(d).")
        case .exempleIncomplet: return L("La réponse d'exemple d'une fiche laisse une de ses tailles vide\(d).")
        case .descriptionInvalide: return L("La description d'une fiche doit être une phrase nue de \(PublicationCatalogue.descriptionMax) caractères au plus, en français et en anglais\(d).")
        case .motsClesInvalides: return L("Les mots clés d'une fiche sont refusés\(d).")
        case .categorieInvalide: return L("La catégorie d'une fiche est inconnue\(d).")
        case .exempleInvalide: return L("La réponse d'exemple d'une fiche est refusée\(d).")
        case .dateInvalide: return L("La date de publication d'une fiche est refusée\(d).")
        case .controlesInvalides: return L("Une fiche ne dit pas le résultat de ses contrôles\(d).")
        case .retraitsInvalides: return L("Le champ « retraits » de l'index doit être une liste\(d).")
        case .retraitInvalide: return L("Un retrait de l'index n'est pas lisible\(d).")
        case .retraitEnDouble: return L("Deux retraits de l'index visent la même version\(d).")
        case .ficheRetiree: return L("L'index propose une version qu'il retire\(d).")
        case .signatureIllisible: return L("La signature de la bibliothèque n'est pas lisible\(d).")
        case .signatureInvalide: return L("La signature de la bibliothèque ne correspond à aucune clé de confiance : l'index est ignoré\(d).")
        case .indexPlusAncien: return L("L'index reçu est plus ancien que la copie gardée : il est ignoré\(d).")
        case .reseau: return L("La bibliothèque n'a pas pu être jointe\(d).")
        case .archive: return L("La bibliothèque n'accepte pas d'archive : seulement un fichier .wasm et son plugin.json\(d).")
        case .pasUnModule: return L("Le fichier téléchargé n'est pas un module WebAssembly\(d).")
        case .empreinteDifferente: return L("Le module téléchargé n'a pas l'empreinte annoncée par la bibliothèque : rien n'est installé\(d).")
        case .sectionManifesteAbsente: return L("Le module ne porte pas son manifeste (section dashboard-plugin/manifeste)\(d).")
        case .sectionManifesteEnDouble: return L("Le module porte deux manifestes\(d).")
        case .pasDuCatalogue: return L("Un plugin de même identifiant, ajouté par toi, existe déjà : la bibliothèque ne le remplace pas\(d).")
        case .ecriture: return L("Le plugin n'a pas pu être écrit dans ton dossier\(d).")
        }
    }
}

/// Une fiche de l'index : un plugin, une version.
public struct FicheCatalogue: Equatable, Sendable {
    public let type: TypePublication
    public let id: String
    public let version: String
    /// Le compte GitHub qui la publie.
    public let auteur: String
    /// L'adresse `https` du dépôt du code source.
    public let source: String
    /// Le commit du dépôt d'où le module a été construit (40 ou 64 hexadécimaux).
    public let commit: String
    /// L'adresse `https` du `.wasm` publié.
    public let wasm: String
    /// Le SHA-256 du `.wasm`, en minuscules.
    public let sha256: String
    /// L'instant de sa publication (secondes depuis 1970).
    public let publieLe: Int
    /// Le nom montré. Le manifeste porte les deux : le plugin installé garde le nom que la personne a vu.
    public let nom: TextesPublies
    /// Ce que la carte montre, en une phrase.
    public let description: TextesPublies
    public let motsCles: MotsClesPublies
    public let categorie: CategoriePlugin
    /// Ce que cette version apporte, en une ligne.
    public let nouveautes: TextesPublies
    /// Une réponse du plugin, valable pour son manifeste et assez pleine pour chacune de ses tailles : la vraie carte se dessine
    /// avec elle, avant toute installation. Aucune image de l'auteur n'est acceptée.
    public let exemple: ReponsePlugin
    public let controles: ControlesPlugin
    /// Le manifeste du plugin, lu par les règles du contrat.
    public let manifeste: ManifestePlugin

    public init(type: TypePublication, id: String, version: String, auteur: String, source: String, commit: String, wasm: String, sha256: String,
                publieLe: Int, nom: TextesPublies, description: TextesPublies, motsCles: MotsClesPublies, categorie: CategoriePlugin,
                nouveautes: TextesPublies, exemple: ReponsePlugin, controles: ControlesPlugin, manifeste: ManifestePlugin) {
        self.type = type; self.nom = nom; self.nouveautes = nouveautes
        self.id = id; self.version = version; self.auteur = auteur; self.source = source; self.commit = commit
        self.wasm = wasm; self.sha256 = sha256; self.publieLe = publieLe; self.description = description
        self.motsCles = motsCles; self.categorie = categorie; self.exemple = exemple; self.controles = controles
        self.manifeste = manifeste
    }
}

public struct IndexCatalogue: Equatable, Sendable {
    /// Le format de l'index que ce Dashboard comprend.
    public static let schemaCompris = 2
    /// 8 Mio : cent fiches de manifestes pleins (64 Kio chacun au plus) y tiennent largement.
    public static let tailleMax = 8 * 1024 * 1024
    /// Fiches au plus.
    public static let fichesMax = 1000
    static let adresseMax = 500

    public let schema: Int
    /// L'instant de génération (secondes depuis 1970) : une copie plus ancienne que celle gardée est refusée (un index signé
    /// ancien, rejoué, figerait les mises à jour de sécurité).
    public let genere: Int
    public let fiches: [FicheCatalogue]
    /// Les versions que l'app arrête (`RetraitsInstalles`).
    public let retraits: [RetraitCatalogue]
    /// Pourquoi chaque fiche refusée a été écartée. Elle n'est ni montrée, ni installable, ni proposée en mise à jour.
    public let ecartees: [ErreurCatalogue]

    public init(schema: Int = schemaCompris, genere: Int, fiches: [FicheCatalogue], retraits: [RetraitCatalogue] = [],
                ecartees: [ErreurCatalogue] = []) {
        self.schema = schema; self.genere = genere; self.fiches = fiches; self.retraits = retraits; self.ecartees = ecartees
    }

    public func fiche(_ id: String) -> FicheCatalogue? { fiches.first { $0.id == id } }

    public func retrait(_ id: String, version: String) -> RetraitCatalogue? { retraits.first { $0.vise(id, version: version) } }

    // MARK: Lecture

    /// En deux temps. La forme de l'index et ses retraits d'abord : on ne laisse jamais passer un index dont on ne sait pas lire les
    /// retraits. Puis chaque fiche SEULE : un auteur dont la fiche ne se lit pas ne doit priver personne des retraits ni du reste.
    public static func depuis(json data: Data) throws(ErreurCatalogue) -> IndexCatalogue {
        if data.count > tailleMax { throw ErreurCatalogue(.tailleExcessive, "\(data.count) octets") }
        let arbre: Any
        do { arbre = try JSONLu.parser(data, tailleMax: tailleMax) } catch {
            throw ErreurCatalogue(.jsonIllisible, error.detail)
        }
        guard let o = JSONLu.objet(arbre) else { throw ErreurCatalogue(.jsonIllisible, "la racine n'est pas un objet") }
        try champsConnus(o, ["schema", "genere", "plugins", "retraits"], ou: "racine")

        guard let schema = JSONLu.entier(o["schema"]), schema >= schemaCompris else { throw ErreurCatalogue(.schemaInvalide) }
        guard schema <= schemaCompris else { throw ErreurCatalogue(.schemaTropRecent, "schéma \(schema)") }
        guard let genere = JSONLu.entier(o["genere"]), genere >= 0 else { throw ErreurCatalogue(.genereInvalide) }
        guard let liste = JSONLu.tableau(o["plugins"]) else { throw ErreurCatalogue(.pluginsInvalides) }
        guard liste.count <= fichesMax else { throw ErreurCatalogue(.pluginsInvalides, "\(liste.count) fiches, \(fichesMax) au plus") }

        let retraits = try PublicationCatalogue.retraits(o["retraits"], genere: genere)
        var lues: [FicheCatalogue] = [], ecartees: [ErreurCatalogue] = []
        for (i, brute) in liste.enumerated() {
            // Un type que cette app ne lit pas a d'autres champs, d'autres règles : la fiche est passée, le reste de l'index vaut.
            if let t = JSONLu.objet(brute).flatMap({ JSONLu.chaine($0["type"]) }),
               !TypePublication.lus.contains(where: { $0.rawValue == t }) { continue }
            do { lues.append(try fiche(brute, rang: i, genere: genere)) } catch { ecartees.append(error) }
        }
        let parId = Dictionary(grouping: lues, by: \.id)
        let modulesRetires = Set(retraits.flatMap(\.modules))
        let fiches = lues.filter { f in
            // Deux fiches pour un même plugin, une version ou un module que le même index retire : on ne choisit pas laquelle croire.
            if parId[f.id, default: []].count > 1 { ecartees.append(ErreurCatalogue(.idEnDouble, f.id)); return false }
            if modulesRetires.contains(f.sha256) || retraits.contains(where: { $0.vise(f.id, version: f.version) }) {
                ecartees.append(ErreurCatalogue(.ficheRetiree, "\(f.id) \(extrait(f.version))"))
                return false
            }
            return true
        }
        return IndexCatalogue(schema: schema, genere: genere, fiches: fiches, retraits: retraits, ecartees: ecartees)
    }

    private static let champsFiche: Set<TexteExact> = [
        "type", "id", "version", "auteur", "source", "commit", "wasm", "sha256", "publie_le", "nom", "description", "mots_cles", "categorie",
        "nouveautes", "exemple", "controles", "manifeste",
    ]

    static func fiche(_ brute: Any, rang i: Int, genere: Int) throws(ErreurCatalogue) -> FicheCatalogue {
        guard let o = JSONLu.objet(brute) else { throw ErreurCatalogue(.ficheInvalide, "fiche \(i)") }
        guard let type = JSONLu.chaine(o["type"]).flatMap(TypePublication.init(rawValue:)), TypePublication.lus.contains(type) else {
            throw ErreurCatalogue(.typeInvalide, "fiche \(i)")
        }
        try champsConnus(o, champsFiche, ou: "fiche \(i)")
        guard let id = JSONLu.chaine(o["id"]), ManifestePlugin.idValide(id) else {
            throw ErreurCatalogue(.idInvalide, extrait(JSONLu.chaine(o["id"]) ?? "fiche \(i)"))
        }
        guard let version = JSONLu.chaine(o["version"]), VersionSemVer.lireOuNil(version) != nil else {
            throw ErreurCatalogue(.versionInvalide, "\(id) : \(extrait(JSONLu.chaine(o["version"]) ?? "absente"))")
        }
        guard let auteur = JSONLu.chaine(o["auteur"]), PublicationCatalogue.compteGitHub(auteur) else {
            throw ErreurCatalogue(.auteurInvalide, id)
        }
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
        guard type == .du(manifeste) else { throw ErreurCatalogue(.typeInvalide, "\(id) : \(type.rawValue)") }
        guard let nom = TextesPublies.lire(o["nom"], max: PublicationCatalogue.nomMax),
              PublicationCatalogue.nomsDuManifeste(nom, manifeste) else {
            throw ErreurCatalogue(.nomInvalide, id)
        }
        if let c = PublicationCatalogue.caractereRefuse(nom.fr) ?? PublicationCatalogue.caractereRefuse(nom.en) {
            throw ErreurCatalogue(.nomInvalide, "\(id) : U+\(String(c.value, radix: 16, uppercase: true))")
        }
        guard let description = TextesPublies.lire(o["description"], max: PublicationCatalogue.descriptionMax),
              PublicationCatalogue.unePhrase(description.fr), PublicationCatalogue.unePhrase(description.en) else {
            throw ErreurCatalogue(.descriptionInvalide, id)
        }
        guard let motsCles = MotsClesPublies.lire(o["mots_cles"]) else { throw ErreurCatalogue(.motsClesInvalides, id) }
        guard let categorie = JSONLu.chaine(o["categorie"]).flatMap(CategoriePlugin.init(rawValue:)) else {
            throw ErreurCatalogue(.categorieInvalide, id)
        }
        guard let nouveautes = TextesPublies.lire(o["nouveautes"], max: PublicationCatalogue.nouveautesMax) else {
            throw ErreurCatalogue(.nouveautesInvalides, id)
        }
        guard let brut = JSONLu.objet(o["exemple"]) else { throw ErreurCatalogue(.exempleInvalide, id) }
        let exemple: ReponsePlugin
        do { exemple = try ReponsePlugin.depuis(objet: brut, manifeste: manifeste) } catch {
            throw ErreurCatalogue(.exempleInvalide, "\(id) : \(error.code.rawValue)")
        }
        guard exemple.musique?.lecture?.pochette == nil else { throw ErreurCatalogue(.exempleInvalide, "\(id) : pochette") }
        // Le mur écarte une pièce mal écrite de la grande carte, ou la carte entière ; un exemple, lui, est écrit pour être montré.
        if exemple.carte?.ecartees.isEmpty != true, brut["carte"] != nil || brut["card"] != nil {
            throw ErreurCatalogue(.exempleInvalide, "\(id) : carte")
        }
        for forme in manifeste.formes {
            if let champ = PublicationCatalogue.manque(exemple.donnees, forme) {
                throw ErreurCatalogue(.exempleIncomplet, "\(id) : \(forme.rawValue) : \(champ)")
            }
        }
        guard let publieLe = PublicationCatalogue.date(o["publie_le"], genere: genere) else { throw ErreurCatalogue(.dateInvalide, id) }
        guard let controles = ControlesPlugin.lire(o["controles"]) else { throw ErreurCatalogue(.controlesInvalides, id) }
        return FicheCatalogue(type: type, id: id, version: version, auteur: auteur, source: source, commit: commit, wasm: wasm, sha256: sha,
                              publieLe: publieLe, nom: nom, description: description, motsCles: motsCles, categorie: categorie,
                              nouveautes: nouveautes, exemple: exemple, controles: controles, manifeste: manifeste)
    }

    // MARK: Règles partagées

    static func champsConnus(_ o: ObjetJSON, _ permis: Set<TexteExact>, ou lieu: String) throws(ErreurCatalogue) {
        if let inconnu = o.keys.filter({ !permis.contains($0) }).min() {
            throw ErreurCatalogue(.champInconnu, "\(lieu) : \(extrait(inconnu.texte))")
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
