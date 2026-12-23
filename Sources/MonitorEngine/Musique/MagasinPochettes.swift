import Foundation
import CryptoKit

/// Les pochettes de « ce qui joue sur le Mac », posées en FICHIERS pour que le mur les lise comme celles de Spotify : par
/// une adresse (`CoverArt`, `CoverColors` lisent une URL ; `file://` passe par le même chemin).
///
/// Pourquoi un fichier et pas une adresse `data:` : la pochette pèse ~236 Ko en base64 (sonde du 28/11). Glissée dans
/// `NowPlaying.artURL`, elle serait comparée à chaque publication du lecteur (toutes les 3 s) et servirait de clé au cache
/// d'images. Un fichier nommé par l'empreinte du contenu donne une adresse courte, stable pour une même pochette, et le
/// même morceau rejoué ne réécrit rien.
///
/// Rangées dans les CACHES de l'utilisateur (jamais `Application Support` : rien d'important n'y vit), `garder` fichiers au
/// plus, les plus anciens retirés. Le dossier est injecté : les tests travaillent dans un dossier jetable.
public struct MagasinPochettes: Sendable {
    public let dossier: URL
    /// Assez pour un aller-retour entre quelques morceaux sans tout réécrire, assez peu pour ne jamais grossir.
    public static let garder = 8

    public init(dossier: URL) { self.dossier = dossier }

    /// `~/Library/Caches/<identifiant du produit>/pochettes-mac` (P4).
    public static func parDefaut(caches: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        -> MagasinPochettes? {
        caches.map {
            MagasinPochettes(dossier: $0.appendingPathComponent(IdentiteProduit.courante.identifiantPaquet, isDirectory: true)
                .appendingPathComponent("pochettes-mac", isDirectory: true))
        }
    }

    /// Pose la pochette et rend son adresse `file://`, ou nil si l'écriture échoue (la lecture reste, sans pochette).
    public func poser(_ donnees: Data, type: String?) -> String? {
        guard !donnees.isEmpty else { return nil }
        let empreinte = SHA256.hash(data: donnees).map { String(format: "%02x", $0) }.joined().prefix(32)
        let fichier = dossier.appendingPathComponent("\(empreinte).\(Self.extension_(type))")
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
            if fm.fileExists(atPath: fichier.path) {
                // Remise à l'heure : la pochette revenue ne sera pas la première retirée.
                try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: fichier.path)
            } else {
                try donnees.write(to: fichier, options: .atomic)
            }
        } catch {
            return nil
        }
        elaguer(garder: fichier)
        return fichier.absoluteString
    }

    /// Retire les plus anciennes au-delà de `garder`, jamais celle qu'on vient de poser.
    func elaguer(garder courant: URL) {
        let fm = FileManager.default
        guard let liste = try? fm.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]),
              liste.count > Self.garder else { return }
        // La courante compte dans les `garder` quelle que soit sa date (une horloge reculée la rendrait « la plus vieille ») :
        // on range les AUTRES et on n'en garde que `garder - 1`.
        let autres = liste.filter { $0.lastPathComponent != courant.lastPathComponent }.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for (url, _) in autres.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.garder - 1) {
            try? fm.removeItem(at: url)
        }
    }

    static func extension_(_ type: String?) -> String {
        switch type?.lowercased() {
        case "image/png": "png"
        case "image/heic": "heic"
        case "image/webp": "webp"
        case "image/gif": "gif"
        default: "jpg"
        }
    }
}
