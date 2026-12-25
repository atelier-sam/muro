// LecteurPlugin.swift
//
// Les trois façons d'obtenir la réponse d'un plugin : lancer son programme (`exec`), interroger une adresse
// (`http`), lire un fichier qu'un autre programme écrit (`file`). Chacune rend les OCTETS bruts, bornés à
// 256 Ko ; le décodage (`ReponsePlugin`) est séparé. Un échec est un `EchecLecturePlugin` avec sa phrase.
//
//  - `exec` ne passe que par `ExecuteurPlugin`, qui vérifie l'approbation une fois son jeton en main.
//  - `http` utilise la session PARTAGÉE des sondes (`ProbeSession.http` : une seule session, ni cookie, ni
//    cache, ni identifiants, redirections refusées — leçon du 04/11, flux NECP épuisés par une session par
//    requête). Une échéance TOTALE, et un plafond de taille tenu pendant la lecture, pas après.
//  - `file` suit les liens (c'est le contenu lu qui compte), exige un fichier ordinaire et refuse plus de 256 Ko
//    AVANT de le lire en entier.
//
// Ce que le plugin a écrit sur stderr n'est jamais affiché tel quel : une ligne assainie et bornée, dans la phrase.

import Foundation

public enum EchecLecturePlugin: Error, Equatable, Sendable {
    case fichierIntrouvable(String)
    case fichierIllisible(String, String)
    case fichierPasOrdinaire(String)
    case fichierTropGros(String)
    case httpStatut(Int)
    case httpReseau(String)
    case httpTropGros
    case httpDelaiDepasse
    case processus(FinProcessusPlugin, stderr: String)
    case sortieVide
    case contrat(ErreurContrat)
    /// Ce Mac ne peut plus ouvrir de connexion (errno) : ce n'est PAS le plugin qui a mal répondu.
    case defautDeSonde(Int)
    case annule
    /// Le plugin n'est pas (ou plus) approuvé, ou son manifeste est invalide : rien n'a été lancé ni lu.
    case nonLancable(String)
    /// Un plugin `wasm` n'a pas rendu : la boîte l'a arrêté, le plugin dit qu'il ne peut pas, ou l'hôte manque.
    case boite(EchecBoite)

    public var phrase: String {
        func nom(_ c: String) -> String { (c as NSString).lastPathComponent }
        switch self {
        case .fichierIntrouvable(let c): return "Le fichier « \(nom(c)) » n'existe pas (\(c))."
        case .fichierIllisible(let c, let r): return "Le fichier « \(nom(c)) » ne peut pas être lu : \(r)."
        case .fichierPasOrdinaire(let c): return "« \(nom(c)) » n'est pas un fichier ordinaire (\(c))."
        case .fichierTropGros(let c): return "Le fichier « \(nom(c)) » dépasse \(ReponsePlugin.tailleMax / 1024) Ko."
        case .httpStatut(let s) where (300...399).contains(s):
            return "Le serveur répond par une redirection (HTTP \(s)) : elles ne sont pas suivies."
        case .httpStatut(let s): return "Le serveur répond HTTP \(s)."
        case .httpReseau(let r): return "Le serveur n'a pas pu être joint : \(r)."
        case .httpTropGros: return "La réponse dépasse \(ReponsePlugin.tailleMax / 1024) Ko."
        case .httpDelaiDepasse: return "Le serveur n'a pas répondu à temps."
        case .processus(let fin, let err):
            let suite = err.isEmpty ? "" : " Il dit : « \(err) »"
            switch fin {
            case .sortie(let code): return "Le plugin s'est terminé avec le code \(code).\(suite)"
            case .signal(let s): return "Le plugin s'est arrêté brutalement (signal \(s)).\(suite)"
            case .delaiDepasse: return "Le plugin n'a pas répondu en \(Int(ParametresProcessusPlugin.delaiParDefaut)) s : il a été arrêté.\(suite)"
            case .sortieTropGrosse(let flux):
                return flux == "stdout"
                    ? "Le plugin a écrit plus de \(ParametresProcessusPlugin.sortieMaxParDefaut / 1024) Ko : il a été arrêté."
                    : "Le plugin a écrit trop de messages d'erreur : il a été arrêté."
            case .annule: return "La lecture a été annulée."
            case .lancementImpossible(let r): return "Le plugin n'a pas pu être lancé : \(r)."
            }
        case .defautDeSonde(let code): return "Ce Mac ne peut plus ouvrir de connexion (erreur \(code)) : le plugin n'y est pour rien."
        case .sortieVide: return "Le plugin n'a rien répondu."
        case .contrat(let e): return e.phrase
        case .annule: return "La lecture a été annulée."
        case .nonLancable(let phrase): return phrase
        case .boite(let e): return e.phrase
        }
    }
}

/// Ce que l'APPLICATION a obtenu pour chaque lecture qu'un module a demandée pendant un essai. Le module, lui, dit ce qu'il veut : sans
/// ce témoin, « ta clé est refusée » serait sa parole. Ni adresse, ni en-tête, ni contenu n'y entrent.
public final class TemoinLectures: @unchecked Sendable {
    public enum Constat: Equatable, Sendable {
        case statut(Int)
        case redirection
        case certificat
        /// macOS refuse `http://` vers un nom de site public.
        case httpInterdit
        case injoignable
        case delaiDepasse
        case tropGrosse
        /// Rien n'est parti : site non déclaré, jeton absent, lecture répétée.
        case refusee
    }

    private let verrou = NSLock()
    private var notes: [Constat] = []

    public init() {}
    public var constats: [Constat] { verrou.withLock { notes } }

    func noter(_ r: ResultatHttpBoite) {
        let c: Constat = switch r {
        case .reponse(let statut, _, _): .statut(statut)
        case .redirection: .redirection
        case .injoignable(LecteurPlugin.raisonCertificat): .certificat
        case .injoignable(LecteurPlugin.raisonHttpInterdit): .httpInterdit
        case .injoignable: .injoignable
        case .delaiDepasse: .delaiDepasse
        case .tropGrosse: .tropGrosse
        case .refusee: .refusee
        }
        verrou.withLock { notes.append(c) }
    }
}

public enum LecteurPlugin {

    public static let raisonCertificat = "certificat refusé"
    public static let raisonHttpInterdit = "le Mac refuse http:// vers un nom de site, utilisez https:// (ou une adresse IP)"

    // MARK: Le point d'entrée : un plugin APPROUVÉ, lu une fois

    /// Lit UNE fois un plugin découvert, quel que soit son transport, et décode sa réponse. C'est l'entrée de
    /// l'application : la règle « un plugin jamais approuvé n'est ni lancé ni lu, pas même pour un essai »
    /// est tenue ICI pour les trois transports (`exec` par `autoriser`, qui fabrique la preuve de lancement ;
    /// `http` et `file` par le même verdict d'approbation, empreintes recalculées à l'instant).
    ///
    /// `exemplaire` (V1 §1.1) : celui qu'on lit. Sans lui, le principal, sans valeur saisie. Un exemplaire à régler
    /// n'est ni lancé ni lu ; `exec` reçoit sa configuration sur son entrée, `http` voit son adresse remplie, relue
    /// et confrontée aux sites que cet exemplaire a le droit de joindre.
    public static func lireApprouve(_ plugin: PluginDecouvert, exemplaire: ExemplairePlugin? = nil,
                                    approbations: ApprobationsPlugins, home: String,
                                    limiteur: LimiteurExecutions = ExecuteurPlugin.limiteurCommun,
                                    echeanceHttp: TimeInterval = 10,
                                    session: URLSession? = nil,
                                    jetons: JetonsPlugin = .production,
                                    evenement: Data? = nil,
                                    musique: LectureTransmise? = nil,
                                    boite: HoteBoite = .commun,
                                    temoin: TemoinLectures? = nil) async -> Result<ReponsePlugin, EchecLecturePlugin> {
        guard let manifeste = plugin.manifeste else {
            return .failure(.nonLancable("Le manifeste de ce plugin n'est pas valable : rien n'est lancé."))
        }
        let exemplaire = exemplaire ?? .virtuel(plugin: plugin.id)
        let poses = jetons.nomsPoses(de: exemplaire, manifeste: manifeste)
        let etat = exemplaire.etat(manifeste: manifeste, jetonsPoses: poses)
        switch etat {
        case .pret: break
        case .aRegler(let manques):
            return .failure(.nonLancable("Il reste à régler : \(manques.joined(separator: ", ")). Rien n'est lancé."))
        case .plusRecent:
            // Défense en profondeur : le modèle ne le demande déjà pas ; mais ce garde-fou-ci est celui qui tient quel que
            // soit l'appelant. Des réglages d'une version plus récente ne sont jamais passés à un plugin plus ancien.
            let phrase = etat.phraseDeVersion(nomExemplaire: exemplaire.nomAffiche)
                ?? "Ces réglages viennent d'une version plus récente du plugin."
            return .failure(.nonLancable("\(phrase) Rien n'est lancé."))
        }
        if let echec = jetons.echecDAdresse(de: exemplaire, manifeste: manifeste) { return .failure(.nonLancable(echec.phrase)) }
        let octets: Result<Data, EchecLecturePlugin>
        switch manifeste.transportResolu(dossier: plugin.dossier.path) {
        case .exec:
            let entree: Data?
            // `evenement` (V1.7 bis) : ce que l'hôte a reçu sur sa connexion, que seul un plugin `exec` reçoit ; un plugin `http`
            // ou `file` est relu par son adresse ou son fichier, l'évènement n'a dit que QUAND relire.
            // `musique` (V2 §2.4e) : ce que joue le mur, que `entreeExec` ne passe qu'à un manifeste qui LIT le point.
            switch exemplaire.entreeExec(manifeste: manifeste, evenement: evenement, musique: musique) {
            case .aucune: entree = nil
            case .donnees(let d): entree = d
            case .tropLongue: return .failure(.nonLancable("La configuration de cet exemplaire est trop longue : rien n'est lancé."))
            }
            octets = await lire(exec: plugin, approbations: approbations, home: home, limiteur: limiteur, entree: entree)
        case .http(let modele):
            if let refus = refusSansLancement(plugin, approbations) { return .failure(refus) }
            let adresse: String
            switch exemplaire.adresseDeLecture(manifeste: manifeste, url: modele) {
            case .success(let a): adresse = a
            case .failure(let e): return .failure(.nonLancable(e.phrase))
            }
            // Les en-têtes (jetons compris) se forment APRÈS le jugement de l'adresse : un jeton ne part que vers ses sites.
            // Celui d'une connexion OAuth (V2 §2.4f) est rafraîchi juste avant, s'il le faut.
            let entetes: [String: String]
            switch await jetons.entetesConnectes(manifeste: manifeste, exemplaire: exemplaire, adresse: adresse) {
            case .success(let e): entetes = e
            case .failure(let e): return .failure(.nonLancable(e.phrase))
            }
            octets = await lire(http: adresse, echeance: echeanceHttp, session: session, entetes: entetes)
        case .file(let chemin):
            if let refus = refusSansLancement(plugin, approbations) { return .failure(refus) }
            octets = lire(fichier: chemin)
        case .wasm:
            // La même configuration qu'un plugin `exec` reçoit sur son entrée, sans sa fin de ligne ; jamais l'évènement
            // (V1.7 bis) : un module relit son service, l'évènement n'a dit que QUAND. La musique, si (V2 §2.4e) : le module ne
            // joint pas le fournisseur, c'est sa seule voie vers ce qui joue.
            let config: String
            switch exemplaire.entreeExec(manifeste: manifeste, evenement: nil, musique: musique) {
            case .aucune: config = "{}"
            case .donnees(let d): config = String(decoding: d.last == 0x0A ? d.dropLast() : d, as: UTF8.self)
            case .tropLongue: return .failure(.nonLancable("La configuration de cet exemplaire est trop longue : rien n'est lancé."))
            }
            octets = await lire(boite: plugin, exemplaire: exemplaire, config: config, approbations: approbations,
                                limiteur: limiteur, hote: boite, echeanceHttp: echeanceHttp, session: session, jetons: jetons, temoin: temoin)
        }
        return octets.flatMap { decoder($0, manifeste: manifeste) }
    }

    // MARK: wasm

    /// Rend un plugin `wasm` dans la boîte. Le jeton du limiteur commun d'abord (deux rendus au plus, tous transports
    /// confondus), PUIS le droit (`autoriserModule` : deux verdicts, copie privée du module), PUIS le rendu, PUIS le
    /// ménage. Chaque lecture que le module demande est jugée ici, sur le manifeste RELU par le verdict.
    static func lire(boite plugin: PluginDecouvert, exemplaire: ExemplairePlugin, config: String,
                     approbations: ApprobationsPlugins, limiteur: LimiteurExecutions, hote: HoteBoite,
                     echeanceHttp: TimeInterval, session: URLSession?, jetons: JetonsPlugin,
                     maintenant: Date = Date(), temoin: TemoinLectures? = nil) async -> Result<Data, EchecLecturePlugin> {
        guard await limiteur.acquerir() else { return .failure(.annule) }
        // UNE collecte pour tout ce rendu : chaque lecture que le module demande y note les jetons qu'elle a posés.
        let collecte = CollecteSecrets()
        let posts = PostsDuRendu()
        let issue: IssueBoite
        switch approbations.autoriserModule(plugin) {
        case .failure(let refus):
            await limiteur.relacher()
            return .failure(.nonLancable(refus.phrase))
        case .success(let module):
            let manifeste = module.manifeste
            let demande = DemandeRendu(module: module.module, sha256: module.sha256, config: config,
                                       fuseau: TableFuseau.construire(autourDe: maintenant, zone: .current))
            issue = await hote.rendre(demande) { url, noms in
                let r = await lectureDeBoite(url: url, noms: noms, manifeste: manifeste, exemplaire: exemplaire,
                                             jetons: jetons, echeance: echeanceHttp, session: session, collecte: collecte, posts: posts)
                temoin?.noter(r)
                return r
            }
            module.nettoyer()
        }
        await limiteur.relacher()
        return octets(de: issue, masquer: collecte)
    }

    /// L'issue d'un rendu, vue comme une lecture. Séparé pour être testé sans hôte.
    ///
    /// `masquer` : les valeurs de jeton que les lectures de ce rendu ont posées dans leurs en-têtes. Tout texte que le module
    /// rend et que l'application affiche (le rendu, le message d'erreur, le détail d'un échec) en est débarrassé AVANT
    /// d'être décodé ou tronqué : un service qui répète l'en-tête reçu ne remet pas le jeton à l'écran (cf `CollecteSecrets`).
    /// Le contrat WIT ne change pas : le module ne sait rien de ce masque.
    static func octets(de issue: IssueBoite, masquer: CollecteSecrets? = nil) -> Result<Data, EchecLecturePlugin> {
        func m(_ s: String) -> String { CollecteSecrets.masquer(s, masquer) }
        switch issue {
        case .annule: return .failure(.annule)
        case .indisponible(let raison): return .failure(.boite(.indisponible(m(raison))))
        case .fini(.reponse(let texte), _):
            let d = Data(m(texte).utf8)
            return d.isEmpty ? .failure(.sortieVide) : .success(d)
        case .fini(.erreur(let cote, let message), _): return .failure(.boite(.erreurPlugin(cote: cote, message: m(message))))
        case .fini(.echec("annule", _), _): return .failure(.annule)
        case .fini(.echec(let cause, let detail), _):
            return .failure(.boite(.echec(cause: m(cause), detail: detail.map(m))))
        }
    }

    /// La phrase rendue au module quand l'adresse qu'il demande porte un jeton (`CollecteSecrets.adresseContientUneValeur`).
    /// Elle ne cite aucune valeur, ni de jeton ni d'adresse : le module la lit.
    static let phraseAdresseRecopiee = "Cette lecture recopie un jeton dans son adresse : elle n'est pas envoyée."

    static let phraseLectureInconnue = "Le manifeste ne déclare pas cette lecture."
    static let phrasePostDejaParti = "Cette lecture POST est déjà partie pendant ce rendu : une fois suffit."
    static let phraseEntetesDeLecture = "Une lecture déclarée porte ses propres en-têtes : le module n'en nomme aucun."

    /// UNE lecture demandée par le module : site jugé (`adresseDeBoite`), en-têtes nommés formés (`entetes(nommes:)`,
    /// trousseau lu APRÈS le jugement), puis envoyée par la session des sondes. Un refus ne touche pas le réseau.
    ///
    /// Le module ne voit jamais la valeur d'un jeton (décision de contrat v35, C2), même quand son service la lui
    /// RENVOIE. Deux gardes, par `collecte` (les valeurs posées par les lectures de ce rendu, celle-ci comprise) :
    ///  - une adresse qui porte une valeur notée est refusée AVANT l'envoi : une fois d'abord (valeurs des lectures
    ///    précédentes : rien n'est lu au trousseau ni rafraîchi pour une lecture condamnée), une fois après la formation
    ///    des en-têtes (la valeur de CETTE lecture, qu'on ne connaît qu'à ce moment) ;
    ///  - la réponse (corps ET en-têtes) est débarrassée de ces valeurs AVANT d'être remise à l'hôte : `•••` à la place.
    ///
    /// `posts` : les lectures `POST` déjà parties pendant ce rendu. Un `POST` peut agir sur le serveur ; le module, qui peut
    /// demander seize lectures par rendu, n'en répète aucune.
    ///
    /// `echeance` borne TOUTE la lecture, rafraîchissement d'une connexion OAuth compris : la boîte n'attend une lecture
    /// que 12 s (`bornes::ATTENTE_LECTURE`), et un rafraîchissement de 8 s suivi d'un GET de 6 s, chacun dans son propre
    /// délai de 10 s, lui arrivait comme un dépassement muet (revue Codex du 25/11/2026). Le GET n'a que ce qui reste.
    static func lectureDeBoite(url: String, noms: [String], manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                               jetons: JetonsPlugin, echeance: TimeInterval,
                               session: URLSession?, collecte: CollecteSecrets? = nil,
                               posts: PostsDuRendu = PostsDuRendu()) async -> ResultatHttpBoite {
        let horloge = SuspendingClock(), debut = horloge.now
        let limite = Duration.seconds(max(0.001, echeance))
        // Avant même le jugement du site : une adresse qui recopie un jeton déjà noté n'a pas à être jugée ni à rien lire.
        if collecte?.adresseContientUneValeur(url) == true { return .refusee(phraseAdresseRecopiee) }
        // Une lecture DÉCLARÉE (`lecture:etats`) : le module n'en choisit que l'identifiant. Adresse, en-têtes et corps viennent
        // du manifeste que le verdict vient de relire.
        var declaree: LectureDeclareePlugin?
        if let id = LectureDeclareePlugin.idDemande(url) {
            guard let l = manifeste.lectures.first(where: { $0.id.utf8.elementsEqual(id.utf8) }) else { return .refusee(phraseLectureInconnue) }
            guard noms.isEmpty else { return .refusee(phraseEntetesDeLecture) }
            declaree = l
        }
        let lecture = declaree
        let adresse: String
        switch lecture.map({ exemplaire.adresseDeLectureDeclaree(manifeste: manifeste, lecture: $0) })
            ?? exemplaire.adresseDeBoite(manifeste: manifeste, url: url) {
        case .success(let a): adresse = a
        case .failure(let e): return .refusee(e.phrase)
        }
        let formes = await auPlus(limite) {
            if let lecture {
                return await jetons.entetesConnectes(lecture: lecture, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse,
                                                     collecte: collecte)
            }
            return await jetons.entetesConnectes(nommes: noms, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse,
                                                 collecte: collecte)
        }
        let entetes: [String: String]
        switch formes {
        case nil: return .delaiDepasse
        case .success(let e)?: entetes = e
        case .failure(let e)?: return .refusee(e.phrase)
        }
        // La valeur que cette lecture vient de poser est notée : elle ne part pas non plus dans sa propre adresse.
        if collecte?.adresseContientUneValeur(adresse) == true { return .refusee(phraseAdresseRecopiee) }
        let reste = limite - (horloge.now - debut)
        guard reste > .zero else { return .delaiDepasse }
        // En dernier, juste avant le réseau : une lecture refusée plus haut n'a rien consommé.
        if let lecture, lecture.methode == .post, !posts.reserver(lecture.id) { return .refusee(phrasePostDejaParti) }
        let secondes = Double(reste.components.seconds) + Double(reste.components.attoseconds) / 1e18
        let reponse = await lireBrut(http: adresse, echeance: secondes, session: session, entetes: entetes,
                                     methode: lecture?.methode ?? .get, corps: lecture?.corpsEnvoye)
        return sansJeton(reponse, collecte)
    }

    /// La réponse d'une lecture, débarrassée des valeurs de jeton notées : le corps (des OCTETS, pas forcément de l'UTF-8) et
    /// chaque en-tête, nom et valeur, passent par `CollecteSecrets.masquer`. Le statut, et ce que le module ne lit pas
    /// d'un service (refus, délai, redirection), restent tels quels. Une réponse sans jeton est rendue à l'octet près.
    static func sansJeton(_ r: ResultatHttpBoite, _ collecte: CollecteSecrets?) -> ResultatHttpBoite {
        guard let collecte, !collecte.estVide, case .reponse(let statut, let entetes, let corps) = r else { return r }
        return .reponse(statut: statut,
                        entetes: entetes.map { (collecte.masquer($0.0), collecte.masquer($0.1)) },
                        corps: collecte.masquer(corps))
    }

    /// Attend `travail` au plus `limite` ; nil : l'échéance est passée d'abord, ou l'appelant a été annulé. Le travail
    /// n'est PAS attendu au-delà : il tourne dans une tâche non structurée, parce qu'un rafraîchissement OAuth PARTAGÉ
    /// (`ClientOAuth.jetonValable`) ne répond pas à l'annulation, et un groupe de tâches l'attendrait jusqu'au bout. Il est
    /// annulé, son résultat tardif est jeté ; le rafraîchissement, lui, finit et sert la lecture suivante.
    static func auPlus<T: Sendable>(_ limite: Duration, _ travail: @escaping @Sendable () async -> T) async -> T? {
        let course = Course<T>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (k: CheckedContinuation<T?, Never>) in
                guard course.poser(k) else { k.resume(returning: nil); return }
                course.suivre(Task { course.finir(await travail()) })
                course.suivre(Task {
                    try? await Task.sleep(for: limite, clock: SuspendingClock())
                    course.finir(nil)
                })
            }
        } onCancel: {
            course.finir(nil)
        }
    }

    /// La première issue gagne, une seule fois ; les tâches suivies sont annulées dès qu'elle est connue.
    private final class Course<T: Sendable>: @unchecked Sendable {
        private let verrou = NSLock()
        private var attente: CheckedContinuation<T?, Never>?
        private var finie = false
        private var taches: [Task<Void, Never>] = []

        /// false : la course est déjà finie (annulée avant de commencer), l'appelant rend nil lui-même.
        func poser(_ k: CheckedContinuation<T?, Never>) -> Bool {
            verrou.withLock {
                guard !finie else { return false }
                attente = k
                return true
            }
        }

        func suivre(_ t: Task<Void, Never>) {
            let deja: Bool = verrou.withLock {
                if finie { return true }
                taches.append(t)
                return false
            }
            if deja { t.cancel() }
        }

        func finir(_ v: T?) {
            let (k, ts): (CheckedContinuation<T?, Never>?, [Task<Void, Never>]) = verrou.withLock {
                guard !finie else { return (nil, []) }
                finie = true
                defer { attente = nil; taches = [] }
                return (attente, taches)
            }
            ts.forEach { $0.cancel() }
            k?.resume(returning: v)
        }
    }

    /// Une lecture HTTP rendue TELLE QUELLE au plugin : statut, en-têtes, corps (1 Mo au plus, tenu pendant la lecture).
    /// Un statut d'erreur est une réponse, c'est au plugin d'en juger ; une redirection n'est jamais suivie. Mêmes en-têtes
    /// d'hôte et même session que `lire(http:)`. `methode` et `corps` : ceux d'une lecture déclarée, jamais d'un module.
    public static func lireBrut(http adresse: String, echeance: TimeInterval = 10, session: URLSession? = nil,
                                corpsMax: Int = ContratBoite.corpsMax,
                                entetes: [String: String] = [:],
                                methode: MethodeLecture = .get, corps: String? = nil) async -> ResultatHttpBoite {
        guard let a = AdressePlugin.analyser(adresse), a.schema == "http" || a.schema == "https",
              let url = URL(string: adresse) else {
            return .refusee("L'adresse demandée n'est pas lisible.")
        }
        var requete = URLRequest(url: url)
        requete.httpMethod = methode.rawValue
        requete.timeoutInterval = echeance
        requete.setValue("application/json", forHTTPHeaderField: "Accept")
        requete.setValue("AtelierDashboard-plugin/2", forHTTPHeaderField: "User-Agent")
        if methode == .post, let corps {
            requete.httpBody = Data(corps.utf8)
            requete.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (nom, valeur) in entetes.sorted(by: { $0.key < $1.key }) where SecretPlugin.nomEntetePermis(nom) {
            requete.setValue(valeur, forHTTPHeaderField: nom)
        }
        requete.httpShouldHandleCookies = false

        let requeteFixe = requete
        let sessionFixe: URLSession = session ?? ProbeSession.http
        enum Issue: Sendable { case lu(ResultatHttpBoite), echeance }
        let delai = Duration.seconds(max(0.001, echeance))
        do {
            let issue = try await withThrowingTaskGroup(of: Issue.self) { groupe -> Issue in
                groupe.addTask { .lu(await lireBrutCorps(requeteFixe, session: sessionFixe, corpsMax: corpsMax)) }
                groupe.addTask {
                    try await Task.sleep(for: delai, clock: SuspendingClock())
                    return .echeance
                }
                defer { groupe.cancelAll() }
                guard let premiere = try await groupe.next() else { return .echeance }
                return premiere
            }
            switch issue {
            case .lu(let r): return r
            case .echeance: return .delaiDepasse
            }
        } catch {
            return .injoignable("lecture annulée")
        }
    }

    private static func lireBrutCorps(_ requete: URLRequest, session: URLSession, corpsMax: Int) async -> ResultatHttpBoite {
        do {
            let (flux, reponse) = try await session.bytes(for: requete)
            guard let http = reponse as? HTTPURLResponse else { return .injoignable("réponse inattendue") }
            if (300...399).contains(http.statusCode) { return .redirection(http.statusCode) }
            if http.expectedContentLength > Int64(corpsMax) { return .tropGrosse }
            var corps = Data()
            for try await octet in flux {
                corps.append(octet)
                if corps.count > corpsMax { return .tropGrosse }
            }
            return .reponse(statut: http.statusCode, entetes: entetesRendus(http), corps: corps)
        } catch {
            switch echec(reseau: error) {
            case .httpDelaiDepasse: return .delaiDepasse
            case .httpTropGros: return .tropGrosse
            case .httpReseau(let r): return .injoignable(r)
            case .defautDeSonde(let code): return .injoignable("ce Mac ne peut plus ouvrir de connexion (erreur \(code))")
            default: return .injoignable("lecture annulée")
            }
        }
    }

    /// Les en-têtes de la réponse rendus au plugin : noms en minuscules, triés, 32 au plus, sans `set-cookie` (la boîte
    /// n'a pas de cookies, et un cookie de session n'a rien à faire dans la mémoire d'un plugin).
    static func entetesRendus(_ http: HTTPURLResponse) -> [(String, String)] {
        var paires: [(String, String)] = []
        for (cle, valeur) in http.allHeaderFields {
            guard let nom = (cle as? String)?.lowercased(), nom != "set-cookie", let v = valeur as? String else { continue }
            paires.append((nom, v))
        }
        paires.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
        return Array(paires.prefix(ContratBoite.entetesReponseMax))
    }

    private static func refusSansLancement(_ plugin: PluginDecouvert, _ approbations: ApprobationsPlugins) -> EchecLecturePlugin? {
        let verdict = approbations.etat(de: plugin)
        if verdict.etat.lancable { return nil }
        if let probleme = verdict.probleme, verdict.etat == .nonApprouve { return .nonLancable(probleme.phrase) }
        return .nonLancable(RefusLancement.etat(verdict.etat).phrase)
    }

    // MARK: exec

    /// Lance le plugin et rend ce qu'il a écrit sur stdout, ou l'échec. L'approbation est vérifiée PAR
    /// l'exécuteur, une fois le jeton en main (cf `ExecuteurPlugin.executer`) : jamais avant l'attente.
    public static func lire(exec plugin: PluginDecouvert, approbations: ApprobationsPlugins, home: String,
                            limiteur: LimiteurExecutions = ExecuteurPlugin.limiteurCommun,
                            entree: Data? = nil) async -> Result<Data, EchecLecturePlugin> {
        switch await ExecuteurPlugin.executer(plugin, approbations: approbations, home: home, limiteur: limiteur, entree: entree) {
        case .failure(let refus): return .failure(.nonLancable(refus.phrase))
        case .success(let r): return octets(de: r)
        }
    }

    /// Le résultat d'un processus, vu comme une lecture. Séparé pour être testé sans lancer.
    static func octets(de r: ResultatProcessusPlugin) -> Result<Data, EchecLecturePlugin> {
        guard r.fin == .sortie(0) else {
            if r.fin == .annule { return .failure(.annule) }
            return .failure(.processus(r.fin, stderr: ligneErreur(r.stderr)))
        }
        guard !r.stdout.isEmpty else { return .failure(.sortieVide) }
        return .success(r.stdout)
    }

    /// Une ligne de ce que le plugin a dit sur stderr : la dernière non vide, assainie, 120 caractères.
    static func ligneErreur(_ stderr: Data) -> String {
        let texte = String(decoding: stderr, as: UTF8.self)
        let derniere = texte.split(whereSeparator: \.isNewline).last(where: { !$0.allSatisfy(\.isWhitespace) })
        return derniere.map { TextePlugin.assainir(String($0), max: 120) } ?? ""
    }

    // MARK: file

    public static func lire(fichier chemin: String) -> Result<Data, EchecLecturePlugin> {
        var etat = stat()
        guard stat(chemin, &etat) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { return .failure(.fichierIntrouvable(chemin)) }
            return .failure(.fichierIllisible(chemin, String(cString: strerror(errno))))
        }
        guard (etat.st_mode & S_IFMT) == S_IFREG else { return .failure(.fichierPasOrdinaire(chemin)) }
        guard etat.st_size <= ReponsePlugin.tailleMax else { return .failure(.fichierTropGros(chemin)) }
        guard let poignee = FileHandle(forReadingAtPath: chemin) else {
            return .failure(.fichierIllisible(chemin, String(cString: strerror(errno))))
        }
        defer { try? poignee.close() }
        do {
            // Un octet de plus que le plafond : un fichier qui grossit pendant la lecture est vu.
            let data = try poignee.read(upToCount: ReponsePlugin.tailleMax + 1) ?? Data()
            if data.count > ReponsePlugin.tailleMax { return .failure(.fichierTropGros(chemin)) }
            return data.isEmpty ? .failure(.sortieVide) : .success(data)
        } catch {
            return .failure(.fichierIllisible(chemin, error.localizedDescription))
        }
    }

    // MARK: http

    /// `entetes` : ceux que le manifeste déclare, déjà remplis (`JetonsPlugin.entetes`). Ils passent après les en-têtes
    /// de l'hôte ; les noms que le contrat refuse (`Host`, `User-Agent`, `Cookie`…) ne peuvent pas arriver ici, et un
    /// nom qui s'y glisserait quand même est écarté. `Accept` est le seul en-tête de l'hôte qu'un plugin peut redire.
    public static func lire(http adresse: String, echeance: TimeInterval = 10,
                            session: URLSession? = nil,
                            tailleMax: Int = ReponsePlugin.tailleMax,
                            entetes: [String: String] = [:]) async -> Result<Data, EchecLecturePlugin> {
        guard let a = AdressePlugin.analyser(adresse), a.schema == "http" || a.schema == "https",
              let url = URL(string: adresse) else {
            return .failure(.httpReseau("adresse illisible"))
        }
        var requete = URLRequest(url: url)
        requete.httpMethod = "GET"
        requete.timeoutInterval = echeance
        requete.setValue("application/json", forHTTPHeaderField: "Accept")
        requete.setValue("AtelierDashboard-plugin/1", forHTTPHeaderField: "User-Agent")
        for (nom, valeur) in entetes.sorted(by: { $0.key < $1.key }) where SecretPlugin.nomEntetePermis(nom) {
            requete.setValue(valeur, forHTTPHeaderField: nom)
        }
        requete.httpShouldHandleCookies = false

        let requeteFixe = requete
        let sessionFixe: URLSession = session ?? ProbeSession.http
        enum Issue: Sendable { case lu(Result<Data, EchecLecturePlugin>), echeance }
        let delai = Duration.seconds(max(0.001, echeance))
        do {
            let issue = try await withThrowingTaskGroup(of: Issue.self) { groupe -> Issue in
                groupe.addTask { .lu(await lireCorps(requeteFixe, session: sessionFixe, tailleMax: tailleMax)) }
                groupe.addTask {
                    try await Task.sleep(for: delai, clock: SuspendingClock())
                    return .echeance
                }
                defer { groupe.cancelAll() }
                guard let premiere = try await groupe.next() else { return .echeance }
                return premiere
            }
            switch issue {
            case .lu(let r): return r
            case .echeance: return .failure(.httpDelaiDepasse)
            }
        } catch {
            return .failure(.annule)
        }
    }

    private static func lireCorps(_ requete: URLRequest, session: URLSession, tailleMax: Int) async -> Result<Data, EchecLecturePlugin> {
        do {
            let (octets, reponse) = try await session.bytes(for: requete)
            guard let http = reponse as? HTTPURLResponse else { return .failure(.httpReseau("réponse inattendue")) }
            guard http.statusCode == 200 else { return .failure(.httpStatut(http.statusCode)) }
            // Une taille annoncée trop grande évite de lire quoi que ce soit.
            if http.expectedContentLength > Int64(tailleMax) { return .failure(.httpTropGros) }
            return await borner(octets, tailleMax: tailleMax)
        } catch {
            return .failure(echec(reseau: error))
        }
    }

    /// Lit une suite d'octets en s'arrêtant AU PLAFOND : une réponse qui n'annonce pas sa taille ne remplit
    /// pas la mémoire. Générique pour être testée sans réseau.
    static func borner<S: AsyncSequence>(_ suite: S, tailleMax: Int) async -> Result<Data, EchecLecturePlugin>
    where S.Element == UInt8 {
        var data = Data()
        do {
            for try await octet in suite {
                data.append(octet)
                if data.count > tailleMax { return .failure(.httpTropGros) }
            }
        } catch {
            return .failure(echec(reseau: error))
        }
        return data.isEmpty ? .failure(.sortieVide) : .success(data)
    }

    static func echec(reseau erreur: Error) -> EchecLecturePlugin {
        if erreur is CancellationError { return .annule }
        if let code = Checks.codeDefautDeSonde(erreur) { return .defautDeSonde(code) }
        if let u = erreur as? URLError {
            switch u.code {
            case .timedOut: return .httpDelaiDepasse
            case .cancelled: return .annule
            case .appTransportSecurityRequiresSecureConnection:
                return .httpReseau(raisonHttpInterdit)
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
                return .httpReseau("connexion impossible")
            case .serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                return .httpReseau(raisonCertificat)
            default: break
            }
        }
        return .httpReseau("erreur réseau")
    }

    // MARK: Décodage

    /// Octets → réponse, ou l'échec avec la phrase du contrat.
    public static func decoder(_ octets: Data, manifeste: ManifestePlugin) -> Result<ReponsePlugin, EchecLecturePlugin> {
        do { return .success(try ReponsePlugin.depuis(json: octets, manifeste: manifeste)) }
        catch { return .failure(.contrat(error)) }
    }
}
