import Foundation
import MonitorEngine

// Quand demander à MET Norway, et que montrer entre-temps. Leurs règles : se nommer dans le User-Agent, ne pas redemander avant
// `Expires` (et jamais plus d'une fois en trois heures, trente minutes dans les pays nordiques), renvoyer `If-Modified-Since`,
// ralentir quand le service refuse. La réponse et la date du prochain appel sont sur le disque : relancer l'app ne redemande rien.

actor LecteurMET {
    typealias Reseau = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Ce qui est gardé pour un lieu.
    struct Fiche: Codable, Sendable {
        /// La dernière réponse valable, telle quelle.
        var corps: Data?
        /// Son `Last-Modified`, renvoyé mot pour mot.
        var modifiee: String?
        /// La dernière fois que le service l'a donnée ou confirmée.
        var releve: Date?
        /// Pas d'appel avant cette date.
        var prochaine = Date.distantPast
        /// Les échecs de suite.
        var echecs = 0
        var extremes: PrevisionsMET.Extremes?
    }

    static let adresse = "https://api.met.no/weatherapi/locationforecast/2.0/complete"
    static let delaiReseau: TimeInterval = 10
    /// Au-delà, la carte dit de quand date sa météo ; puis elle ne montre plus rien.
    static let vieille: TimeInterval = 12 * 3600, perdue: TimeInterval = 24 * 3600

    private let agent: String
    private let dossier: URL
    private let reseau: Reseau
    private let maintenant: @Sendable () -> Date
    /// Un petit retard, tiré au sort : tous les murs n'appellent pas à la même seconde.
    private let retard: @Sendable () -> TimeInterval

    private var fiches: [String: Fiche] = [:]
    private var previsions: [String: PrevisionsMET] = [:]
    private var enVol: Set<String> = []

    init(agent: String, dossier: URL, reseau: @escaping Reseau, maintenant: @escaping @Sendable () -> Date = { Date() },
         retard: @escaping @Sendable () -> TimeInterval = { .random(in: 0...300) }) {
        self.agent = agent; self.dossier = dossier; self.reseau = reseau; self.maintenant = maintenant; self.retard = retard
    }

    /// Deux décimales, environ un kilomètre : assez pour la météo, et le lieu exact ne part pas.
    static func coordonnees(_ lieu: LieuMeteo) -> (lat: String, lon: String) {
        (String(format: "%.2f", lieu.latitude), String(format: "%.2f", lieu.longitude))
    }

    /// Les pays nordiques ont un modèle relu chaque heure ; ailleurs, le service demande trois heures.
    static func intervalle(_ lieu: LieuMeteo) -> TimeInterval {
        (54...72).contains(lieu.latitude) && (4...32).contains(lieu.longitude) ? 30 * 60 : 3 * 3600
    }

    /// 15 min, 30, 60, puis trois heures au plus.
    static func attente(apres echecs: Int) -> TimeInterval { min(3 * 3600, 15 * 60 * pow(2, Double(echecs - 1))) }

    // MARK: Lire

    func lire(_ lieu: LieuMeteo) async -> WeatherInfo {
        let (lat, lon) = Self.coordonnees(lieu)
        let cle = "\(lat)_\(lon)"
        if fiches[cle] == nil {
            let gardee = (try? Data(contentsOf: fichier(cle))).flatMap { try? JSONDecoder().decode(Fiche.self, from: $0) }
            fiches[cle] = gardee ?? Fiche()
            previsions[cle] = gardee?.corps.flatMap(PrevisionsMET.init)
        }
        // Avant de remplacer la réponse : la suivante commence à l'heure en cours, elle ne sait plus rien du matin.
        noterLesExtremes(cle, lieu)
        if maintenant() >= fiches[cle]!.prochaine, enVol.insert(cle).inserted {
            await demander(cle, lieu, lat: lat, lon: lon)
            enVol.remove(cle)
            noterLesExtremes(cle, lieu)
            enregistrer(cle)
        }
        return montrer(fiches[cle]!, previsions[cle], lieu)
    }

    private func noterLesExtremes(_ cle: String, _ lieu: LieuMeteo) {
        guard let p = previsions[cle] else { return }
        let extremes = p.extremes(fiches[cle]!.extremes, lieu: lieu, maintenant: maintenant())
        guard extremes != fiches[cle]!.extremes else { return }
        fiches[cle]!.extremes = extremes
        enregistrer(cle)
    }

    private func montrer(_ f: Fiche, _ p: PrevisionsMET?, _ lieu: LieuMeteo) -> WeatherInfo {
        let date = maintenant()
        guard let p, let releve = f.releve, date.timeIntervalSince(releve) < Self.perdue else {
            return WeatherInfo(icon: "icloud.slash", temp: "—", place: lieu.nom, avis: L("Pas de réponse"))
        }
        var m = p.meteo(lieu: lieu, maintenant: date, extremes: f.extremes)
        if date.timeIntervalSince(releve) >= Self.vieille { m.avis = Self.avis(releve, maintenant: date) }
        return m
    }

    /// « Météo de ce matin, 07:12 ». L'heure est celle de la personne, pas celle du lieu.
    static func avis(_ releve: Date, maintenant: Date, calendrier: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Traduction.locale
        f.calendar = calendrier
        f.timeZone = calendrier.timeZone
        f.dateStyle = .none
        f.timeStyle = .short
        let heure = f.string(from: releve)
        guard calendrier.isDate(releve, inSameDayAs: maintenant) else { return L("Météo d'hier, \(heure)") }
        return calendrier.component(.hour, from: releve) < 12 ? L("Météo de ce matin, \(heure)") : L("Météo de \(heure)")
    }

    // MARK: Demander

    static func requete(lat: String, lon: String, agent: String, modifiee: String?) -> URLRequest {
        var r = URLRequest(url: URL(string: "\(adresse)?lat=\(lat)&lon=\(lon)")!)
        r.timeoutInterval = delaiReseau
        // Notre fichier est le seul cache : celui du système répondrait à notre place.
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.httpShouldHandleCookies = false
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        // Sans cela, le système ajoute les langues de la personne.
        r.setValue("*", forHTTPHeaderField: "Accept-Language")
        if let modifiee { r.setValue(modifiee, forHTTPHeaderField: "If-Modified-Since") }
        return r
    }

    private func demander(_ cle: String, _ lieu: LieuMeteo, lat: String, lon: String) async {
        let f = fiches[cle]!
        // Sans réponse gardée, rien à confirmer : il faut le corps entier.
        let r = Self.requete(lat: lat, lon: lon, agent: agent, modifiee: previsions[cle] == nil ? nil : f.modifiee)
        do {
            let (donnees, reponse) = try await reseau(r)
            let http = reponse as? HTTPURLResponse
            switch http?.statusCode {
            case 304 where previsions[cle] != nil:
                reussir(cle, lieu, http)
            case 200?, 203?:
                guard let p = PrevisionsMET(donnees) else { echouer(cle); return }
                previsions[cle] = p
                fiches[cle]!.corps = donnees
                fiches[cle]!.modifiee = http?.value(forHTTPHeaderField: "Last-Modified")
                reussir(cle, lieu, http)
            default:
                echouer(cle)
            }
        } catch {
            // Hors ligne, le service n'a rien reçu : on réessaie dès que le réseau revient, sans compter un échec.
            if Self.horsLigne(error) { fiches[cle]!.prochaine = maintenant().addingTimeInterval(60) } else { echouer(cle) }
        }
    }

    private func reussir(_ cle: String, _ lieu: LieuMeteo, _ http: HTTPURLResponse?) {
        let date = maintenant()
        let expire = http?.value(forHTTPHeaderField: "Expires").flatMap(Self.date) ?? date
        fiches[cle]!.releve = date
        fiches[cle]!.echecs = 0
        fiches[cle]!.prochaine = max(expire, date.addingTimeInterval(Self.intervalle(lieu))).addingTimeInterval(retard())
    }

    private func echouer(_ cle: String) {
        fiches[cle]!.echecs += 1
        fiches[cle]!.prochaine = maintenant().addingTimeInterval(Self.attente(apres: fiches[cle]!.echecs))
    }

    static func horsLigne(_ erreur: Error) -> Bool {
        switch (erreur as? URLError)?.code {
        case .notConnectedToInternet?, .cannotFindHost?, .dnsLookupFailed?, .dataNotAllowed?: true
        default: false
        }
    }

    /// « Thu, 24 Dec 2026 12:03:06 GMT ».
    static func date(_ entete: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .gmt
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.date(from: entete)
    }

    // MARK: Disque

    private func fichier(_ cle: String) -> URL { dossier.appending(path: "\(cle).json") }

    /// Une écriture ratée ne coûte qu'un appel de plus au prochain lancement : elle ne prive pas le mur de sa météo.
    private func enregistrer(_ cle: String) {
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try? JSONEncoder().encode(fiches[cle]!).write(to: fichier(cle), options: .atomic)
    }
}

extension FournisseurMeteo {
    /// MET Norway, libre même dans une app vendue, et les villes de GeoNames. `agent` : le nom et l'adresse que MET Norway demande.
    public static func metNorway(agent: String) -> FournisseurMeteo {
        let lecteur = LecteurMET(agent: agent, dossier: IdentiteProduit.courante.dossierSupport.appending(path: "Meteo"),
                                 reseau: { try await URLSession.shared.data(for: $0) })
        let licence = Credit.Lien(titre: "CC BY 4.0", adresse: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
        return FournisseurMeteo(
            // Chaque minute, sans réseau : l'heure en cours avance dans la réponse gardée.
            lire: { await lecteur.lire($0) }, periode: 60, pluieEnMillimetres: true, geocodage: .villesEmbarquees,
            credits: [Credit(phrase: L("Prévisions de MET Norway, licence CC BY 4.0"),
                             liens: [.init(titre: "MET Norway", adresse: URL(string: "https://www.met.no/en")!), licence]),
                      Credit(phrase: L("Villes de GeoNames, licence CC BY 4.0"),
                             liens: [.init(titre: "GeoNames", adresse: URL(string: "https://www.geonames.org/")!), licence])],
            mentionImage: L("Météo : MET Norway, CC BY 4.0"))
    }
}
