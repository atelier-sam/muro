import Foundation
import MonitorEngine

// MARK: - Réglages > Versions : tout ce qui est livré, en quatre sections (PLAN §1.9, D-V7)
//
// 23/11 : « chaque widget/plugin doit être versionné de toute manière ». Cette liste est l'endroit où on le VOIT : les
// widgets intégrés (le registre `RegistreVersionsNatives`), les plugins (le manifeste), les gabarits de musique et les thèmes
// (le fichier de la personne). Une seule règle de calcul, PURE et testée ; la vue ne fait que la dessiner.
//
// Quatre sections titrées, jamais une pastille de source répétée sur chaque ligne : « Widgets intégrés », « Plugins »,
// « Gabarits de musique », « Thèmes ». Le thème Atelier est un thème (il est dans le registre parce que le Dashboard le livre,
// pas parce que c'est un widget). Dans chaque section : les PROBLÈMES d'abord (refusé, descente, accord périmé, exemplaire plus
// récent), puis l'ordre alphabétique.
//
// ⚠ Deux numéros qu'on ne mélange jamais, et que chaque fiche dit séparément :
//   - la version de l'UNITÉ : ce que son auteur a livré (`1.2.0`) ;
//   - le CONTRAT (ou le FORMAT) : le `schema` d'un manifeste ou d'un gabarit, le `theme` d'un thème, ce que CE Dashboard sait
//     lire. Un plugin en 1.0.0 peut parler le contrat 2 ; un contrat 3 ne change la version d'aucun plugin. Un widget intégré
//     n'a pas de contrat : sa fiche n'en parle pas.
//
// Une version est dite UNE fois par fiche : dans son titre. Les lignes de la fiche ne la répètent pas.
//
// Tout texte qui vient d'un fichier de la personne ou d'un plugin passe par `TextePlugin.assainir` : la vue le pose en
// `Text(verbatim:)`, jamais en Markdown.

/// Une ligne de la liste.
struct LigneVersion: Identifiable, Equatable, Sendable {
    enum Etat: Equatable, Sendable {
        /// Une version lue (SemVer 2.0).
        case lue
        /// Un gabarit ou un thème qui ne dit pas sa version : valide, « non versionné ».
        case nonVersionnee
        /// Le fichier ou le manifeste est refusé : sa phrase (qui nomme la version en cause) est dans la fiche.
        case refusee
    }

    /// `natif:musique`, `plugin:lampe`, `gabarit:affiche`, `theme:ardoise` : unique, stable. Le préfixe d'un widget intégré est
    /// celui du REGISTRE (`natif:theme-atelier` est dans la section Thèmes) : l'identifiant ne change pas parce qu'on le range.
    let id: String
    let source: SourceUnite
    let nom: String
    /// Le texte de la version telle qu'elle est écrite ; `nil` quand il n'y en a pas (non versionné, ou refusé).
    let version: String?
    let etat: Etat
    /// Un mot sous le nom quand quelque chose mérite d'être dit (« plus ancienne que ton accord (1.2.0) »).
    let remarque: String?
    /// Vrai quand la ligne est un PROBLÈME (descente, accord périmé, exemplaire plus récent, fichier ou manifeste refusé) : la
    /// vue peint sa remarque en orange et la liste la range en tête de sa section. Un champ, pas un test sur les mots de la
    /// remarque (un fichier « affiche-ancienne » n'est pas une alerte).
    var attention: Bool = false

    /// Ce que la ligne dit à voix haute.
    var phrase: String {
        let v = switch etat {
        case .lue: L("version \(version ?? "")")
        case .nonVersionnee: L("non versionné")
        case .refusee: L("refusé")
        }
        return ["\(nom)", source.libelle, v, remarque].compactMap { $0 }.joined(separator: ", ")
    }
}

/// La fiche d'une unité : ce qu'on en sait, en lignes « libellé : valeur », et les phrases qui nomment la version en cause.
struct FicheVersion: Equatable, Sendable {
    struct Ligne: Equatable, Sendable {
        let libelle: String
        let valeur: String
    }

    let id: String
    let nom: String
    let source: SourceUnite
    /// La version, dite dans le TITRE de la fiche (jamais dans une ligne).
    let version: String?
    let etat: LigneVersion.Etat
    let lignes: [Ligne]
    /// Ce qui ne sert qu'à qui développe (fichiers gardés, empreinte) : la vue le range sous un dépliant FERMÉ.
    let details: [Ligne]
    /// Les phrases de repli ou d'erreur de CETTE unité : chacune nomme la version qui les cause.
    let phrases: [String]
}

/// Une section de la liste : un titre, ses lignes (problèmes d'abord, puis alphabétique).
struct SectionVersions: Identifiable, Equatable, Sendable {
    let source: SourceUnite
    let titre: String
    let lignes: [LigneVersion]
    /// Dite à la place des lignes quand la section n'en a aucune.
    let phraseVide: String
    var id: String { source.rawValue }

    /// « 13 widgets intégrés », « 1 plugin » : le pied de la liste.
    var resume: String {
        let n = lignes.count
        return switch source {
        case .natif: n > 1 ? L("\(n) widgets intégrés") : L("\(n) widget intégré")
        case .plugin: n > 1 ? L("\(n) plugins") : L("\(n) plugin")
        case .gabarit: n > 1 ? L("\(n) gabarits") : L("\(n) gabarit")
        case .theme: n > 1 ? L("\(n) thèmes") : L("\(n) thème")
        }
    }
}

struct PlanVersions: Equatable, Sendable {
    /// Les quatre sections, toujours dans cet ordre : widgets intégrés, plugins, gabarits de musique, thèmes.
    let sections: [SectionVersions]
    let fiches: [String: FicheVersion]

    /// Toutes les lignes, section après section : l'ordre de l'écran.
    var lignes: [LigneVersion] { sections.flatMap(\.lignes) }

    func fiche(_ id: String?) -> FicheVersion? { id.flatMap { fiches[$0] } }

    /// Combien d'unités de cette source.
    func nombre(_ source: SourceUnite) -> Int { sections.first { $0.source == source }?.lignes.count ?? 0 }

    /// L'unité du registre qui est un THÈME, pas un widget : elle est rangée dans la section Thèmes.
    static let idThemeAtelier = "theme-atelier"

    // MARK: Calcul

    /// - Parameters:
    ///   - natifs: le registre (`RegistreVersionsNatives.unites`).
    ///   - plugins: les entrées groupées par plugin (`ModelePlugins.groupes`) : le verdict d'approbation est celui du plugin.
    ///   - themes: le dossier des thèmes de la personne, lu ; l'Atelier embarqué vient du registre (`theme-atelier`).
    ///   - gabarits: le dossier des gabarits de musique, lu.
    static func calculer(natifs: [UniteNative], plugins: [[EntreePlugin]], themes: DossierThemes.Liste,
                         gabarits: DossierGabarits.Liste) -> PlanVersions {
        var parSource: [SourceUnite: [LigneVersion]] = [:]
        var fiches: [String: FicheVersion] = [:]
        func ajouter(_ l: LigneVersion, _ f: FicheVersion) { parSource[l.source, default: []].append(l); fiches[l.id] = f }

        for u in natifs { let (l, f) = natif(u); ajouter(l, f) }
        for groupe in plugins where !groupe.isEmpty { let (l, f) = plugin(groupe); ajouter(l, f) }
        for e in gabarits.entrees { let (l, f) = gabarit(e); ajouter(l, f) }
        for e in themes.entrees { let (l, f) = theme(e); ajouter(l, f) }

        let titres: [(SourceUnite, String, String)] = [
            (.natif, L("Widgets intégrés"), L("Aucun widget intégré.")),
            (.plugin, L("Plugins"), L("Aucun plugin dans ton dossier des plugins.")),
            (.gabarit, L("Gabarits de musique"), L("Aucun gabarit dans ton dossier des gabarits de musique.")),
            (.theme, L("Thèmes"), L("Aucun thème.")),
        ]
        let sections = titres.map { source, titre, vide in
            SectionVersions(source: source, titre: titre, lignes: ordonner(parSource[source] ?? []), phraseVide: vide)
        }
        return PlanVersions(sections: sections, fiches: fiches)
    }

    /// Les problèmes d'abord, puis l'ordre alphabétique (français : casse et accents ignorés, « 2 » avant « 10 »). Un nom qui se
    /// répète se range par identifiant : le même dossier donne toujours le même écran.
    static func ordonner(_ lignes: [LigneVersion]) -> [LigneVersion] {
        let fr = Locale(identifier: "fr_FR")
        return lignes.sorted { a, b in
            if a.attention != b.attention { return a.attention }
            let c = a.nom.compare(b.nom, options: [.caseInsensitive, .diacriticInsensitive, .numeric], range: nil, locale: fr)
            if c != .orderedSame { return c == .orderedAscending }
            return a.id < b.id
        }
    }

    // MARK: Un widget intégré (ou le thème Atelier, que le registre porte aussi)

    private static func natif(_ u: UniteNative) -> (LigneVersion, FicheVersion) {
        let id = "natif:\(u.id)"
        let estTheme = u.id == idThemeAtelier
        // Une unité privée (Square, serveur, Home Assistant…) n'est PAS un widget livré : elle se range avec les plugins,
        // sous sa source dite en toutes lettres. Son identifiant garde le préfixe du registre.
        let deLAtelier = u.portee == .atelier
        let source: SourceUnite = estTheme ? .theme : (deLAtelier ? .plugin : .natif)
        let v = u.version.texte
        let nom = TextePlugin.assainir(Traduction.mot(u.nom), max: 64)
        let ligne = LigneVersion(id: id, source: source, nom: nom, version: v, etat: .lue, remarque: nil)
        let dossiers = u.declare.filter { $0.hasSuffix("/") }.count
        let nf = u.fichiers.count
        let fichiers = nf > 1 ? L("\(nf) fichiers") : L("\(nf) fichier")
        let dits = dossiers > 1 ? L("dont \(dossiers) dossiers déclarés") : L("dont \(dossiers) dossier déclaré")
        let fichiersDits = dossiers > 0 ? "\(fichiers), \(dits)" : fichiers
        // Un widget intégré n'a PAS de contrat à lire : sa fiche n'en parle pas. Le thème Atelier a un FORMAT, comme tout thème.
        var lignesFiche: [FicheVersion.Ligne] = [
            .init(libelle: L("Source"), valeur: estTheme
                  ? L("thème : celui de l'app, livré avec lui")
                  : deLAtelier
                  ? [u.origine.map { TextePlugin.assainir($0, max: 64) }, L("installé par toi")].compactMap { $0 }.joined(separator: ", ")
                  : L("intégré : livré avec l'app, son code est celui de l'application")),
        ]
        if estTheme {
            lignesFiche.append(.init(libelle: L("Format"), valeur: L("theme \(ThemeJetons.versionTheme) : ce que cette app lit d'un thème")))
        }
        // Le jargon de la garde (V1.9 phase 2) : utile à qui développe, sous un dépliant fermé.
        let details: [FicheVersion.Ligne] = [
            .init(libelle: L("Sources gardées"), valeur: fichiersDits),
            .init(libelle: L("Empreinte"), valeur: String(u.empreinte.prefix(12))),
            .init(libelle: L("Garde"), valeur: L("un test échoue si ces fichiers changent sans que cette version monte")),
        ]
        return (ligne, FicheVersion(id: id, nom: nom, source: source, version: v, etat: .lue, lignes: lignesFiche,
                                    details: details, phrases: []))
    }

    // MARK: Un plugin

    private static func plugin(_ groupe: [EntreePlugin]) -> (LigneVersion, FicheVersion) {
        let premiere = groupe[0]
        let id = "plugin:\(premiere.pluginId)"
        let plan = PlanApprobationPlugin.calculer(premiere)
        let nom = TextePlugin.assainir(plan.nom, max: 64)
        let origine = L("plugin installé dans ton dossier des plugins")
        guard let m = premiere.manifeste else {
            // Un manifeste refusé : la phrase (celle du contrat, qui cite la version lue quand c'est elle la cause) est dite telle quelle.
            let ligne = LigneVersion(id: id, source: .plugin, nom: nom, version: nil, etat: .refusee, remarque: L("manifeste refusé"),
                                     attention: true)
            let fiche = FicheVersion(
                id: id, nom: nom, source: .plugin, version: nil, etat: .refusee,
                lignes: [.init(libelle: L("Source"), valeur: origine),
                         .init(libelle: L("Dossier"), valeur: TextePlugin.assainir(premiere.pluginId, max: 64))],
                details: [], phrases: plan.problemes)
            return (ligne, fiche)
        }
        let version = TextePlugin.assainir(m.version, max: 64)
        var phrases: [String] = plan.changements + plan.problemes
        var remarque: String? = plan.titreEtat
        var attention = false
        if let d = plan.descente {
            remarque = L("plus ancienne que ton accord (\(d.de))")
            attention = true
        } else if plan.etat == .suspendu {
            remarque = L("a changé depuis ton accord")
            attention = true
        } else if plan.etat == .retire {
            attention = true
        }

        // La version de l'accord n'est dite que si elle DIFFÈRE de l'installée (celle-ci est dans le titre de la fiche) : un
        // plugin à jour n'a rien à ajouter, un plugin jamais approuvé ou refusé n'a pas d'accord (l'état le dit déjà).
        let accord: String?
        switch premiere.approbation {
        case .nonApprouve, .refuse, .retire:
            accord = nil
        case .approuve, .desactive, .suspendu:
            if let notee = premiere.versionApprouvee.map({ TextePlugin.assainir($0, max: 64) }) {
                accord = notee == version ? nil : notee
            } else {
                accord = L("non notée : un accord d'avant le suivi des versions")
            }
        }

        var lignesFiche: [FicheVersion.Ligne] = [
            .init(libelle: L("Source"), valeur: origine),
            .init(libelle: L("Contrat"), valeur: L("schema \(m.schema) : ce plugin parle le contrat \(m.schema) ; cette app lit jusqu'au schema \(versionContratPlugin)")),
        ]
        if let accord { lignesFiche.append(.init(libelle: L("Version de ton accord"), valeur: accord)) }
        lignesFiche.append(.init(libelle: L("État"), valeur: plan.titreEtat))
        lignesFiche.append(.init(libelle: L("Dossier"), valeur: TextePlugin.assainir(premiere.pluginId, max: 64)))
        // Les exemplaires : la version du plugin installée quand ils ont été réglés (`version_posee`), et ceux qu'une version plus
        // récente a écrits, fermés par le Dashboard.
        for e in groupe {
            let x = e.exemplaire
            if x.versionPosee == nil && x.id == ExemplairePlugin.principal && x.nom.isEmpty { continue }
            let note = x.versionPosee.map { L("réglé avec la version \(TextePlugin.assainir($0, max: 64))") } ?? L("sans note de version")
            lignesFiche.append(.init(libelle: L("Exemplaire « \(TextePlugin.assainir(x.nomAffiche, max: 40)) »"), valeur: note))
            if let p = e.etatExemplaire.phraseDeVersion(nomExemplaire: TextePlugin.assainir(x.nomAffiche, max: 40)) {
                phrases.append(p)
                remarque = L("un exemplaire est plus récent que le plugin")
                attention = true
            }
        }
        let ligne = LigneVersion(id: id, source: .plugin, nom: nom, version: version, etat: .lue, remarque: remarque, attention: attention)
        return (ligne, FicheVersion(id: id, nom: nom, source: .plugin, version: version, etat: .lue, lignes: lignesFiche,
                                    details: [], phrases: phrases))
    }

    // MARK: Un gabarit de musique

    private static func gabarit(_ e: DossierGabarits.Entree) -> (LigneVersion, FicheVersion) {
        let id = "gabarit:\(e.id)"
        let fichier = TextePlugin.assainir(e.fichier, max: 80)
        switch e.issue {
        case .gabarit(let g):
            let nom = TextePlugin.assainir(g.nom, max: 64)
            return fichierLu(id: id, source: .gabarit, nom: nom, fichier: fichier, version: g.version,
                             origine: L("gabarit : un fichier de ton dossier des gabarits de musique"),
                             format: L("schema \(GabaritMusique.version) : ce que cette app lit d'un gabarit"), cle: L("à la racine du fichier"))
        case .refuse(let phrase):
            return fichierRefuse(id: id, source: .gabarit, nom: TextePlugin.assainir(e.id, max: 64), fichier: fichier, phrase: phrase)
        }
    }

    // MARK: Un thème

    private static func theme(_ e: DossierThemes.Entree) -> (LigneVersion, FicheVersion) {
        let id = "theme:\(e.id)"
        let fichier = TextePlugin.assainir(e.fichier, max: 80)
        switch e.issue {
        case .theme(let t):
            let nom = TextePlugin.assainir(t.nom, max: 64)
            return fichierLu(id: id, source: .theme, nom: nom, fichier: fichier, version: t.version,
                             origine: L("thème : un fichier de ton dossier des thèmes"),
                             format: L("theme \(ThemeJetons.versionTheme) : ce que cette app lit d'un thème"),
                             cle: L("dans « $extensions » → « fr.atelier-sam.dashboard »"))
        case .refuse(let phrase):
            return fichierRefuse(id: id, source: .theme, nom: TextePlugin.assainir(e.id, max: 64), fichier: fichier, phrase: phrase)
        }
    }

    /// Un fichier de la personne lu : une version, ou « non versionné ».
    private static func fichierLu(id: String, source: SourceUnite, nom: String, fichier: String, version: String?, origine: String,
                                  format: String, cle: String) -> (LigneVersion, FicheVersion) {
        let v = version.map { TextePlugin.assainir($0, max: 64) }
        let etat: LigneVersion.Etat = v == nil ? .nonVersionnee : .lue
        // Le nom du fichier sous le nom lu : deux thèmes peuvent se nommer pareil, leurs fichiers jamais.
        let ligne = LigneVersion(id: id, source: source, nom: nom, version: v, etat: etat, remarque: fichier)
        var phrases: [String] = []
        if v == nil {
            phrases.append(L("Ce fichier ne dit pas sa version : il est « non versionné ». Écris `\"version\": \"1.0.0\"` \(cle) pour la dire."))
        }
        let lignes: [FicheVersion.Ligne] = [
            .init(libelle: L("Source"), valeur: origine),
            .init(libelle: L("Format"), valeur: format),
            .init(libelle: L("Fichier"), valeur: fichier),
        ]
        return (ligne, FicheVersion(id: id, nom: nom, source: source, version: v, etat: etat, lignes: lignes,
                                    details: [], phrases: phrases))
    }

    /// Un fichier refusé : la phrase du refus, qui cite la version lue quand c'est elle la cause. La raison est dans la fiche,
    /// la liste dit seulement « refusé ».
    private static func fichierRefuse(id: String, source: SourceUnite, nom: String, fichier: String,
                                      phrase: String) -> (LigneVersion, FicheVersion) {
        let ligne = LigneVersion(id: id, source: source, nom: nom, version: nil, etat: .refusee, remarque: L("refusé · \(fichier)"),
                                 attention: true)
        let lignes: [FicheVersion.Ligne] = [
            .init(libelle: L("Source"), valeur: L("\(source.libelle) : un fichier de ton dossier")),
            .init(libelle: L("Fichier"), valeur: fichier),
        ]
        return (ligne, FicheVersion(id: id, nom: nom, source: source, version: nil, etat: .refusee, lignes: lignes,
                                    details: [], phrases: [TextePlugin.assainir(phrase, max: 400)]))
    }
}
