// LectureCatalogue.swift
//
// Lire l'index du catalogue (PLAN §5, V5 ; décision 6 du brief) :
//
//  - au plus UNE lecture du réseau par jour en tâche de fond (`RaisonLecture.quotidienne`), et une à l'OUVERTURE de la
//    galerie (`ouverture`), elle-même espacée de 10 minutes au moins : rouvrir la page dix fois ne fait pas dix requêtes ;
//  - hors ligne (ou serveur en panne) : la dernière copie SIGNÉE gardée sur disque, RE-VÉRIFIÉE à chaque lecture (une copie
//    dont la signature ne passe plus, parce que le fichier a été retouché ou que la clé a été retirée de l'application, est
//    JETÉE, jamais montrée) ;
//  - un index reçu dont la signature ne passe pas, ou plus ancien que la copie gardée (`genere`), est ignoré : la copie reste ;
//  - catalogue non publié (`ConfigurationCatalogue.estPublie` faux) : AUCUNE requête, aucune copie relue.
//
// Le téléchargement est injecté (`TelechargeurCatalogue`) : les épreuves passent un faux (aucune requête réelle), l'app le
// vrai (`TelechargementCatalogue.reel`).

import Foundation

/// Télécharge une adresse, en `plafond` octets au plus.
public typealias TelechargeurCatalogue = @Sendable (URL, Int) async -> Result<Data, ErreurCatalogue>

public enum RaisonLecture: String, Sendable {
    /// La lecture de fond : au plus une par jour.
    case quotidienne
    /// La galerie s'ouvre : une lecture, si la précédente a plus de 10 minutes.
    case ouverture
}

/// Quand lire le réseau. Pur.
public enum PolitiqueLectureCatalogue {
    public static let intervalleQuotidien: TimeInterval = 86_400
    public static let intervalleOuverture: TimeInterval = 600

    /// `derniereTentative` : la dernière requête PARTIE (réussie ou non) : une panne ne fait pas réessayer en boucle.
    public static func doitLire(_ raison: RaisonLecture, derniereTentative: Date?, maintenant: Date) -> Bool {
        guard let d = derniereTentative else { return true }
        let ecart = maintenant.timeIntervalSince(d)
        // Une horloge remise en arrière (ou un fichier d'état écrit « dans le futur ») ne bloque pas la lecture pour toujours.
        if ecart < 0 { return true }
        switch raison {
        case .quotidienne: return ecart >= intervalleQuotidien
        case .ouverture: return ecart >= intervalleOuverture
        }
    }
}

/// Ce que la galerie reçoit.
public struct ResultatLectureCatalogue: Equatable, Sendable {
    public enum Etat: Equatable, Sendable {
        /// Pas d'adresse ou pas de clé : rien n'a été demandé à personne.
        case nonPublie
        /// Un index signé, vérifié.
        case lu(IndexCatalogue)
        /// Aucun index valable : ni le réseau, ni une copie.
        case indisponible
    }

    public let etat: Etat
    /// L'index montré est la copie gardée (hors ligne, ou lecture pas encore due).
    public let depuisCopie: Bool
    /// L'instant de la dernière lecture RÉUSSIE du réseau.
    public let luLe: Date?
    /// Ce qui ne va pas, en une phrase (hors ligne, signature refusée…) ; nil si tout va bien.
    public let avertissement: String?

    public init(etat: Etat, depuisCopie: Bool = false, luLe: Date? = nil, avertissement: String? = nil) {
        self.etat = etat; self.depuisCopie = depuisCopie; self.luLe = luLe; self.avertissement = avertissement
    }

    public static let nonPublie = ResultatLectureCatalogue(etat: .nonPublie)
}

// MARK: - La copie gardée

/// La dernière copie SIGNÉE de l'index, et le carnet des lectures, dans un dossier à part (Application Support du produit).
public struct CacheCatalogue: Sendable {
    public let dossier: URL

    public init(dossier: URL) { self.dossier = dossier }

    /// `<Application Support du produit>/catalogue`.
    public static func parDefaut() -> CacheCatalogue {
        CacheCatalogue(dossier: IdentiteProduit.courante.dossierSupport.appending(path: "catalogue", directoryHint: .isDirectory))
    }

    var urlIndex: URL { dossier.appending(path: "index.json") }
    var urlSignature: URL { dossier.appending(path: "index.json.sig") }
    var urlCarnet: URL { dossier.appending(path: "lectures.json") }

    /// Le carnet : quand la dernière requête est partie, quand la dernière a réussi.
    public struct Carnet: Codable, Equatable, Sendable {
        public var derniereTentative: Date?
        public var derniereReussite: Date?
        public init(derniereTentative: Date? = nil, derniereReussite: Date? = nil) {
            self.derniereTentative = derniereTentative; self.derniereReussite = derniereReussite
        }
    }

    public func carnet() -> Carnet {
        guard let d = try? Data(contentsOf: urlCarnet), d.count < 4096 else { return Carnet() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode(Carnet.self, from: d)) ?? Carnet()
    }

    public func noter(_ c: Carnet) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(c) else { return }
        try? creerDossier()
        try? d.write(to: urlCarnet, options: .atomic)
    }

    /// La copie gardée, RE-VÉRIFIÉE avec les clés d'aujourd'hui. nil : aucune copie. Une copie qui ne passe plus est jetée.
    public func relire(cles: [CleCatalogue]) -> Result<IndexCatalogue, ErreurCatalogue>? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: urlIndex.path) || fm.fileExists(atPath: urlSignature.path) else { return nil }
        guard let index = try? Data(contentsOf: urlIndex), index.count <= IndexCatalogue.tailleMax,
              let signature = try? Data(contentsOf: urlSignature) else {
            jeter()
            return .failure(ErreurCatalogue(.signatureIllisible, "copie gardée incomplète"))
        }
        switch SignatureCatalogue.verifier(index: index, signature: signature, cles: cles) {
        case .failure(let e):
            jeter()
            return .failure(e)
        case .success:
            do { return .success(try IndexCatalogue.depuis(json: index)) } catch {
                jeter()
                return .failure(error)
            }
        }
    }

    /// Garde une copie DÉJÀ vérifiée. La signature d'abord : une interruption entre les deux écritures laisse une paire qui
    /// ne se vérifie pas, donc jetée à la prochaine lecture, jamais une copie crue à tort.
    public func garder(index: Data, signature: Data) throws {
        try creerDossier()
        try signature.write(to: urlSignature, options: .atomic)
        try index.write(to: urlIndex, options: .atomic)
    }

    public func jeter() {
        try? FileManager.default.removeItem(at: urlIndex)
        try? FileManager.default.removeItem(at: urlSignature)
    }

    private func creerDossier() throws {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

// MARK: - La lecture

public struct LecteurCatalogue: Sendable {
    public let configuration: ConfigurationCatalogue
    public let cache: CacheCatalogue
    let telecharger: TelechargeurCatalogue

    public init(configuration: ConfigurationCatalogue, cache: CacheCatalogue, telecharger: @escaping TelechargeurCatalogue) {
        self.configuration = configuration; self.cache = cache; self.telecharger = telecharger
    }

    public func lire(_ raison: RaisonLecture, maintenant: Date = Date()) async -> ResultatLectureCatalogue {
        guard configuration.estPublie, let adresse = configuration.adresse, let adresseSig = configuration.adresseSignature else {
            return .nonPublie
        }
        var carnet = cache.carnet()
        let copie = cache.relire(cles: configuration.cles)
        var avertissementCopie: String?
        var gardee: IndexCatalogue?
        switch copie {
        case .success(let i)?: gardee = i
        case .failure(let e)?: avertissementCopie = "La copie gardée du catalogue a été jetée : \(e.phrase)"
        case nil: break
        }

        guard PolitiqueLectureCatalogue.doitLire(raison, derniereTentative: carnet.derniereTentative, maintenant: maintenant) else {
            if let gardee {
                return ResultatLectureCatalogue(etat: .lu(gardee), depuisCopie: true, luLe: carnet.derniereReussite,
                                                avertissement: avertissementCopie)
            }
            return ResultatLectureCatalogue(etat: .indisponible, luLe: carnet.derniereReussite,
                                            avertissement: avertissementCopie ?? "Le catalogue n'a pas encore pu être lu.")
        }

        carnet.derniereTentative = maintenant
        cache.noter(carnet)
        let recu = await telecharger(adresse, IndexCatalogue.tailleMax)
        let recueSig = await telecharger(adresseSig, SignatureCatalogue.tailleMax)

        func repli(_ raisonEchec: String) -> ResultatLectureCatalogue {
            if let gardee {
                return ResultatLectureCatalogue(etat: .lu(gardee), depuisCopie: true, luLe: carnet.derniereReussite,
                                                avertissement: raisonEchec)
            }
            return ResultatLectureCatalogue(etat: .indisponible, luLe: carnet.derniereReussite, avertissement: raisonEchec)
        }

        let index: Data, signature: Data
        switch (recu, recueSig) {
        case (.success(let i), .success(let s)): index = i; signature = s
        case (.failure(let e), _), (_, .failure(let e)):
            return repli(gardee == nil ? e.phrase : "Hors ligne : la dernière copie vérifiée est montrée. \(e.phrase)")
        }
        // La signature AVANT toute lecture du contenu : un index non signé n'est même pas analysé.
        if case .failure(let e) = SignatureCatalogue.verifier(index: index, signature: signature, cles: configuration.cles) {
            return repli(e.phrase)
        }
        let lu: IndexCatalogue
        do { lu = try IndexCatalogue.depuis(json: index) } catch { return repli(error.phrase) }
        if let gardee, lu.genere < gardee.genere {
            return repli(ErreurCatalogue(.indexPlusAncien).phrase)
        }
        do { try cache.garder(index: index, signature: signature) } catch {
            // La copie n'a pas pu être écrite : l'index lu reste montré, il sera relu la prochaine fois.
        }
        carnet.derniereReussite = maintenant
        cache.noter(carnet)
        return ResultatLectureCatalogue(etat: .lu(lu), depuisCopie: false, luLe: maintenant, avertissement: nil)
    }
}

// MARK: - Le vrai téléchargement

public enum TelechargementCatalogue {
    /// GET `https` seulement, sans cookie ni cache ni identifiant ; redirections suivies seulement vers `https` (un module
    /// publié sur une page de versions est servi par une redirection) ; corps lu jusqu'au plafond, jamais au-delà.
    public static let reel: TelechargeurCatalogue = { url, plafond in
        guard url.scheme?.lowercased() == "https" else { return .failure(ErreurCatalogue(.reseau, "adresse non https")) }
        var requete = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        requete.setValue(ProbeSession.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (flux, reponse) = try await session.bytes(for: requete)
            guard let http = reponse as? HTTPURLResponse else { return .failure(ErreurCatalogue(.reseau, "réponse inattendue")) }
            guard http.statusCode == 200 else { return .failure(ErreurCatalogue(.reseau, "HTTP \(http.statusCode)")) }
            if http.expectedContentLength > Int64(plafond) { return .failure(ErreurCatalogue(.reseau, "fichier trop gros")) }
            switch await LecteurPlugin.borner(flux, tailleMax: plafond) {
            case .success(let d): return .success(d)
            case .failure(.httpTropGros): return .failure(ErreurCatalogue(.reseau, "fichier trop gros"))
            case .failure(let e): return .failure(ErreurCatalogue(.reseau, e.phrase))
            }
        } catch {
            return .failure(ErreurCatalogue(.reseau, LecteurPlugin.echec(reseau: error).phrase))
        }
    }

    private final class RedirectionsHttps: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
        }
    }

    private static let session: URLSession = URLSession(configuration: ProbeSession.configuration(), delegate: RedirectionsHttps(),
                                                        delegateQueue: nil)
}
