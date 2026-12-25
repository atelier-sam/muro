// ExemplairePlugin.swift
//
// UN EXEMPLAIRE d'un plugin (V1 §1.1) : le même programme approuvé une seule fois, lu avec des réglages à lui (deux
// serveurs Home Assistant, deux comptes…). Le plugin est approuvé UNE fois (ses octets ne changent pas d'un exemplaire
// à l'autre) ; chaque exemplaire a son identifiant, son nom, ses valeurs, sa place sur le mur et sa lecture.
//
// Ce que ce fichier tient, pur et testé :
//  - la VALEUR d'un réglage d'un exemplaire : la saisie, sinon le défaut du manifeste, sinon rien ;
//  - l'ÉTAT : prêt, ou « à régler » avec ce qui manque (jamais lancé tant qu'il manque quelque chose) ;
//  - la VALIDATION de la saisie du formulaire, champ par champ, type par type, avec une phrase par refus ;
//  - l'identifiant d'un exemplaire neuf (tiré de son nom, jamais deux fois le même pour un plugin).
//
// Jamais un secret ici : ces valeurs sont écrites en clair dans `exemplaires.json`, qui se lit, se copie et se
// sauvegarde. Un jeton va au trousseau (V1 §1.2), il n'est ni un réglage ni une valeur d'exemplaire.

import Foundation

public struct ExemplairePlugin: Equatable, Sendable, Codable, Identifiable {
    /// L'exemplaire qui existe sans que personne l'ait créé : celui d'un plugin qui n'a pas de réglages, et celui que
    /// ses valeurs par défaut suffisent à lancer.
    public static let principal = "principal"
    /// Exemplaires d'un même plugin : borne dure (chaque exemplaire est une lecture de plus).
    public static let maxParPlugin = 8
    public static let borneNom = 40

    /// Le plugin (nom de son dossier).
    public let plugin: String
    /// L'identifiant de l'exemplaire : même alphabet qu'un identifiant de plugin (`ManifestePlugin.idValide`).
    public let id: String
    /// Le nom que la personne lit (« Salon », « Atelier »). Vide : on lit l'identifiant.
    public var nom: String
    /// Ce que la personne a saisi, par clé de réglage. Seules les valeurs que le manifeste déclare sont gardées.
    public var valeurs: [String: ValeurReglage]
    /// La version du plugin installée quand ces réglages ont été écrits (`version_posee`, V1.9, `NoteVersionPosee`). Nil :
    /// un fichier d'avant la V1.9, ou un exemplaire jamais écrit. Une note PLUS RÉCENTE que le plugin installé ferme
    /// l'exemplaire (`Etat.plusRecent`) : ses réglages ne sont ni lus ni réécrits.
    ///
    /// ⚠ Hors de `==` : la note dit QUAND l'exemplaire a été écrit, pas CE qu'il est. Deux exemplaires aux mêmes réglages sont
    /// le même exemplaire ; les essais de la note la lisent en toutes lettres.
    public var versionPosee: String?

    public init(plugin: String, id: String = ExemplairePlugin.principal, nom: String = "",
                valeurs: [String: ValeurReglage] = [:], versionPosee: String? = nil) {
        self.plugin = plugin; self.id = id; self.nom = nom; self.valeurs = valeurs; self.versionPosee = versionPosee
    }

    private enum CodingKeys: String, CodingKey {
        case plugin, id, nom, valeurs
        case versionPosee = "version_posee"
    }

    public static func == (a: ExemplairePlugin, b: ExemplairePlugin) -> Bool {
        a.plugin == b.plugin && a.id == b.id && a.nom == b.nom && a.valeurs == b.valeurs
    }

    /// L'exemplaire « principal » d'un plugin, sans valeur saisie.
    public static func virtuel(plugin: String) -> ExemplairePlugin { ExemplairePlugin(plugin: plugin) }

    /// La clé stable d'un exemplaire : `<plugin>#<exemplaire>` (ni `#` ni majuscule dans un identifiant).
    public var cle: String { "\(plugin)#\(id)" }

    /// Le nom à lire : le nom donné, sinon l'identifiant.
    public var nomAffiche: String { nom.isEmpty ? id : nom }

    public static func idValide(_ id: String) -> Bool { ManifestePlugin.idValide(id) }

    // MARK: Valeur et état

    /// La valeur EFFECTIVE d'un réglage : la saisie, sinon le défaut du manifeste.
    public func valeur(de reglage: ReglagePlugin) -> ValeurReglage? {
        valeurs[reglage.cle] ?? reglage.defaut
    }

    /// Les réglages qui empêchent de lancer : ceux que le manifeste exige, plus ceux que l'adresse de lecture cite
    /// (sans eux, l'adresse ne se forme pas). Dans l'ordre du manifeste.
    public func manques(manifeste: ManifestePlugin) -> [ReglagePlugin] {
        let cites = GabaritPlugin.reglagesCites(manifeste)
        return manifeste.reglages.filter { r in
            (r.requis || cites.contains(r.cle)) && valeur(de: r) == nil
        }
    }

    public enum Etat: Equatable, Sendable {
        case pret
        /// Il manque ces réglages (leurs libellés) : l'exemplaire n'est ni lu ni posable.
        case aRegler([String])
        /// Ces réglages ont été écrits par une version du plugin PLUS RÉCENTE que celle qui est installée (V1.9) : ils ne sont
        /// ni devinés, ni lus, ni réécrits, et l'exemplaire n'est ni lu ni posable. Les deux numéros sont ceux que la phrase dit.
        case plusRecent(posee: String, installee: String)

        public var estPret: Bool { self == .pret }

        /// La phrase qui dit pourquoi un exemplaire est fermé par sa version ; nil pour les autres états.
        public func phraseDeVersion(nomExemplaire: String) -> String? {
            guard case .plusRecent(let posee, let installee) = self else { return nil }
            return "« \(nomExemplaire) » a été réglé avec la version \(TextePlugin.assainir(posee, max: 64)) du plugin ; la "
                + "version installée est la \(TextePlugin.assainir(installee, max: 64)). Ses réglages ne sont ni lus ni modifiés : "
                + "réinstalle la version \(TextePlugin.assainir(posee, max: 64)) (ou plus récente) pour le reprendre, ou retire-le."
        }
    }

    /// Les jetons que la lecture envoie (cités par les en-têtes) et que le trousseau n'a pas : sans eux la requête ne
    /// peut pas partir. `poses` : les noms des jetons que le trousseau détient pour CET exemplaire.
    public func secretsManquants(manifeste: ManifestePlugin, poses: Set<String>) -> [SecretPlugin] {
        manifeste.secretsDeLecture.filter { !poses.contains($0.nom) }
    }

    /// `jetonsPoses` : les noms des jetons posés au trousseau pour cet exemplaire (`JetonsPlugin.nomsPoses`). SANS
    /// valeur par défaut : un appelant qui oublie de le dire déclarerait « prêt » un exemplaire dont la requête ne peut
    /// pas partir. Un plugin sans jeton passe `[]`.
    public func etat(manifeste: ManifestePlugin, jetonsPoses: Set<String>) -> Etat {
        // La version d'abord : des réglages qu'une version plus récente a écrits ne se jugent pas avec le manifeste d'une plus
        // ancienne (ses réglages ne sont peut-être pas les mêmes) ; « il manque X » serait une phrase devinée.
        if case .plusRecente(let posee, let installee) = NoteVersionPosee.verdict(note: versionPosee, installee: manifeste.version) {
            return .plusRecent(posee: posee, installee: installee)
        }
        let manquants = manques(manifeste: manifeste).map(\.libelle)
            + secretsManquants(manifeste: manifeste, poses: jetonsPoses).map(\.libelle)
        return manquants.isEmpty ? .pret : .aRegler(manquants)
    }

    // MARK: Identifiant d'un exemplaire neuf

    /// L'identifiant tiré d'un nom : minuscules sans accents, tout le reste en tirets, 30 caractères au plus ; un
    /// nom vide ou sans lettre donne « exemplaire ». Un identifiant déjà pris reçoit « -2 », « -3 »…
    public static func identifiant(pourNom nom: String, existants: Set<String>) -> String {
        let plie = nom.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        var base = ""
        var tiretEnAttente = false
        for s in plie.unicodeScalars {
            let alnum = (s.value >= 0x61 && s.value <= 0x7A) || (s.value >= 0x30 && s.value <= 0x39)
            if alnum {
                if tiretEnAttente, !base.isEmpty { base.append("-") }
                tiretEnAttente = false
                base.unicodeScalars.append(s)
            } else {
                tiretEnAttente = true
            }
            if base.unicodeScalars.count >= 30 { break }
        }
        if base.isEmpty { base = "exemplaire" }
        if !existants.contains(base) { return base }
        var n = 2
        while existants.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }
}

// MARK: - La saisie du formulaire

/// Pourquoi une saisie est refusée : la clé du champ (nil : le nom) et la phrase, dite sous le champ.
public struct RefusSaisie: Error, Equatable, Sendable {
    public let cle: String?
    public let phrase: String
    public init(cle: String?, phrase: String) { self.cle = cle; self.phrase = phrase }
}

/// Le verdict du formulaire : l'exemplaire, ou TOUS les refus d'un coup (pas seulement le premier).
public enum VerdictSaisie: Equatable, Sendable {
    case accepte(ExemplairePlugin)
    case refuse([RefusSaisie])

    public var exemplaire: ExemplairePlugin? {
        if case .accepte(let e) = self { return e }
        return nil
    }
    public var refus: [RefusSaisie] {
        if case .refuse(let r) = self { return r }
        return []
    }
}

extension ReglagePlugin {

    /// Juge ce que la personne a tapé pour CE réglage. `nil` pour une saisie vide (le défaut, ou rien, s'applique) ;
    /// un refus dit pourquoi. Le texte est celui du champ : un interrupteur envoie « true » ou « false ».
    public func valider(saisie brute: String) -> Result<ValeurReglage?, RefusSaisie> {
        func refus(_ phrase: String) -> Result<ValeurReglage?, RefusSaisie> { .failure(RefusSaisie(cle: cle, phrase: phrase)) }
        let saisie = brute.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .booleen:
            switch saisie {
            case "true": return .success(.booleen(true))
            case "false": return .success(.booleen(false))
            case "": return .success(nil)
            default: return refus(L("« \(libelle) » : oui ou non."))
            }
        case .texte:
            if saisie.isEmpty { return .success(nil) }
            let propre = TextePlugin.assainir(saisie, max: ReglagePlugin.borneTexte)
            return propre.isEmpty ? .success(nil) : .success(.texte(propre))
        case .nombre:
            if saisie.isEmpty { return .success(nil) }
            // « 1,5 » à la française : la virgule est lue comme un point.
            let n = Double(saisie.replacingOccurrences(of: ",", with: "."))
            guard let n, n.isFinite, abs(n) < 1e15 else { return refus(L("« \(libelle) » doit être un nombre.")) }
            return .success(.nombre(n))
        case .choix:
            if saisie.isEmpty { return .success(nil) }
            guard choix.contains(where: { TexteExact($0) == TexteExact(saisie) }) else { return refus(L("« \(libelle) » : choisis l'une des valeurs proposées.")) }
            return .success(.texte(saisie))
        case .adresse:
            if saisie.isEmpty { return .success(nil) }
            // Gardée avec son protocole SI la personne l'a écrit : sans lui, le défaut se décide au moment de la requête.
            switch AdresseReglee.lire(saisie) {
            case .success(let a): return .success(.texte(a.ecriture))
            case .failure(let echec): return refus("« \(libelle) » : \(echec.phrase)")
            }
        }
    }
}

extension ExemplairePlugin {

    /// Fabrique un exemplaire depuis ce que le formulaire a saisi (`saisies` : clé de réglage → texte du champ).
    /// Tous les refus sont rendus d'un coup, pas seulement le premier. `existants` : les identifiants déjà pris
    /// pour ce plugin (un exemplaire modifié garde le sien : `id`).
    ///
    /// Les jetons : `saisies["secret.<nom>"]` est ce qu'a collé la personne (`SecretPlugin.cleDeSaisie`). Une saisie
    /// vide laisse le jeton posé tel quel (`jetonsPoses`) ; il n'est refusé « obligatoire » que si la lecture en a
    /// besoin et que le trousseau ne l'a pas, ou si l'adresse a changé depuis qu'il a été donné (`sites`). Sans `sites`, le formulaire se
    /// tait et l'envoi refuse quand même (`JetonsPlugin.cle`). Les VALEURS ne passent pas par le verdict : voir `jetonsSaisis`.
    public static func depuisSaisie(manifeste: ManifestePlugin, nom: String, saisies: [String: String],
                                    id: String? = nil, existants: Set<String>,
                                    jetonsPoses: Set<String>, sites: SitesDesJetons = .aucun) -> VerdictSaisie {
        var refus: [RefusSaisie] = []
        let nomPropre = TextePlugin.assainir(nom, max: borneNom)
        if nomPropre.isEmpty { refus.append(RefusSaisie(cle: nil, phrase: L("Donne un nom à cet exemplaire."))) }

        var valeurs: [String: ValeurReglage] = [:]
        for r in manifeste.reglages {
            switch r.valider(saisie: saisies[r.cle] ?? "") {
            case .failure(let e): refus.append(e)
            case .success(let v?): valeurs[r.cle] = v
            case .success(nil): break
            }
        }
        let identifiant = id ?? identifiant(pourNom: nomPropre, existants: existants)
        // Ce que la personne vient de saisir est écrit PAR la version installée : c'est elle que la note dit (V1.9).
        let candidat = ExemplairePlugin(plugin: manifeste.id, id: identifiant, nom: nomPropre, valeurs: valeurs,
                                        versionPosee: manifeste.version)
        // Ce que le manifeste exige (ou que l'adresse de lecture cite) et que ni la saisie ni un défaut ne donne.
        for manque in candidat.manques(manifeste: manifeste) where !refus.contains(where: { $0.cle == manque.cle }) {
            refus.append(RefusSaisie(cle: manque.cle, phrase: L("« \(manque.libelle) » est obligatoire.")))
        }
        // Les jetons : la forme de ce qui est collé, puis ceux dont la lecture a besoin et que personne n'a posés.
        // Un jeton OAuth (V2 §2.4f) ne se colle pas et n'empêche pas d'enregistrer : la connexion se fait APRÈS, depuis le
        // formulaire ; d'ici là l'exemplaire est « à régler ».
        let saisis = Set(jetonsSaisis(manifeste: manifeste, saisies: saisies).keys)
        for s in manifeste.secrets where s.oauth2 == nil {
            if case .failure(let e) = s.valider(saisie: saisies[SecretPlugin.cleDeSaisie(s.nom)] ?? "") { refus.append(e) }
        }
        for s in candidat.secretsManquants(manifeste: manifeste, poses: jetonsPoses.union(saisis))
        where s.oauth2 == nil && !refus.contains(where: { $0.cle == SecretPlugin.cleDeSaisie(s.nom) }) {
            refus.append(RefusSaisie(cle: SecretPlugin.cleDeSaisie(s.nom), phrase: L("« \(s.libelle) » est obligatoire.")))
        }
        // Toute clé posée dont le site a changé, même celle d'une commande : elle ne servirait plus à rien. La personne la redonne, ou
        // l'efface.
        let changees = sites.aRedonner(exemplaire: candidat, manifeste: manifeste).intersection(jetonsPoses).subtracting(saisis)
        for s in manifeste.secrets where changees.contains(s.nom) && !refus.contains(where: { $0.cle == SecretPlugin.cleDeSaisie(s.nom) }) {
            refus.append(RefusSaisie(cle: SecretPlugin.cleDeSaisie(s.nom), phrase: SitesDesJetons.phraseRefus))
        }
        return refus.isEmpty ? .accepte(candidat) : .refuse(refus)
    }

    /// Les jetons que la personne a collés et que la saisie accepte, par nom de jeton. Les saisies vides et celles que
    /// `SecretPlugin.valider` refuse en sont absentes. Seul endroit qui rassemble des valeurs : l'appelant les passe
    /// au trousseau (`JetonsPlugin.poser`) puis les oublie.
    public static func jetonsSaisis(manifeste: ManifestePlugin, saisies: [String: String]) -> [String: String] {
        var valeurs: [String: String] = [:]
        // Jamais un jeton OAuth : collé, il serait posé sous son nom et ne servirait à rien (`JetonsPlugin` ne le lit pas).
        for s in manifeste.secrets where s.oauth2 == nil {
            if case .success(let v?) = s.valider(saisie: saisies[SecretPlugin.cleDeSaisie(s.nom)] ?? "") { valeurs[s.nom] = v }
        }
        return valeurs
    }
}

// MARK: - Un réglage de type adresse

/// Le protocole d'un réglage de type adresse.
public enum ProtocoleAdresse: String, Equatable, Hashable, Sendable {
    /// En clair : un serveur de la maison.
    case http
    case https
}

/// Un réglage de type ADRESSE, tel que la personne l'écrit : un site, un port éventuel, et le protocole s'il est écrit
/// (`https://ha.exemple.fr`, `nas.local:8123`). Même règle que `AdresseReglee` du SDK Rust (`vecteurs/adresses-reglage.json`).
///
/// Les SITES d'un manifeste (`hotes`, `abonnement.hote`) passent par `AdresseReglage`, qui refuse un protocole.
public struct AdresseReglee: Equatable, Sendable {
    /// Le protocole ÉCRIT ; `nil` si la personne n'en a pas mis.
    public let ecrit: ProtocoleAdresse?
    public let site: AdresseReglage

    /// Ce qui est gardé dans l'exemplaire : le site, précédé du protocole s'il a été écrit.
    public var ecriture: String { ecrit.map { "\($0.rawValue)://\(site.ecriture)" } ?? site.ecriture }

    /// Le protocole écrit ; sans lui, `http` pour une adresse de la maison, `https` sinon.
    public var protocole: ProtocoleAdresse { ecrit ?? (Self.deLaMaison(site.hote) ? .http : .https) }

    /// Protocole et site : ce que rend `{reglage.cle.origine}`.
    public var origine: String { "\(protocole.rawValue)://\(site.ecriture)" }

    /// Seuls `http://` et `https://` sont acceptés devant le site, et rien après lui, sauf la barre finale qu'un navigateur
    /// ajoute à une adresse copiée. Aucun blanc n'est rogné ici : `ReglagePlugin.valider` l'a fait.
    public static func lire(_ brut: String) -> Result<AdresseReglee, AdresseReglage.Echec> {
        let s = AdressePlugin.minusculesASCII(brut)
        var ecrit: ProtocoleAdresse?
        var reste = s
        for p in [ProtocoleAdresse.https, .http] where s.hasPrefix(p.rawValue + "://") {
            ecrit = p
            reste = String(s.dropFirst(p.rawValue.count + 3))
            break
        }
        // La barre finale n'est tolérée que derrière un protocole : « nas.local/ » reste refusé, comme avant.
        if ecrit != nil, reste.hasSuffix("/") { reste = String(reste.dropLast()) }
        // `AdresseReglage.normaliser` rogne les blancs : ici un blanc, même après le protocole, refuse.
        guard reste == reste.trimmingCharacters(in: .whitespacesAndNewlines) else { return .failure(.siteInvalide) }
        return AdresseReglage.normaliser(reste).map { AdresseReglee(ecrit: ecrit, site: $0) }
    }

    /// Un site qui ne sort pas de la maison : `localhost`, un nom en `.local` (mDNS), ou une adresse IPv4 privée (RFC 1918), de
    /// boucle locale ou de lien local.
    ///
    /// Quatre nombres DÉCIMAUX exactement : `10.exemple.fr` est un nom public, `010.0.0.1` se lit autrement selon les systèmes
    /// (octal) et `10.1` aussi. Dans le doute le site est public, donc en `https` : l'erreur se voit (rien ne répond), l'inverse
    /// enverrait un jeton en clair.
    static func deLaMaison(_ hote: String) -> Bool {
        if hote == "localhost" || (hote.hasSuffix(".local") && hote.utf8.count > ".local".utf8.count) { return true }
        let morceaux = hote.split(separator: ".", omittingEmptySubsequences: false)
        guard morceaux.count == 4 else { return false }
        var o: [UInt8] = []
        for m in morceaux {
            guard !m.isEmpty, m.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), m == "0" || m.first != "0", let n = UInt8(m) else { return false }
            o.append(n)
        }
        switch (o[0], o[1]) {
        case (10, _), (127, _), (192, 168), (172, 16...31), (169, 254): return true
        default: return false
        }
    }
}

/// Un site et un port éventuel, choisis par la personne pour UN exemplaire (`nas.local:8123`). Jamais un schéma, un
/// chemin, un identifiant ni des crochets : un site est un nom ou un numéro, rien d'autre.
public struct AdresseReglage: Equatable, Sendable {
    public let hote: String
    public let port: Int?

    /// L'écriture qui est gardée et substituée dans le gabarit : `site` ou `site:port`.
    public var ecriture: String { port.map { "\(hote):\($0)" } ?? hote }

    public enum Echec: Error, Equatable, Sendable {
        case vide, avecSchema, avecChemin, avecIdentifiant, portInvalide, siteInvalide
        public var phrase: String {
            switch self {
            case .vide: L("écris le site (nas.local) et, s'il y en a un, son port (nas.local:8123).")
            case .avecSchema: L("devant le site, seuls « https:// » et « http:// » sont permis (https://ha.exemple.fr).")
            case .avecChemin: L("écris seulement le site et le port : le chemin est celui du plugin.")
            case .avecIdentifiant: L("pas d'identifiant ni de mot de passe dans une adresse.")
            case .portInvalide: L("le port est un nombre de 1 à 65535.")
            case .siteInvalide: L("ce site n'est pas valable (minuscules, chiffres, tirets et points ; ni IPv6 ni accent).")
            }
        }
    }

    /// Normalise (minuscules ASCII) et juge `site` ou `site:port`. Mêmes règles de site que l'analyseur d'adresses.
    public static func normaliser(_ brut: String) -> Result<AdresseReglage, Echec> {
        let s = AdressePlugin.minusculesASCII(brut.trimmingCharacters(in: .whitespacesAndNewlines))
        if s.isEmpty { return .failure(.vide) }
        if s.contains("://") { return .failure(.avecSchema) }
        if s.contains("@") { return .failure(.avecIdentifiant) }
        if s.contains("/") || s.contains("?") || s.contains("#") || s.contains("\\") { return .failure(.avecChemin) }
        let morceaux = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard morceaux.count <= 2 else { return .failure(.siteInvalide) }
        var port: Int?
        if morceaux.count == 2 {
            let chiffres = morceaux[1]
            guard (1...5).contains(chiffres.count), chiffres.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
                  let p = Int(chiffres), (1...65_535).contains(p) else { return .failure(.portInvalide) }
            port = p
        }
        guard AdressePlugin.hoteValide(morceaux[0]) else { return .failure(.siteInvalide) }
        return .success(AdresseReglage(hote: morceaux[0], port: port))
    }
}
