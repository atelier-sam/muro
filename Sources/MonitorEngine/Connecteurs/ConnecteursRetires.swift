import Foundation

// MARK: - Les connecteurs que la personne a RETIRÉS, et la garde qui ne sert plus leurs secrets
//
// Pourquoi une liste en plus d'effacer le trousseau : un secret se résout en COUCHES (trousseau → variable d'environnement →
// source de secrets, `SecretStore.resoudre`). Effacer l'élément du trousseau ne suffit donc pas : sur le Mac de développement, le
// gestionnaire de secrets redonnerait le jeton Square à la relecture suivante, et « Retirer » aurait l'air d'avoir marché sans rien couper.
// Un connecteur retiré est NOTÉ ici (préférences : un identifiant, jamais un secret) et `LecteurSecrets` refuse alors ses
// secrets, quelle que soit la couche qui les détient. « Connecter » / « Reconnecter » lève la note.
//
// Les identifiants d'un connecteur (l'identifiant de l'application Spotify, celui de la conversation Telegram) ne sont pas
// gardés : ils n'ouvrent aucun compte, et reconnecter en a besoin.

public final class ConnecteursRetires: @unchecked Sendable {
    /// La clé des préférences : la liste triée des identifiants retirés.
    public static let cleDefaults = "connecteurs.retires"

    /// Celle de l'application. Un banc construit la sienne sur une suite jetable.
    public static let partage = ConnecteursRetires(defaults: .standard)

    private let verrou = NSLock()
    private let defaults: UserDefaults
    private let registre: [Connecteur]
    private var _ids: Set<IdConnecteur>

    public init(defaults: UserDefaults, registre: [Connecteur] = RegistreConnecteurs.livres) {
        self.defaults = defaults
        self.registre = registre
        _ids = Set((defaults.stringArray(forKey: Self.cleDefaults) ?? []).map(IdConnecteur.init(rawValue:)))
    }

    public var ids: Set<IdConnecteur> { verrou.lock(); defer { verrou.unlock() }; return _ids }

    public func estRetire(_ id: IdConnecteur) -> Bool { verrou.lock(); defer { verrou.unlock() }; return _ids.contains(id) }

    /// Cette clé est un SECRET d'un connecteur retiré : personne ne la lit.
    public func bloque(_ cle: SecretKey) -> Bool {
        let retires = ids
        guard !retires.isEmpty else { return false }
        return registre.contains { retires.contains($0.id) && $0.secrets.contains(cle) }
    }

    public func retirer(_ id: IdConnecteur) { modifier { $0.insert(id) } }

    public func retablir(_ id: IdConnecteur) { modifier { $0.remove(id) } }

    private func modifier(_ geste: (inout Set<IdConnecteur>) -> Void) {
        verrou.lock()
        geste(&_ids)
        let liste = _ids.map(\.rawValue).sorted()
        verrou.unlock()
        if liste.isEmpty { defaults.removeObject(forKey: Self.cleDefaults) } else { defaults.set(liste, forKey: Self.cleDefaults) }
    }
}

/// La lecture des secrets de l'application, passée par la garde des connecteurs retirés. `SecretStore` lit par elle ; un
/// banc la construit avec un résolveur factice (jamais le trousseau ni le gestionnaire de secrets de la personne).
public struct LecteurSecrets: Sendable {
    let cache: CacheSecrets
    let retires: ConnecteursRetires

    public init(cache: CacheSecrets, retires: ConnecteursRetires) { self.cache = cache; self.retires = retires }

    /// Lecture SYNCHRONE (cf `SecretStore.value`). Un secret d'un connecteur retiré : nil, sans rien résoudre.
    public func value(_ cle: SecretKey) -> String? {
        if retires.bloque(cle) { return nil }
        return cache.valeur(cle)
    }

    /// Lecture pour le fil principal (cf `SecretStore.valeur`).
    public func valeur(_ cle: SecretKey) async -> String? {
        if retires.bloque(cle) { return nil }
        if let connu = cache.enCache(cle) { return connu }
        return await cache.valeurSansBloquer(cle)
    }

    /// Posé, d'après le cache seul (cf `SecretStore.estPose`). Retiré : « non », jamais « pas encore lu ».
    public func estPose(_ cle: SecretKey) -> Bool? {
        if retires.bloque(cle) { return false }
        return cache.enCache(cle).map { $0?.isEmpty == false }
    }
}
