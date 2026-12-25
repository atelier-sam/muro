import AppKit
import MonitorEngine

// L'écran où vit le mur (24/12). La dalle Wokyis se reconnaît seule ; tout autre petit écran (un bandeau, un Xeneon Edge) devait
// être remis à la main à chaque démarrage. Le mur retient maintenant l'écran où la personne l'a mis en plein écran, et
// Réglages > Général permet d'en choisir un, ou de garder une fenêtre libre.

/// Un écran branché. `id` est l'identifiant que macOS garde d'un branchement à l'autre (le numéro d'affichage, lui, change).
struct EcranBranche: Equatable {
    let id: String
    let nom: String
    /// En points, comme `EcranMural` les compare.
    let taille: CGSize
    var echelle: CGFloat = 1

    var titre: String { "\(nom) (\(Int(taille.width * echelle)) × \(Int(taille.height * echelle)))" }

    @MainActor static func branches() -> [EcranBranche] {
        NSScreen.screens.map { EcranBranche(id: identifiant($0), nom: $0.localizedName, taille: $0.frame.size, echelle: $0.backingScaleFactor) }
    }

    @MainActor static func identifiant(_ e: NSScreen) -> String {
        guard let numero = e.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(numero.uint32Value)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

/// Ce que la personne veut pour l'écran du mur.
enum ChoixEcran: Equatable {
    /// La dalle murale si elle est là, sinon une fenêtre ordinaire.
    case auto
    /// Toujours une fenêtre ordinaire.
    case libre
    case ecran(id: String, nom: String)

    static let cle = "ecranDuMur", cleNom = "ecranDuMur.nom"
    private static let motLibre = "libre"
    static let change = Notification.Name("AtelierDashboard.ecranDuMurChange")

    static func lire(_ ud: UserDefaults = .standard) -> ChoixEcran {
        switch ud.string(forKey: cle) {
        case nil, "": .auto
        case motLibre: .libre
        case let id?: .ecran(id: id, nom: ud.string(forKey: cleNom) ?? "")
        }
    }

    func ecrire(_ ud: UserDefaults = .standard) {
        switch self {
        case .auto: ud.removeObject(forKey: Self.cle); ud.removeObject(forKey: Self.cleNom)
        case .libre: ud.set(Self.motLibre, forKey: Self.cle); ud.removeObject(forKey: Self.cleNom)
        case .ecran(let id, let nom): ud.set(id, forKey: Self.cle); ud.set(nom, forKey: Self.cleNom)
        }
    }

    /// Faut-il retenir l'écran où le mur vient de passer en plein écran ? PUR. Jamais l'écran principal : sur un Mac à un seul
    /// écran, un plein écran d'un soir ferait du mur la première chose vue à chaque démarrage. Ni quand l'app l'a fait d'elle-même.
    func retient(id: String, principal: Bool, parLApp: Bool) -> Bool {
        guard self != .libre, !principal, !parLApp, !id.isEmpty else { return false }
        if case .ecran(id, _) = self { return false }
        return true
    }

    /// Ce que Réglages propose : automatique, chaque écran branché, celui qu'on a choisi même débranché, et la fenêtre libre.
    func options(_ branches: [EcranBranche]) -> [(id: String, titre: String)] {
        var o = [(id: "", titre: L("Automatique"))] + branches.filter { !$0.id.isEmpty }.map { (id: $0.id, titre: $0.titre) }
        if case .ecran(let id, let nom) = self, !branches.contains(where: { $0.id == id }) { o.append((id: id, titre: L("\(nom), débranché"))) }
        return o + [(id: Self.motLibre, titre: L("Une fenêtre libre"))]
    }

    var idDOption: String {
        switch self { case .auto: ""; case .libre: Self.motLibre; case .ecran(let id, _): id }
    }

    static func depuis(idDOption id: String, branches: [EcranBranche]) -> ChoixEcran {
        if id.isEmpty { return .auto }
        if id == motLibre { return .libre }
        return .ecran(id: id, nom: branches.first { $0.id == id }?.nom ?? "")
    }
}

extension EcranMural {
    /// L'écran du mur parmi ceux branchés. Un écran choisi mais débranché laisse la place à la règle automatique : le mur reste visible.
    static func choisir(_ ecrans: [EcranBranche], choix: ChoixEcran) -> Int? {
        switch choix {
        case .libre: nil
        case .auto: choisir(ecrans.map { ($0.nom, $0.taille) })
        case .ecran(let id, _): ecrans.firstIndex { $0.id == id } ?? choisir(ecrans.map { ($0.nom, $0.taille) })
        }
    }
}
