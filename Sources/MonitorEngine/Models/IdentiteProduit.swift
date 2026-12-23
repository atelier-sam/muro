// IdentiteProduit.swift
//
// QUI est le produit qui a lié ce code (P4, décision « unités en modules » du 30/11) : son nom, son identifiant de paquet,
// son dossier d'état, ses dossiers d'Application Support, de journaux et de caches, l'agent HTTP qu'il présente. Deux
// produits lient le même cœur : l'exécutable PRIVÉ de l'atelier (`Sources/AtelierDashboardApp/IdentiteDuProduit.swift`) et
// l'exécutable PUBLIC (`Sources/MuroApp/IdentiteDuProduit.swift`). Le cœur ne nomme plus ni l'un ni l'autre :
// aucun préfixe de paquet privé ni chemin du dossier d'état privé dans le moteur ou le mur, la garde sur le binaire public le
// vérifie (`Scripts/garde-binaire-public.sh`).
//
// Pourquoi tout ici, et pas une constante par fichier : un produit qui écrirait UN fichier dans le dossier de l'autre
// (l'app publique dans le `state.json` du dossier d'état du moteur privé, ou dans son `mur.json`) suffit à casser le mur de
// l'atelier. Une seule identité, lue partout, rend la séparation vérifiable d'un coup d'œil.
//
// Branchement : celui des unités et des extensions du moteur (`ExtensionsMoteur.swift`) : le cœur déclare le protocole,
// l'EXÉCUTABLE ajoute la conformité à `ProduitMoteur`, le cœur la trouve par un transtypage de métatype, une fois.
//
// Sans produit (les épreuves du moteur, qui ne lient aucun exécutable) : `sansProduit`, dont TOUS les dossiers sont sous
// le dossier temporaire. Ce n'est jamais un repli vers les dossiers de l'atelier : un produit qui oublierait sa conformité
// écrirait dans un dossier jetable, il ne toucherait jamais aux fichiers du produit privé. Les épreuves du cœur (qui lient
// l'exécutable privé) vérifient que l'atelier garde EXACTEMENT ses chemins (`IdentiteDuProduitTests`).

import Foundation
import os

public struct IdentiteProduit: Sendable, Equatable {
    /// Nom court, sans espace : nom de l'exécutable dans le paquet, dossier d'Application Support et de journaux
    /// (« AtelierDashboard »).
    public let nomCourt: String
    /// Nom montré : titre de la fenêtre du mur, nom affiché du paquet (« Atelier Dashboard »).
    public let nomAffiche: String
    /// Identifiant du paquet : sous-système des journaux, service du trousseau, caches, préfixes des services de plugin.
    public let identifiantPaquet: String
    /// Le dossier d'état du moteur : `state.json`, `services.json`, `services.yaml`, `engine.log`, `refresh.request`…
    public let dossierEtat: URL
    /// Le dossier d'Application Support du produit (`mur.json`, raccourcis, plugins, thèmes, gabarits…).
    public let dossierSupport: URL
    /// Le dossier de journaux durables (`rendu.log`, `ouvertures.log`).
    public let dossierJournaux: URL
    /// Le dossier de caches (pochettes).
    public let dossierCaches: URL
    /// L'agent HTTP présenté aux services tiers qui demandent un contact (LRCLIB).
    public let agentHTTP: String
    /// L'agent HTTP des sondes du moteur (vers les services surveillés).
    public let agentSondes: String
    /// L'icône du paquet, chemin relatif au dépôt ; nil = l'icône générique de macOS. Lue par `Scripts/dev-build.sh`.
    public let icone: String?
    /// Le prénom que le mur salue (« Bonjour Camille »), nil = un salut sans nom. P4 : le cœur l'avait en dur à trois endroits,
    /// le mur public saluait donc l'auteur par son prénom.
    public let prenom: String?

    public init(nomCourt: String, nomAffiche: String, identifiantPaquet: String, dossierEtat: URL,
                 dossierSupport: URL, dossierJournaux: URL, dossierCaches: URL, agentHTTP: String, agentSondes: String,
                 icone: String?, prenom: String? = nil) {
        self.nomCourt = nomCourt; self.nomAffiche = nomAffiche; self.identifiantPaquet = identifiantPaquet
        self.dossierEtat = dossierEtat; self.dossierSupport = dossierSupport; self.dossierJournaux = dossierJournaux
        self.dossierCaches = dossierCaches; self.agentHTTP = agentHTTP; self.agentSondes = agentSondes; self.icone = icone
        self.prenom = prenom
    }

    /// Le salut du mur, sans point : « Bonjour Camille », ou « Bonjour » sans prénom.
    public var salut: String {
        guard let prenom, !prenom.isEmpty else { return L("Bonjour") }
        return L("Bonjour \(prenom)")
    }

    /// Une identité aux dossiers macOS ordinaires : `~/Library/Application Support/<nomCourt>`, `~/Library/Logs/<nomCourt>`,
    /// `~/Library/Caches/<identifiant>`. `dossierEtat` nil = le dossier d'Application Support lui-même.
    public static func standard(nomCourt: String, nomAffiche: String, identifiantPaquet: String, dossierEtat: URL? = nil,
                                 agentHTTP: String, agentSondes: String? = nil, icone: String?, prenom: String? = nil,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) -> IdentiteProduit {
        let bibliotheque = home.appending(path: "Library", directoryHint: .isDirectory)
        let support = bibliotheque.appending(path: "Application Support", directoryHint: .isDirectory)
            .appending(path: nomCourt, directoryHint: .isDirectory)
        return IdentiteProduit(
            nomCourt: nomCourt, nomAffiche: nomAffiche, identifiantPaquet: identifiantPaquet,
            dossierEtat: dossierEtat ?? support, dossierSupport: support,
            dossierJournaux: bibliotheque.appending(path: L("Logs"), directoryHint: .isDirectory)
                .appending(path: nomCourt, directoryHint: .isDirectory),
            dossierCaches: bibliotheque.appending(path: "Caches", directoryHint: .isDirectory)
                .appending(path: identifiantPaquet, directoryHint: .isDirectory),
            agentHTTP: agentHTTP, agentSondes: agentSondes ?? "\(nomCourt)-watchdog/1.0 (swift)", icone: icone,
            prenom: prenom)
    }

    /// Aucun produit n'a déclaré d'identité : tout sous le dossier temporaire, rien de persistant, rien chez personne.
    public static let sansProduit: IdentiteProduit = {
        let racine = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appending(path: "dashboard-sans-produit", directoryHint: .isDirectory)
        return IdentiteProduit(
            nomCourt: "Dashboard", nomAffiche: "Dashboard", identifiantPaquet: "dashboard.sans-produit",
            dossierEtat: racine.appending(path: "etat", directoryHint: .isDirectory),
            dossierSupport: racine.appending(path: "support", directoryHint: .isDirectory),
            dossierJournaux: racine.appending(path: "journaux", directoryHint: .isDirectory),
            dossierCaches: racine.appending(path: "caches", directoryHint: .isDirectory),
            agentHTTP: "Dashboard", agentSondes: "Dashboard-watchdog/1.0 (swift)", icone: nil)
    }()

    /// L'identité du produit qui a lié ce code, lue une fois.
    public static let courante: IdentiteProduit = ProduitMoteur.identiteDeclaree ?? sansProduit

    /// Un journal du produit (`log show --predicate 'subsystem == "<identifiant>"'`).
    public static func journal(_ categorie: String) -> Logger {
        Logger(subsystem: courante.identifiantPaquet, category: categorie)
    }

    // MARK: - Ce que `Scripts/dev-build.sh` lit pour écrire l'Info.plist du paquet

    /// L'argument qui fait imprimer l'identité puis quitter, AVANT toute application (aucune fenêtre, aucun serveur de
    /// fenêtres, aucun moteur) : le script de construction lit le nom, l'identifiant et l'icône dans le binaire même, qui
    /// ne peut donc pas contredire son Info.plist.
    public static let argumentImpression = "--identite-produit"

    /// Les lignes `CLE=valeur` imprimées (pur, testé). Une valeur ne contient jamais de retour à la ligne.
    public var lignesPourLeScript: [String] {
        ["NOM_COURT=\(nomCourt)", "NOM_AFFICHE=\(nomAffiche)", "IDENTIFIANT=\(identifiantPaquet)", "ICONE=\(icone ?? "")"]
            .map { $0.replacingOccurrences(of: "\n", with: " ") }
    }

    /// Imprime l'identité courante et rend le code de sortie si l'argument est là ; nil = lancement ordinaire.
    public static func imprimerSiDemande(_ arguments: [String]) -> Int32? {
        guard arguments.dropFirst().contains(argumentImpression) else { return nil }
        print(courante.lignesPourLeScript.joined(separator: "\n"))
        return 0
    }
}

/// Ce que l'exécutable fournit : l'identité de son produit.
public protocol IdentiteDuProduit {
    static var identiteDuProduit: IdentiteProduit { get }
}

extension ProduitMoteur {
    /// L'identité que le produit déclare, nil = aucune (un autre nom que l'exigence du protocole : l'exécutable déclare la
    /// sienne sur ce même type).
    static var identiteDeclaree: IdentiteProduit? {
        ((ProduitMoteur.self as Any.Type) as? any IdentiteDuProduit.Type)?.identiteDuProduit
    }
}
