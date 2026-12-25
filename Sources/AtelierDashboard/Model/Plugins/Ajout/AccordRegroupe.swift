import Foundation
import MonitorEngine

// MARK: - Ce qu'un plugin pourra faire, en quatre blocs (écran d'ajout ; pur, testé)
//
// La fiche d'approbation (`PlanApprobationPlugin`) dit tout, requête par requête : c'est le détail technique. Ici, la même chose en dix
// secondes : ce qu'il lit, ce qu'il pilote, ce qu'il demandera à chaque fois, et ses limites.
//
// UNE PHRASE D'ICI EST UNE PROMESSE. « Seulement », « ne que », « ne … pas » ne s'écrivent que si les capacités le prouvent (`limites`,
// `Reserve`) ; ce que l'app ne peut pas voir se dit (une lecture peut agir). Jamais un absolu de confort.
//
// REGROUPER NE CACHE RIEN. Le point de départ n'est pas le manifeste mais la liste des capacités (`CapacitesPlugin`), celle que l'accord
// enregistre : chacune est rangée dans un bloc par une règle d'ici, ou part dans `aVerifier`, en clair. Une capacité d'une sorte neuve,
// une commande un peu bizarre, un en-tête inconnu : sans règle, « à vérifier ». On n'ajoute une règle que pour ce que ses mots disent
// vraiment (une serrure citée dans le corps d'une commande « lampe » ne se range pas sous « lampes »).
//
// Aucun mot d'un bloc ne vient du plugin. Ses textes (nom d'une commande, texte d'un bouton, libellé d'un jeton) ne paraissent que dans
// `aVerifier` ; un bloc ne cite de lui que des faits qui ne mentent pas : un site, un programme, un fichier.

struct AccordRegroupe: Equatable, Sendable {
    enum Genre: String, CaseIterable, Sendable { case lit, pilote, confirme, rien }

    struct Bloc: Equatable, Sendable, Identifiable {
        let genre: Genre
        let titre: String
        let phrases: [String]
        /// Les capacités que ce bloc couvre, telles que l'accord les enregistre.
        let capacites: [String]
        var id: Genre { genre }
    }

    struct AVerifier: Equatable, Sendable, Identifiable {
        /// La capacité en clair, entière. Elle porte des textes du plugin : à poser en `Text(verbatim:)`.
        let phrase: String
        /// Pour une commande : partira-t-elle au toucher, ou l'app demandera-t-elle ?
        let depart: String?
        let capacite: String
        var id: String { capacite }
    }

    let blocs: [Bloc]
    /// À montrer en orange, au-dessus du détail. Vide pour la plupart des plugins.
    let aVerifier: [AVerifier]
    /// Un programme lancé avec les droits de la personne : aucun bloc ne rassure.
    let tourneAvecTesDroits: Bool
    /// « Le détail technique : 2 lectures, 12 commandes ».
    let titreDuDetail: String

    func bloc(_ g: Genre) -> Bloc? { blocs.first { $0.genre == g } }

    // MARK: Les faits qu'une capacité prouve

    enum Site: Hashable, Sendable {
        case ecrit(String)
        /// La clé d'un réglage de type adresse.
        case choisi(String)

        var ecrit: String? { if case .ecrit(let h) = self { h } else { nil } }
        var choisi: String? { if case .choisi(let c) = self { c } else { nil } }
    }

    private enum Fait: Hashable {
        case programme(String), fichier(String), lu(Site), boite, ecoute, morceauLu, sourceDeMusique, compte(String), connexion(String)
        case pilote(DomaineCommande), piloteUnePorte, ordresVers(Site), ouvreSite(String), ouvreApp(String), musique
        case confirme(DomaineCommande), jeton(Site)
        /// Dit par la phrase d'une autre capacité (le bouton d'une commande déjà rangée, un en-tête d'usage).
        case compagnon(Genre)

        var genre: Genre {
            switch self {
            case .programme, .fichier, .lu, .ecoute, .morceauLu, .sourceDeMusique, .compte, .connexion, .jeton: .lit
            case .pilote, .piloteUnePorte, .ordresVers, .ouvreSite, .ouvreApp, .musique: .pilote
            case .confirme: .confirme
            case .boite: .rien
            case .compagnon(let g): g
            }
        }

        var programme: String? { if case .programme(let p) = self { p } else { nil } }
        var fichier: String? { if case .fichier(let p) = self { p } else { nil } }
        var siteLu: Site? { if case .lu(let s) = self { s } else { nil } }
        var siteDuJeton: Site? { if case .jeton(let s) = self { s } else { nil } }
        var siteDesOrdres: Site? { if case .ordresVers(let s) = self { s } else { nil } }
        var siteOuvert: String? { if case .ouvreSite(let s) = self { s } else { nil } }
        var appOuverte: String? { if case .ouvreApp(let a) = self { a } else { nil } }
        var compte: String? { if case .compte(let n) = self { n } else { nil } }
        var connexion: String? { if case .connexion(let s) = self { s } else { nil } }
        var famillePilotee: DomaineCommande? { if case .pilote(let d) = self { d } else { nil } }
        var familleConfirmee: DomaineCommande? { if case .confirme(let d) = self { d } else { nil } }
    }

    // MARK: Calcul

    /// `parolesPermises` : l'app cherche-t-elle les paroles de ce que joue le mur ?
    static func calculer(_ m: ManifestePlugin, parolesPermises: Bool = true) -> AccordRegroupe {
        let rangeur = Rangeur(m)
        var faits: [(capacite: String, faits: [Fait])] = [], aVerifier: [AVerifier] = []
        for c in CapacitesPlugin(manifeste: m).elements {
            if let f = rangeur.ranger(c), !f.isEmpty { faits.append((c, f)); continue }
            let commande = c.hasPrefix("commande:") ? m.commandes.first { rangeur.apres(c, "commande:\($0.id) ") != nil } : nil
            aVerifier.append(AVerifier(phrase: PlanApprobationPlugin.visible(CapacitesPlugin.phrase(c)),
                                       depart: commande.map(PlanApprobationPlugin.depart), capacite: c))
        }
        let tous = Set(faits.flatMap(\.faits))
        let exec = if case .exec = m.transport { true } else { false }
        var blocs: [Bloc] = []
        for g in Genre.allCases {
            guard let (titre, phrases) = texte(g, tous, m, lus: rangeur.lus, reserve: Reserve(aVerifier.map(\.capacite)), exec: exec,
                                                paroles: parolesPermises) else { continue }
            blocs.append(Bloc(genre: g, titre: titre, phrases: phrases,
                              capacites: faits.filter { $0.faits.contains { $0.genre == g } }.map(\.capacite)))
        }
        return AccordRegroupe(blocs: blocs, aVerifier: aVerifier, tourneAvecTesDroits: exec, titreDuDetail: detail(m))
    }

    // MARK: Ranger une capacité

    private struct Rangeur {
        let m: ManifestePlugin
        let lus: Set<Site>
        /// Ce que fait chaque commande qu'on sait dire ; une commande absente d'ici est « à vérifier », et tout ce qui la décrit avec.
        let commandes: [String: [Fait]]

        init(_ m: ManifestePlugin) {
            self.m = m
            var lus: Set<Site> = []
            switch m.transport {
            case .http(let url): if let s = Self.site(url, m) { lus.insert(s) }
            case .wasm(_, let hotes):
                lus.formUnion(hotes.map(Site.ecrit))
                lus.formUnion(m.reglages.filter { $0.type == .adresse }.map { .choisi($0.cle) })
            case .exec, .file: break
            }
            self.lus = lus
            commandes = Dictionary(m.commandes.compactMap { c in Self.commande(c, m, lus: lus).map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
        }

        func apres(_ s: String, _ prefixe: String) -> String? {
            // En octets : Swift confond deux écritures du même accent.
            s.utf8.starts(with: prefixe.utf8) ? String(decoding: s.utf8.dropFirst(prefixe.utf8.count), as: UTF8.self) : nil
        }

        func ranger(_ c: String) -> [Fait]? {
            if let p = apres(c, "lance:") { return [.programme(p)] }
            if let p = apres(c, "lit:fichier:") { return [.fichier(p)] }
            if let p = apres(c, "lit:site:") { return [.lu(.ecrit(p))] }
            if let p = apres(c, "lit:adresse:") { return [.lu(.choisi(p))] }
            if let p = apres(c, "lit:point:") { return p == PointsPlugin.musiqueSource ? [.morceauLu] : nil }
            if let p = apres(c, "lit:") {
                // Un webhook s'actionne aussi en le lisant.
                guard let s = Self.site(p, m), !p.lowercased().contains("webhook"), !p.contains("%") else { return nil }
                return [.lu(s)]
            }
            if apres(c, "boite:") != nil { return [.boite] }
            if let p = apres(c, "ouvre:app:") { return [.ouvreApp(p)] }
            if let p = apres(c, "ouvre:https://") ?? apres(c, "ouvre:http://") { return [.ouvreSite(p)] }
            if let p = apres(c, "jeton:") { return jeton(p) }
            if let p = apres(c, "remplit:") { return p == PointsPlugin.musiqueSource ? [.sourceDeMusique] : nil }
            if let p = apres(c, "commande:point:") { return p == PointsPlugin.musiqueSource ? [.musique] : nil }
            if let p = apres(c, "connecteur:") {
                return RegistreConnecteurs.duCoeur.contains { $0.id.rawValue == p } ? [.compte(PrixUnite.nomConnecteur(IdConnecteur(p)))] : nil
            }
            if let p = apres(c, "connexion:") { return connexion(p) }
            if apres(c, "ecoute:") != nil { return ecoute() }
            if let p = apres(c, "lecture:") { return lecture(p) }
            if let p = apres(c, "entete:") { return entete(p) }
            if let p = apres(c, "defaut:") { return defaut(p) }
            // Ce qui décrit une commande suit la commande.
            for (prefixe, fin) in [("commande:", " "), ("libelle:", " "), ("borne:", ":"), ("pilote:", ":")] {
                guard let p = apres(c, prefixe) else { continue }
                guard let com = m.commandes.first(where: { apres(p, $0.id + fin) != nil }), let faits = commandes[com.id] else { return nil }
                if prefixe == "commande:" { return faits }
                return Set(faits.map(\.genre)).map { .compagnon($0) }
            }
            return nil
        }

        private func jeton(_ p: String) -> [Fait]? {
            guard let fleche = p.range(of: "->") else { return nil }
            let vers = String(p[fleche.upperBound...])
            let site: Site = apres(vers, SecretPlugin.prefixeAdresse).map { .choisi($0) } ?? .ecrit(vers)
            // Vers un site que rien d'autre ne nomme, à quoi sert-il ?
            return lus.contains(site) || commandes.values.contains { $0.contains(.ordresVers(site)) } ? [.jeton(site)] : nil
        }

        private func connexion(_ p: String) -> [Fait]? {
            for s in m.secrets {
                guard let o = s.oauth2, let chez = Self.hote(o.autorisation) else { continue }
                if p == "\(s.nom):autorisation:\(o.autorisation)" { return [.connexion(chez)] }
                if p == "\(s.nom):jeton:\(o.jeton)" { return Self.hote(o.jeton) == chez ? [.compagnon(.lit)] : nil }
            }
            // L'application qui demande et les accès demandés sont des mots du plugin que l'app ne sait pas traduire.
            return nil
        }

        private func ecoute() -> [Fait]? {
            guard let a = m.abonnement, a.type == AbonnementPlugin.typeHomeAssistant else { return nil }
            let site: Site = switch a.hote {
            case .site(let s): .ecrit(s)
            case .adresse(let cle): .choisi(cle)
            }
            return lus.contains(site) ? [.ecoute] : nil
        }

        private func lecture(_ p: String) -> [Fait]? {
            guard let l = m.lectures.first(where: { apres(p, $0.id + " ") != nil }), let site = Self.site(l.url, m), lus.contains(site) else { return nil }
            switch l.methode {
            case .get: return l.url.lowercased().contains("webhook") || l.url.contains("%") ? nil : [.lu(site)]
            // Un POST part tout seul et peut agir. Le seul qu'on sache sans effet : le modèle de Home Assistant.
            case .post: return Self.chemin(l.url) == "/api/template" ? [.lu(site)] : nil
            }
        }

        private func entete(_ p: String) -> [Fait]? {
            if let e = apres(p, "transport ") { return Self.enteteConnu(e) ? [.compagnon(.lit)] : nil }
            if let q = apres(p, "lecture:"), let l = m.lectures.first(where: { apres(q, $0.id + " ") != nil }), let e = apres(q, l.id + " ") {
                return Self.enteteConnu(e) ? [.compagnon(.lit)] : nil
            }
            if let q = apres(p, "commande:"), let c = m.commandes.first(where: { apres(q, $0.id + " ") != nil }), let faits = commandes[c.id] {
                return Set(faits.map(\.genre)).map { .compagnon($0) }
            }
            return nil
        }

        /// La valeur qui part quand un réglage est laissé vide. Dans une commande elle peut désigner un appareil : en clair.
        private func defaut(_ p: String) -> [Fait]? {
            let dansUneCommande = m.commandes.contains { c in
                CapacitesPlugin.reglagesAuDefautCites(url: c.url, corps: c.corps, entetes: c.entetes, m).contains { apres(p, $0.cle + " ") != nil }
            }
            return dansUneCommande ? nil : [.compagnon(.lit)]
        }

        // MARK: Une commande

        /// Les familles qu'une commande touche, et si l'app demandera. `nil` : on ne sait pas le dire en mots.
        static func commande(_ c: CommandePlugin, _ m: ManifestePlugin, lus: Set<Site>) -> [Fait]? {
            guard let site = site(c.url, m), let chemin = chemin(c.url), c.entetes.allSatisfy({ enteteConnu("\($0.key): \($0.value)") }) else { return nil }
            let mots = chemin.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            // Exactement « /api/services/<famille>/<service> » : la famille du SERVICE dit ce que la commande touche.
            guard mots.count == 5, mots[0].isEmpty, mots[1] == "api", mots[2] == "services", mots[3...].allSatisfy(estUnMot),
                  let famille = DomaineCommande.allCases.first(where: { $0.rawValue == mots[3] }) else { return nil }
            // Une seule famille, la même partout : dans l'adresse, dans ce qui est déclaré, dans tout ce que le corps cite.
            guard c.domaines.allSatisfy({ $0 == famille }), famillesCitees(c).map({ $0.isSubset(of: [famille.rawValue]) }) == true else { return nil }
            var faits: [Fait]
            switch CibleSensible.depart(de: c) {
            case .demande: faits = [.confirme(famille)]
            case .direct: faits = [.pilote(famille)]
            case .directPeutEtreUnePorte: faits = [.pilote(famille), .piloteUnePorte]
            }
            if !lus.contains(site) { faits.append(.ordresVers(site)) }
            return faits
        }

        /// Les familles d'appareils écrites dans le corps (`lock.entree` → « lock »). `nil` : le corps n'est pas lisible à coup sûr.
        private static func famillesCitees(_ c: CommandePlugin) -> Set<String>? {
            guard let corps = c.corpsEcrit else { return [] }
            guard corps.utf8.allSatisfy({ $0 < 0x80 }), !corps.contains("\\") else { return nil }
            let sansGabarit = corps.replacing(#/\{(?:element|reglage|valeur)\.[^{}]*\}/#, with: "")
            return Set(sansGabarit.lowercased().matches(of: #/([a-z_][a-z0-9_]*)\s*\.\s*[a-z0-9_]/#).map { String($0.1) })
        }

        private static func estUnMot(_ s: String) -> Bool {
            !s.isEmpty && s.utf8.allSatisfy { (0x61...0x7A).contains($0) || $0 == UInt8(ascii: "_") }
        }

        /// Les en-têtes d'usage : qui l'on est, ce qu'on accepte. Tout autre peut changer ce que fait la requête.
        static func enteteConnu(_ e: String) -> Bool {
            guard let i = e.firstIndex(of: ":") else { return false }
            let valeur = e[e.index(after: i)...].trimmingCharacters(in: .whitespaces)
            switch e[..<i].lowercased() {
            case "accept", "accept-language": return true
            // Le jeton de la personne, seul ou derrière son type (« Bearer »). Une clé écrite d'avance n'est pas la sienne.
            case "authorization", "x-api-key": return valeur.wholeMatch(of: #/(?:[A-Za-z]+ )?\{secret\.[a-z0-9_]+\}/#) != nil
            default: return false
            }
        }

        // MARK: Une adresse du manifeste

        /// Le site : écrit, ou choisi par la personne.
        static func site(_ url: String, _ m: ManifestePlugin) -> Site? {
            let debut: Substring? = url.hasPrefix(ReglagePlugin.prefixeJeton) ? url[...] : url.range(of: "://").map { url[$0.upperBound...] }
            guard let debut else { return nil }
            if debut.hasPrefix(ReglagePlugin.prefixeJeton) {
                let cles = GabaritPlugin.cles(dans: String(debut.prefix { $0 != "}" }) + "}")
                guard let cle = cles.first, m.reglages.contains(where: { $0.cle == cle && $0.type == .adresse }) else { return nil }
                return .choisi(cle)
            }
            guard case .success(let a) = AdresseReglage.normaliser(String(debut.prefix { !"/?#".contains($0) })) else { return nil }
            return .ecrit(a.ecriture)
        }

        /// Ce qui suit le site, sans gabarit, ni requête, ni caractère encodé ; `nil` sinon.
        static func chemin(_ url: String) -> String? {
            let reste: Substring
            if url.hasPrefix(ReglagePlugin.prefixeJeton) {
                reste = url.drop { $0 != "}" }.dropFirst()
            } else {
                guard let r = url.range(of: "://") else { return nil }
                reste = url[r.upperBound...].drop { $0 != "/" }
            }
            return reste.contains { "{}?#%\\".contains($0) } ? nil : String(reste)
        }

        static func hote(_ url: String) -> String? { URLComponents(string: url)?.host.flatMap { $0.isEmpty ? nil : $0 } }
    }

    // MARK: Ce que les phrases ont le droit de promettre

    /// Ce qui est parti « à vérifier » : un « seulement » d'un bloc serait faux à cause de lui.
    private struct Reserve {
        let vide: Bool
        /// Une lecture que l'app ne sait pas dire.
        let lecture: Bool
        /// Un jeton qui part vers un site que rien d'autre ne nomme.
        let jeton: Bool

        init(_ capacites: [String]) {
            vide = capacites.isEmpty
            lecture = capacites.contains { c in ["lit:", "lecture:", "ecoute:"].contains { c.hasPrefix($0) } }
            jeton = capacites.contains { $0.hasPrefix("jeton:") }
        }
    }

    /// Les sortes de capacité connues, et ce que chacune interdit de dire. Une sorte absente d'ici interdit TOUT : on ne promet rien sur
    /// ce qu'on ne connaît pas.
    private static let interdits: [(sorte: String, fichiers: Bool, programmes: Bool, sites: Bool)] = [
        ("lance:", true, true, true), ("lit:fichier:", true, false, false), ("ouvre:app:", false, true, false),
        // Le compte et la musique : l'app parle à leur service, que le bloc ne nomme pas.
        ("connecteur:", false, false, true), ("commande:point:", false, false, true),
        ("lit:", false, false, false), ("lecture:", false, false, false), ("ecoute:", false, false, false), ("boite:", false, false, false),
        ("ouvre:https://", false, false, false), ("ouvre:http://", false, false, false), ("jeton:", false, false, false),
        ("connexion:", false, false, false), ("commande:", false, false, false), ("libelle:", false, false, false),
        ("borne:", false, false, false), ("pilote:", false, false, false), ("entete:", false, false, false), ("defaut:", false, false, false),
        // Une source de musique : l'app cherche les paroles de ce qu'elle joue, chez un autre site.
        ("remplit:", false, false, true),
    ]

    /// Ce que le plugin ne peut PAS faire, d'après ses seules capacités : c'est l'app qui lit, envoie et ouvre, et elle s'y tient.
    /// `aVerifier` : une capacité qu'on ne sait pas dire peut viser un site qu'aucun bloc ne nomme.
    static func limites(_ capacites: [String], aVerifier: Bool, nommeUnSite: Bool) -> [String] {
        var fichiers = true, programmes = true, sites = !aVerifier
        for c in capacites {
            guard let i = interdits.first(where: { c.hasPrefix($0.sorte) }) else { return [] }
            if i.fichiers { fichiers = false }
            if i.programmes { programmes = false }
            if i.sites { sites = false }
        }
        return [fichiers ? L("Ne lit pas tes fichiers.") : nil, programmes ? L("Ne lance aucun programme.") : nil,
                sites ? (nommeUnSite ? L("Ne parle à aucun autre site.") : L("Ne parle à aucun site.")) : nil].compactMap { $0 }
    }

    /// Une lecture peut-elle commander quelque chose ? Avec une clé, sur le réseau de la maison, ou quand le module choisit lui-même ses
    /// adresses : un appareil qui s'allume par une simple adresse n'est pas une rareté.
    private static func lirePeutAgir(_ m: ManifestePlugin, _ lus: Set<Site>) -> Bool {
        guard !lus.isEmpty else { return false }
        if case .wasm = m.transport { return true }
        return !m.secretsDeLecture.isEmpty || lus.contains { $0.choisi != nil || $0.ecrit.map(deLaMaison) == true }
    }

    private static func deLaMaison(_ site: String) -> Bool {
        let nom = site.split(separator: ":").first.map(String.init) ?? site
        if !nom.contains(".") || ["lan", "home", "internal", "arpa"].contains(String(nom.split(separator: ".").last ?? "")) { return true }
        if case .success(let a) = AdresseReglee.lire(site) { return a.protocole == .http }
        return true
    }

    // MARK: Les phrases

    private static func texte(_ g: Genre, _ f: Set<Fait>, _ m: ManifestePlugin, lus: Set<Site>, reserve: Reserve, exec: Bool, paroles: Bool)
        -> (String, [String])? {
        switch g {
        case .lit: exec ? programme(f, m, reserve: reserve, paroles: paroles) : lecture(f, m, lus: lus, reserve: reserve, paroles: paroles)
        case .pilote: pilotage(f, m)
        case .confirme: confirmation(f, m)
        case .rien: exec ? nil : rien(f, m, reserve: reserve)
        }
    }

    private static func programme(_ f: Set<Fait>, _ m: ManifestePlugin, reserve: Reserve, paroles: Bool) -> (String, [String]) {
        let programmes = f.compactMap(\.programme).map(cheminEnMots).sorted()
        return (L("Lance un programme sur ton Mac, \(cadence(m.relectureSecondes))"),
                [L("Il tourne avec tes droits : il peut lire et changer tes fichiers, et aller sur Internet. Ajoute-le seulement si tu fais confiance à qui l'a écrit.")]
                    + programmes.map { L("Le programme : \($0)") } + enPlus(f, m, reserve: reserve, paroles: paroles))
    }

    private static func lecture(_ f: Set<Fait>, _ m: ManifestePlugin, lus tousLesLus: Set<Site>, reserve: Reserve, paroles: Bool)
        -> (String, [String]) {
        let rythme = cadence(m.relectureSecondes)
        let fichiers = f.compactMap(\.fichier).map(cheminEnMots).sorted()
        let lus = Set(f.compactMap(\.siteLu))
        let ecrits = sitesEcrits(lus), choisis = clesChoisies(lus)
        let maison = f.contains(.ecoute) || f.contains { $0.famillePilotee != nil || $0.familleConfirmee != nil }
        var phrases: [String] = []
        let titre: String
        if !fichiers.isEmpty {
            titre = L("Lit un fichier de ton Mac, \(rythme)")
            phrases = fichiers.map { L("Seulement celui-ci : \($0)") }
        } else if !choisis.isEmpty {
            titre = maison ? L("Lit ta maison, \(rythme)") : choisis.count == 1 ? L("Lit le site que tu choisis, \(rythme)") : L("Lit les sites que tu choisis, \(rythme)")
            let ici = reserve.lecture ? L("Et ce qui est à vérifier, juste en dessous.") : choisis.count == 1
                ? L("Seulement à l'adresse que tu donneras à l'étape suivante.") : L("Seulement aux adresses que tu donneras à l'étape suivante.")
            phrases.append(ecrits.isEmpty ? ici : L("À l'adresse que tu donneras à l'étape suivante, et sur \(liste(ecrits))."))
            // Une adresse proposée d'avance est le choix du plugin, pas celui de la personne.
            for r in m.reglages where choisis.contains(r.cle) {
                if let d = r.defaut { phrases.append(L("Si tu n'écris pas d'adresse, ce sera « \(PlanApprobationPlugin.visible(d.enTexte)) ».")) }
            }
        } else if !ecrits.isEmpty {
            titre = ecrits.count == 1 ? L("Lit « \(ecrits[0]) », \(rythme)") : L("Lit \(ecrits.count) sites, \(rythme)")
            // Le nombre de sites se dit dans le titre : leurs noms, toujours ici.
            if ecrits.count > 1 { phrases.append(reserve.lecture ? "\(liste(ecrits))." : L("Seulement \(liste(ecrits)).")) }
            if reserve.lecture { phrases.append(L("Et ce qui est à vérifier, juste en dessous.")) } else if ecrits.count == 1 { phrases.append(L("Seulement ce site.")) }
        } else if reserve.lecture {
            titre = L("Ce qu'il lit est à vérifier")
            phrases.append(L("C'est écrit en clair, juste en dessous."))
        } else {
            titre = L("Ne lit aucun site")
        }
        if lirePeutAgir(m, tousLesLus) {
            phrases.append(L("Certains appareils se commandent rien qu'en lisant une adresse. Muro ne peut pas le voir."))
        }
        if tousLesLus.union(f.compactMap(\.siteDesOrdres)).count > 1 { phrases.append(L("Ce qu'il lit sur l'un peut partir vers l'autre.")) }
        return (titre, phrases + enPlus(f, m, reserve: reserve, paroles: paroles))
    }

    /// Ce que le premier bloc dit en plus du site : le jeton, l'écoute, la musique, les comptes.
    private static func enPlus(_ f: Set<Fait>, _ m: ManifestePlugin, reserve: Reserve, paroles: Bool) -> [String] {
        var phrases: [String] = []
        let jetons = Set(f.compactMap(\.siteDuJeton))
        // Un envoi de clé « à vérifier » se lit plus bas : « ne part que vers » serait faux.
        if !jetons.isEmpty, !reserve.jeton {
            let ecrits = sitesEcrits(jetons)
            phrases.append(clesChoisies(jetons).isEmpty ? L("Ta clé ne part que vers \(liste(ecrits)).")
                : ecrits.isEmpty ? L("Ta clé ne part que vers cette adresse.") : L("Ta clé ne part que vers cette adresse et vers \(liste(ecrits))."))
        }
        if f.contains(.ecoute) { phrases.append(L("Il l'écoute aussi en direct, pour changer en même temps qu'elle.")) }
        if f.contains(.morceauLu) { phrases.append(L("Il sait ce que joue ton mur : titre, artiste, album.")) }
        if f.contains(.sourceDeMusique) {
            phrases.append(L("Il peut servir de source de musique. C'est toi qui la choisis."))
            if paroles { phrases.append(L("Le titre et l'artiste servent à chercher les paroles sur lrclib.net.")) }
        }
        for c in f.compactMap(\.compte).sorted() { phrases.append(L("Il se sert de ton compte « \(c) » de Connexions.")) }
        for c in f.compactMap(\.connexion).sorted() { phrases.append(L("Il te demandera de te connecter chez « \(c) ».")) }
        return phrases
    }

    private static func pilotage(_ f: Set<Fait>, _ m: ManifestePlugin) -> (String, [String])? {
        let familles = DomaineCommande.allCases.filter { f.contains(.pilote($0)) }
        var phrases: [String] = []
        if !familles.isEmpty { phrases.append(enumeration(familles)) }
        if f.contains(.musique) { phrases.append(L("La musique du mur : lecture, pause, morceau suivant ou précédent.")) }
        if f.contains(.piloteUnePorte) { phrases.append(L("Une prise ou une ambiance peut commander une porte : l'app ne peut pas le savoir.")) }
        let pilote = !phrases.isEmpty
        let sites = f.compactMap(\.siteOuvert).sorted()
        if !sites.isEmpty { phrases.append(L("Ouvre des pages de \(liste(sites)) dans ton navigateur.")) }
        let apps = f.compactMap(\.appOuverte).map(PlanApprobationPlugin.visible).sorted()
        if !apps.isEmpty { phrases.append(L("Ouvre des applications de ton Mac : \(liste(apps)).")) }
        if pilote { phrases += ordres(f) }
        guard !phrases.isEmpty else { return nil }
        return (pilote ? L("Pilote ce que tu touches") : L("Ouvre ce que tu touches"), phrases)
    }

    private static func confirmation(_ f: Set<Fait>, _ m: ManifestePlugin) -> (String, [String])? {
        let familles = DomaineCommande.allCases.filter { f.contains(.confirme($0)) }
        guard !familles.isEmpty else { return nil }
        let pilote = f.contains { $0.famillePilotee != nil }
        return (L("Te demande confirmation à chaque fois"), [enumeration(familles)] + (pilote ? [] : ordres(f)))
    }

    /// Des ordres qui partent ailleurs que là où le plugin lit : le site se dit.
    private static func ordres(_ f: Set<Fait>) -> [String] {
        let sites = Set(f.compactMap(\.siteDesOrdres)), ecrits = sitesEcrits(sites)
        return (clesChoisies(sites).isEmpty ? [] : [L("Ces ordres partent vers l'adresse que tu donneras à l'étape suivante.")])
            + (ecrits.isEmpty ? [] : [L("Ces ordres partent vers \(liste(ecrits)).")])
    }

    private static func rien(_ f: Set<Fait>, _ m: ManifestePlugin, reserve: Reserve) -> (String, [String])? {
        let nommeUnSite = f.contains { $0.siteLu != nil || $0.siteDesOrdres != nil || $0.connexion != nil || $0.siteOuvert != nil }
        var phrases = limites(CapacitesPlugin(manifeste: m).elements, aVerifier: !reserve.vide, nommeUnSite: nommeUnSite)
        if !reserve.vide { phrases.insert(L("Sauf ce qui est à vérifier, juste en dessous."), at: 0) }
        if !m.secrets.isEmpty { phrases.append(L("Ta clé se range dans le trousseau du Mac.")) }
        return phrases.isEmpty ? nil : (L("Ses limites"), phrases)
    }

    private static func detail(_ m: ManifestePlugin) -> String {
        var lectures = m.lectures.count
        if lectures == 0, m.transport.nom != "exec" { lectures = 1 }
        let l = lectures == 1 ? L("1 lecture") : L("\(lectures) lectures"), c = m.commandes.count == 1 ? L("1 commande") : L("\(m.commandes.count) commandes")
        return switch (lectures, m.commandes.count) {
        case (0, 0): L("Le détail technique")
        case (_, 0): L("Le détail technique : \(l)")
        case (0, _): L("Le détail technique : \(c)")
        default: L("Le détail technique : \(l), \(c)")
        }
    }

    // MARK: Petits mots

    /// Un chemin dans le dossier du plugin, dit sans accolade. Le détail technique garde la forme exacte.
    static func cheminEnMots(_ chemin: String) -> String {
        let visible = PlanApprobationPlugin.visible(chemin), dossier = ManifestePlugin.jetonDossier + "/"
        return visible.hasPrefix(dossier) ? L("\(String(visible.dropFirst(dossier.count))), dans son dossier") : visible
    }

    static func cadence(_ s: Int) -> String {
        switch s {
        case 60: L("toutes les minutes")
        case 900: L("tous les quarts d'heure")
        case 1800: L("toutes les demi-heures")
        case 3600: L("toutes les heures")
        case 86_400: L("une fois par jour")
        case _ where s % 3600 == 0: L("toutes les \(s / 3600) heures")
        case _ where s % 60 == 0: L("toutes les \(s / 60) minutes")
        default: L("toutes les \(s) secondes")
        }
    }

    private static func enumeration(_ familles: [DomaineCommande]) -> String {
        let s = familles.map(\.famille).joined(separator: ", ")
        return s.prefix(1).uppercased() + s.dropFirst() + "."
    }

    private static func liste(_ noms: [String]) -> String { noms.map { L("« \($0) »") }.joined(separator: ", ") }

    private static func sitesEcrits(_ s: Set<Site>) -> [String] {
        s.compactMap(\.ecrit).map(PlanApprobationPlugin.visible).sorted()
    }

    private static func clesChoisies(_ s: Set<Site>) -> [String] {
        s.compactMap(\.choisi).sorted()
    }
}
