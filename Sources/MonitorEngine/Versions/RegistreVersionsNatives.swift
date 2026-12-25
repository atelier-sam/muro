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
          "version": "1.18.5",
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
            "Sources/AtelierDashboard/Data/SourceSpotifyLocale.swift",
            "Sources/AtelierDashboard/Data/LyricsClient.swift",
            "Sources/AtelierDashboard/Data/AudioTap.swift",
            "Sources/MonitorEngine/Musique/",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMusique.swift"
          ],
          "empreinte": "f8119a9eeb4a00d4967c2179798122812c072f16b45b40c77d0c7520ad82bd1f",
          "fichiers": {
            "Sources/AtelierDashboard/Data/AudioTap.swift": "43a768894ed90ebea7326b5ec62d85257e7a1975a86bbc9e32af59a49e95f155",
            "Sources/AtelierDashboard/Data/LyricsClient.swift": "37aefbe7b9b3b051ddec25c8e9563fc29b5855b4fc8d6f6a8fe61f4533f3bde6",
            "Sources/AtelierDashboard/Data/SourceSpotifyLocale.swift": "5723b3d914c8b85696478d8f2fc1c6b25371bc0da5083aa77e91a5ea65fb78a1",
            "Sources/AtelierDashboard/Data/SpotifyControl.swift": "eea8671139cba8caa72026ad06596474a949e3d638674cd022ae1b4d06c71e64",
            "Sources/AtelierDashboard/Model/Musique/ArbitreMusique.swift": "4993cb7298dd3050d560d4645562a0164efea34982507585d7c3a0dd118ecad7",
            "Sources/AtelierDashboard/Model/Musique/ChoixSourceMusique.swift": "dfc4e8f16d78ac410262e95da15d0f3efdfbd73219dd15aa016a0e16f40e3e94",
            "Sources/AtelierDashboard/Model/Musique/DispositionAmbient.swift": "62bc8cb18b3d5f494f070bcd6493ceb0fdb4339bb441f65d44c40f42de5c9527",
            "Sources/AtelierDashboard/Model/Musique/EtatMusique.swift": "9c8a73b0409b56be89086a3d9e6ec7d01481faf655b7b2c1276fc62ab79de73c",
            "Sources/AtelierDashboard/Model/Musique/FondPochette.swift": "6743e9723a646c9e70a94506ce531fe56a4fc2e4b895e50ddb14ff27d842bf36",
            "Sources/AtelierDashboard/Model/Musique/LibelleLecture.swift": "1985877996c0e2bade81d2b2797279139c3f3e7a8c6d47e941b8e3807ce88a62",
            "Sources/AtelierDashboard/Model/Musique/MusiquePlan.swift": "47942a81a7e6ae2e8fe482e16431cbce0153ead4a6e616fa092391d250b300f1",
            "Sources/AtelierDashboard/Model/Musique/PassageMusique.swift": "b555fbeb3a4827ab0ff1f9d15e69455bd1554d4192f8d5dce417736135062c54",
            "Sources/AtelierDashboard/Model/Musique/PlanAVenir.swift": "c3aa43bccdbadb8e03fa053573b7f0b973505466bad31b96dd7dd737b32b4e85",
            "Sources/AtelierDashboard/Model/Musique/PlanDecorMusical.swift": "663bacb707026e88beac24fa7d6d94c871a6cb814074fd17348ee4a3d735a7ce",
            "Sources/AtelierDashboard/Model/Musique/PlanDispositionMusique.swift": "343fdaba4106ff37d829720e6717cd32901d8084ce7566e2975f1278dc205acb",
            "Sources/AtelierDashboard/Model/Musique/PlanGabaritMusique.swift": "656e74d027019029aea2b3e5b69f9b3693e548fead80ada2507b109fbc69aa17",
            "Sources/AtelierDashboard/Model/Musique/PlanReglagesGabarits.swift": "77392aa2ee61c849aea1283793e752be2ec2e9c1b3c8befcfeaffef7323997f9",
            "Sources/AtelierDashboard/Model/Musique/PlanTuileMusique.swift": "3f433d97eece74cbd07784f2805dc13ce9f8d974ef6c830a8472ecdd70af675f",
            "Sources/AtelierDashboard/Model/Musique/PlanVolMusique.swift": "142889dbd526c96c1686e2f24312559a0e31ab93d292fe3736cfa81c5f07067a",
            "Sources/AtelierDashboard/Model/Musique/QuestionParoles.swift": "30559fb13b22fa4c6a89fa56e2a01535cf13d5521e65a2fe07a56b6c1dd619fe",
            "Sources/AtelierDashboard/UI/DecorMusical.swift": "c8e286dbf6982715a987d7e36ae30d7beaff477415d62e8e768c10cf16931bc3",
            "Sources/AtelierDashboard/UI/Widgets/AmbientWave.swift": "8d1d09896baa9d7fff1d1a6a5e395f358ee525595c8661a34aab43b00987b7e5",
            "Sources/AtelierDashboard/UI/Widgets/BarreScrub.swift": "867840feded13accf0978a664a2008917473c7237569219bf5af35f1eefdb6b4",
            "Sources/AtelierDashboard/UI/Widgets/CommandesLecture.swift": "02206cd1957e17350b620412c6f293017e1435d0938aac51c9cea7774e9e321c",
            "Sources/AtelierDashboard/UI/Widgets/DispositionMusique.swift": "ff45171b4bd88f785d16c971fcba451a39feb0bc9a30ae2850531c56abd86f86",
            "Sources/AtelierDashboard/UI/Widgets/LyricsView.swift": "f62d5aa2f5261b66a80efbf5831481e1f9a8e01b5cef1aedd01c8c3bc3af2e9e",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMusique.swift": "b9155b78a6a712fa4ab671c6b4a98e50636ecfdb7969f7ec1c8f76c905dcabb6",
            "Sources/AtelierDashboard/UI/Widgets/MusicBlock.swift": "6dddf58eec2c0cc385cb925604c070af94928ae08c139883ed664c1614bea077",
            "Sources/AtelierDashboard/UI/Widgets/MusiqueGabaritVue.swift": "6c045e093de699d01673f19776a9f63900746c5ed66abb361264294457cc4bb3",
            "Sources/AtelierDashboard/UI/Widgets/MusiqueVol.swift": "47fd030a05bb8643fccfca85f8187a5368bce220dd5c59a4d51af0e91f2d72c6",
            "Sources/MonitorEngine/Musique/ChoregraphieMusique.swift": "3a175051627b72a265c6ac866c16c578181d0b86d87b18558d1c27cc160fed07",
            "Sources/MonitorEngine/Musique/DossierGabarits.swift": "78dcb695f18ae8868f533fe323c3492cc00d66474d14138f1a400fc81cb3924d",
            "Sources/MonitorEngine/Musique/GabaritMusique.swift": "11d8a2bd3fef428124f1057d317277a34ad2eb024ca2d18fac5822c5730aeef4",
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
          "version": "1.8.7",
          "declare": [
            "Sources/AtelierDashboard/UI/Rdv/",
            "Sources/AtelierDashboard/Model/RdvTuilePlan.swift",
            "Sources/AtelierDashboard/Data/Providers.swift",
            "Sources/AtelierDashboard/Data/ICalParser.swift",
            "Sources/AtelierDashboard/Data/ICalRecurrence.swift",
            "Sources/AtelierDashboard/Data/CalendrierMac.swift",
            "Sources/AtelierDashboard/Data/SourceCalendrierMac.swift"
          ],
          "empreinte": "a22602a84d6cad643bd20fb5662580a49e756c54878ead74ea3b785dba2bba71",
          "fichiers": {
            "Sources/AtelierDashboard/Data/CalendrierMac.swift": "230491cb52412d3f879fc4b69bb839a0c13957033e15e7d5a1a3b296a9efb5d3",
            "Sources/AtelierDashboard/Data/ICalParser.swift": "551284f7d5afe936f64330c9e516f9696ed709968a5610b0261b746f23b62bc0",
            "Sources/AtelierDashboard/Data/ICalRecurrence.swift": "b376deaf276ce7f23aca476ce334384e788b0f45bebb88976b84cc7857cd941b",
            "Sources/AtelierDashboard/Data/Providers.swift": "682e32c39bcc69fcc4aaf556d029cd031531cb7dc1f44169997dfde40e94aaf5",
            "Sources/AtelierDashboard/Data/SourceCalendrierMac.swift": "35fc7f546acae95a7c2fa8b6d9087ecd7f80698d7966c40532f48c9d8e8ae5a0",
            "Sources/AtelierDashboard/Model/RdvTuilePlan.swift": "a5c3edc185e3a563f5a87d439601cd04a273afe47b5d35af7494a00e8ac9d657",
            "Sources/AtelierDashboard/UI/Rdv/ModuleRdv.swift": "8066e061a62e65e08e7b3b7dbf83c3358c4bee491ff7beda62d16f6afafcf114",
            "Sources/AtelierDashboard/UI/Rdv/RdvCarte.swift": "0295b3da9ce15bd99252d6c544b9a601c46915e061ccadad00557e7718e3224c",
            "Sources/AtelierDashboard/UI/Rdv/RdvCartePlan.swift": "d629f0173c42d8256257bd18383786eb523ee49d6640d0f766bf81207b198762",
            "Sources/AtelierDashboard/UI/Rdv/RdvTuile.swift": "6f576e08da93fd504a8e28473a3a4e2f0038f27bff7c907bafa46daa0c9ec129",
            "Sources/AtelierDashboard/UI/Rdv/ReglagesAgendaVue.swift": "b1e5f1e6bbab035267e88bfee9a649b5fe69ab6380e06d3944fc04288bba5b0e"
          }
        },
        {
          "id": "meteo",
          "nom": "Météo",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.7.5",
          "declare": [
            "Sources/AtelierDashboard/UI/Widgets/ModuleMeteo.swift",
            "Sources/AtelierDashboard/UI/Widgets/CarteMeteo.swift",
            "Sources/AtelierDashboard/UI/Widgets/MeteoDebout.swift",
            "Sources/AtelierDashboard/Model/Meteo/",
            "Sources/AtelierDashboard/Data/GeocodageMeteo.swift",
            "Sources/AtelierDashboard/Data/PositionCoreLocation.swift",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesMeteoVue.swift"
          ],
          "empreinte": "626aedd76ab2618fcac8efaf7e0b999f93f7ef3aa6b401b477dcff2a9f827cd2",
          "fichiers": {
            "Sources/AtelierDashboard/Data/GeocodageMeteo.swift": "8022a622bbb29e93e6e6b6bc265d6906b73227f4c7ecee19c30c3b4f610dbc04",
            "Sources/AtelierDashboard/Data/PositionCoreLocation.swift": "c8778af094bafe8d7313aced1bdb7b6a2e7371106ff62d4a544de24f11cbe18a",
            "Sources/AtelierDashboard/Model/Meteo/LecteurMET.swift": "0eaa15b7837cfc3823c6258514323cc3945fc0d8d7825af871ddfd27ba481f8f",
            "Sources/AtelierDashboard/Model/Meteo/LieuMeteo.swift": "d4bb869a63fa8df56bed1a8fca9a13d6485f88a9aab73af6c77db8d9369b7ec1",
            "Sources/AtelierDashboard/Model/Meteo/Pluie.swift": "7378fa7f74ac59681e4888be975360b48c050edf539760f8f987fc4a0e7d3894",
            "Sources/AtelierDashboard/Model/Meteo/PositionMeteo.swift": "3383a265cf6d850945192f325418de8f1269669d8f40259f3fcb4d9791702e14",
            "Sources/AtelierDashboard/Model/Meteo/PrevisionsMET.swift": "07206c20b420b78b866e188d0d0516d295eb58c77a893ed3ec54844bd7f2fe91",
            "Sources/AtelierDashboard/Model/Meteo/RechercheLieuModele.swift": "d4e2215e46b547f96cb74540e59d83d9645c93f5a56f754bfbc2b8fbea05138b",
            "Sources/AtelierDashboard/Model/Meteo/ResumeMeteo.swift": "36696870c2696d61a5ff9a1043e5e8c9fafbee67969f1602187cd05234fcebf4",
            "Sources/AtelierDashboard/Model/Meteo/SuggestionsLieu.swift": "b04c3514ecf339ce960df69c39aadd8a001d1819570e53b4be9c4f70a356c89d",
            "Sources/AtelierDashboard/Model/Meteo/VillesEmbarquees.swift": "da65e11f97fc9797e40a1b91e61dd3b1d8af49e6c3faa7f32b1315bcfc7dce81",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesMeteoVue.swift": "307431a853221711c5432fdc3b06defbcc12a9b26083c00189fad189d3f632f9",
            "Sources/AtelierDashboard/UI/Widgets/CarteMeteo.swift": "a8c4271afc352fced4ebe76ad6e64c8fd6c38672b488bf496136a78fb0520d71",
            "Sources/AtelierDashboard/UI/Widgets/MeteoDebout.swift": "a94fb91d33e42f84fa14a70ca3bed009672db0e036ec6db2497a62eef0f70721",
            "Sources/AtelierDashboard/UI/Widgets/ModuleMeteo.swift": "4c84009154308ca5a9ea494611170c3fbf92f05983eb7a0b92d9a4cce19291cc"
          }
        },
        {
          "id": "horloge",
          "nom": "Horloge",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.0.9",
          "declare": [
            "Sources/AtelierDashboard/UI/Cadence.swift",
            "Sources/AtelierDashboard/Design/ChiffreAnime.swift",
            "Sources/AtelierDashboard/UI/ModuleHorloge.swift"
          ],
          "empreinte": "08f06060c9e0e4fe9f6fb45b57055736d6ef158047544ca6a8fb2966e5872df8",
          "fichiers": {
            "Sources/AtelierDashboard/Design/ChiffreAnime.swift": "fe2f87c4ac0043b2a3c274012993abaf6aea25298080458161d9388de52154aa",
            "Sources/AtelierDashboard/UI/Cadence.swift": "1c4a070ba8d0ad5f9c63ac4f7172aabfaa932d0af2212129ede68c5037790276",
            "Sources/AtelierDashboard/UI/ModuleHorloge.swift": "1119eb9429a2a219c28455b2acc67fe8635857a56ba8b5ce9b1587c77c5c2caf"
          }
        },
        {
          "id": "services",
          "nom": "Services",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.6.5",
          "declare": [
            "Sources/AtelierDashboard/UI/Widgets/CarteServices.swift",
            "Sources/AtelierDashboard/UI/Widgets/ModuleServices.swift",
            "Sources/AtelierDashboard/Data/ServicesFileClient.swift",
            "Sources/AtelierDashboard/Data/ServiceActions.swift",
            "Sources/AtelierDashboard/Model/Preferences/ModeleVisibiliteServices.swift",
            "Sources/MonitorEngine/Models/AlertesRegroupees.swift"
          ],
          "empreinte": "52b8ff392f7587e170b6a8571fa7fcccc913a691321f8138edc7c1796e11731e",
          "fichiers": {
            "Sources/AtelierDashboard/Data/ServiceActions.swift": "825a0ac2e5c5675de02b62a3675971270ce9d3372ea5dc8f5dd0e1e66ade0037",
            "Sources/AtelierDashboard/Data/ServicesFileClient.swift": "46cde4d335ff68f6d5c661c395fe58c51ba27470ae5388ba4f3f38b640e475b0",
            "Sources/AtelierDashboard/Model/Preferences/ModeleVisibiliteServices.swift": "0ac0495342a3ff2c490203c2b16b7a9bbec1b85cd4d186ea2656b21d7ec90ee0",
            "Sources/AtelierDashboard/UI/Widgets/CarteServices.swift": "cd4cbaaf04e6b4a8b86bcfc3ba5db069c6e31431d03a56b3f76c31576225a042",
            "Sources/AtelierDashboard/UI/Widgets/ModuleServices.swift": "cbee3862ef8fcb08f637bcac95a7a22ae580fb9e0f31b9f14e37cc95dbaf13cd",
            "Sources/MonitorEngine/Models/AlertesRegroupees.swift": "55ffe975e537e4e50ad4b20046ef5b3fe662a9bb45ddfe0e509ad8fcdc726ed2"
          }
        },
        {
          "id": "raccourcis",
          "nom": "Raccourcis",
          "source": "natif",
          "portee": "public",
          "d_office": true,
          "version": "1.4.13",
          "declare": [
            "Sources/AtelierDashboard/UI/Raccourcis/",
            "Sources/AtelierDashboard/Model/Raccourcis/",
            "Sources/AtelierDashboard/Data/OuvreurRaccourci.swift",
            "Sources/AtelierDashboard/Data/ApplicationsInstallees.swift",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesRaccourcisVue.swift"
          ],
          "empreinte": "a9752995d2b3078a5c090d69e9bdacba4a59b0426d0515ec545d8cf02244d843",
          "fichiers": {
            "Sources/AtelierDashboard/Data/ApplicationsInstallees.swift": "f5dab9f270d2aa1257f9f7c89ed1308d7f567a803318956f73896c1abb28e8ba",
            "Sources/AtelierDashboard/Data/OuvreurRaccourci.swift": "603af6ea3ce31aa23995eb35538badaf2ffea6ad6409ad254b0da3b0c8271c4e",
            "Sources/AtelierDashboard/Model/Raccourcis/CatalogueIcones.swift": "ea4fb64d45b9dbcebe9d5acb6deb08b4038ccd287f1846b5a89fe8e52fc5db70",
            "Sources/AtelierDashboard/Model/Raccourcis/MagasinRaccourcis.swift": "ed4913c2ceef203c538587800b7cd9b4920fb11c3f0c02e4a686befab847b885",
            "Sources/AtelierDashboard/Model/Raccourcis/ModeleRaccourcis.swift": "eaafc4d67698dfc8be4278d00dcf9d5710810036cf16d8d50c86bc1cde8d43a0",
            "Sources/AtelierDashboard/Model/Raccourcis/Raccourci.swift": "e01b18a9b883c452e6ed2e13c35e9a9d35d8676b956aa87b9abbcda0812b5df2",
            "Sources/AtelierDashboard/Model/Raccourcis/RaccourcisCartePlan.swift": "be08aa988c48b5812be56535c3ed45f3c6f70f83bf9bcf226d5d8d76ea91cd08",
            "Sources/AtelierDashboard/Model/Raccourcis/RangeeRaccourcisPlan.swift": "8c7667c3aafcec9f6644fac30b2ca578516dfa14c16b833635ce1d630656ec53",
            "Sources/AtelierDashboard/UI/Raccourcis/IconeRaccourciVue.swift": "12fd75b713ce62fd61dee49c951d7f885bce9099d31c2aba44a71e65d96863bf",
            "Sources/AtelierDashboard/UI/Raccourcis/ModuleRaccourcis.swift": "00180242c9b3d8ea691cbaa98bdc2bdaaac57cf2d8fed4e2d1d351cc4b6278ac",
            "Sources/AtelierDashboard/UI/Raccourcis/RaccourcisCarte.swift": "2eb18c6e1642970592ced1f6b468adcba3bf462b4342fa2517be61def2b13159",
            "Sources/AtelierDashboard/UI/Raccourcis/RangeeRaccourcis.swift": "d473ce126019b0bbe23d53df5b7b3ef42f7f05ec2c72c8aa2d1390608afa2a1d",
            "Sources/AtelierDashboard/UI/Reglages/ReglagesRaccourcisVue.swift": "c79189de5df39300775b8fa1932d36495b9d712cf9221b577b052a8ec2236129"
          }
        },
        {
          "id": "maison",
          "nom": "Maison",
          "source": "natif",
          "portee": "public",
          "d_office": false,
          "version": "1.2.2",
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
          "empreinte": "f0ce9c1cae94b579b914e0d23d999ec0b828d474c4facc19eea9b64271931b7f",
          "fichiers": {
            "Sources/AtelierDashboard/Model/Plugins/AbonnementsMaison.swift": "62ab8b1f63ba35772323d41bcff7dc65222bd1b24deb766a146b559df1eb44ff",
            "Sources/AtelierDashboard/Model/Plugins/CouleurLampe.swift": "32f08acca0bfc17607d1111360cd6917dafc2e204773fb551463f154970951d0",
            "Sources/AtelierDashboard/Model/Plugins/CouleursScene.swift": "58efc1902f42064c9ff5b16c25bb1d18b95914ab4419e37611b1bdb9aa8a6fc9",
            "Sources/AtelierDashboard/Model/Plugins/EffetsMaisonPlan.swift": "e5df565a05275c8c9459bb7284a74dbf063631a66c7994f90a796b3ce2a349f6",
            "Sources/AtelierDashboard/Model/Plugins/EtatMaison.swift": "26bf623a3b939bc879d6bc73f9d1c0e261340ea6a060808da9ec6e3f2ce31811",
            "Sources/AtelierDashboard/Model/Plugins/GesteVariateur.swift": "7a4e0e6754c57cd9dc7541d4cf8826b0f790fd56532305e4b46b4b86424c78da",
            "Sources/AtelierDashboard/Model/Plugins/PlanAccessoire.swift": "6f85f1854648f17fb78eb406fc4141be289bbfa5dbf018a0ec6d1efb3b38fcbb",
            "Sources/AtelierDashboard/Model/Plugins/PlanMaison.swift": "741a58e9337d6e1de6a1f70fa066b255915842c7b61cfbc5e8da52fd20003025",
            "Sources/AtelierDashboard/Model/Plugins/VariantesMaison.swift": "a81bb5d60b4c1cd8be37cd4785e1e9fe9948817c3d8b60bd45f0e77bdf426a11",
            "Sources/AtelierDashboard/UI/Plugins/Maison/EffetsMaison.swift": "7d593930acc625c07accda8611e0c09ad9f7b3ef3d9bcee3378c1d071900b216",
            "Sources/AtelierDashboard/UI/Plugins/Maison/MailleScene.swift": "de512221b585a46e7f52029c5f7538147c3988800a98ae04139718ccd49fec0b",
            "Sources/AtelierDashboard/UI/Plugins/Maison/MaisonVue.swift": "659f80f0ff5f8ff7e5e7ca20999f9581b7b35b6ee02c915cddb7d0634b437730",
            "Sources/AtelierDashboard/UI/Plugins/Maison/SeancesMaison.swift": "11d981f4c4b7130bd69b7e7c61d12d0dd9c8da5632dc03c69d54e5ae4d17a62d",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuileAccessoire.swift": "06e873fd62ac5bd9e350777a54c7b6c3857ea855d676aca4df97413c6a5da8eb",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuileStatique.swift": "94c2a510cccfdc992a1f69a97a4986ee3934fe90d60619b9d66a2f972e8d16e2",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuilesMaison.swift": "4aba6979cd29ff2664a7587f124765484e184ad8dffa6a2b40bc33f5a506f8e7",
            "Sources/AtelierDashboard/UI/Plugins/Maison/TuilesMaisonVives.swift": "969d16e9ddf57e9a4c24a825653df473f192fb32490c2017972fe24cc3940ee1",
            "Sources/AtelierDashboard/UI/Plugins/Maison/UniteMaison.swift": "7ae02392a637577bef50dbbe3f2100d7f0f3fa09998990872b875fdfd20e41c7",
            "Sources/MonitorEngine/Plugins/Abonnement/ConnexionAbonnement.swift": "09b7397a466b2853ac0f23071b55c319b0310520767dd7bed204d97abb860b85",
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
