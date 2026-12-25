// EquivalencesPlugin.swift
//
// Les clés ANGLAISES du contrat des plugins : une seule table, appliquée une seule fois, avant toute lecture.
//
// Le contrat est né en français (`nom`, `composant`, `donnees`…) et ses clés françaises restent valables pour toujours. Chaque
// clé et chaque mot fermé a aussi son écriture anglaise (`name`, `component`, `data`…). L'arbre est ramené au français juste
// après l'analyse stricte du JSON : les règles, les bornes et les codes de refus n'existent donc qu'une fois.
//
//  - Les octets du fichier ne changent jamais : c'est sur eux que porte l'approbation (`EmpreintesPlugin`).
//  - Les deux écritures de la même clé dans le même objet sont un refus (`cle_en_double`) : en choisir une serait deviner.
//  - La table suit la FORME du contrat (le type de chaque objet), jamais le nom seul : `text` ne veut rien dire dans le corps
//    d'une commande, dont les clés appartiennent au serveur qui le reçoit.
//
// La même table est écrite dans `plugin-sdk/crates/dashboard-plugin/src/equivalences.rs` ; `vecteurs/equivalences.json` prouve
// que les deux sont égales, et que les deux lecteurs en font la même chose.

import Foundation

enum EquivalencesPlugin {
    /// La table. Une ligne par type, `français=anglais`, `>type` dit de quel type est la valeur : `@` un objet, `#` un mot
    /// d'une liste fermée, `*` un objet dont les CLÉS sont libres, `~` un texte où remplacer des gabarits (à toute profondeur ;
    /// `.x}` : la fin d'un gabarit de réglage, derrière sa clé),
    /// `^` un début de texte à remplacer. Une liste a le type de ses éléments.
    static let table = """
    @manifeste nom=name nom_traduit=translated_name composant=component formes=sizes transport>transport relecture_s=refresh_s actions_autorisees=allowed_actions>autorisation reglages=settings>reglage secrets>secret commandes=commands>commande lectures=reads>lecture_declaree abonnement=subscription>abonnement points>points connecteurs=connectors choregraphie=choreography>choregraphie
    @transport argv>dossier chemin=path>dossier url>gabarits hotes=hosts entetes=headers>gabarits
    @autorisation schemas=schemes hotes=hosts
    @reglage cle=key type>type_reglage libelle=label requis=required choix=choices defaut=default aide=help
    @secret nom=name libelle=label hotes=hosts>site oauth2>oauth2 aide=help
    @oauth2 autorisation=authorization jeton=token portees=scopes
    @commande libelle=label methode=method url>gabarits corps=body>gabarits parametres=parameters>parametres domaines=domains entetes=headers>gabarits
    @lecture_declaree methode=method url>gabarits corps=body entetes=headers>gabarits
    @parametre type>type_parametre pas=step
    @abonnement hote=host>site securise=secure attributs=attributes
    @points remplit=provides>point lit=reads>point commande=controls>point
    @choregraphie lecture=play>effet pause>effet
    @reponse donnees=data>donnees actions>action commandes_riches=rich_controls>riche musique=music>musique carte=card>carte
    @donnees valeur=value unite=unit libelle=label tendance=trend>tendance texte=text titre=title lignes=lines>ligne
    @ligne texte=text valeur=value statut=status places=slots>place
    @action type>type_action geste=gesture>geste
    @musique lecture=playback>lecture
    @lecture titre=title artiste=artist en_lecture=playing duree_s=duration_s pochette=artwork cle=key
    @carte phrase=sentence>piece frise=timeline>frise colonnes=columns>colonne pied=footer>piece
    @frise debut=start fin=end maintenant=now rails=tracks>rail
    @rail libelle=label plages=spans>plage
    @plage debut=start fin=end nature=kind>nature libelle=label
    @colonne titre=title sous_titre=subtitle icone=icon pieces=blocks>piece
    @piece type>type_piece titre=title texte=text suite=ending statut=status places=slots>place lignes=lines>ligne_carte autres=others pied=footer valeurs=values libelles=labels surlignee=highlighted legende=caption details>detail chiffres=figures>detail
    @place cle=key etat=state>etat_place titre=title precision=note duree=duration icone=icon courte=short details>detail
    @ligne_carte cle=key rang=rank icone=icon titre=title precision=note etiquettes=tags>etiquette duree=duration statut=status details>detail
    @detail libelle=label valeur=value
    @riche composant=component>type_riche libelle=label piece=room variantes=variants>variante etat=state>etat_riche basculer=toggle regler=set entite=entity icone=icon boutons=buttons>bouton controles=controls>controle
    @etat_riche allume=on niveau=level teinte=tint>teinte texte=text valeur=value unite=unit consigne=target mesure=measured ouverture=opening
    @bouton commande=command membres=members couleurs=colors
    @controle type>type_controle commande=command actif=active valeur=value choisi=selected confirmer=confirm
    *parametres parametre
    #type_reglage texte=text nombre=number booleen=boolean choix=choice adresse=address
    #type_parametre entier=integer
    #point musique.source@1=music.source@1
    #effet eveil=wake releve=rise assoupissement=doze figer=freeze effacer=clear aucun=none
    #tendance hausse=up baisse=down stable=flat
    #type_action commande=command musique=music
    #geste lecture=play suivant=next precedent=previous
    #nature incertaine=uncertain
    #type_piece places=slots liste=list phrase=sentence barres=bars chiffres=figures
    #etat_place libre=free prise=taken surveiller=watch panne=down suspendue=paused inconnue=unknown
    #etiquette priorite=priority court=short suspendu=paused longue=long a_vide=idle pret=ready equite=fairness
    #type_riche variateur=dimmer interrupteur=switch volet=shade accessoire=accessory
    #variante remplissage=fill detaillee=detailed interrupteur=switch
    #teinte alerte=warning actif=active inactif=inactive
    #type_controle bascule=toggle valeur=value choix=choice
    ~gabarits {reglage.={setting. {valeur.={value. {element.entite}={element.entity} .origine}=.origin}
    ^dossier {dossier}/={folder}/
    ^site adresse:=setting:
    """

    static let manifeste = "manifeste"
    static let reponse = "reponse"

    private struct Champ: Sendable {
        let francais: String
        /// nil : le mot est le même dans les deux langues (`transport`).
        let anglais: String?
        /// Le type de sa valeur, s'il y a quelque chose à traduire dedans.
        let contenu: String?
    }

    private struct Paire: Sendable {
        let francais: String
        let anglais: String
    }

    private enum Genre: Sendable {
        case objet([Champ])
        case mots([Paire])
        case dictionnaire(String)
        case gabarits([Paire])
        case debuts([Paire])
    }

    /// La table lue une fois. Une ligne illisible serait sautée ; l'épreuve jumelle du SDK la voit, et la table y est la même.
    private static let genres: [String: Genre] = {
        var g: [String: Genre] = [:]
        for ligne in table.split(separator: "\n") {
            let mots = ligne.split(separator: " ").map(String.init)
            guard let tete = mots.first, let signe = tete.first else { continue }
            let suite = Array(mots.dropFirst())
            let paires = suite.compactMap { m -> Paire? in
                guard let (f, a) = couper(m, "=") else { return nil }
                return Paire(francais: f, anglais: a)
            }
            let genre: Genre
            switch signe {
            case "@":
                genre = .objet(suite.map { m in
                    let (cle, contenu): (String, String?) = couper(m, ">").map { ($0.0, Optional($0.1)) } ?? (m, nil)
                    let (francais, anglais): (String, String?) = couper(cle, "=").map { ($0.0, Optional($0.1)) } ?? (cle, nil)
                    return Champ(francais: francais, anglais: anglais, contenu: contenu)
                })
            case "#": genre = .mots(paires)
            case "*": genre = .dictionnaire(suite.first ?? "")
            case "~": genre = .gabarits(paires)
            case "^": genre = .debuts(paires)
            default: continue
            }
            g[String(tete.dropFirst())] = genre
        }
        return g
    }()

    private static func couper(_ s: String, _ separateur: Character) -> (String, String)? {
        guard let i = s.firstIndex(of: separateur) else { return nil }
        return (String(s[..<i]), String(s[s.index(after: i)...]))
    }

    /// L'objet racine d'un document, ramené aux clés françaises. `racine` : `manifeste` ou `reponse`.
    static func enFrancais(_ o: ObjetJSON, _ racine: String) throws(ErreurContrat) -> ObjetJSON {
        guard case .objet(let champs)? = genres[racine] else { return o }
        return try objet(o, champs)
    }

    private static func objet(_ o: ObjetJSON, _ champs: [Champ]) throws(ErreurContrat) -> ObjetJSON {
        // Dans l'ordre de la table, pour que les deux langages nomment la même paire quand il y en a plusieurs.
        for c in champs {
            if let anglais = c.anglais, o[c.francais] != nil, o[anglais] != nil {
                throw ErreurContrat(.cleEnDouble, "\(c.francais) = \(anglais)")
            }
        }
        var sortie: ObjetJSON = [:]
        for (cle, valeur) in o {
            let champ = champs.first { TexteExact($0.francais) == cle || $0.anglais.map { TexteExact($0) } == cle }
            if let contenu = champ?.contenu {
                sortie[champ.map { TexteExact($0.francais) } ?? cle] = try traduire(valeur, contenu)
            } else {
                sortie[champ.map { TexteExact($0.francais) } ?? cle] = valeur
            }
        }
        return sortie
    }

    /// La profondeur est bornée par le lecteur JSON (`JSONLu.profondeurMax`). Une valeur d'un autre genre que celui du contrat
    /// (un nombre là où un objet est attendu) passe telle quelle : c'est le lecteur du champ qui la refuse.
    private static func traduire(_ v: Any, _ type: String) throws(ErreurContrat) -> Any {
        if let liste = JSONLu.tableau(v) {
            var sortie: [Any] = []
            for x in liste { sortie.append(try traduire(x, type)) }
            return sortie
        }
        guard let genre = genres[type] else { return v }
        if let o = JSONLu.objet(v) {
            switch genre {
            case .objet(let champs): return try objet(o, champs)
            case .dictionnaire(let contenu): return try valeurs(o, contenu)
            // Un corps de commande, des en-têtes : les clés sont au serveur, seuls les gabarits de leurs textes sont à nous.
            case .gabarits: return try valeurs(o, type)
            case .mots, .debuts: return v
            }
        }
        guard let s = JSONLu.chaine(v) else { return v }
        switch genre {
        case .mots(let mots):
            return mots.first { $0.anglais.utf8.elementsEqual(s.utf8) }?.francais ?? s
        case .gabarits(let g):
            // `.literal` : octet pour octet, comme Rust ; la comparaison par défaut tient des écritures différentes pour égales.
            return g.reduce(s) { texte, p in
                p.anglais.hasPrefix(".") ? traduireSuffixe(texte, p) : texte.replacingOccurrences(of: p.anglais, with: p.francais, options: .literal)
            }
        case .debuts(let d):
            for p in d where s.utf8.starts(with: p.anglais.utf8) {
                return p.francais + String(decoding: s.utf8.dropFirst(p.anglais.utf8.count), as: UTF8.self)
            }
            return s
        case .objet, .dictionnaire: return s
        }
    }

    /// Une paire qui commence par « . » est la FIN d'un gabarit de réglage : elle ne se traduit que derrière une clé
    /// (`{reglage.serveur.origin}`). Un réglage, une valeur ou un jeton NOMMÉ « origin » (`{reglage.origin}`) garde son nom. Le
    /// début du gabarit est déjà en français : sa paire vient avant dans la table.
    private static func traduireSuffixe(_ s: String, _ p: Paire) -> String {
        var sortie = "", reste = Substring(s)
        while let r = reste.range(of: p.anglais, options: .literal) {
            sortie += reste[..<r.lowerBound]
            let dedans = sortie.range(of: "{", options: [.literal, .backwards]).map { sortie[$0.upperBound...] } ?? ""
            let cle = dedans.utf8.starts(with: "reglage.".utf8) ? String(decoding: dedans.utf8.dropFirst("reglage.".utf8.count), as: UTF8.self) : ""
            sortie += ReglagePlugin.cleValide(cle) ? p.francais : p.anglais
            reste = reste[r.upperBound...]
        }
        return sortie + reste
    }

    private static func valeurs(_ o: ObjetJSON, _ type: String) throws(ErreurContrat) -> ObjetJSON {
        var sortie: ObjetJSON = [:]
        for (cle, valeur) in o { sortie[cle] = try traduire(valeur, type) }
        return sortie
    }
}
