// CibleSensible.swift
//
// Une commande qui peut ouvrir la maison demande une confirmation que L'HÔTE impose. Le plugin n'y peut rien : son `confirmer` n'est
// qu'une politesse, écrite dans sa réponse.
//
// LE SENS DE LA RÈGLE. Chercher le danger (`lock`, `cover`) et laisser passer le reste a échoué deux fois : il y a toujours une façon
// de plus de le cacher. Sous `/api/`, c'est donc l'inverse : l'app demande, SAUF si elle prouve que la commande est sans danger.
// La preuve se fait sur la requête FINALE, réglages remplis, telle qu'elle part. D'abord le service (`Service`) :
//  - le chemin est exactement `/api/services/<famille>/<service>`, écrit en entier dans le manifeste : ni `%`, ni `..`, ni `//`, ni
//    requête (sauf `?return_response`) ;
//  - aucun en-tête dont l'effet est inconnu ;
//  - le service ne déborde pas de sa famille (`servicesQuiDebordent`).
// Puis ce qu'il touche, de l'une de ces deux façons :
//  - une famille dont AUCUN appareil n'ouvre rien (`famillesSansPorte`) : une pièce, une liste, « tout » conviennent ;
//  - une famille de `famillesSures`, et une seule cible (`Exacte`, `estSure`) : une entité de cette famille, touchée ou écrite en clair.
//
// Partout, une serrure, une alarme ou un ouvrant CITÉ (adresse, corps, en-tête), sous n'importe quelle écriture, demande. Rien de
// fiable ne dit si un `cover` est un store ou la porte du garage (`device_class` vient de la réponse) : ils sont tous confirmés.
//
// CE QUE LA QUESTION DIT vient d'ici, jamais du plugin : le verbe, l'appareil, l'adresse, le corps et les en-têtes qui partent.
//
// Ce que cette règle NE COUVRE PAS (dit dans `docs/plugins.md`) : une prise ou une ambiance qui commande une serrure (Home Assistant
// seul le sait), et un serveur hors de `/api/` qui relaierait la commande.

import Foundation

public struct CibleSensible: Equatable, Sendable {
    public enum Genre: Equatable, Sendable {
        /// Une serrure : confirmée à chaque fois, sans exception.
        case serrure
        /// Une alarme : confirmée à chaque fois, sans exception.
        case alarme
        /// Un volet, un store, une porte de garage ou un portail.
        case ouvrant
        /// Tout ce que l'app ne sait pas dire sans danger sous `/api/` : un script, un webhook, l'assistant, une prise réglée…
        case autre
    }

    /// Le geste, tiré du service qui part. Une table fermée : deviner sur un nom, c'est laisser le nom mentir.
    public enum Verbe: Equatable, Sendable, CaseIterable {
        case verrouiller, deverrouiller, ouvrir, fermer, arreter, positionner, armer, desarmer, declencher, appuyer
    }

    public let genre: Genre
    /// Les entités réelles que la requête cite : celles du genre d'abord, puis les autres cibles (sans doublon). Vide : la requête
    /// n'en nomme aucune.
    public let entites: [String]
    /// La requête touche aussi des appareils qu'elle ne nomme pas : une pièce, un étage, un groupe, « tout ».
    public let indirecte: Bool
    /// `nil` : l'app ne sait pas dire en un mot ce que fait cette requête, et la question l'avoue.
    public let verbe: Verbe?
    /// Ce que « ne plus demander » retiendrait. `nil` : jamais proposé.
    public let retenue: GesteRetenu?
    /// L'adresse après le site, telle qu'elle part.
    public let adresse: String
    /// Le corps tel qu'il part ; `nil` s'il n'y en a pas, ou s'il ne dit que l'entité déjà nommée.
    public let corps: String?
    /// Les en-têtes dont l'effet est inconnu, `nom: valeur`, un jeton cité par son nom.
    public let entetes: [String]

    // MARK: Les listes

    /// Les familles dont aucun appareil n'ouvre quoi que ce soit : leur service n'agit que sur elles, quelle que soit la cible.
    static let famillesSansPorte: Set<String> = ["light", "fan", "climate", "humidifier", "media_player"]
    /// Les familles dont une commande sur UNE entité part sans question. `switch` en est : une prise est le geste le plus courant, et
    /// l'accord a nommé l'appareil.
    static let famillesSures = famillesSansPorte.union(famillesQuiPeuventCommanderUnePorte).union(["vacuum"])
    /// Celles dont l'appareil peut en commander un autre, porte comprise : l'écran d'accord le dit.
    static let famillesQuiPeuventCommanderUnePorte: Set<String> = ["switch", "scene", "input_boolean", "input_number", "input_select",
                                                                   "number", "select"]
    /// Les services qui débordent de l'entité donnée. `reload` relit toute la famille. `play_media` dit ou exécute ce qu'on lui donne :
    /// avec le type « custom », une enceinte Alexa obéit à la phrase envoyée (« ouvre le garage »).
    static let servicesQuiDebordent: Set<String> = [CiblePlugin.serviceDeFamille, "play_media"]
    /// Les familles dont « ne plus demander » retient (site, service, entité). Pas `script` : ce qu'il fait change sans que rien ne change ici.
    private static let famillesMemorisables = famillesSures.union(["cover"])
    /// Les services qu'on ne retient qu'à l'octet près : l'entité ne dit pas ce qu'ils font.
    private static let servicesRetenusExacts: Set<String> = ["media_player/play_media", "button/press", "input_button/press"]

    private static let verbes: [String: Verbe] = [
        "lock/lock": .verrouiller, "lock/unlock": .deverrouiller, "lock/open": .ouvrir,
        "cover/open_cover": .ouvrir, "cover/close_cover": .fermer, "cover/stop_cover": .arreter, "cover/set_cover_position": .positionner,
        "valve/open_valve": .ouvrir, "valve/close_valve": .fermer, "valve/stop_valve": .arreter, "valve/set_valve_position": .positionner,
        "alarm_control_panel/alarm_arm_home": .armer, "alarm_control_panel/alarm_arm_away": .armer,
        "alarm_control_panel/alarm_arm_night": .armer, "alarm_control_panel/alarm_arm_vacation": .armer,
        "alarm_control_panel/alarm_arm_custom_bypass": .armer,
        "alarm_control_panel/alarm_disarm": .desarmer, "alarm_control_panel/alarm_trigger": .declencher,
        "button/press": .appuyer, "input_button/press": .appuyer,
    ]

    /// Ce que Home Assistant sert juste après `/api/`. Une adresse qui n'y ressemble pas est celle d'un autre serveur (un pont Hue), dont
    /// on peut retenir une commande à l'octet près. Une route oubliée ici ne laisserait retenir que la requête exacte déjà acceptée.
    private static let routesDeHomeAssistant: Set<String> = [
        "alexa", "assist_pipeline", "auth", "backup", "calendars", "camera_proxy", "camera_proxy_stream", "check_config", "cloud", "components",
        "config", "core", "diagnostics", "error", "error_log", "event", "file_upload", "google_assistant", "hassio", "hassio_ingress", "history",
        "image", "image_proxy", "logbook", "media_player_proxy", "media_source", "mobile_app", "mqtt", "notify", "onboarding", "shopping_list",
        "states", "stream", "stt", "template", "tts", "tts_proxy", "websocket",
    ]
    /// Ces mots-là, où qu'ils soient dans l'adresse, lancent quelque chose que l'app ne voit pas.
    private static let motsJamaisRetenus: Set<String> = ["services", "webhook", "events", "conversation", "intent", "script", "scripts",
                                                         "automation", "automations"]

    /// « Ne plus demander » a-t-il un sens pour cette entité ? Jugé aussi à la lecture du fichier des choix.
    static func seRetient(_ entite: String) -> Bool {
        CiblePlugin.entites(dans: entite).map { Array($0.utf8) } == [Array(entite.utf8)]
            && famillesMemorisables.contains(entite.split(separator: ".").first.map(String.init) ?? "")
    }

    // MARK: Ce que le manifeste a écrit

    /// Aucun réglage ne choisit une partie du chemin.
    static func cheminEcrit(_ c: CommandePlugin) -> Bool {
        let u = Array(c.url.unicodeScalars)
        return ReglagePlugin.site(dans: u).map { !u[$0.upperBound...].contains("{") } ?? false
    }

    /// La cible est l'élément touché, ou un texte sans gabarit.
    static func cibleEcrite(_ c: CommandePlugin) -> Bool {
        guard case .objet(let racine)? = c.corps, case .texte(let s)? = racine[CiblePlugin.cleEntite] else { return false }
        return !s.unicodeScalars.contains("{") || s.utf8.elementsEqual(DomaineCommande.gabarit.utf8)
    }

    /// Les en-têtes de la commande, remplis par les réglages ; un jeton y reste cité par son nom, le trousseau n'est pas lu.
    static func entetes(_ c: CommandePlugin, reglage: (String) -> String?) -> Result<[EnteteApercu], EchecCommande> {
        var sortie: [EnteteApercu] = []
        for nom in c.entetes.keys.sorted() {
            guard case .success(let morceaux) = SecretPlugin.decouper(c.entetes[nom] ?? "") else { return .failure(.jeton(.enteteIllisible(nom))) }
            var valeur = ""
            for m in morceaux {
                switch m {
                case .texte(let t): valeur += t
                case .secret(let cle): valeur += "\(SecretPlugin.prefixeJeton)\(cle)}"
                case .reglage(let cle):
                    guard let v = reglage(cle) else { return .failure(.jeton(.enteteIllisible(nom))) }
                    valeur += v
                case .valeur, .element: return .failure(.jeton(.enteteIllisible(nom)))
                }
            }
            let bas = AdressePlugin.minusculesASCII(nom)
            sortie.append(EnteteApercu(nom: bas, valeur: valeur, connu: estConnu(bas, morceaux)))
        }
        return .success(sortie)
    }

    /// Une identité, une préférence de réponse, ou un jeton SEUL (`Bearer {secret.x}`). Citer un jeton ne suffit pas :
    /// `X-Forwarded-Uri: /api/services/lock/unlock?x={secret.x}` change l'adresse. `X-HTTP-Method-Override` change le geste.
    private static func estConnu(_ nom: String, _ morceaux: [SecretPlugin.MorceauModele]) -> Bool {
        if CiblePlugin.entetesDeReecriture.contains(nom) { return false }
        guard morceaux.contains(where: { if case .secret = $0 { true } else { false } }) else {
            return ["authorization", "accept", "accept-language"].contains(nom)
        }
        guard case .secret? = morceaux.last else { return false }
        guard morceaux.count > 1 else { return true }
        guard morceaux.count == 2, case .texte(let t) = morceaux[0] else { return false }
        let o = Array(t.utf8)
        return o.last == UInt8(ascii: " ") && CiblePlugin.estUnMot(AdressePlugin.minusculesASCII(t).utf8.dropLast())
    }

    // MARK: Le jugement

    /// La confirmation que demande une commande prête à partir ; `nil` : elle part sans question. L'unique jugement : la tuile, le
    /// bouton, le geste et l'aperçu passent par lui.
    public static func juger(_ a: ApercuCommande, entite: String? = nil) -> CibleSensible? {
        let (chemin, requete) = CiblePlugin.apresLeSite(a.adresse)
        let inconnus = a.entetes.filter { !$0.connu }
        var releve = Releve()
        if let entite { releve.noter(texte: entite) }
        releve.noter(adresse: a.adresse)
        for e in a.entetes { releve.noter(entete: e.valeur) }
        var arbre: Any?
        if let corps = a.corps {
            // Par le lecteur strict : Foundation garderait une seule de deux clés qui ne diffèrent que par l'écriture d'un accent, et ce que
            // l'autre désigne partirait sans être jugé.
            arbre = try? JSONLu.parser(corps, tailleMax: corps.count)
            arbre.map { releve.noter($0) }
        }
        let relayee = inconnus.contains { CiblePlugin.entetesDeReecriture.contains($0.nom) }
        let service = Service(chemin: chemin, requete: requete, apercu: a)
        let exacte = service.flatMap { Exacte($0, corps: arbre) }
        let genre: Genre
        if a.corps != nil, arbre == nil {
            // Un corps que l'hôte vient d'écrire se relit toujours ; sinon, dans le doute, on demande.
            genre = .serrure
        } else if let g = releve.genre {
            genre = g
        } else {
            if !CiblePlugin.sousApi(a.adresse), !relayee { return nil }
            if service?.nAgitQueSurSaFamille(arbre) == true || exacte?.estSure(a) == true { return nil }
            genre = .autre
        }

        var retenue: GesteRetenu?
        let lance = releve.entites.contains { $0.hasPrefix("script.") || $0.hasPrefix("automation.") }
        if genre != .serrure, genre != .alarme, !lance {
            if let exacte, exacte.seRetient {
                retenue = GesteRetenu(a, geste: exacte.service.ecrit, entite: exacte.entite)
            } else if service.map({ servicesRetenusExacts.contains($0.ecrit) }) ?? (!relayee && estUnAutreServeur(a)) {
                retenue = GesteRetenu(exact: a, chemin: chemin + requete)
            }
        }
        // Le corps se tait seulement quand il ne dit QUE l'entité que la question nomme déjà.
        let redite = (arbre as? ObjetJSON).map { o in
            o.count == 1 && releve.entites.count == 1 && (o[CiblePlugin.cleEntite] as? String)?.utf8.elementsEqual(releve.entites[0].utf8) == true
        } ?? false
        return CibleSensible(genre: genre, entites: releve.entites, indirecte: releve.indirecte, verbe: exacte?.verbe, retenue: retenue,
                             adresse: chemin + requete, corps: redite ? nil : a.corps.map { String(decoding: $0, as: UTF8.self) },
                             entetes: inconnus.map { "\($0.nom): \($0.valeur)" })
    }

    /// Sous `/api/`, et rien, dans l'adresse ni dans les en-têtes, n'est une route de Home Assistant.
    private static func estUnAutreServeur(_ a: ApercuCommande) -> Bool {
        guard CiblePlugin.sousApi(a.adresse), !a.entetes.contains(where: { CiblePlugin.sousApi("/" + $0.valeur) }) else { return false }
        return CiblePlugin.decoupages(a.adresse).allSatisfy { m in
            !m.contains(where: motsJamaisRetenus.contains)
                && m.indices.allSatisfy { m[$0] != "api" || ($0 + 1 < m.count && !routesDeHomeAssistant.contains(m[$0 + 1])) }
        }
    }

    /// Un service dont l'adresse est PROUVÉE, et que rien autour ne détourne.
    private struct Service {
        let famille: String, nom: String
        var ecrit: String { "\(famille)/\(nom)" }

        init?(chemin: String, requete: String, apercu a: ApercuCommande) {
            let o = Array(chemin.utf8), debut = Array(CiblePlugin.cheminDesServices.utf8)
            guard a.cheminEcrit, a.entetes.allSatisfy(\.connu), ["", "?return_response"].contains(requete), o.starts(with: debut) else { return nil }
            let mots = o.dropFirst(debut.count).split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
            guard mots.count == 2, mots.allSatisfy({ CiblePlugin.estUnMot($0) }) else { return nil }
            famille = String(decoding: mots[0], as: UTF8.self)
            nom = String(decoding: mots[1], as: UTF8.self)
        }

        /// Éteindre une pièce, plusieurs lampes ou toutes : un service `light` n'agit que sur des lampes.
        func nAgitQueSurSaFamille(_ corps: Any?) -> Bool {
            guard famillesSansPorte.contains(famille), !servicesQuiDebordent.contains(nom), let racine = corps as? ObjetJSON else { return false }
            return neCiteQueSaFamille(racine, sous: "")
        }

        /// Une entité d'une autre famille n'a rien à faire là : on ne sait plus ce que l'auteur voulait, donc on demande.
        private func neCiteQueSaFamille(_ v: Any, sous cle: String) -> Bool {
            let cible = cle == CiblePlugin.cleEntite || (cle == "group_members" && famille == "media_player")
            switch v {
            case let s as String:
                let lues = CiblePlugin.entites(dans: s)
                guard cible else { return lues.isEmpty }
                return s.utf8.elementsEqual("all".utf8)
                    || (lues.count == s.utf8.split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false).count
                        && lues.allSatisfy { $0.hasPrefix("\(famille).") || $0.hasPrefix("group.") })
            case let l as [Any]: return l.allSatisfy { neCiteQueSaFamille($0, sous: cle) }
            case let o as ObjetJSON:
                return !cible && o.allSatisfy { CiblePlugin.entites(dans: $0.key.texte).isEmpty
                    && neCiteQueSaFamille($0.value, sous: AdressePlugin.minusculesASCII($0.key.texte)) }
            default: return !cible
            }
        }
    }

    /// Une requête dont la forme est PROUVÉE : un service, une entité, et rien d'autre.
    private struct Exacte {
        let service: Service, entite: String

        init?(_ service: Service, corps: Any?) {
            guard let racine = corps as? ObjetJSON, let entite = racine[CiblePlugin.cleEntite] as? String,
                  CiblePlugin.entites(dans: entite).map({ Array($0.utf8) }) == [Array(entite.utf8)],
                  CiblePlugin.neViseQue(entite, racine),
                  Self.sansCleDeCible(racine.filter { $0.key != TexteExact(CiblePlugin.cleEntite) }) else { return nil }
            self.service = service
            self.entite = entite
        }

        private static func sansCleDeCible(_ v: Any) -> Bool {
            switch v {
            case let l as [Any]: l.allSatisfy(sansCleDeCible)
            case let o as ObjetJSON:
                o.allSatisfy { !CiblePlugin.clesDeCible.contains(AdressePlugin.minusculesASCII($0.key.texte)) && sansCleDeCible($0.value) }
            default: true
            }
        }

        private var familleDeLEntite: String { String(entite.prefix { $0 != "." }) }

        func estSure(_ a: ApercuCommande) -> Bool {
            a.cibleEcrite && service.famille == familleDeLEntite && famillesSures.contains(service.famille) && !servicesQuiDebordent.contains(service.nom)
        }

        /// Le verbe ne se dit que si l'entité est bien de la famille du service : « Ouvrir ? » sur une lampe ne dirait rien de vrai.
        var verbe: Verbe? { service.famille == familleDeLEntite ? verbes[service.ecrit] : nil }

        /// Le service et l'entité disent-ils à eux deux ce qui se passe ?
        var seRetient: Bool {
            let generique = service.famille == "homeassistant" && CiblePlugin.servicesDeScript.contains(service.nom)
            return CibleSensible.seRetient(entite) && !servicesQuiDebordent.contains(service.nom) && (service.famille == familleDeLEntite || generique)
        }
    }

    private struct Releve {
        var familles: Set<String> = []
        var serrures: Set<String> = [], alarmes: Set<String> = [], ouvrants: Set<String> = [], autres: Set<String> = []
        /// La requête vise une pièce, un étage, un groupe ou « tout » : ce qu'elle touche n'est écrit nulle part.
        var indirecte = false

        /// Les services : `services/<famille>`, où qu'il soit dans l'adresse. Le reste est lu comme un texte
        /// (`/api/states/lock.entree`, `?entity_id=lock.entree`).
        mutating func noter(adresse: String) {
            // Sans le site : un serveur dont le nom commence par « lock. » n'est pas une serrure.
            for m in CiblePlugin.decoupages(adresse) {
                for i in m.indices.dropLast() where m[i] == "services" { familles.insert(m[i + 1]) }
            }
            let (chemin, requete) = CiblePlugin.apresLeSite(adresse)
            for partie in [chemin, requete] { noter(texte: String(decoding: CiblePlugin.lueParUnServeur(partie), as: UTF8.self)) }
            for champ in CiblePlugin.lueParUnServeur(requete).split(whereSeparator: { "?&#".utf8.contains($0) }) {
                let deux = champ.split(separator: UInt8(ascii: "="), maxSplits: 1).map { String(decoding: $0, as: UTF8.self) }
                if deux.count == 2 { noter(deux[1], sous: deux[0]) }
            }
        }

        /// Un en-tête peut porter une adresse (`X-Original-URL`) autant qu'une entité.
        mutating func noter(entete valeur: String) {
            noter(adresse: "/" + valeur)
            noter(texte: valeur)
        }

        /// Chaque entité d'un texte, même au milieu d'une phrase ou d'un modèle (`{{ 'lock.entree' }}`). `cible` : ce texte désigne ce
        /// que la requête vise ; ailleurs, « all » est un mot comme un autre (`"effect": "all"`).
        mutating func noter(texte: String, cible: Bool = false) {
            let bas = texte.unicodeScalars.map(CiblePlugin.minuscule)
            for mot in bas.split(whereSeparator: { u in
                !((u.value >= 0x61 && u.value <= 0x7A) || (u.value >= 0x30 && u.value <= 0x39) || u == "_" || u == ".")
            }) {
                let s = String(String.UnicodeScalarView(mot))
                // « lock.entree. » en fin de phrase est encore « lock.entree ».
                let morceaux = s.split(separator: ".")
                guard morceaux.count >= 2 else {
                    if cible, s == "all" { indirecte = true }
                    continue
                }
                for i in 0..<(morceaux.count - 1) {
                    let entite = "\(morceaux[i]).\(morceaux[i + 1])"
                    switch morceaux[i] {
                    case "lock": serrures.insert(entite)
                    case "alarm_control_panel": alarmes.insert(entite)
                    case "cover": ouvrants.insert(entite)
                    case "group": indirecte = true
                    default: break
                    }
                }
            }
        }

        /// `cle` : le nom du champ, en minuscules, sous lequel cette valeur est écrite.
        mutating func noter(_ v: Any, sous cle: String = "") {
            switch v {
            case let s as String:
                if cle == CiblePlugin.cleEntite { autres.formUnion(CiblePlugin.entites(dans: s)) }
                noter(texte: s, cible: CiblePlugin.clesDeCible.contains(cle))
            case let l as [Any]: for e in l { noter(e, sous: cle) }
            case let o as ObjetJSON:
                for (nom, valeur) in o.map({ ($0.key.texte, $0.value) }) {
                    noter(texte: nom)
                    noter(valeur, sous: AdressePlugin.minusculesASCII(nom))
                }
            default: break
            }
            if ![CiblePlugin.cleEntite, "target"].contains(cle), CiblePlugin.clesDeCible.contains(cle) { indirecte = true }
        }

        /// `nil` : rien de sensible n'est cité.
        var genre: Genre? {
            if familles.contains("lock") || !serrures.isEmpty { return .serrure }
            if familles.contains("alarm_control_panel") || !alarmes.isEmpty { return .alarme }
            // `homeassistant.toggle` sur une pièce ou un groupe en ouvre aussi les volets, sans en nommer un seul.
            if familles.contains("cover") || !ouvrants.isEmpty || (familles.contains("homeassistant") && indirecte) { return .ouvrant }
            return nil
        }

        /// Tout ce qui est nommé : ne dire que la serrure cacherait le portail ouvert du même geste.
        var entites: [String] {
            let sensibles = serrures.sorted() + alarmes.sorted() + ouvrants.sorted()
            return sensibles + autres.subtracting(sensibles).sorted()
        }
    }
}

// MARK: - Ce que la personne a choisi de ne plus confirmer

/// Un geste que la personne ne veut plus confirmer. Fermer le garage ne vaut pas l'ouvrir, et le garage d'un autre serveur n'est pas le
/// sien : le site et le service en font partie.
public struct GesteRetenu: Hashable, Codable, Sendable {
    /// Protocole, hôte et port.
    public let site: String
    /// Le service (`cover/close_cover`), ou la méthode et l'adresse d'une commande retenue à l'octet près.
    public let geste: String
    /// L'appareil. `nil` : une commande exacte, dont `empreinte` couvre tout ce qui part.
    public let entite: String?
    public let empreinte: String?

    init?(_ a: ApercuCommande, geste: String, entite: String) {
        guard let site = Self.site(a) else { return nil }
        self.site = site; self.geste = geste; self.entite = entite; empreinte = nil
    }

    init?(exact a: ApercuCommande, chemin: String) {
        // Une liste JSON : aucune valeur ne peut déborder sur la suivante.
        let tout = [a.methode.rawValue, a.adresse, a.corps == nil ? "-" : "+", a.corps.map { String(decoding: $0, as: UTF8.self) } ?? ""]
            + a.entetes.flatMap { [$0.nom, $0.valeur] }
        guard let site = Self.site(a), let octets = try? JSONEncoder().encode(tout) else { return nil }
        self.site = site; geste = "\(a.methode.rawValue) \(chemin)"; entite = nil
        empreinte = EmpreintesPlugin.sha256(octets)
    }

    private static func site(_ a: ApercuCommande) -> String? {
        AdressePlugin.analyser(a.adresse).map { "\($0.schema)://\($0.hote)" + ($0.port.map { ":\($0)" } ?? "") }
    }

    /// Le fichier des choix est à la portée d'un éditeur de texte : une serrure qu'on y écrit n'en fait pas partie.
    public var estValable: Bool { entite.map(CibleSensible.seRetient) ?? (empreinte != nil) }
}

// MARK: - Ce que l'écran d'accord annonce

extension CibleSensible {
    public enum Depart: Equatable, Sendable {
        /// L'app demandera, quoi que la personne règle.
        case demande
        /// Elle peut partir au toucher.
        case direct
        /// De même, et son appareil peut commander une porte sans que l'app le sache.
        case directPeutEtreUnePorte
    }

    /// Ce que fera cette commande au toucher, jugé sur le manifeste seul. Les réglages ne sont pas encore écrits : chacun prend la valeur
    /// la PLUS favorable à un départ sans question. Annoncer une question qui ne viendra pas serait le seul mensonge grave.
    public static func depart(de c: CommandePlugin) -> Depart {
        let u = Array(c.url.unicodeScalars)
        let chemin = ReglagePlugin.site(dans: u).map { String(String.UnicodeScalarView(u[$0.upperBound...])) } ?? ""
        let adresse = "http://maison" + chemin.replacing(#/\{[^}]*\}/#, with: "x")
        let famille = CiblePlugin.decoupages(adresse)[0].dropFirst(2).first ?? ""

        func remplie(_ v: CorpsCommande, sous cle: String, _ entite: String?) -> Any {
            switch v {
            case .nul: return NSNull()
            case .booleen(let b): return b
            case .entier(let n): return n
            case .liste(let l): return l.map { remplie($0, sous: cle, entite) }
            case .objet(let o): return Dictionary(uniqueKeysWithValues: o.map { ($0.key, remplie($0.value, sous: AdressePlugin.minusculesASCII($0.key.texte), entite)) }).pourFoundation
            case .texte(let s):
                guard case .success(let morceaux) = SecretPlugin.decouper(s) else { return s }
                if morceaux == [.element] { return entite ?? "" }
                if morceaux.count == 1, case .reglage = morceaux[0], [CiblePlugin.cleEntite, "group_members"].contains(cle) { return "\(famille).x" }
                return morceaux.map { if case .texte(let t) = $0 { t } else { "x" } }.joined()
            }
        }
        guard case .success(let remplis) = Self.entetes(c, reglage: { _ in "x" }) else { return .direct }
        let touchees: [String?] = c.domaines.isEmpty ? [nil] : c.domaines.map { "\($0.rawValue).x" }
        let part = touchees.contains { entite in
            let corps = c.corps.flatMap { try? JSONSerialization.data(withJSONObject: remplie($0, sous: "", entite)) }
            return juger(ApercuCommande(adresse: adresse, corps: corps, methode: c.methode, cheminEcrit: cheminEcrit(c), cibleEcrite: cibleEcrite(c),
                                        entetes: remplis), entite: entite) == nil
        }
        guard part else { return .demande }
        return CiblePlugin.appelleUnService(adresse) && famillesQuiPeuventCommanderUnePorte.contains(famille) ? .directPeutEtreUnePorte : .direct
    }
}
