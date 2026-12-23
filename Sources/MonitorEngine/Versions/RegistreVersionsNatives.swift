// RegistreVersionsNatives.swift
//
// LE registre des versions des unités NATIVES publiques : horloge, météo, musique, rendez-vous iCal, services, raccourcis,
// Maison, thème (PLAN §1.9, D-V2). Les fichiers qui ne sont à aucune unité sont listés au cœur (`CoeurDuDashboard`,
// épreuves). Une seule source : l'écran des Réglages, la garde et le script de montée lisent ce fichier, aucun ne recopie un
// numéro.
//
// DEUX REGISTRES (P5.3c, 17/12). Ce fichier ne porte que les unités PUBLIQUES. Un produit qui lie ses propres unités (des
// modules hors du cœur) les déclare dans le registre de son exécutable (`Sources/<cible>/RegistreVersionsDuProduit.swift`,
// même format) et l'inscrit par `VersionsDuProduit`, le branchement de `IdentiteDuProduit` et `ExtensionsDuProduit` :
// `unites` réunit les deux. Le cœur ne nomme donc plus aucune unité qui n'est pas à lui ; un produit sans registre (le
// produit public) voit les unités publiques seules.
//
// Chaque unité porte aussi sa PORTÉE : `public` = ce que tout Dashboard publié a ; `atelier` = ce qui dépend d'une
// installation particulière, avec son `origine` (le service dont elle dépend). Une unité `atelier` n'est jamais rangée parmi
// les widgets livrés : les Réglages la montrent avec les plugins, et aucune page commune ne la nomme. Le lecteur refuse une
// unité sans portée : décider à qui elle sert n'est pas un oubli qu'on rattrape par défaut.
//
// `d_office` est une chose DISTINCTE : présente dès l'installation d'un Dashboard publié. Maison est publique (Home Assistant
// est un produit répandu) sans être d'office : un plugin officiel que l'on ajoute, et qui montre « Ajouter » tant qu'il ne
// l'est pas. Une unité `atelier` n'est JAMAIS d'office, par construction : le lecteur refuse le contraire.
//
// Chaque unité porte sa VERSION (SemVer 2.0 strict) et l'EMPREINTE de ses sources : la liste `declare` (fichiers, ou
// dossiers terminés par `/`), le sha256 de chaque fichier, et celui du tout. `GardeVersionsNativesTests` recalcule et
// échoue, en nommant le widget et le fichier, si l'empreinte a changé sans que la version monte. Le geste est
// `python3 Scripts/monter-version.py monter <id> --niveau correctif|mineure|majeure` : à la main, jamais en silence.
//
// Pourquoi un littéral JSON dans un fichier Swift, et pas une ressource : l'app est empaquetée à la main (`.app` sans
// `Bundle.module`), et une ressource introuvable au lancement serait une version muette. Un littéral compile ou ne
// compile pas ; le script le réécrit sans toucher au reste du fichier.
//
// Ce que le registre ne couvre pas, dit une fois : une primitive PARTAGÉE qu'aucune liste ne déclare (le thème
// `Tokens.swift` est dans `theme-atelier`, mais `Composants.swift` ou `AppModel.swift` ne sont à personne) : un changement
// qui n'y passe pas ne monte aucune version. Trois unités se partagent un même fichier (`Widgets.swift` dessine les
// services, les rendez-vous ET la météo) : le toucher fait monter les trois, c'est le prix de ne pas redécouper du
// code pour la forme.

import Foundation

/// Ce que l'exécutable d'un produit fournit en plus des unités publiques : le littéral de SON registre des versions, au
/// format de `RegistreVersionsNatives.litteral` (réécrit par `Scripts/monter-version.py`). Il se conforme sur
/// `ProduitMoteur`, comme `IdentiteDuProduit` : c'est le produit qui choisit ses modules, et une épreuve qui ne lie pas
/// l'exécutable voit les unités publiques seules.
public protocol VersionsDuProduit {
    static var registreDesVersions: String { get }
}

extension ProduitMoteur {
    /// Le littéral que le produit déclare, nil = aucun (un autre nom que l'exigence du protocole).
    static var registreDesVersionsDeclare: String? {
        ((ProduitMoteur.self as Any.Type) as? any VersionsDuProduit.Type)?.registreDesVersions
    }
}

public enum RegistreVersionsNatives {

    /// Le schéma du littéral ci-dessous.
    public static let schema = 1

    /// Les unités natives : celles du cœur, dans l'ordre de son registre, puis celles du produit, dans l'ordre du sien.
    /// Vide si l'un des deux littéraux est illisible ou si une unité est dans les deux : la garde le dit alors, par
    /// `lire(_:)` et `reunir(_:_:)`, avant que quiconque affiche une liste vide.
    public static let unites: [UniteNative] = (try? reunir(litteral, ProduitMoteur.registreDesVersionsDeclare)) ?? []

    public static func unite(id: String) -> UniteNative? { unites.first { $0.id == id } }

    /// Le registre du cœur, puis celui d'un produit (nil : aucun). Une unité déclarée dans les deux est refusée : une unité
    /// n'a qu'un registre qui dit sa version (`monter-version.py` refuse le même cas).
    public static func reunir(_ duCoeur: String, _ duProduit: String?) throws(ErreurRegistreVersions) -> [UniteNative] {
        let coeur = try lire(duCoeur)
        guard let duProduit else { return coeur }
        let produit = try lire(duProduit)
        let ids = Set(coeur.map(\.id))
        if let double = produit.first(where: { ids.contains($0.id) }) { throw .doublon(double.id) }
        return coeur + produit
    }

    // MARK: Lecture

    /// Lit le littéral d'un registre. Public pour les épreuves, qui fabriquent le leur.
    public static func lire(_ texte: String) throws(ErreurRegistreVersions) -> [UniteNative] {
        let racine: [String: Any]
        do {
            guard let objet = try JSONSerialization.jsonObject(with: Data(texte.utf8)) as? [String: Any] else {
                throw ErreurRegistreVersions.illisible("ce n'est pas un objet JSON")
            }
            racine = objet
        } catch let e as ErreurRegistreVersions {
            throw e
        } catch {
            throw .illisible("JSON invalide")
        }
        guard let s = racine["schema"] as? Int else { throw .illisible("il manque « schema »") }
        guard s == schema else { throw .schemaInconnu(s) }
        guard let brutes = racine["unites"] as? [[String: Any]], !brutes.isEmpty else {
            throw .illisible("il manque « unites »")
        }
        var vues = Set<String>()
        var lues: [UniteNative] = []
        for brute in brutes {
            let unite = try lireUnite(brute)
            guard vues.insert(unite.id).inserted else { throw .doublon(unite.id) }
            lues.append(unite)
        }
        return lues
    }

    private static func lireUnite(_ o: [String: Any]) throws(ErreurRegistreVersions) -> UniteNative {
        guard let id = o["id"] as? String, ManifestePlugin.idValide(id) else {
            throw .uniteInvalide(id: (o["id"] as? String) ?? "?", raison: "l'identifiant manque ou n'est pas valable")
        }
        func refus(_ raison: String) -> ErreurRegistreVersions { .uniteInvalide(id: id, raison: raison) }
        guard let nom = o["nom"] as? String, !nom.isEmpty else { throw refus("il manque le nom") }
        guard (o["source"] as? String) == SourceUnite.natif.rawValue else { throw refus("la source d'une unité du registre est « natif »") }
        // La portée est OBLIGATOIRE et jamais devinée : une unité sans portée pourrait se retrouver, par défaut, dans la
        // liste de ce que « tout le monde a ».
        guard let textePortee = o["portee"] as? String else { throw refus("il manque la portée (« public » ou « atelier »)") }
        guard let portee = PorteeUnite(rawValue: textePortee) else {
            throw refus("la portée « \(textePortee) » est inconnue (« public » ou « atelier »)")
        }
        // L'origine ne se dit que pour une unité de l'atelier, et s'y dit toujours.
        let origine = o["origine"] as? String
        switch portee {
        case .atelier:
            guard let origine, !origine.isEmpty else { throw refus("une unité « atelier » dit d'où elle vient (« origine »)") }
        case .publique:
            if o["origine"] != nil { throw refus("une unité « public » n'a pas d'origine : elle est livrée avec l'app") }
        }
        // `d_office` : obligatoire (jamais deviné), et jamais vrai pour une unité de l'atelier : ce qui dépend de
        // une installation particulière n'est pas là d'office chez les autres.
        guard let dOffice = o["d_office"] as? Bool else { throw refus("il manque « d_office » (true ou false)") }
        if portee == .atelier, dOffice { throw refus("une unité « atelier » n'est jamais d'office") }
        guard let texteVersion = o["version"] as? String else { throw refus("il manque la version") }
        let version: VersionSemVer
        do { version = try VersionSemVer.lire(texteVersion) } catch {
            throw refus("la version « \(texteVersion) » n'est pas du SemVer 2.0 : \(error.phrase)")
        }
        guard let declare = o["declare"] as? [String], !declare.isEmpty, Set(declare).count == declare.count else {
            throw refus("« declare » doit lister au moins un fichier ou dossier, sans doublon")
        }
        // Un chemin se lit depuis la racine du dépôt : jamais absolu, jamais remonté par `..` (le registre est du code,
        // mais un chemin qui sort de la racine ferait empreinter un fichier qui n'est pas à nous).
        if let mauvais = declare.first(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) {
            throw refus("« \(mauvais) » sort de la racine du dépôt")
        }
        guard let fichiers = o["fichiers"] as? [String: String] else { throw refus("il manque « fichiers »") }
        guard let empreinte = o["empreinte"] as? String else { throw refus("il manque l'empreinte") }
        return UniteNative(id: id, nom: nom, portee: portee, origine: origine, dOffice: dOffice, version: version,
                           declare: declare, fichiers: fichiers, empreinte: empreinte)
    }

    // MARK: Le littéral (réécrit par Scripts/monter-version.py : n'y touche pas à la main)

    static let litteral = #"""
    {
      "schema": 1,
      "unites": [
        {
          "id": "musique",
          "nom": "Musique",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.15.8",
          "declare": [
            "Sources/AtelierDashboard/UI/Widgets/MusicBlock.swift",
            "Sources/AtelierDashboard/UI/Widgets/CommandesLecture.swift",
            "Sources/AtelierDashboard/UI/Widgets/DispositionMusique.swift",
            "Sources/AtelierDashboard/UI/Widgets/MusiqueGabaritVue.swift",
            "Sources/AtelierDashboard/UI/Widgets/MusiqueVol.swift",
            "Sources/AtelierDashboard/UI/Widgets/LyricsView.swift",
            "Sources/AtelierDashboard/UI/Widgets/BarreScrub.swift",
            "Sources/AtelierDashboard/UI/Widgets/AmbientWave.swift",
            "Sources/AtelierDashboard/UI/DecorMusical.swift",
            "Sources/AtelierDashboard/Model/Musique/",
            "Sources/AtelierDashboard/Data/SpotifyControl.swift",
            "Sources/AtelierDashboard/Data/SpotifyAutorisationApp.swift",
            "Sources/AtelierDashboard/Data/SourceSpotifyLocale.swift",
            "Sources/AtelierDashboard/Data/LyricsClient.swift",
            "Sources/AtelierDashboard/Data/AudioTap.swift",
            "Sources/MonitorEngine/Musique/",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMusique.swift"
          ],
          "empreinte": "03173131ca4da7881207518b88eaeb26b57d31a45386a9c319ad4bb66f2211fb",
          "fichiers": {
            "Sources/AtelierDashboard/Data/AudioTap.swift": "43a768894ed90ebea7326b5ec62d85257e7a1975a86bbc9e32af59a49e95f155",
            "Sources/AtelierDashboard/Data/LyricsClient.swift": "37aefbe7b9b3b051ddec25c8e9563fc29b5855b4fc8d6f6a8fe61f4533f3bde6",
            "Sources/AtelierDashboard/Data/SourceSpotifyLocale.swift": "5723b3d914c8b85696478d8f2fc1c6b25371bc0da5083aa77e91a5ea65fb78a1",
            "Sources/AtelierDashboard/Data/SpotifyAutorisationApp.swift": "f318eb85c6beb417fcd0ffcac893699a4b39000e54903d4bbef7db3ecba0ac8c",
            "Sources/AtelierDashboard/Data/SpotifyControl.swift": "bcb044311f216de226b869771c8c2a4d758d84f6b6800595edaedb906e978243",
            "Sources/AtelierDashboard/Model/Musique/ArbitreMusique.swift": "4993cb7298dd3050d560d4645562a0164efea34982507585d7c3a0dd118ecad7",
            "Sources/AtelierDashboard/Model/Musique/ChoixSourceMusique.swift": "dfc4e8f16d78ac410262e95da15d0f3efdfbd73219dd15aa016a0e16f40e3e94",
            "Sources/AtelierDashboard/Model/Musique/DispositionAmbient.swift": "62bc8cb18b3d5f494f070bcd6493ceb0fdb4339bb441f65d44c40f42de5c9527",
            "Sources/AtelierDashboard/Model/Musique/EtatMusique.swift": "9c8a73b0409b56be89086a3d9e6ec7d01481faf655b7b2c1276fc62ab79de73c",
            "Sources/AtelierDashboard/Model/Musique/FondPochette.swift": "6743e9723a646c9e70a94506ce531fe56a4fc2e4b895e50ddb14ff27d842bf36",
            "Sources/AtelierDashboard/Model/Musique/LibelleLecture.swift": "b19a9c8cf6c94e3d6714b553370bb7ea4f928f82bce2d9e3844c828b0b6e0b50",
            "Sources/AtelierDashboard/Model/Musique/MusiquePlan.swift": "ac66b96f4b73dffb2690fa536809ab05aad9dc324bb947902fc5a140c13c7ea3",
            "Sources/AtelierDashboard/Model/Musique/PassageMusique.swift": "b555fbeb3a4827ab0ff1f9d15e69455bd1554d4192f8d5dce417736135062c54",
            "Sources/AtelierDashboard/Model/Musique/PlanAVenir.swift": "120e5ad31d7024aafd90ad1877be238824464cfc8edeede1dfe5324a6cb13bf7",
            "Sources/AtelierDashboard/Model/Musique/PlanDecorMusical.swift": "663bacb707026e88beac24fa7d6d94c871a6cb814074fd17348ee4a3d735a7ce",
            "Sources/AtelierDashboard/Model/Musique/PlanDispositionMusique.swift": "0c0f5f245a2fa34feed9ff6fdb83406a034a7b40e9a567b3be8658f52ec251dc",
            "Sources/AtelierDashboard/Model/Musique/PlanGabaritMusique.swift": "87988d1dfcac3ef2e772279fd204906e5ce91d09ac437962c9cfcdaa03b4ce97",
            "Sources/AtelierDashboard/Model/Musique/PlanReglagesGabarits.swift": "71e22b05be1d34304064b7a9c8da99eb2daa8919facc9cf3cd591a2307ac2960",
            "Sources/AtelierDashboard/Model/Musique/PlanTuileMusique.swift": "3f433d97eece74cbd07784f2805dc13ce9f8d974ef6c830a8472ecdd70af675f",
            "Sources/AtelierDashboard/Model/Musique/PlanVolMusique.swift": "142889dbd526c96c1686e2f24312559a0e31ab93d292fe3736cfa81c5f07067a",
            "Sources/AtelierDashboard/UI/DecorMusical.swift": "c8e286dbf6982715a987d7e36ae30d7beaff477415d62e8e768c10cf16931bc3",
            "Sources/AtelierDashboard/UI/Widgets/AmbientWave.swift": "8d1d09896baa9d7fff1d1a6a5e395f358ee525595c8661a34aab43b00987b7e5",
            "Sources/AtelierDashboard/UI/Widgets/BarreScrub.swift": "867840feded13accf0978a664a2008917473c7237569219bf5af35f1eefdb6b4",
            "Sources/AtelierDashboard/UI/Widgets/CommandesLecture.swift": "02206cd1957e17350b620412c6f293017e1435d0938aac51c9cea7774e9e321c",
            "Sources/AtelierDashboard/UI/Widgets/DispositionMusique.swift": "11bf926f1a1f1e4568e6446f8cc5d5d545fe19aafb152903e8d0a5e4fffb2d5c",
            "Sources/AtelierDashboard/UI/Widgets/LyricsView.swift": "f62d5aa2f5261b66a80efbf5831481e1f9a8e01b5cef1aedd01c8c3bc3af2e9e",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMusique.swift": "4400c09f5e0a85c6538aa23be19b3d1017c4093bbb7d24338df8109e0aa74227",
            "Sources/AtelierDashboard/UI/Widgets/MusicBlock.swift": "a116529a246b90212a3d6fdffdfff3542fcc42034f8d21206f3387401b1ccb2f",
            "Sources/AtelierDashboard/UI/Widgets/MusiqueGabaritVue.swift": "6c045e093de699d01673f19776a9f63900746c5ed66abb361264294457cc4bb3",
            "Sources/AtelierDashboard/UI/Widgets/MusiqueVol.swift": "47fd030a05bb8643fccfca85f8187a5368bce220dd5c59a4d51af0e91f2d72c6",
            "Sources/MonitorEngine/Musique/ChoregraphieMusique.swift": "d1df3ccbf6f77fd5608d1c2938bb7c943c44332a91a390c3bde6650d00a2d948",
            "Sources/MonitorEngine/Musique/DossierGabarits.swift": "78dcb695f18ae8868f533fe323c3492cc00d66474d14138f1a400fc81cb3924d",
            "Sources/MonitorEngine/Musique/GabaritMusique.swift": "d512567da46b48bd0931d149e05562d7925a931c7c4e05ed66fd67b74d32e830",
            "Sources/MonitorEngine/Musique/LectureMediaRemote.swift": "5d4e69c513005ea0981381c6dc7263264e1b40e7d86b9199c5044f125c7b0adf",
            "Sources/MonitorEngine/Musique/MagasinPochettes.swift": "fe91850ff9621c7eb2254dc56942031b9f3d7186fdbd20a5a4a73a85e43e74e8",
            "Sources/MonitorEngine/Musique/PhraseSourceMusique.swift": "8e64f17c5bf6454c2c39fdd8ab83ab1c643894b82b497cfe73211abf682b8246",
            "Sources/MonitorEngine/Musique/SourceMediaRemote.swift": "809e9ddc0690245ab776f1dc6bd8b08bc5d1904be77715158aeee35d4fcb365c",
            "Sources/MonitorEngine/Musique/SourceMusique.swift": "450705552cb468a63bdc8992e69f9adc98d4b1598af8f0d096b26f8672e27fce",
            "Sources/MonitorEngine/Musique/SourcePlugin.swift": "035ae6464657c5429fa8329e99586b32640334190352975342c6ea5ebffac737"
          }
        },
        {
          "id": "rdv",
          "nom": "Rendez-vous",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.6.6",
          "declare": [
            "Sources/AtelierDashboard/UI/Rdv/",
            "Sources/AtelierDashboard/Model/RdvTuilePlan.swift",
            "Sources/AtelierDashboard/UI/Widgets/Widgets.swift",
            "Sources/AtelierDashboard/Data/Providers.swift",
            "Sources/AtelierDashboard/Data/ICalParser.swift",
            "Sources/AtelierDashboard/Data/ICalRecurrence.swift",
            "Sources/AtelierDashboard/Data/CalendrierMac.swift",
            "Sources/AtelierDashboard/Data/SourceCalendrierMac.swift"
          ],
          "empreinte": "647ed31884c7ed8e8b6fb737306652f37dae1e7899bab72cc877e5d7a4cdbf7d",
          "fichiers": {
            "Sources/AtelierDashboard/Data/CalendrierMac.swift": "230491cb52412d3f879fc4b69bb839a0c13957033e15e7d5a1a3b296a9efb5d3",
            "Sources/AtelierDashboard/Data/ICalParser.swift": "dc68019136e8d1821dcb07b3d8344555b8490387008d17240ea3a2f7ec3556cf",
            "Sources/AtelierDashboard/Data/ICalRecurrence.swift": "b376deaf276ce7f23aca476ce334384e788b0f45bebb88976b84cc7857cd941b",
            "Sources/AtelierDashboard/Data/Providers.swift": "d5213b20219121b2e55e135a0b3094a5eb371f3b0c6a6e1a112415161f1516fa",
            "Sources/AtelierDashboard/Data/SourceCalendrierMac.swift": "51a63ce7055b893096739e6087cdad1da45c2c070ec8f783216121f49d80fd75",
            "Sources/AtelierDashboard/Model/RdvTuilePlan.swift": "02fbbba0562b1fb5de9bb5818f3a19ba9c8769b3f66730f7a3732894eb32b806",
            "Sources/AtelierDashboard/UI/Rdv/ModuleRdv.swift": "e6880199c5371e61aa392d90441b70a42e8d5410435cc14b69f2c4b408350e6e",
            "Sources/AtelierDashboard/UI/Rdv/RdvCarte.swift": "ea554beea8343b5ab4f30ccf912aba1da2af9fb1c7090b23300ed4fff9473129",
            "Sources/AtelierDashboard/UI/Rdv/RdvCartePlan.swift": "d629f0173c42d8256257bd18383786eb523ee49d6640d0f766bf81207b198762",
            "Sources/AtelierDashboard/UI/Rdv/ReglagesAgendaVue.swift": "b1e5f1e6bbab035267e88bfee9a649b5fe69ab6380e06d3944fc04288bba5b0e",
            "Sources/AtelierDashboard/UI/Widgets/Widgets.swift": "c80b8021e17be834420cf36c5478c3049138477c48a218e33b2c005c2797b7c8"
          }
        },
        {
          "id": "meteo",
          "nom": "Météo",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.4.3",
          "declare": [
            "Sources/AtelierDashboard/UI/Widgets/Widgets.swift",
            "Sources/AtelierDashboard/Data/Providers.swift",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMeteo.swift",
            "Sources/AtelierDashboard/UI/Widgets/CarteMeteo.swift",
            "Sources/AtelierDashboard/Model/Meteo/",
            "Sources/AtelierDashboard/Data/GeocodageMeteo.swift",
            "Sources/AtelierDashboard/Data/PositionCoreLocation.swift",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesMeteoVue.swift"
          ],
          "empreinte": "7ba09acd54722250b7a624b8e2c61dcd8f47758a9ba2a679819b8045d08d90b3",
          "fichiers": {
            "Sources/AtelierDashboard/Data/GeocodageMeteo.swift": "097ceedd9c765490c60b281e80f885a7b1615685bf7be5d4d85e2bc55049cb3a",
            "Sources/AtelierDashboard/Data/PositionCoreLocation.swift": "08391cae7e1dbe0b3691b229a56333685b5559ecb57b3c8dc199e1f80e8c1e9a",
            "Sources/AtelierDashboard/Data/Providers.swift": "d5213b20219121b2e55e135a0b3094a5eb371f3b0c6a6e1a112415161f1516fa",
            "Sources/AtelierDashboard/Model/Meteo/LieuMeteo.swift": "85e570ea07b9eab1696f3ef50bced6c687b3b2a6ed2acec508d4f3f316755f20",
            "Sources/AtelierDashboard/Model/Meteo/PositionMeteo.swift": "3383a265cf6d850945192f325418de8f1269669d8f40259f3fcb4d9791702e14",
            "Sources/AtelierDashboard/Model/Meteo/RechercheLieuModele.swift": "d5d951c3e7d5c32259ded42a96848e032c817acc97b4683bc8f05054b57c9eb7",
            "Sources/AtelierDashboard/Model/Meteo/ResumeMeteo.swift": "cfc0182d542247d26b861d0e5534b508cb7d9594eda20fdbdb7a2a2b30a87548",
            "Sources/AtelierDashboard/Model/Meteo/SuggestionsLieu.swift": "7a3a762beb2d234f5b6495224bb09b071218081a52f586dae6853653a50a5b24",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesMeteoVue.swift": "f69c6a1ee29bec8df52399aed2fbd8b598d8ac11f72232fbd9fb9d3ded8cba4d",
            "Sources/AtelierDashboard/UI/Widgets/CarteMeteo.swift": "aefa7d00fb7652c1662c82fe5ab607c4a1865f8809e48969da739278a7231b83",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMeteo.swift": "c78c6370fdc5c794d23fc0d1a541a23cf70dc3d4d9445911e2752367c8f55f04",
            "Sources/AtelierDashboard/UI/Widgets/Widgets.swift": "c80b8021e17be834420cf36c5478c3049138477c48a218e33b2c005c2797b7c8"
          }
        },
        {
          "id": "horloge",
          "nom": "Horloge",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.0.8",
          "declare": [
            "Sources/AtelierDashboard/UI/Cadence.swift",
            "Sources/AtelierDashboard/Design/ChiffreAnime.swift",
            "Sources/AtelierDashboard/UI/ModuleHorloge.swift"
          ],
          "empreinte": "8636e465381c88df17e8fbb86ef4dceb938da4217433ededd116d3374b507a84",
          "fichiers": {
            "Sources/AtelierDashboard/Design/ChiffreAnime.swift": "fe2f87c4ac0043b2a3c274012993abaf6aea25298080458161d9388de52154aa",
            "Sources/AtelierDashboard/UI/Cadence.swift": "1c4a070ba8d0ad5f9c63ac4f7172aabfaa932d0af2212129ede68c5037790276",
            "Sources/AtelierDashboard/UI/ModuleHorloge.swift": "04eaadc5f0fbe6235abee13cb3d00f3fd8f8e86b6c2c852ff7697aabfc5db658"
          }
        },
        {
          "id": "services",
          "nom": "Services",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.4.4",
          "declare": [
            "Sources/AtelierDashboard/UI/Widgets/Widgets.swift",
            "Sources/AtelierDashboard/UI/Widgets/ModuleServices.swift",
            "Sources/AtelierDashboard/Data/ServicesFileClient.swift",
            "Sources/AtelierDashboard/Data/ServiceActions.swift",
            "Sources/AtelierDashboard/Model/Preferences/ModeleVisibiliteServices.swift",
            "Sources/MonitorEngine/Models/AlertesRegroupees.swift"
          ],
          "empreinte": "9cf5cc457b79751158a86bba4be3c2cc36d5b7dff85939bc4e4dd231c7023306",
          "fichiers": {
            "Sources/AtelierDashboard/Data/ServiceActions.swift": "7b361c0676018b48fdeee9f74993ea83b82e0c3af5d49ac57f73a8f026dcf6ad",
            "Sources/AtelierDashboard/Data/ServicesFileClient.swift": "fda51d637cee58d16720f89b2c190d63ee031e59f4de5cc883a08bec85634322",
            "Sources/AtelierDashboard/Model/Preferences/ModeleVisibiliteServices.swift": "cd54972cc4313f19578567d0da8101f15bb5f80a1a7300c314c6235cfbdf0d87",
            "Sources/AtelierDashboard/UI/Widgets/ModuleServices.swift": "53ef414c93354ad2a4dbc66f15c44d842d3a7797a555d0b5f299cd2bde48e6ef",
            "Sources/AtelierDashboard/UI/Widgets/Widgets.swift": "c80b8021e17be834420cf36c5478c3049138477c48a218e33b2c005c2797b7c8",
            "Sources/MonitorEngine/Models/AlertesRegroupees.swift": "bffb45a773bab060b3a832cf6f02487062f18da23038db5e51ea8977c2a50141"
          }
        },
        {
          "id": "raccourcis",
          "nom": "Raccourcis",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.4.4",
          "declare": [
            "Sources/AtelierDashboard/UI/Raccourcis/",
            "Sources/AtelierDashboard/Model/Raccourcis/",
            "Sources/AtelierDashboard/Data/OuvreurRaccourci.swift",
            "Sources/AtelierDashboard/Data/ApplicationsInstallees.swift",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesRaccourcisVue.swift"
          ],
          "empreinte": "6a63049e552737744c65f3f7957790d2ec1f1868e44090299096eb13afd79afb",
          "fichiers": {
            "Sources/AtelierDashboard/Data/ApplicationsInstallees.swift": "f5dab9f270d2aa1257f9f7c89ed1308d7f567a803318956f73896c1abb28e8ba",
            "Sources/AtelierDashboard/Data/OuvreurRaccourci.swift": "f600d251e3768bf3a34a603a8c6ad80479d1502824d5da5ec78b1ea1981c3140",
            "Sources/AtelierDashboard/Model/Raccourcis/CatalogueIcones.swift": "ea4fb64d45b9dbcebe9d5acb6deb08b4038ccd287f1846b5a89fe8e52fc5db70",
            "Sources/AtelierDashboard/Model/Raccourcis/MagasinRaccourcis.swift": "b2afb5eb5afcb9ac25c06d33976e51ab8042d08b3a5f9a1f1f6682b8c6cbb5e6",
            "Sources/AtelierDashboard/Model/Raccourcis/ModeleRaccourcis.swift": "eaafc4d67698dfc8be4278d00dcf9d5710810036cf16d8d50c86bc1cde8d43a0",
            "Sources/AtelierDashboard/Model/Raccourcis/Raccourci.swift": "e01b18a9b883c452e6ed2e13c35e9a9d35d8676b956aa87b9abbcda0812b5df2",
            "Sources/AtelierDashboard/Model/Raccourcis/RaccourcisCartePlan.swift": "be08aa988c48b5812be56535c3ed45f3c6f70f83bf9bcf226d5d8d76ea91cd08",
            "Sources/AtelierDashboard/Model/Raccourcis/RangeeRaccourcisPlan.swift": "160917a752260b3f15afcedfdc786d541dfe993551ec62d2d93a7ad7ea5261f3",
            "Sources/AtelierDashboard/UI/Raccourcis/IconeRaccourciVue.swift": "12fd75b713ce62fd61dee49c951d7f885bce9099d31c2aba44a71e65d96863bf",
            "Sources/AtelierDashboard/UI/Raccourcis/ModuleRaccourcis.swift": "730f11b68fdfc5c884cc8a293d7c868baeedff49935f11d73a70c862defbd5da",
            "Sources/AtelierDashboard/UI/Raccourcis/RaccourcisCarte.swift": "005361dee6648809d1e319e4eedafcffddd9f4d01374add7025e19c35e6dbcca",
            "Sources/AtelierDashboard/UI/Raccourcis/RangeeRaccourcis.swift": "6137a102f13edefb260a8c9792426a7041662b5c39029605189619e82545b651",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesRaccourcisVue.swift": "c79189de5df39300775b8fa1932d36495b9d712cf9221b577b052a8ec2236129"
          }
        },
        {
          "id": "maison",
          "nom": "Maison",
          "source": "natif",
          "portee": "public",
          "d_office": false,
          "version": "1.0.10",
          "declare": [
            "Sources/AtelierDashboard/UI/Plugins/Maison/",
            "Sources/AtelierDashboard/Model/Plugins/AbonnementsMaison.swift",
            "Sources/AtelierDashboard/Model/Plugins/CouleurLampe.swift",
            "Sources/AtelierDashboard/Model/Plugins/CouleursScene.swift",
            "Sources/AtelierDashboard/Model/Plugins/EffetsMaisonPlan.swift",
            "Sources/AtelierDashboard/Model/Plugins/EtatMaison.swift",
            "Sources/AtelierDashboard/Model/Plugins/GesteVariateur.swift",
            "Sources/AtelierDashboard/Model/Plugins/PlanAccessoire.swift",
            "Sources/AtelierDashboard/Model/Plugins/PlanMaison.swift",
            "Sources/AtelierDashboard/Model/Plugins/VariantesMaison.swift",
            "Sources/MonitorEngine/Plugins/Abonnement/"
          ],
          "empreinte": "a083497957268cdb172d83053ee548e9235f2f94cd1c30bead45f9042cc0e2fc",
          "fichiers": {
            "Sources/AtelierDashboard/Model/Plugins/AbonnementsMaison.swift": "62ab8b1f63ba35772323d41bcff7dc65222bd1b24deb766a146b559df1eb44ff",
            "Sources/AtelierDashboard/Model/Plugins/CouleurLampe.swift": "32f08acca0bfc17607d1111360cd6917dafc2e204773fb551463f154970951d0",
            "Sources/AtelierDashboard/Model/Plugins/CouleursScene.swift": "58efc1902f42064c9ff5b16c25bb1d18b95914ab4419e37611b1bdb9aa8a6fc9",
            "Sources/AtelierDashboard/Model/Plugins/EffetsMaisonPlan.swift": "e5df565a05275c8c9459bb7284a74dbf063631a66c7994f90a796b3ce2a349f6",
            "Sources/AtelierDashboard/Model/Plugins/EtatMaison.swift": "26bf623a3b939bc879d6bc73f9d1c0e261340ea6a060808da9ec6e3f2ce31811",
            "Sources/AtelierDashboard/Model/Plugins/GesteVariateur.swift": "7a4e0e6754c57cd9dc7541d4cf8826b0f790fd56532305e4b46b4b86424c78da",
            "Sources/AtelierDashboard/Model/Plugins/PlanAccessoire.swift": "6f85f1854648f17fb78eb406fc4141be289bbfa5dbf018a0ec6d1efb3b38fcbb",
            "Sources/AtelierDashboard/Model/Plugins/PlanMaison.swift": "70f1ebf1b1f5928dcfaecb402efc8992ddee3f8192615fc6b2f64b9ec7ac2838",
            "Sources/AtelierDashboard/Model/Plugins/VariantesMaison.swift": "a81bb5d60b4c1cd8be37cd4785e1e9fe9948817c3d8b60bd45f0e77bdf426a11",
            "Sources/AtelierDashboard/UI/Plugins/Maison/EffetsMaison.swift": "7d593930acc625c07accda8611e0c09ad9f7b3ef3d9bcee3378c1d071900b216",
            "Sources/AtelierDashboard/UI/Plugins/Maison/MailleScene.swift": "de512221b585a46e7f52029c5f7538147c3988800a98ae04139718ccd49fec0b",
            "Sources/AtelierDashboard/UI/Plugins/Maison/MaisonVue.swift": "adeb9f32af485af21aa310887cc6fac264609460816447499fe56768d72afafa",
            "Sources/AtelierDashboard/UI/Plugins/Maison/SeancesMaison.swift": "b3b210b3ec9c2b9a7e1a2aecdaa8945a1b9a302110e06278e88071aea3c75125",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuileAccessoire.swift": "c169468f4f394dd301715b2b6886adfacd4fa589545eaf7e0ded1d8a23b4e473",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuileStatique.swift": "94c2a510cccfdc992a1f69a97a4986ee3934fe90d60619b9d66a2f972e8d16e2",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuilesMaison.swift": "9cfb591d95f8bbc6085ed4ed6b756220da72119398cb4756495a22107d0137a4",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuilesMaisonVives.swift": "47f59f2eae4e1d121d3e4d5d4219c1c13e9a05225b51e42a8c868656c10ce241",
            "Sources/AtelierDashboard/UI/Plugins/Maison/UniteMaison.swift": "7ae02392a637577bef50dbbe3f2100d7f0f3fa09998990872b875fdfd20e41c7",
            "Sources/MonitorEngine/Plugins/Abonnement/ConnexionAbonnement.swift": "9faaf4f1c7cf4e69dbca0bf06bf9bcc275c97a1afd3907312d7993971c04b3c8",
            "Sources/MonitorEngine/Plugins/Abonnement/HomeAssistantProtocole.swift": "2962e4a025b18ed8d7367625455b23ce798d581f13ba7653d57febaf1f68c9ff",
            "Sources/MonitorEngine/Plugins/Abonnement/MiroirEntites.swift": "7ce343f0dd8a142112dcb8d1f7de72f36060c0d734ca53afc67ceb138ffe1856",
            "Sources/MonitorEngine/Plugins/Abonnement/PasserelleAbonnement.swift": "47e2927ad6df562e65b71834feb3241d660d670071c8e4c73e96493414015592",
            "Sources/MonitorEngine/Plugins/Abonnement/PolitiqueAbonnement.swift": "4a3050dc086c6fdd7a005f4d6799b508d37ade7004355ea24a702e96de78f5c8"
          }
        },
        {
          "id": "theme-atelier",
          "nom": "Thème Atelier",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.0.7",
          "declare": [
            "Sources/AtelierDashboard/Design/Tokens.swift",
            "Sources/AtelierDashboard/Design/ThemeActif.swift",
            "Sources/AtelierDashboard/Design/Fonts.swift"
          ],
          "empreinte": "a50df8e6921723f058390b5412b6cf042057c31613ea7488737e94379b8bcfc5",
          "fichiers": {
            "Sources/AtelierDashboard/Design/Fonts.swift": "8817e827f59889b39085eec19cf25c151fc82c345c8eff40956a354b6f983691",
            "Sources/AtelierDashboard/Design/ThemeActif.swift": "d1a4f6be26b52d8cb8962b90fe50815a463952ea8046a454ca207697e85744d4",
            "Sources/AtelierDashboard/Design/Tokens.swift": "d42bf59d7784a89570bf99a86c5f4d3c56e981c895a4f42b08427a0ee017058c"
          }
        }
      ]
    }
    """#
}
