// SitesDuJeton.swift
//
// Un jeton reste lié au site pour lequel la personne l'a donné.
//
// POURQUOI : `exemplaires.json` est un fichier ordinaire, il se modifie à la main, et une adresse se change dans « Gérer » sans retoucher
// la clé. Si l'adresse seule décidait, l'ancienne clé partirait vers la nouvelle adresse. Le site noté est donc rangé AU TROUSSEAU, dans le
// même élément que la clé : les deux s'écrivent d'un seul geste, aucun lecteur ne peut voir une clé neuve à côté d'un site ancien.
//
// La règle vit à l'ENVOI (`JetonsPlugin.cle`), seul endroit où une clé collée sort du trousseau. Le formulaire la dit plus tôt
// (`SitesDesJetons`), il ne la remplace pas.
//
// Seuls comptent les sites venus d'un RÉGLAGE. Un site écrit dans le manifeste est couvert par l'accord de la personne.

import Foundation

/// Le site qu'un réglage désignait quand la clé a été donnée.
struct SiteDonne: Codable, Equatable, Sendable {
    /// `nil` : ni la personne ni le manifeste ne l'ont dit (un module qui forme lui-même ses adresses).
    let protocole: String?
    let hote: String
    let port: Int?

    /// Le même site ? Le port par défaut vaut qu'il soit écrit ou non. Un protocole resté inconnu peut devenir `https`, jamais `http` :
    /// la clé partirait en clair sans que la personne l'ait redonnée.
    func vautPour(_ autre: SiteDonne) -> Bool {
        guard hote == autre.hote else { return false }
        switch (protocole, autre.protocole) {
        case (nil, nil): return port == autre.port
        case (let a?, let b?): return a == b && Self.port(port, a) == Self.port(autre.port, a)
        case (nil, "https"?): return Self.port(port, "https") == Self.port(autre.port, "https")
        case (nil, _?), (_?, nil): return false
        }
    }

    private static func port(_ p: Int?, _ protocole: String) -> Int { p ?? (protocole == "https" ? 443 : 80) }
}

/// Ce que le trousseau garde pour un jeton collé : la clé, et le site pour lequel elle a été donnée.
///
/// L'écriture commence par un mot suivi d'une ESPACE : une clé n'en porte jamais (`JetonsPlugin.estUnJetonValable`), les deux formes ne se
/// confondent donc pas. Une version de l'app d'avant ces sites lit cet élément comme une clé illisible et n'envoie rien.
struct CleRangee: Equatable, Sendable {
    let valeur: String
    /// `nil` : une clé rangée sans site (avant cette règle, ou pour des sites écrits au manifeste).
    let sites: [SiteDonne]?

    private static let entete = "cle+sites "
    private struct Corps: Codable { let cle: String; let sites: [SiteDonne] }

    init(valeur: String, sites: [SiteDonne]?) { self.valeur = valeur; self.sites = sites }

    /// Un élément qui commence comme le nôtre et ne se lit pas reste brut : il porte une espace, il sera refusé comme illisible.
    init(ecriture: String) {
        if ecriture.hasPrefix(Self.entete),
           let c = try? JSONDecoder().decode(Corps.self, from: Data(ecriture.dropFirst(Self.entete.count).utf8)) {
            self.init(valeur: c.cle, sites: c.sites)
        } else {
            self.init(valeur: ecriture, sites: nil)
        }
    }

    /// `nil` : l'écriture ne se forme pas, rien ne doit être rangé.
    var ecriture: String? {
        guard let sites else { return valeur }
        guard let d = try? JSONEncoder().encode(Corps(cle: valeur, sites: sites)) else { return nil }
        return Self.entete + String(decoding: d, as: UTF8.self)
    }

    func vautPour(_ site: SiteDonne) -> Bool { sites?.contains { $0.vautPour(site) } ?? false }
}

/// Les clés posées d'un exemplaire qui suivent une adresse, et le site de chacune. Jamais une valeur : le formulaire garde ceci le temps
/// d'une retouche et sait à chaque frappe quelle clé redemander, sans relire le trousseau.
public struct SitesDesJetons: Equatable, Sendable {
    public static let aucun = SitesDesJetons(notes: [:])
    fileprivate let notes: [String: [SiteDonne]]

    /// Les clés à redonner pour cet exemplaire. Une adresse vide ou illisible n'en réclame aucune : rien ne peut partir vers elle.
    public func aRedonner(exemplaire: ExemplairePlugin, manifeste: ManifestePlugin) -> Set<String> {
        Set(manifeste.secrets.compactMap { s in
            guard let sites = notes[s.nom], let site = JetonsPlugin.siteDonne(de: s, exemplaire: exemplaire, manifeste: manifeste),
                  !sites.contains(where: { $0.vautPour(site) }) else { return nil }
            return s.nom
        })
    }

    /// Les mêmes, sur ce que la personne est en train de taper.
    public func aRedonner(saisies: [String: String], manifeste: ManifestePlugin) -> Set<String> {
        var valeurs: [String: ValeurReglage] = [:]
        for r in manifeste.reglages where r.type == .adresse {
            if case .success(let v?) = r.valider(saisie: saisies[r.cle] ?? "") { valeurs[r.cle] = v }
        }
        return aRedonner(exemplaire: ExemplairePlugin(plugin: manifeste.id, valeurs: valeurs), manifeste: manifeste)
    }

    /// Le trousseau avait-il cette clé quand ceci a été lu ? Un brouillon neuf ne sait rien de celles qui y sont restées.
    public func connait(_ nom: String) -> Bool { notes[nom] != nil }

    /// Ce que l'écran dit sous le champ dès que l'adresse change.
    public static var phrase: String { L("L'adresse a changé : redonne ta clé. L'ancienne ne part pas vers une nouvelle adresse.") }
    /// Ce qu'il dit après un enregistrement refusé pour cette raison : une AUTRE phrase, sinon le bouton paraît ne rien faire.
    public static var phraseRefus: String { L("Rien n'est enregistré : redonne la clé pour la nouvelle adresse.") }
}

extension ManifestePlugin {
    /// Le protocole que ce manifeste écrit devant l'adresse de ce réglage, s'il n'en écrit qu'un. Un module de la boîte forme aussi des
    /// adresses que le manifeste ne montre pas : pour lui, on ne sait pas.
    fileprivate func protocoleEcrit(devant cle: String) -> String? {
        if case .wasm = transport { return nil }
        var adresses = commandes.map(\.url) + lectures.map(\.url)
        if case .http(let url) = transport { adresses.append(url) }
        var ecrits = Set(["http", "https"].filter { p in adresses.contains { $0.hasPrefix("\(p)://\(ReglagePlugin.prefixeJeton)\(cle)}") } })
        if let a = abonnement, a.hote == .adresse(cle) { ecrits.insert(a.securise ? "https" : "http") }
        return ecrits.count == 1 ? ecrits.first : nil
    }
}

extension JetonsPlugin {

    /// Le site que l'exemplaire désigne pour ce jeton. `nil` : ses sites sont écrits au manifeste, ou l'adresse manque.
    static func siteDonne(de s: SecretPlugin, exemplaire: ExemplairePlugin, manifeste: ManifestePlugin) -> SiteDonne? {
        guard case .adresse(let cle) = s.hotes, let a = sites(de: s, exemplaire: exemplaire, manifeste: manifeste).first else { return nil }
        return SiteDonne(protocole: a.protocole?.rawValue ?? manifeste.protocoleEcrit(devant: cle), hote: a.hote.hote, port: a.hote.port)
    }

    /// Une clé que la personne donne pour CET exemplaire, tel qu'il est réglé : elle est rangée avec le site de son adresse.
    @discardableResult
    public func poser(_ valeur: String, nom: String, de e: ExemplairePlugin, manifeste: ManifestePlugin) -> Bool {
        guard let ecriture = Self.ecriture(valeur, nom: nom, de: e, manifeste: manifeste) else { return false }
        return rangement.poser(ecriture, nom, service(plugin: e.plugin, exemplaire: e.id))
    }

    static func ecriture(_ valeur: String, nom: String, de e: ExemplairePlugin, manifeste: ManifestePlugin) -> String? {
        guard !valeur.isEmpty, let s = manifeste.secrets.first(where: { $0.nom == nom }) else { return nil }
        // Donnée à côté d'une adresse vide : elle ne vaut pour AUCUN site. Rangée sans site, elle passerait pour une clé d'avant, et un plan
        // inachevé lui donnerait celui de l'ancienne.
        guard case .adresse = s.hotes else { return CleRangee(valeur: valeur, sites: nil).ecriture }
        return CleRangee(valeur: valeur, sites: siteDonne(de: s, exemplaire: e, manifeste: manifeste).map { [$0] } ?? []).ecriture
    }

    /// LA lecture d'une clé collée pour une requête : tout ce qui envoie une clé passe ici. Le site de la requête a déjà été comparé à
    /// l'adresse de l'exemplaire (`sites`) ; ici, l'adresse de l'exemplaire l'est à celle pour laquelle la clé a été donnée.
    func cle(de s: SecretPlugin, exemplaire: ExemplairePlugin, manifeste: ManifestePlugin) -> Result<String, EchecJeton> {
        guard let brut = rangement.lire(s.nom, service(plugin: exemplaire.plugin, exemplaire: exemplaire.id)), !brut.isEmpty else {
            return .failure(.jetonAPoser(s.libelle))
        }
        let rangee = CleRangee(ecriture: brut)
        guard Self.estUnJetonValable(rangee.valeur) else { return .failure(.jetonIllisible(s.libelle)) }
        if case .adresse = s.hotes {
            guard let site = Self.siteDonne(de: s, exemplaire: exemplaire, manifeste: manifeste), rangee.vautPour(site) else {
                return .failure(.jetonAutreAdresse(s.libelle))
            }
        }
        return .success(rangee.valeur)
    }

    /// Une clé que la lecture envoie ne vaut plus pour l'adresse de l'exemplaire : dit AVANT de lancer quoi que ce soit. Un module de la
    /// boîte recevrait sinon un simple refus et pourrait raconter autre chose à la personne.
    ///
    /// Une adresse facultative laissée vide n'arrête rien ici : la clé n'a alors aucun site, `entetes` refuse les seules requêtes qui la
    /// porteraient, et les autres lectures du module continuent.
    func echecDAdresse(de e: ExemplairePlugin, manifeste: ManifestePlugin) -> EchecJeton? {
        for s in manifeste.secretsDeLecture where s.oauth2 == nil && Self.siteDonne(de: s, exemplaire: e, manifeste: manifeste) != nil {
            if case .failure(let echec) = cle(de: s, exemplaire: e, manifeste: manifeste), case .jetonAutreAdresse = echec { return echec }
        }
        return nil
    }

    /// Les sites des clés posées de cet exemplaire, pour son formulaire. Lit le trousseau : à l'ouverture et à l'enregistrement, pas à
    /// chaque frappe.
    public func sitesDesJetons(de e: ExemplairePlugin, manifeste: ManifestePlugin) -> SitesDesJetons {
        let srv = service(plugin: e.plugin, exemplaire: e.id)
        var notes: [String: [SiteDonne]] = [:]
        for s in manifeste.secrets {
            guard case .adresse = s.hotes, rangement.existe(s.nom, srv) else { continue }
            notes[s.nom] = rangement.lire(s.nom, srv).flatMap { CleRangee(ecriture: $0).sites } ?? []
        }
        return SitesDesJetons(notes: notes)
    }

    // MARK: Les clés rangées avant que leur site soit noté

    /// Où le plan est gardé : au trousseau, pas dans un fichier qu'on peut effacer ou réécrire. Un service d'exemplaire porte toujours un
    /// point après la racine : celui-ci n'est à aucun plugin.
    private var serviceDeLaMarque: String { racine + "sites" }
    private static let marque = "notes"

    /// Une clé d'avant qui attend son site : le compte du trousseau, et le site que son exemplaire désignait au premier passage.
    private struct CleANoter: Codable, Equatable { let service: String; let nom: String; let site: SiteDonne }

    /// Au premier lancement qui connaît cette règle, chaque clé reçoit le site de son exemplaire tel qu'il est. C'est la seule confiance
    /// accordée ; ensuite, une clé sans site ne part plus vers une adresse réglée par la personne.
    ///
    /// Les réglages ne sont lus qu'à CE passage : il en tire un plan, rangé avant toute note. Un trousseau qui refuse laisse le reste du plan
    /// aux lancements suivants, qui n'appliquent que lui : un fichier réécrit entre-temps ne fait pas noter la clé pour le site d'un tiers.
    /// Une clé que `liste` n'a pas n'est pas au plan, la personne la redonnera. Un plan qui ne se range pas ne note rien.
    public func noterLesSitesDAvant(_ liste: [(exemplaire: ExemplairePlugin, manifeste: ManifestePlugin)]) {
        let plan: [CleANoter]
        if rangement.existe(Self.marque, serviceDeLaMarque) {
            // Illisible aujourd'hui (trousseau verrouillé, élément abîmé) : on n'y touche pas, et surtout on n'en refait pas un autre.
            guard let ecrit = rangement.lire(Self.marque, serviceDeLaMarque),
                  let lu = try? JSONDecoder().decode([CleANoter].self, from: Data(ecrit.utf8)) else { return }
            plan = lu
        } else {
            plan = clesANoter(liste)
            guard ranger(plan) else { return }
        }
        let reste = plan.filter { !noter($0) }
        if reste != plan { _ = ranger(reste) }
    }

    private func clesANoter(_ liste: [(exemplaire: ExemplairePlugin, manifeste: ManifestePlugin)]) -> [CleANoter] {
        liste.flatMap { e, m in
            let srv = service(plugin: e.plugin, exemplaire: e.id)
            return m.secrets.compactMap { s -> CleANoter? in
                guard rangement.existe(s.nom, srv), let site = Self.siteDonne(de: s, exemplaire: e, manifeste: m) else { return nil }
                return CleANoter(service: srv, nom: s.nom, site: site)
            }
        }
    }

    private func ranger(_ plan: [CleANoter]) -> Bool {
        guard let d = try? JSONEncoder().encode(plan) else { return false }
        return rangement.poser(String(decoding: d, as: UTF8.self), Self.marque, serviceDeLaMarque)
    }

    /// `true` : plus rien à faire pour cette clé (notée, déjà notée, effacée ou illisible comme clé). `false` : le trousseau a refusé.
    private func noter(_ c: CleANoter) -> Bool {
        guard rangement.existe(c.nom, c.service) else { return true }
        guard let brut = rangement.lire(c.nom, c.service) else { return false }
        let rangee = CleRangee(ecriture: brut)
        guard rangee.sites == nil, Self.estUnJetonValable(rangee.valeur) else { return true }
        guard let neuve = CleRangee(valeur: rangee.valeur, sites: [c.site]).ecriture else { return true }
        return rangement.poser(neuve, c.nom, c.service)
    }

    /// Ces jetons sont-ils ceux de l'app installée ? Une démonstration ou un essai ne note rien chez elle.
    public var estCeluiDeProduction: Bool { racine == Self.racineProduction }
}
