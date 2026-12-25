// CiblePlugin.swift
//
// CE QU'UNE REQUÊTE DÉCLARÉE VISE : son adresse telle qu'un serveur la lira, et les appareils que son corps désigne. Même contrat
// que `plugin-sdk/crates/dashboard-plugin/src/cible.rs`, mêmes vecteurs (`manifestes-v2.json`).
//
// Un manifeste approuvé dit « pilote tes lampes ». Cette phrase n'est vraie que si rien d'autre, dans la requête, ne peut
// désigner un second appareil :
//  - une commande sur l'élément touché (`domaines`) a UNE cible : `{element.entite}` est la valeur entière d'`entity_id`, à la
//    racine du corps, une seule fois. Aucune autre clé de cible (`clesDeCible`) à aucune profondeur, aucun texte ni nom de champ
//    qui ait la forme d'une entité (`scene.apply` prend des entités comme noms de champ) ;
//  - son adresse nomme UN service d'une famille déclarée, `/api/services/<famille>/<service>`, et rien autour :
//    `homeassistant/turn_off` agirait sur toutes les familles. `script/<nom>` lancerait CE script, quel que soit l'élément : un
//    script ne connaît que `servicesDeScript`. `reload` relit toute la famille : refusé partout ;
//  - une LECTURE ne passe jamais par `/api/services/` : elle part sans toucher, un service agit. En `POST`, elle n'a sous `/api/`
//    que `/api/template` (`lectureQuiAgirait`) ;
//  - aucune adresse déclarée ne contient `..` : le chemin approuvé doit être le chemin joint.
//
// Le doute refuse. Un chemin est lu comme le plus permissif des serveurs le lirait (`%2F` décodé, encore et encore, `\` pris pour
// `/`, casse ignorée), et une entité comme Home Assistant la lit : blancs retirés, minuscules, listes à virgules.
//
// Tout se compare en OCTETS ou en scalaires : la comparaison de `String` tient deux écritures Unicode différentes pour égales.

import Foundation

enum CiblePlugin {
    /// La clé du corps qui porte l'élément touché.
    static let cleEntite = "entity_id"
    /// Les clés par lesquelles un service de Home Assistant reçoit une cible.
    static let clesDeCible = [cleEntite, "area_id", "device_id", "label_id", "floor_id", "target"]
    static let cheminDesServices = "/api/services/"
    /// La seule adresse sous `/api/` qu'une lecture `POST` peut interroger : un modèle se calcule, il n'agit pas.
    private static let cheminDuModele = "/api/template"
    /// Les seuls services d'un script qui agissent sur l'entité donnée : `script/<nom>` lancerait CE script, quoi qu'on touche.
    static let servicesDeScript = ["turn_on", "turn_off", "toggle"]
    /// Le service qui relit la configuration de toute une famille.
    static let serviceDeFamille = "reload"
    /// Les en-têtes par lesquels un relais remplace l'adresse demandée : ce qui part ne serait plus ce que l'adresse dit.
    static let entetesDeReecriture = ["x-original-url", "x-rewrite-url"]

    // MARK: L'adresse

    /// Les morceaux du chemin de l'adresse, comme le plus permissif des serveurs les lirait : chaque `%XX` décodé jusqu'à ce qu'il
    /// n'en reste aucun, `\` devenu `/`, lettres ASCII en minuscules. Pour JUGER seulement : ce n'est jamais ce qui part.
    static func lueParUnServeur(_ adresse: String) -> [UInt8] {
        var octets = Array(adresse.utf8)
        while true {
            let suivants = decoderUneFois(octets)
            if suivants.count == octets.count { break }
            octets = suivants
        }
        return octets.map { o in
            switch o {
            case UInt8(ascii: "\\"): UInt8(ascii: "/")
            case 0x41...0x5A: o + 0x20
            default: o
            }
        }
    }

    private static func decoderUneFois(_ octets: [UInt8]) -> [UInt8] {
        func chiffre(_ i: Int) -> UInt8? {
            guard i < octets.count else { return nil }
            switch octets[i] {
            case 0x30...0x39: return octets[i] - 0x30
            case 0x41...0x46: return octets[i] - 0x41 + 10
            case 0x61...0x66: return octets[i] - 0x61 + 10
            default: return nil
            }
        }
        var sortie: [UInt8] = []
        sortie.reserveCapacity(octets.count)
        var i = 0
        while i < octets.count {
            if octets[i] == UInt8(ascii: "%"), let haut = chiffre(i + 1), let bas = chiffre(i + 2) {
                sortie.append(haut * 16 + bas)
                i += 3
            } else {
                sortie.append(octets[i])
                i += 1
            }
        }
        return sortie
    }

    private static func contient(_ texte: [UInt8], _ motif: String) -> Bool {
        let m = Array(motif.utf8)
        guard texte.count >= m.count else { return false }
        return (0...(texte.count - m.count)).contains { texte[$0..<($0 + m.count)].elementsEqual(m) }
    }

    /// L'adresse contient-elle `..`, écrit ou encodé ? Où que ce soit : une adresse déclarée n'en a pas besoin, et chercher où il
    /// serait sans danger, c'est parier sur la façon dont chaque serveur découpe un chemin.
    static func contientUneRemontee(_ adresse: String) -> Bool { contient(lueParUnServeur(adresse), "..") }

    /// Ce qui suit le site d'une adresse COMPLÈTE, coupé au premier `?` ou `#` BRUT, avant tout décodage : un `..` de la requête
    /// n'efface rien du chemin. Un serveur nommé « api » n'est pas un chemin `/api/`.
    static func apresLeSite(_ adresse: String) -> (chemin: String, requete: String) {
        let o = Array(adresse.utf8), protocole = Array("://".utf8)
        let d = o.count < 3 ? 0 : (0...(o.count - 3)).first { o[$0..<($0 + 3)].elementsEqual(protocole) }.map { $0 + 3 } ?? 0
        let finDuSite = o[d...].firstIndex { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "?") || $0 == UInt8(ascii: "#") } ?? o.count
        let coupe = o[finDuSite...].firstIndex { $0 == UInt8(ascii: "?") || $0 == UInt8(ascii: "#") } ?? o.count
        return (String(decoding: o[finDuSite..<coupe], as: UTF8.self), String(decoding: o[coupe...], as: UTF8.self))
    }

    /// Les morceaux d'une adresse, de toutes les façons dont un serveur pourrait les découper : le chemin, puis la requête (un
    /// relais peut y recevoir une adresse) ; chacun « .. » écrits PUIS résolus, sans barres doublées, sans « . », sans ce qui suit
    /// un `;`.
    static func decoupages(_ adresse: String) -> [[String]] {
        let (chemin, requete) = apresLeSite(adresse)
        return [(chemin, "/"), (requete, "/?#&=")].flatMap { partie, separateurs -> [[String]] in
            let s = Array(separateurs.utf8)
            let ecrits = lueParUnServeur(partie).split(whereSeparator: { s.contains($0) })
                .map { String(decoding: $0.prefix { $0 != UInt8(ascii: ";") }, as: UTF8.self) }
                .filter { !$0.isEmpty && $0 != "." }
            var resolus: [String] = []
            for m in ecrits {
                if m == ".." { _ = resolus.popLast() } else { resolus.append(m) }
            }
            return [ecrits, resolus]
        }
    }

    private static func contientApresLeSite(_ adresse: String, _ motif: String) -> Bool {
        let (chemin, requete) = apresLeSite(adresse)
        return contient(lueParUnServeur(chemin + requete), motif)
    }

    /// L'adresse appelle-t-elle un service de Home Assistant (`/api/services/…`), quelle que soit son écriture ? La liste des
    /// services (`/api/services`, sans rien derrière) n'en appelle aucun.
    static func appelleUnService(_ adresse: String) -> Bool {
        contientApresLeSite(adresse, cheminDesServices)
            || decoupages(adresse).contains { m in m.indices.contains { $0 + 2 < m.count && m[$0] == "api" && m[$0 + 1] == "services" } }
    }

    /// L'adresse mène-t-elle SOUS `/api/`, quelle que soit son écriture ?
    static func sousApi(_ adresse: String) -> Bool {
        contientApresLeSite(adresse, "/api/") || decoupages(adresse).contains { $0.dropLast().contains("api") }
    }

    /// Cette LECTURE pourrait-elle agir ? Elle appelle un service ; ou c'est un `POST` sous `/api/` (un webhook, un évènement,
    /// l'assistant, une intention) qui n'est pas `/api/template`. `nil` : elle peut partir sans toucher.
    static func lectureQuiAgirait(_ adresse: String, post: Bool) -> String? {
        if appelleUnService(adresse) { return "une lecture n'appelle pas un service (/api/services/…)" }
        let (chemin, requete) = apresLeSite(adresse)
        let jugee = chemin.utf8.elementsEqual(cheminDuModele.utf8) ? "http://x" + requete : adresse
        return post && sousApi(jugee) ? "sous /api/, une lecture POST n'interroge que /api/template" : nil
    }

    /// L'adresse d'une commande sur l'élément touché nomme-t-elle UN service d'une des familles déclarées, sans rien autour ? Jugée
    /// sur ce que le manifeste écrit, octet pour octet : ni encodage, ni requête, ni réglage dans le chemin.
    static func viseUneFamille(_ url: String, _ domaines: [DomaineCommande]) -> Bool {
        let u = Array(url.unicodeScalars)
        // Le site : `{reglage.serveur.origine}`, ou un protocole puis un site (`ReglagePlugin.site`, la même lecture qu'au remplissage).
        guard let site = ReglagePlugin.site(dans: u) else { return false }
        let chemin = Array(String(String.UnicodeScalarView(u[site.upperBound...])).utf8), debut = Array(cheminDesServices.utf8)
        guard chemin.starts(with: debut) else { return false }
        let suite = chemin.dropFirst(debut.count)
        guard let barre = suite.firstIndex(of: UInt8(ascii: "/")) else { return false }
        let famille = suite[..<barre], service = suite[(barre + 1)...]
        return domaines.contains { $0.rawValue.utf8.elementsEqual(famille) } && estUnMot(service)
            && !service.elementsEqual(serviceDeFamille.utf8)
            && (!famille.elementsEqual(DomaineCommande.script.rawValue.utf8) || servicesDeScript.contains { service.elementsEqual($0.utf8) })
    }

    // MARK: Les entités

    /// Des minuscules, des chiffres et des tirets bas, un au moins.
    static func estUnMot(_ octets: some Collection<UInt8>) -> Bool {
        !octets.isEmpty && octets.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == UInt8(ascii: "_") }
    }

    /// Les entités qu'un texte désigne (`lock.entree`, ou une liste à virgules), lues comme Home Assistant les lit : blancs
    /// retirés, en minuscules (le signe Kelvin, U+212A, y devient « k »). De N'IMPORTE QUELLE famille : `group.tout` en vaut
    /// plusieurs.
    static func entites(dans texte: String) -> [String] {
        texte.unicodeScalars.split(separator: ",", omittingEmptySubsequences: false).compactMap { morceau in
            func blanc(_ u: Unicode.Scalar) -> Bool { u.properties.isWhitespace || u.properties.generalCategory == .control }
            var v = Array(morceau.drop(while: blanc))
            while let dernier = v.last, blanc(dernier) { v.removeLast() }
            let lue = Array(String(String.UnicodeScalarView(v.map(minuscule))).utf8)
            // Une lettre au moins dans la famille : « 1.5 » est un nombre.
            guard let point = lue.firstIndex(of: UInt8(ascii: ".")), estUnMot(lue[..<point]), estUnMot(lue[(point + 1)...]),
                  lue[..<point].contains(where: { (0x61...0x7A).contains($0) }) else { return nil }
            return String(decoding: lue, as: UTF8.self)
        }
    }

    static func minuscule(_ u: Unicode.Scalar) -> Unicode.Scalar {
        switch u.value {
        case 0x41...0x5A: Unicode.Scalar(UInt8(u.value + 0x20))
        case 0x212A: "k"
        default: u
        }
    }

    // MARK: Une seule cible

    /// Pourquoi le corps désigne autre chose que l'élément touché ; la commande place la phrase dans son refus.
    struct Refus: Error, Equatable { let phrase: String }

    /// Le corps d'une commande sur l'élément touché : une seule cible, l'élément.
    static func verifierUneSeuleCible(_ corps: CorpsCommande?) -> Refus? {
        guard case .objet(let racine)? = corps, case .texte(let s)? = racine[cleEntite],
              s.utf8.elementsEqual(DomaineCommande.gabarit.utf8) else {
            return Refus(phrase: "le corps doit porter « \"\(cleEntite)\": \"\(DomaineCommande.gabarit)\" » à sa racine")
        }
        return dansLesChamps(racine.filter { $0.key != TexteExact(cleEntite) })
    }

    private static func dansLesChamps(_ champs: [TexteExact: CorpsCommande]) -> Refus? {
        for (cle, valeur) in champs.sorted(by: { $0.key < $1.key }).map({ ($0.key.texte, $0.value) }) {
            let bas = AdressePlugin.minusculesASCII(cle)
            if clesDeCible.contains(where: { $0.utf8.elementsEqual(bas.utf8) }) || !entites(dans: cle).isEmpty {
                return autreAppareil(cle)
            }
            if let r = autreCible(valeur) { return r }
        }
        return nil
    }

    private static func autreCible(_ v: CorpsCommande) -> Refus? {
        switch v {
        case .nul, .booleen, .entier: return nil
        case .liste(let l):
            for e in l { if let r = autreCible(e) { return r } }
            return nil
        case .objet(let o): return dansLesChamps(o)
        case .texte(let s):
            guard case .success(let morceaux) = SecretPlugin.decouper(s) else { return autreAppareil(s) }
            if morceaux.contains(.element) { return Refus(phrase: "« \(DomaineCommande.gabarit) » se cite une seule fois") }
            // Un gabarit tient la place d'une valeur : « lock.{reglage.porte} » désigne une serrure, quoi qu'on y règle.
            let modele = morceaux.map { if case .texte(let t) = $0 { t } else { "x" } }.joined()
            return entites(dans: modele).isEmpty ? nil : autreAppareil(s)
        }
    }

    private static func autreAppareil(_ quoi: String) -> Refus {
        Refus(phrase: "« \(ReglagePlugin.extrait(quoi, 60)) » désignerait un autre appareil que celui qu'on touche")
    }

    /// Le corps REMPLI d'une commande sur l'élément touché ne désigne-t-il que lui ? Le manifeste est jugé sans les valeurs des
    /// réglages : « {reglage.piece} » y passe, et la personne (ou un défaut du manifeste) peut y écrire « lock.entree ».
    static func neViseQue(_ entite: String, _ corps: Any) -> Bool {
        func propre(_ v: Any) -> Bool {
            switch v {
            case let s as String: entites(dans: s).isEmpty
            case let l as [Any]: l.allSatisfy(propre)
            case let o as ObjetJSON: o.allSatisfy { entites(dans: $0.key.texte).isEmpty && propre($0.value) }
            default: true
            }
        }
        guard var racine = corps as? ObjetJSON, let cible = racine.removeValue(forKey: TexteExact(cleEntite)) as? String else { return false }
        return cible.utf8.elementsEqual(entite.utf8) && propre(racine)
    }
}
