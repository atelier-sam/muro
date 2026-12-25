import Foundation
import MonitorEngine

// MARK: - L'écran d'approbation d'un plugin : ce que la personne lit avant de dire oui (pur, testé)
//
// Approuver un plugin, c'est autoriser CE programme à tourner sur ce Mac (ou CETTE adresse à être lue) toutes
// les N secondes. L'écran doit donc dire, en phrases et sans rien cacher : ce qui sera lancé ou lu, avec quels
// arguments ; quels fichiers sont empreints (un changement dans l'un d'eux suspendra le plugin) ; ce que le
// plugin pourra demander d'OUVRIR, et rien d'autre ; ce qui a changé depuis un accord précédent.
//
// D7 (09/11) : un plugin ne choisit ni sa place ni son importance. L'écran le dit, et pose UNE question de plus,
// éteinte par défaut : « peut-il passer devant le reste du mur quand il répond en panne ? ». C'est le seul pouvoir
// de déplacement qu'on lui donne, et seule la personne le donne, ici.
//
// Tout ce qui vient du plugin (nom, commande, adresses, chemins) est assaini avant d'être montré : un plugin
// ne peut pas retourner un texte pour faire lire autre chose que ce qu'il fera (`TextePlugin.assainir`).
// La vue le pose en `Text(verbatim:)`, jamais interprété.

struct PlanApprobationPlugin: Equatable {

    enum Etat: Equatable {
        /// Jamais vu : l'écran d'approbation s'ouvre.
        case aApprouver
        /// Approuvé jadis, modifié depuis : le plugin ne tourne plus, l'écran revient avec ce qui a changé.
        case suspendu
        /// Refusé pour CE manifeste.
        case refuse
        case approuve
        /// Approuvé mais coupé par l'interrupteur.
        case desactive
        /// `plugin.json` illisible : rien à approuver.
        case invalide
        /// La bibliothèque a retiré cette version : arrêtée, et rien à approuver tant qu'elle n'a pas changé.
        case retire
    }

    struct Fichier: Equatable {
        let nom: String
        let chemin: String
        /// Les 12 premiers caractères de l'empreinte SHA-256 : de quoi comparer, pas de quoi encombrer.
        let empreinte: String
    }

    let id: String
    let nom: String
    let version: String?
    let etat: Etat
    /// Le mot de l'état, lu par la personne et par VoiceOver.
    let titreEtat: String
    /// Ce que le plugin montre sur le mur : « une jauge, dans les formes petite, moyenne ».
    let affichage: String?
    /// Où il se range, et ce qu'il ne peut pas décider.
    let place: String?
    /// La question de l'alerte d'échec, posée à l'approbation (éteinte par défaut) et rappelée ensuite.
    let alerteEchec: String
    /// L'état actuel du droit, pour les plugins déjà approuvés.
    let alerteEchecPermise: Bool
    /// Ce qui sera lancé ou lu, une phrase par ligne.
    let lancement: [String]
    /// La commande complète pour un `exec` (ce que la personne approuve), assainie ; `nil` sinon.
    let commande: String?
    let fichiers: [Fichier]
    let empreinteManifeste: String?
    /// Ce que le plugin pourra demander d'ouvrir, une phrase par déclaration ; une seule phrase « rien » sinon.
    let actions: [String]
    /// Les jetons que le plugin nomme (V1 §1.2) : le NOM et les sites de chacun, jamais une valeur (il n'y en a pas ici : la
    /// personne les pose, exemplaire par exemplaire, dans le formulaire). Vide : le plugin n'en demande aucun.
    let jetons: [String]
    /// La ligne « Utilise » de la fiche : un mot par jeton (« une connexion chez « site » », « un jeton « libellé » à
    /// coller »). Le détail reste dans `jetons` : la ligne recopiait les paragraphes entiers, joints par « ; » (« …jamais. ;
    /// Ajouté par… »), soit deux fois le même texte sur la même fiche.
    let utilise: [String]
    /// Les commandes que le plugin déclare (V1 §1.3) : ce que le Dashboard enverra, sur ton toucher, à un serveur. Une
    /// phrase d'en-tête, puis UNE entrée par commande (bouton, requête telle que le manifeste l'écrit, corps). Vide : aucune.
    let commandes: [RequeteMontree]
    /// Ce que le plugin fait d'un point d'extension (V2 §2.4c-e : la musique), une phrase par rôle. Vide : aucun.
    let points: [String]
    let changements: [String]
    /// Les raisons qui empêchent d'approuver (programme introuvable, manifeste illisible).
    let problemes: [String]
    /// V1.9 : la version proposée est PLUS ANCIENNE que celle que la personne avait approuvée. L'écran pose alors une case à
    /// part (`phraseCaseDescente`) : sans elle, le registre refuse d'approuver (`ErreurApprobation.versionDescend`). `nil` :
    /// pas de descente (jamais approuvé, version égale ou plus récente, ou approbation qui ne notait pas de version).
    let descente: Descente?
    /// V5 : ce qui S'AJOUTE depuis l'accord de la personne (un site de plus, un jeton envoyé ailleurs, une commande…), une phrase
    /// par capacité (`CapacitesPlugin.phrase`), dites EN ROUGE au-dessus du reste. Vide : rien ne s'ajoute, ou l'accord ne notait
    /// pas ses capacités (d'avant la V1.9), ou le plugin n'attend pas d'accord. Une mise à jour du catalogue dont les capacités
    /// montent passe par ici (décision 5 de la V5) : la personne relit TOUT, et ce qui est nouveau saute aux yeux.
    var ajouts: [String] = []
    /// Le plugin a changé de main depuis l'accord (auteur, dépôt) : dit en rouge, avant tout le reste.
    var alertes: [String] = []
    /// Les lectures que le manifeste écrit d'avance (`lectures`) : elles partent SANS toucher, et un `POST` peut agir sur le
    /// serveur. La personne lit donc la phrase et le contenu EXACT de chacune.
    var lectures: [RequeteMontree] = []

    /// Une requête du manifeste, telle que la personne la lit : la phrase, puis la requête elle-même, ENTIÈRE. Rien n'y est coupé
    /// (`visible`) : ce qu'on ne voit pas ne s'approuve pas.
    struct RequeteMontree: Equatable {
        let phrase: String
        /// La méthode et l'adresse, puis un en-tête par ligne, jetons cités par leur nom. `nil` : la phrase d'ouverture.
        var requete: String?
        /// Le corps, sous sa forme canonique (celle dont la capacité porte l'empreinte). `nil` : pas de corps.
        var contenu: String?
        /// Ce qui part à la place d'un réglage laissé vide, une ligne par réglage que la requête cite.
        var defauts: [String] = []
        /// Pour une commande : l'app demandera-t-elle avant de l'envoyer ? C'est ici que la personne le découvre, pas devant sa porte.
        var depart: String?
    }

    static func depart(_ c: CommandePlugin) -> String {
        switch CibleSensible.depart(de: c) {
        case .demande: L("L'app te demandera d'abord.")
        case .direct: L("Part dès que tu touches, sans autre question.")
        case .directPeutEtreUnePorte: L("Part dès que tu touches, sans autre question, même si l'appareil commande une porte.")
        }
    }

    static func defauts(_ m: ManifestePlugin, url: String, corps: CorpsCommande? = nil, entetes: [String: String]) -> [String] {
        CapacitesPlugin.reglagesAuDefautCites(url: url, corps: corps, entetes: entetes, m).map {
            L("Si tu laisses « \(assainir($0.libelle, max: 60)) » vide, c'est \(visible($0.valeur)) qui part.")
        }
    }

    struct Descente: Equatable {
        let de: String
        let a: String
    }

    var peutApprouver: Bool { (etat == .aApprouver || etat == .suspendu || etat == .refuse) && problemes.isEmpty }
    var demandeAccord: Bool { etat == .aApprouver || etat == .suspendu }

    /// La phrase de la case « geste explicite » : les deux numéros, sans détour. `nil` sans descente.
    var phraseCaseDescente: String? {
        descente.map { L("J'accepte une version plus ancienne : de \($0.de) à \($0.a).") }
    }

    // MARK: Calcul

    static func calculer(_ e: EntreePlugin) -> PlanApprobationPlugin {
        guard let m = e.manifeste else {
            var raison = L("Le fichier plugin.json de ce dossier n'est pas lisible.")
            if case .invalide(let phrase) = e.decouvert.lecture { raison = assainir(phrase) }
            return PlanApprobationPlugin(id: e.pluginId, nom: assainir(e.pluginId), version: nil, etat: .invalide,
                                         titreEtat: L("Manifeste invalide"), affichage: nil, place: nil,
                                         alerteEchec: alerteEchecPhrase, alerteEchecPermise: false, lancement: [], commande: nil,
                                         fichiers: [], empreinteManifeste: nil, actions: [], jetons: [], utilise: [], commandes: [],
                                         points: [], changements: [], problemes: [raison], descente: nil)
        }
        let etat: Etat
        var changements: [String] = []
        switch e.approbation {
        case .nonApprouve: etat = .aApprouver
        case .approuve: etat = .approuve
        case .desactive: etat = .desactive
        case .refuse: etat = .refuse
        case .suspendu(let liste): etat = .suspendu; changements = liste.map { assainir($0.phrase) }
        case .retire(let arret): etat = .retire; changements = [assainir(arret.phrase)]
        }
        var descente: Descente?
        if case .suspendu(let liste) = e.approbation {
            for case .versionDescend(let de, let a) in liste { descente = Descente(de: assainir(de, max: 64), a: assainir(a, max: 64)) }
        }
        var problemes: [String] = []
        if let p = e.probleme { problemes.append(assainir(p.phrase)) }

        let fichiers = (e.empreinte?.fichiers ?? [:]).sorted { $0.key < $1.key }.map {
            Fichier(nom: assainir(($0.key as NSString).lastPathComponent), chemin: assainir($0.key),
                    empreinte: String($0.value.prefix(12)))
        }
        // Ce que la personne lit est ce qui sera RÉELLEMENT lancé ou lu : le jeton `{dossier}` est déjà remplacé,
        // comme le fait le lecteur et comme l'empreinte le suppose.
        let transport = m.transportResolu(dossier: e.decouvert.dossier.path)
        var plan = PlanApprobationPlugin(
            id: e.pluginId, nom: assainir(e.nom), version: assainir(m.version), etat: etat, titreEtat: titre(etat),
            affichage: affichage(m), place: placePhrase(m), alerteEchec: alerteEchecPhrase,
            alerteEchecPermise: e.alerteEchec,
            lancement: lancement(transport, relecture: m.relectureSecondes,
                                 sitesChoisis: m.reglages.filter { $0.type == .adresse }.map(\.libelle),
                                 lecturesDeclarees: !m.lectures.isEmpty) + entetesDuTransport(m),
            commande: commande(transport),
            fichiers: fichiers, empreinteManifeste: e.empreinte.flatMap { $0.manifeste.isEmpty ? nil : String($0.manifeste.prefix(12)) },
            actions: actions(m), jetons: jetons(m), utilise: utilise(m), commandes: commandes(m), points: points(m), changements: changements,
            problemes: problemes, descente: descente)
        plan.lectures = lectures(m)
        if plan.demandeAccord {
            let changements = e.changementsPublication
            plan.alertes = changements.filter(\.toutRelire).map { assainir($0.phrase) }
            plan.ajouts = ajouts(m, depuis: e.capacitesApprouvees, formatAccord: e.formatCapacitesApprouvees)
                + changements.filter { !$0.toutRelire }.map { assainir($0.phrase) }
        }
        return plan
    }

    /// Ce qui s'ajoute depuis l'accord noté, en phrases (dans l'ordre des éléments). Rien sans accord noté. Seul ce que l'accord
    /// SAVAIT noter se dit ajouté (`CapacitesPlugin.ajoutsDicibles`) : un accord d'avant la V5 n'accuse pas un connecteur.
    static func ajouts(_ m: ManifestePlugin, depuis notees: [String]?, formatAccord: Int) -> [String] {
        guard let notees else { return [] }
        guard case .enHausse(let ajouts) = CapacitesPlugin(manifeste: m).evolution(depuis: CapacitesPlugin(elements: notees)) else {
            return []
        }
        return CapacitesPlugin.ajoutsDicibles(ajouts, depuis: notees, formatAccord: formatAccord).map { assainir(CapacitesPlugin.phrase($0)) }
    }

    static func titre(_ e: Etat) -> String {
        switch e {
        case .aApprouver: L("À approuver")
        case .suspendu: L("Modifié depuis ton accord")
        case .refuse: L("Refusé")
        case .approuve: L("Approuvé")
        case .desactive: L("Approuvé, coupé")
        case .invalide: L("Manifeste invalide")
        case .retire: L("Retiré de la bibliothèque")
        }
    }

    static func assainir(_ s: String, max: Int = 400) -> String { TextePlugin.assainir(s, max: max) }

    // MARK: Phrases

    static func nomComposant(_ c: ComposantPlugin) -> String {
        switch c {
        case .stat: L("un chiffre")
        case .list: L("une liste")
        case .status: L("un état")
        case .gauge: L("une jauge")
        case .text: L("un texte")
        }
    }

    static func affichage(_ m: ManifestePlugin) -> String {
        // Les noms de formes que la personne lit dans les Réglages (« petite », « bandeau »), pas les identifiants du contrat.
        let formes = m.formes.map { Forme(rawValue: $0.rawValue)?.libelle.lowercased() ?? $0.rawValue }.joined(separator: ", ")
        return L("Montre \(nomComposant(m.composant)) sur le mur, dans les formes : \(formes) (la première est celle qu'il préfère).")
    }

    /// Ce qu'un plugin ne décide pas : sa place est celle que la personne lui donne.
    static func placePhrase(_ m: ManifestePlugin) -> String {
        L("Il arrive hors du mur : tu le poses toi-même, où tu veux (Réglages › Disposition). ")
            + L("Il ne choisit ni sa place ni son importance, et ne passe jamais en page 1 sans ton geste.")
    }

    static var alerteEchecPhrase: String {
        L("Autoriser ce plugin à passer devant le reste du mur quand il répond « en panne ». Éteint par défaut : ")
            + L("sans ton accord, un échec se lit sur sa carte et nulle part ailleurs.")
    }

    static func cadence(_ s: Int) -> String {
        if s % 3600 == 0 { return L("toutes les \(s / 3600) h") }
        if s % 60 == 0 { return L("toutes les \(s / 60) min") }
        return L("toutes les \(s) s")
    }

    /// `sitesChoisis` : les libellés des réglages d'adresse (un plugin `wasm` peut aussi lire le site que la personne y
    /// écrit, et c'est ce qu'elle approuve en plus des sites déclarés).
    static func lancement(_ transport: TransportPlugin, relecture: Int, sitesChoisis: [String] = [],
                          lecturesDeclarees: Bool = false) -> [String] {
        let cad = cadence(relecture)
        switch transport {
        case .exec(let argv):
            let programme = assainir(argv.first ?? "?", max: 200)
            let n = argv.count - 1
            let args = n == 0 ? L("sans argument") : (n == 1 ? L("avec 1 argument") : L("avec \(n) arguments"))
            return [L("Lance le programme \(programme) \(args), \(cad)."),
                    L("Jamais par un shell. Il n'a pour environnement que PATH et HOME, son entrée est fermée, ")
                        + L("il a 10 s pour répondre et 256 Ko de sortie au plus, puis il est arrêté."),
                    L("Il tourne avec tes droits : rien ne le met dans un bac à sable.")]
        case .http(let url):
            return [L("Interroge \(assainir(url, max: TextePlugin.Borne.url)) (GET, sans suivre de redirection), \(cad)."),
                    L("La réponse est lue jusqu'à 256 Ko, puis refusée au-delà.")]
        case .file(let chemin):
            return [L("Lit le fichier \(assainir(chemin, max: 300)), \(cad)."),
                    L("Un autre programme l'écrit : l'app ne lance rien pour ce plugin.")]
        case .wasm(let module, let hotes):
            var sites = hotes.map { L("« \(assainir($0, max: 100)) »") }
            sites += sitesChoisis.map { L("le site que tu écriras (« \(assainir($0, max: 60)) »)") }
            let lit = sites.isEmpty
                ? L("Il ne lit aucun site : il ne voit que ses réglages.")
                : L("Il ne peut lire que ") + sites.joined(separator: ", ")
                    + (lecturesDeclarees
                        ? L(", par l'app (sans suivre de redirection, 16 lectures au plus par passage) : les adresses qu'il choisit en GET, et les lectures écrites plus bas.")
                        : L(", par l'app (GET, sans suivre de redirection, 16 lectures au plus par passage)."))
            return [L("Fait tourner le module \(assainir((module as NSString).lastPathComponent, max: 80)) dans la boîte de l'app, \(cad)."),
                    L("Aucun programme lancé, aucun fichier ouvert : 2 s de calcul, 32 Mo de mémoire et 30 s en tout par passage, ")
                        + L("puis il est arrêté."),
                    lit] + (sites.isEmpty ? [] : [L("Une lecture peut agir si ton serveur a un webhook ouvert au GET.")])
        }
    }

    /// Ce que le transport envoie en plus de son adresse : le défaut des réglages qu'il cite, et TOUS les en-têtes qu'il ajoute, pas seulement ceux qui portent un jeton : `X-HTTP-Method-Override: DELETE` change
    /// ce que fait une lecture.
    static func entetesDuTransport(_ m: ManifestePlugin) -> [String] {
        let url = if case .http(let url) = m.transport { url } else { "" }
        return (m.entetes.isEmpty ? [] : [L("Avec ces en-têtes : ") + lignesDEntetes(m.entetes).joined(separator: " ; ")])
            + defauts(m, url: url, entetes: m.entetes)
    }

    /// `Nom: valeur`, comme le manifeste l'écrit : un jeton y est cité par son nom, sa valeur n'y est pas.
    static func lignesDEntetes(_ entetes: [String: String]) -> [String] {
        entetes.keys.sorted().map { visible("\($0): \(entetes[$0] ?? "")") }
    }

    /// La requête entière : `POST adresse`, puis ses en-têtes.
    static func requete(_ methode: String, _ url: String, _ entetes: [String: String]) -> String {
        (["\(methode) \(visible(url))"] + lignesDEntetes(entetes)).joined(separator: "\n")
    }

    static func commande(_ transport: TransportPlugin) -> String? {
        guard case .exec(let argv) = transport else { return nil }
        return assainir(argv.joined(separator: " "), max: 600)
    }

    static func actions(_ m: ManifestePlugin) -> [String] {
        guard !m.actionsAutorisees.isEmpty else {
            return [L("Rien : ce plugin ne peut rien ouvrir (ses boutons d'action, s'il en demande, sont refusés).")]
        }
        return m.actionsAutorisees.map { a in
            switch a {
            case .url(let schemas, let hotes):
                return L("Ouvrir des adresses \(schemas.joined(separator: L(" ou "))) des sites : ")
                    + hotes.map { assainir($0, max: 100) }.joined(separator: ", ") + "."
            case .app(let ids):
                return L("Ouvrir les applications : ") + ids.map { assainir($0, max: 100) }.joined(separator: ", ") + "."
            }
        }
    }

    /// Les jetons : pour chacun son NOM (celui que lit le manifeste), son libellé et les sites où il peut partir ; les
    /// en-têtes qui le portent ; et, si la requête part en http clair, la mise en garde. Aucune valeur : il n'y en a pas
    /// à cet instant, et le manifeste n'en peut pas porter.
    static func jetons(_ m: ManifestePlugin) -> [String] {
        guard !m.secrets.isEmpty else { return [] }
        var lignes: [String] = []
        for s in m.secrets {
            let ou: String
            switch s.hotes {
            case .liste(let sites):
                ou = L("uniquement vers ") + sites.map { L("« \(assainir($0, max: 100)) »") }.joined(separator: ", ")
            case .adresse(let cle):
                let libelle = m.reglages.first { $0.cle == cle }?.libelle ?? cle
                ou = L("uniquement vers le site que tu écriras pour chaque exemplaire (« \(assainir(libelle, max: 60)) »)")
            }
            if let o = s.oauth2 {
                lignes.append(connexion(s, o, ou: ou))
                continue
            }
            lignes.append(L("Un jeton « \(assainir(s.libelle, max: 60)) » (nom : \(assainir(s.nom, max: 40))) : tu le colles dans le formulaire ")
                          + L("de l'exemplaire, il vit dans le trousseau de ton Mac, et part \(ou). Le plugin ne le voit jamais."))
        }
        let porteurs = m.entetesPortantUnJeton
        if !porteurs.isEmpty {
            lignes.append(L("Ajouté par l'app, au moment de la requête, à l'en-tête : ") + porteurs.map { assainir($0, max: 64) }.joined(separator: ", ") + ".")
        }
        if case .http(let url) = m.transport, url.lowercased().hasPrefix("http://"), !porteurs.isEmpty {
            lignes.append(L("Attention : cette adresse est en http, sans chiffrement. Le jeton circulerait en clair sur ton réseau."))
        }
        if case .wasm = m.transport, !porteurs.isEmpty {
            // Le module choisit ses adresses : rien ne dit d'avance s'il lira en https. Un jeton en http n'est pas refusé
            // (un Home Assistant du réseau local n'a souvent que http) : la personne le sait avant d'approuver.
            lignes.append(L("Attention : si le module lit l'un de ces sites en http, sans chiffrement, le jeton circulerait en clair sur ton réseau."))
        }
        return lignes + sansChiffrement(m)
    }

    /// Le jeton partira-t-il en clair, quand l'adresse vient de la personne ? Une adresse en `{reglage.x.origine}` ne dit pas son
    /// protocole : il est celui qu'elle écrira, et `http` par défaut à la maison. L'écoute suit la même règle (`ws`).
    static func sansChiffrement(_ m: ManifestePlugin) -> [String] {
        var lignes: [String] = []
        let requetes = m.commandes.map { ($0.url, $0.entetes) } + m.lectures.map { ($0.url, $0.entetes) }
            + { if case .http(let url) = m.transport { [(url, m.entetes)] } else { [] } }()
        let origine = requetes.contains { url, entetes in
            GabaritPlugin.commenceParUneOrigine(url) && !SecretPlugin.nomsCites(dansEntetes: entetes).isEmpty
        }
        if origine {
            lignes.append(L("Attention : sans https:// devant ton adresse, un serveur de la maison (192.168…, .local) est joint sans chiffrement. Ton jeton est alors lisible sur ton réseau."))
        } else if let a = m.abonnement, !a.securise {
            lignes.append(L("Attention : l'écoute du serveur se fait sans chiffrement. Ton jeton est lisible sur ton réseau."))
        }
        return lignes
    }

    /// Le résumé de la ligne « Utilise », dans l'ordre du manifeste. Le site d'une connexion est celui de l'autorisation,
    /// dit par `site(_:)` comme partout ailleurs.
    static func utilise(_ m: ManifestePlugin) -> [String] {
        m.secrets.map { s in
            if let o = s.oauth2 { return L("une connexion « \(assainir(s.libelle, max: 60)) » chez « \(site(o.autorisation)) »") }
            return L("un jeton « \(assainir(s.libelle, max: 60)) » à coller")
        }
    }

    /// Une connexion OAuth (V2 §2.4f) : OÙ la personne se connecte (le site de l'autorisation, jamais l'adresse entière :
    /// ses paramètres ne disent rien de plus), QUELLE application le demande, QUELS accès, et que c'est le Dashboard qui
    /// garde et rafraîchit les jetons. Ce qu'elle approuve ici, elle le revoit chez le fournisseur avant d'« autoriser ».
    static func connexion(_ s: SecretPlugin, _ o: OAuth2Plugin, ou: String) -> String {
        let chez = site(o.autorisation), rafraichi = site(o.jeton)
        let acces = o.portees.isEmpty
            ? L("sans accès nommé (le fournisseur dit lesquels)")
            : L("avec les accès ") + o.portees.map { L("« \(assainir($0, max: 80)) »") }.joined(separator: ", ")
        var phrase = L("Une connexion « \(assainir(s.libelle, max: 60)) » (nom : \(assainir(s.nom, max: 40))) : tu te connectes toi-même, ")
            + L("depuis le formulaire de l'exemplaire, dans ton navigateur, chez « \(chez) », pour l'application ")
            + L("« \(assainir(o.clientId, max: 80)) », \(acces). L'app garde ses jetons dans le trousseau de ton Mac, ")
        phrase += rafraichi == chez ? L("les rafraîchit chez le même fournisseur") : L("les rafraîchit auprès de « \(rafraichi) »")
        return phrase + L(", et le jeton part \(ou). Le plugin ne le voit jamais.")
    }

    /// Le site d'une adresse https du manifeste (déjà validée à la lecture) ; l'adresse assainie si elle ne se lit pas.
    /// Partagé avec le formulaire de l'exemplaire (« Tu te connectes chez… ») et Réglages › Connexions : le même site
    /// se dit de la même façon partout.
    static func site(_ adresse: String) -> String {
        guard let c = URLComponents(string: adresse), let h = c.host, !h.isEmpty else { return assainir(adresse, max: 100) }
        return assainir(c.port.map { "\(h):\($0)" } ?? h, max: 100)
    }

    /// Les points d'extension (V2 §2.4c-e) : une phrase par rôle. Lire et commander sont deux capacités distinctes : la
    /// personne voit l'une sans l'autre quand le plugin ne demande que la lecture.
    static func points(_ m: ManifestePlugin) -> [String] {
        let p = m.points, musique = PointsPlugin.musiqueSource
        var lignes: [String] = []
        if p.remplit(musique) {
            lignes.append(L("Peut devenir ta source de musique : il apparaît dans Réglages › Musique, et c'est toi qui le choisis. ")
                          + L("Ses gestes (lecture, pause, suivant, précédent) sont ses commandes, listées plus bas : le mur ne ")
                          + L("dessine que celles qu'il déclare."))
        }
        if p.lit(musique) {
            lignes.append(L("Reçoit le morceau qui joue sur le mur, quelle que soit la source : titre, artiste, album, lecture ou ")
                          + L("pause, position et durée. Jamais la pochette, jamais un jeton du fournisseur ; il est relu quand le ")
                          + L("morceau change, pas à chaque seconde."))
        }
        if p.commande(musique) {
            lignes.append(L("Peut te proposer des boutons de geste sur la musique (lecture, pause, suivant, précédent) : le geste ")
                          + L("ne part que si tu touches son bouton, par la même garde que les boutons du lecteur."))
        }
        return lignes
    }

    // MARK: Lectures déclarées

    static func lectures(_ m: ManifestePlugin) -> [RequeteMontree] {
        m.lectures.map { l in
            let ou = siteEcrit(l.url, m)
            var phrase = switch (l.methode, l.corps) {
            case (.get, _): L("Lit \(ou) (demande GET).")
            case (.post, .some): L("Lit \(ou) (demande POST, contenu fixe).")
            case (.post, nil): L("Lit \(ou) (demande POST, sans contenu).")
            }
            if l.methode == .post {
                phrase += " " + L("Elle part toute seule, une fois par relecture, et une demande POST peut aussi agir sur le serveur : lis son contenu.")
            }
            let porteurs = l.entetes.keys.sorted().filter { !SecretPlugin.nomsCites(dansEntetes: [$0: l.entetes[$0] ?? ""]).isEmpty }
            if !porteurs.isEmpty {
                phrase += L(" Un jeton part dans l'en-tête ") + porteurs.map { assainir($0, max: 64) }.joined(separator: ", ") + "."
                if l.url.lowercased().hasPrefix("http://") {
                    phrase += L(" Attention : cette adresse est en http, sans chiffrement : le jeton circulerait en clair sur ton réseau.")
                }
            }
            return RequeteMontree(phrase: phrase, requete: requete(l.methode.rawValue, l.url, l.entetes), contenu: l.corpsEnvoye.map(visible),
                                  defauts: defauts(m, url: l.url, entetes: l.entetes))
        }
    }

    /// Le site d'une adresse du manifeste, en mots : celui qui y est écrit, ou celui que la personne écrira.
    static func siteEcrit(_ url: String, _ m: ManifestePlugin) -> String {
        if let r = m.reglages.first(where: { r in
            r.type == .adresse && [r.cle, r.cle + ReglagePlugin.suffixeOrigine].contains { url.contains("\(ReglagePlugin.prefixeJeton)\($0)}") }
        }) {
            return L("le site que tu écriras (« \(assainir(r.libelle, max: 60)) »)")
        }
        // Les gabarits du chemin ne sont pas des caractères d'adresse : seul le début se lit.
        return L("« \(site(String(url.prefix { $0 != "{" }))) »")
    }

    /// Un contenu montré TEL QU'IL PART : rien n'est coupé ni retiré, mais un caractère invisible ou qui retourne le sens de
    /// lecture se voit (`\u{202e}`), pour que l'écran ne puisse pas montrer autre chose que ce qui sera envoyé.
    static func visible(_ s: String) -> String {
        s.unicodeScalars.reduce(into: "") { sortie, u in
            switch u.properties.generalCategory {
            case .format, .control, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: sortie += "\\u{\(String(u.value, radix: 16))}"
            default: sortie.unicodeScalars.append(u)
            }
        }
    }

    /// Les commandes : d'abord ce qu'est une commande (envoyée sur ton toucher, jamais seule, jamais en boucle), puis une entrée
    /// par commande : le texte du bouton, la requête et le corps TELS QUE LE MANIFESTE LES ÉCRIT (les `{reglage.…}` sont les
    /// valeurs que tu saisis par exemplaire, `{element.entite}` l'appareil que tu touches), quel en-tête porte un jeton, et, pour
    /// une commande à VALEUR (V1.7), que la valeur vient de TON geste, bornée et arrondie par le Dashboard : jamais de la réponse du plugin. Une commande sur l'élément touché (`domaines`) dit QUELLES
    /// familles d'appareils elle peut piloter : c'est la seule donnée de la réponse qui entre dans une commande.
    static func commandes(_ m: ManifestePlugin) -> [RequeteMontree] {
        guard !m.commandes.isEmpty else { return [] }
        var lignes = [RequeteMontree(phrase: L("Une commande est une requête que l'app envoie depuis ce Mac, seulement quand tu touches son bouton : ")
                      + L("jamais seule, jamais en boucle. Le plugin ne l'écrit pas à chaque lecture, il ne fait que la citer par son nom ; ")
                      + L("elle a 10 s pour aboutir, et les redirections ne sont pas suivies."))]
        for c in m.commandes {
            // Pour une commande sur l'élément touché, le site est dit plus loin, avec ce qu'elle pilote.
            var ligne = c.surElement ? L("Bouton « \(assainir(c.libelle, max: 60)) »")
                : L("Bouton « \(assainir(c.libelle, max: 60)) », envoyé vers \(siteEcrit(c.url, m))")
            if let (nom, forme) = c.parametre {
                ligne += L(", qui porte une valeur « \(assainir(nom, max: 32)) » que tu règles au geste (\(forme.phrase)) : ")
                    + L("c'est l'app qui la borne, jamais le plugin")
            }
            ligne += "."
            if c.surElement {
                ligne += " " + L("Pilote n'importe quel appareil de ces familles sur \(siteEcrit(c.url, m)) : ")
                    + c.domaines.map(\.famille).joined(separator: ", ") + ". "
                    + L("L'app n'y met que l'appareil que tu touches.")
            }
            let porteurs = c.entetesPortantUnJeton
            if !porteurs.isEmpty {
                ligne += L(" Un jeton part dans l'en-tête ") + porteurs.map { assainir($0, max: 64) }.joined(separator: ", ") + "."
                if c.url.lowercased().hasPrefix("http://") {
                    ligne += L(" Attention : cette adresse est en http, sans chiffrement : le jeton circulerait en clair sur ton réseau.")
                }
            }
            lignes.append(RequeteMontree(phrase: ligne, requete: requete(c.methode.rawValue, c.url, c.entetes), contenu: c.corpsEcrit.map(visible),
                                         defauts: defauts(m, url: c.url, corps: c.corps, entetes: c.entetes), depart: depart(c)))
        }
        return lignes
    }

    // MARK: Actions de la dernière réponse (Réglages d'un plugin approuvé)

    /// Chaque action que la dernière réponse demande, accordée ou refusée avec SA phrase.
    struct ActionDemandeeLue: Equatable {
        let libelle: String
        let accordee: Bool
        /// La phrase du refus ; `nil` si l'action est accordée.
        let phraseRefus: String?
    }

    static func actionsDemandees(_ e: EntreePlugin) -> [ActionDemandeeLue] {
        guard let m = e.manifeste, let r = e.lecture.reponse else { return [] }
        return r.actions.map { a in
            // Le texte d'un bouton de commande est celui du MANIFESTE (déjà approuvé), jamais celui de la réponse.
            let libelle = assainir(a.libelleDuBouton(manifeste: m), max: 60)
            do throws(RefusAction) {
                _ = try FiltreActionsPlugin.evaluer(a, manifeste: m, etat: e.approbation)
                return ActionDemandeeLue(libelle: libelle, accordee: true, phraseRefus: nil)
            } catch {
                return ActionDemandeeLue(libelle: libelle, accordee: false, phraseRefus: error.phrase)
            }
        }
    }
}
