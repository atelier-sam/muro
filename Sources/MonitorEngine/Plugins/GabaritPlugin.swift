// GabaritPlugin.swift
//
// Les gabarits `{reglage.cle}` de l'adresse de lecture d'un plugin `http` (V1 §1.1), remplis pour UN exemplaire.
// Le manifeste est jugé à la lecture (`ReglagePlugin.substituerPourAnalyse`) ; ici l'hôte met les VRAIES valeurs :
//
//  - dans le chemin ou la requête, la valeur est ENCODÉE (tout octet hors `A-Z a-z 0-9 - . _ ~` devient `%XX`) :
//    une saisie `a/../b` ou `x&admin=1` ne change ni le chemin ni les paramètres que le plugin a écrits ;
//  - comme TOUT le site, la valeur est une adresse déjà jugée par `AdresseReglee` (site et port éventuel) ; en tête de l'adresse,
//    `{reglage.cle.origine}` y met aussi son protocole ;
//  - rien d'une réponse du plugin n'entre ici : le gabarit ne lit que ce que la personne a saisi.
//
// L'adresse obtenue est ensuite relue par l'analyseur strict ET confrontée aux sites permis de l'exemplaire
// (`hotesAutorises`) : un site qui n'est ni celui du manifeste ni un site choisi par la personne n'est jamais joint.

import Foundation

/// Un site que l'exemplaire a le droit de joindre (avec son port éventuel).
public struct HoteAutorise: Equatable, Sendable, Hashable {
    public let hote: String
    public let port: Int?
    public init(hote: String, port: Int?) { self.hote = hote; self.port = port }

    /// `site` ou `site:port`, tel que la personne le lit.
    public var ecriture: String { port.map { "\(hote):\($0)" } ?? hote }
}

public enum GabaritPlugin {

    public enum Echec: Error, Equatable, Sendable {
        /// Un réglage que l'adresse cite n'a pas de valeur.
        case reglageManquant(String)
        /// Une valeur gardée ne se lit plus comme ce que son type demande (fichier édité à la main).
        case valeurIllisible(String)
        case gabaritInvalide(String)
        case tropLong
        case adresseRefusee
        case hoteNonAutorise(String)
        /// Une lecture qui, une fois remplie, agirait : un service du serveur, ou un `POST` sous `/api/` hors du modèle.
        case serviceEnLecture

        public var phrase: String {
            switch self {
            case .reglageManquant(let l): "Il manque le réglage « \(l) » : l'adresse du plugin ne peut pas se former."
            case .valeurIllisible(let l): "Le réglage « \(l) » n'est plus lisible : corrige-le dans les Réglages."
            case .gabaritInvalide(let d): "L'adresse du plugin porte un gabarit illisible (\(d))."
            case .tropLong: "L'adresse du plugin, une fois remplie, dépasse \(TextePlugin.Borne.url) caractères."
            case .adresseRefusee: "L'adresse du plugin, une fois remplie, n'est pas une adresse http ou https valable."
            case .hoteNonAutorise(let h): "Le site « \(h) » n'est pas l'un de ceux que cet exemplaire a le droit de joindre."
            case .serviceEnLecture: "Une lecture n'appelle pas un service du serveur (/api/services/…), et en POST n'a que /api/template sous /api/ : rien n'est lu."
            }
        }
    }

    // MARK: Lecture des jetons

    /// Les clés citées par `{reglage.cle}` dans `url`, dans l'ordre, sans doublon. Un jeton mal formé est ignoré
    /// (le manifeste a déjà été refusé pour lui à la lecture).
    public static func cles(dans url: String) -> [String] {
        var vues: [String] = []
        var reste = Substring(url)
        while let debut = reste.range(of: ReglagePlugin.prefixeJeton) {
            let apres = reste[debut.upperBound...]
            guard let fin = apres.firstIndex(of: "}") else { break }
            let cle = ReglagePlugin.lireCitation(String(apres[..<fin])).cle
            if ReglagePlugin.cleValide(cle), !vues.contains(cle) { vues.append(cle) }
            reste = apres[apres.index(after: fin)...]
        }
        return vues
    }

    /// Le jeton est-il TOUT le site de cette adresse (`http://{reglage.serveur}/api`, `{reglage.serveur.origine}/api`) ?
    static func siteEstUnJeton(_ url: String) -> Bool {
        if url.hasPrefix(ReglagePlugin.prefixeJeton) { return true }
        guard let debut = url.range(of: "://") else { return false }
        return url[debut.upperBound...].hasPrefix(ReglagePlugin.prefixeJeton)
    }

    /// L'adresse commence-t-elle par `{reglage.cle.origine}` : protocole et site viennent de la personne ?
    public static func commenceParUneOrigine(_ url: String) -> Bool {
        guard url.hasPrefix(ReglagePlugin.prefixeJeton), let fin = url.firstIndex(of: "}") else { return false }
        return ReglagePlugin.lireCitation(String(url[url.index(url.startIndex, offsetBy: ReglagePlugin.prefixeJeton.count)..<fin])).origine
    }

    /// Les réglages que la LECTURE du plugin cite : l'adresse d'un transport `http`, et celles des lectures déclarées d'un
    /// module `wasm`. Sans eux, la requête ne se forme pas.
    public static func reglagesCites(_ manifeste: ManifestePlugin) -> Set<String> {
        guard manifeste.schema >= 2 else { return [] }
        var cites = Set(manifeste.lectures.flatMap { cles(dans: $0.url) })
        if case .http(let url) = manifeste.transport { cites.formUnion(cles(dans: url)) }
        return cites
    }

    // MARK: Encodage

    /// Pourcentage-encode en UTF-8 : seuls `A-Z a-z 0-9 - . _ ~` restent tels quels.
    public static func encoder(_ texte: String) -> String {
        var sortie = ""
        for octet in texte.utf8 {
            switch octet {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x2E, 0x5F, 0x7E:
                sortie.unicodeScalars.append(Unicode.Scalar(octet))
            default:
                sortie += String(format: "%%%02X", octet)
            }
        }
        return sortie
    }

    // MARK: Remplir

    /// Un morceau de `texte`, découpé sur `/` et sur `\`, vaut-il « . » ou « .. » ? Les morceaux vides (`a//b`, `a/`) ne
    /// sont pas des remontées. Sur les scalaires, pas les caractères : un « . » suivi d'une marque combinante n'est pas « . ».
    static func contientUnMorceauDeRemontee(_ texte: String) -> Bool {
        texte.unicodeScalars
            .split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" })
            .contains { $0.elementsEqual(".".unicodeScalars) || $0.elementsEqual("..".unicodeScalars) }
    }

    /// Remplace chaque jeton de `url` par la valeur de l'exemplaire. `valeur` rend la valeur effective d'un réglage.
    /// Ne juge PAS le résultat (voir `ExemplairePlugin.adresseDeLecture`).
    public static func remplir(_ url: String, reglages: [ReglagePlugin],
                               valeur: (ReglagePlugin) -> ValeurReglage?) -> Result<String, Echec> {
        let u = Array(url.unicodeScalars)
        let prefixe = Array(ReglagePlugin.prefixeJeton.unicodeScalars)

        let site = ReglagePlugin.site(dans: u)
        let debutSite = site?.lowerBound, finSite = site?.upperBound
        // Le CHEMIN : de la fin du site au premier « ? » ou « # ». Sans site lisible, tout ce qui précède la requête est
        // tenu pour du chemin (le plus strict : un jeton y serait déjà refusé à la lecture du manifeste).
        let debutChemin = finSite ?? 0
        let finChemin = u[debutChemin...].firstIndex(where: { $0 == "?" || $0 == "#" }) ?? u.count

        var sortie = String.UnicodeScalarView()
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == "{" {
                guard i + prefixe.count <= u.count, Array(u[i..<(i + prefixe.count)]) == prefixe,
                      let fermeture = u[(i + prefixe.count)...].firstIndex(of: "}") else {
                    return .failure(.gabaritInvalide(ReglagePlugin.extrait(String(String.UnicodeScalarView(u[i...])), 40)))
                }
                let (cle, origine) = ReglagePlugin.lireCitation(String(String.UnicodeScalarView(u[(i + prefixe.count)..<fermeture])))
                // Une origine ne se remplit qu'en tête : ailleurs, le manifeste a été refusé pour elle.
                if origine, i != 0 { return .failure(.gabaritInvalide(cle + ReglagePlugin.suffixeOrigine)) }
                guard let reglage = reglages.first(where: { $0.cle == cle }) else { return .failure(.gabaritInvalide(cle)) }
                guard let v = valeur(reglage) else { return .failure(.reglageManquant(reglage.libelle)) }
                let finJeton = fermeture + 1
                if let d = debutSite, let f = finSite, i >= d, i < f {
                    // Tout le site : une adresse, relue à l'instant (le fichier a pu être édité à la main).
                    guard reglage.type == .adresse, i == d, finJeton == f, case .texte(let s) = v,
                          case .success(let a) = AdresseReglee.lire(s) else {
                        return .failure(.valeurIllisible(reglage.libelle))
                    }
                    sortie.append(contentsOf: (origine ? a.origine : a.site.ecriture).unicodeScalars)
                } else {
                    // « . » et « .. » survivent à l'encodage (le point n'est pas réservé) et, dans un chemin, un serveur
                    // les lit comme « ce dossier » et « le dossier parent » : `/api/{reglage.x}/etat` deviendrait
                    // `/api/../etat` (revue Codex du 25/11/2026). Aucune valeur sensée ne s'écrit ainsi : refusée.
                    // Pas seulement NUE : `../autre` s'encode `..%2Fautre`, et un serveur qui décode `%2F` AVANT de
                    // normaliser lit « .. » puis « autre » (re-revue du 26/11/2026). On regarde donc chaque morceau,
                    // découpé sur `/` et `\`. Dans le CHEMIN seulement : dans la requête, « . » n'est qu'un texte
                    // (`?suffixe={reglage.x}` marchait), et l'encodage habituel y suffit.
                    let texte = v.enTexte
                    if i >= debutChemin, i < finChemin, contientUnMorceauDeRemontee(texte) {
                        return .failure(.valeurIllisible(reglage.libelle))
                    }
                    sortie.append(contentsOf: encoder(texte).unicodeScalars)
                }
                i = finJeton
            } else {
                sortie.append(c)
                i += 1
            }
        }
        let resultat = String(sortie)
        guard resultat.unicodeScalars.count <= TextePlugin.Borne.url else { return .failure(.tropLong) }
        return .success(resultat)
    }
}

// MARK: - Ce que reçoit un plugin `exec`

/// L'entrée standard d'un plugin `exec`.
public enum EntreeExecPlugin: Equatable, Sendable {
    /// Schéma 1 : /dev/null, comme avant (le plugin ne lit pas son entrée).
    case aucune
    /// Schéma 2 : la configuration de l'exemplaire, en JSON borné, sur UNE ligne, puis la fin du fichier.
    case donnees(Data)
    /// Plus que la borne : rien ne part (impossible avec les bornes des réglages, gardé par prudence).
    case tropLongue
}

extension ExemplairePlugin {
    /// Plafond de l'entrée d'un plugin : sous la capacité d'un tube (16 Ko), pour qu'elle s'écrive d'un coup, sans
    /// attendre que le plugin la lise.
    public static let entreeMax = 8 * 1024

    /// Ce que reçoit le plugin sur son entrée standard : `{"exemplaire":"salon","reglages":{…},"schema":2}`. Ce sont
    /// les valeurs EFFECTIVES (saisie, sinon défaut), jamais un secret : les jetons n'y passent pas (V1 §1.2).
    public func entreeExec(manifeste: ManifestePlugin) -> EntreeExecPlugin {
        entreeExec(manifeste: manifeste, evenement: nil)
    }

    /// Idem, plus l'ÉVÈNEMENT que l'hôte a reçu sur la connexion qu'il tient (V1.7 bis) : sous la clé `evenement`, l'objet que
    /// `MiroirEntites` a écrit, tel quel. Un évènement qui ne se lit pas comme un objet JSON, ou qui ferait dépasser
    /// `entreeMax`, n'est PAS passé : le plugin reçoit sa configuration seule et lit comme d'habitude (jamais une entrée
    /// tronquée, jamais un échec : l'évènement n'est qu'un raccourci).
    ///
    /// `musique` (V2 §2.4e) : ce que joue le mur, passé sous `"musique": {"lecture": {…} | null}` au SEUL plugin dont le
    /// manifeste LIT `musique.source@1` (la clé est alors toujours là, `null` quand rien ne joue ou que l'appelant ne sait
    /// pas). Un autre plugin ne la reçoit jamais, même si l'appelant la passe. Sa place est réservée
    /// (`LectureTransmise.placeReservee`) : une configuration qui ne la laisse pas est trop longue, quel que soit le morceau.
    /// Ordre de priorité dans les 8 Ko : la configuration, puis la musique, puis l'évènement (un raccourci, lâché d'abord).
    public func entreeExec(manifeste: ManifestePlugin, evenement: Data?, musique: LectureTransmise? = nil,
                           maintenant: Date = Date()) -> EntreeExecPlugin {
        guard manifeste.schema >= 2 else { return .aucune }
        var reglages: [String: Any] = [:]
        for r in manifeste.reglages {
            guard let v = valeur(de: r) else { continue }
            // Une adresse passe par son SITE seul, protocole écrit ou non : c'est ce qu'un plugin a toujours reçu, et un module
            // compilé avant le protocole refuserait « https://… ». Une valeur illisible passe telle quelle, comme avant.
            if r.type == .adresse, case .texte(let s) = v, case .success(let a) = AdresseReglee.lire(s) {
                reglages[r.cle] = a.site.ecriture
            } else {
                reglages[r.cle] = v.json
            }
        }
        var arbre: [String: Any] = ["schema": manifeste.schema, "exemplaire": id, "reglages": reglages]
        guard var seule = Self.uneLigne(arbre) else { return .tropLongue }
        let litMusique = manifeste.points.lit(PointsPlugin.musiqueSource)
        guard seule.count + (litMusique ? LectureTransmise.placeReservee : 0) <= Self.entreeMax else { return .tropLongue }
        if litMusique {
            arbre["musique"] = ["lecture": musique.map { $0.json(maintenant: maintenant) as Any } ?? NSNull()]
            guard let avec = Self.uneLigne(arbre), avec.count <= Self.entreeMax else { return .tropLongue }
            seule = avec
        }
        if let evenement, let objet = (try? JSONSerialization.jsonObject(with: evenement)) as? [String: Any] {
            arbre["evenement"] = objet
            if let avec = Self.uneLigne(arbre), avec.count <= Self.entreeMax { return .donnees(avec) }
        }
        return .donnees(seule)
    }

    /// L'arbre en JSON à clés triées, sans échapper les barres obliques, suivi d'UN saut de ligne ; nil s'il ne s'écrit pas.
    private static func uneLigne(_ arbre: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(arbre),
              var d = try? JSONSerialization.data(withJSONObject: arbre, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        d.append(0x0A)
        return d
    }
}

// MARK: - Ce qu'un exemplaire a le droit de joindre

extension ExemplairePlugin {

    /// Les sites que cet exemplaire a le droit de joindre : celui de l'adresse de lecture du manifeste (écrit en
    /// clair, ou choisi par la personne quand l'adresse cite un réglage de type adresse), plus TOUS les sites que la
    /// personne a choisis pour cet exemplaire (un plugin `exec` qui parle à un serveur le fait à cette adresse).
    /// Rien d'autre : le manifeste seul ne désigne jamais un serveur choisi par la personne.
    ///
    /// Un plugin `wasm` y ajoute les sites que son manifeste déclare (`hotes`) : c'est la liste que la personne approuve
    /// pour les lectures de la boîte. Les commandes n'en héritent pas (`hotesAutorises(manifeste:commande:)`).
    public func hotesAutorises(manifeste: ManifestePlugin) -> [HoteAutorise] {
        switch manifeste.transport {
        case .http(let url):
            return hotesAutorises(manifeste: manifeste, urlEcrite: url)
        case .wasm(_, let declares):
            var hotes: [HoteAutorise] = []
            for site in declares {
                // Normalisés à la lecture du manifeste : un site qui ne se relirait plus est ignoré, jamais deviné.
                guard case .success(let a) = AdresseReglage.normaliser(site) else { continue }
                let h = HoteAutorise(hote: a.hote, port: a.port)
                if !hotes.contains(h) { hotes.append(h) }
            }
            for h in hotesAutorises(manifeste: manifeste, urlEcrite: nil) where !hotes.contains(h) { hotes.append(h) }
            return hotes
        case .exec, .file:
            return hotesAutorises(manifeste: manifeste, urlEcrite: nil)
        }
    }

    /// L'adresse qu'un module `wasm` de cet exemplaire demande à lire : relue par l'analyseur strict, schéma http ou
    /// https, site dans `hotesAutorises`. L'adresse est déjà complète (le module l'a fabriquée) : aucun gabarit n'est
    /// rempli, une accolade reste une accolade et l'analyseur la refuse.
    public func adresseDeBoite(manifeste: ManifestePlugin, url: String) -> Result<String, GabaritPlugin.Echec> {
        guard let a = AdressePlugin.analyser(url), a.schema == "http" || a.schema == "https" else {
            return .failure(.adresseRefusee)
        }
        let lu = HoteAutorise(hote: a.hote, port: a.port)
        guard hotesAutorises(manifeste: manifeste).contains(lu) else { return .failure(.hoteNonAutorise(lu.ecriture)) }
        return .success(url)
    }

    /// Les sites qu'une COMMANDE de cet exemplaire a le droit de joindre : celui qu'elle écrit en clair dans sa propre
    /// adresse (c'est ce que la personne approuve), plus les sites que la personne a choisis pour l'exemplaire. Le site
    /// de la LECTURE du plugin n'y est pas : une commande ne s'étend pas à un serveur qu'elle ne nomme pas.
    public func hotesAutorises(manifeste: ManifestePlugin, commande: CommandePlugin) -> [HoteAutorise] {
        hotesAutorises(manifeste: manifeste, urlEcrite: commande.url)
    }

    private func hotesAutorises(manifeste: ManifestePlugin, urlEcrite: String?) -> [HoteAutorise] {
        var hotes: [HoteAutorise] = []
        func ajouter(_ h: HoteAutorise) { if !hotes.contains(h) { hotes.append(h) } }

        if let url = urlEcrite, !GabaritPlugin.siteEstUnJeton(url) {
            // L'hôte écrit en clair dans le manifeste, lu sur l'adresse dont les gabarits du chemin sont remplacés.
            // Quand le jeton EST le site, l'hôte est une valeur de la personne : il se lit plus bas.
            var lisible = url
            if manifeste.schema >= 2 { lisible = (try? ReglagePlugin.substituerPourAnalyse(url, reglages: manifeste.reglages)) ?? "" }
            if let a = AdressePlugin.analyser(lisible) { ajouter(HoteAutorise(hote: a.hote, port: a.port)) }
        }
        for r in manifeste.reglages where r.type == .adresse {
            if let a = adresse(choisiePour: r) { ajouter(HoteAutorise(hote: a.site.hote, port: a.site.port)) }
        }
        return hotes
    }

    /// L'adresse que la personne a donnée pour ce réglage, relue à l'instant ; `nil` : pas une adresse, vide ou illisible.
    func adresse(choisiePour r: ReglagePlugin) -> AdresseReglee? {
        guard r.type == .adresse, case .texte(let s)? = valeur(de: r), case .success(let a) = AdresseReglee.lire(s) else { return nil }
        return a
    }

    /// L'adresse d'une LECTURE DÉCLARÉE de cet exemplaire : gabarits remplis par l'hôte, puis jugée comme toute lecture de la
    /// boîte (site déclaré du module, ou site choisi par la personne).
    public func adresseDeLectureDeclaree(manifeste: ManifestePlugin, lecture: LectureDeclareePlugin) -> Result<String, GabaritPlugin.Echec> {
        juger(url: lecture.url, manifeste: manifeste, permis: hotesAutorises(manifeste: manifeste)).flatMap { adresse in
            // Rejugée une fois remplie : « /api/{reglage.x}/lock/unlock » ne devient un service qu'avec la valeur du réglage.
            CiblePlugin.lectureQuiAgirait(adresse, post: lecture.methode == .post) == nil ? .success(adresse) : .failure(.serviceEnLecture)
        }
    }

    /// L'adresse que l'exemplaire lit : gabarits remplis, relue par l'analyseur strict, schéma http ou https, et site
    /// dans `hotesAutorises`. Un manifeste sans gabarit rend son adresse telle quelle (schéma 1 compris).
    public func adresseDeLecture(manifeste: ManifestePlugin, url: String) -> Result<String, GabaritPlugin.Echec> {
        juger(url: url, manifeste: manifeste, permis: hotesAutorises(manifeste: manifeste))
    }

    /// L'adresse qu'une commande de cet exemplaire envoie : mêmes gabarits, même relecture stricte, et un site qui est
    /// le sien ou un site choisi par la personne (`hotesAutorises(manifeste:commande:)`).
    public func adresseDeCommande(manifeste: ManifestePlugin, commande: CommandePlugin) -> Result<String, GabaritPlugin.Echec> {
        juger(url: commande.url, manifeste: manifeste, permis: hotesAutorises(manifeste: manifeste, commande: commande))
    }

    private func juger(url: String, manifeste: ManifestePlugin,
                       permis: [HoteAutorise]) -> Result<String, GabaritPlugin.Echec> {
        var remplie = url
        if manifeste.schema >= 2 {
            switch GabaritPlugin.remplir(url, reglages: manifeste.reglages, valeur: { self.valeur(de: $0) }) {
            case .success(let s): remplie = s
            case .failure(let e): return .failure(e)
            }
        }
        guard let a = AdressePlugin.analyser(remplie), a.schema == "http" || a.schema == "https" else {
            return .failure(.adresseRefusee)
        }
        // Le site de l'adresse remplie est le site écrit par le manifeste, ou un site choisi par la personne.
        let lu = HoteAutorise(hote: a.hote, port: a.port)
        guard permis.contains(lu) else { return .failure(.hoteNonAutorise(lu.ecriture)) }
        return .success(remplie)
    }
}
