// SourcePlugin.swift
//
// UN PLUGIN QUI REMPLIT `musique.source@1` EST UNE SOURCE DE MUSIQUE (PLAN V2 §2.4d).
//
// La source ne lance rien et ne lit rien elle-même : le modèle des plugins lit l'exemplaire à SA cadence (filtre,
// fraîcheur, approbation, comme pour une carte), et la source relève ce que la dernière réponse FRAÎCHE dit de la musique.
// Ses gestes sont les commandes que le manifeste approuvé déclare sous les noms `lecture`, `pause`, `suivant`,
// `precedent` : elles partent par le même chemin qu'un bouton de carte (filtre refait au toucher, une requête, relecture).
//
// Règles :
//   - Une réponse périmée ne dit plus ce qui joue : pas de lecture, santé « ne répond plus ». Jamais un morceau d'il y a
//     dix minutes affiché comme en cours.
//   - La position avance entre deux lectures (le mur lit toutes les 3 s, le plugin à sa cadence) : elle part de la
//     position de la réponse à l'heure qu'elle porte (`generated_at_epoch`), bornée à la durée.
//   - Une pochette n'est chargée que si son site est un de ceux que l'exemplaire a le droit de joindre : sinon une
//     image servirait de canal vers un site que personne n'a approuvé (la boîte d'un plugin `wasm` en sortirait).
//   - Le plugin peut disparaître : la source le DIT (`pluginAbsent`), elle ne retombe jamais en silence sur une autre.

import Foundation

/// Ce que le modèle des plugins sait d'un exemplaire choisi comme source, relevé à l'instant où le mur le lit.
public struct EtatSourcePlugin: Sendable, Equatable {
    /// « Radio · Salon » : le nom lu par la personne.
    public var nom: String
    /// Approuvé, allumé, réglé, et son manifeste approuvé REMPLIT `musique.source@1`.
    public var estSource: Bool
    /// La dernière réponse valable SI elle est fraîche ; nil sinon.
    public var reponseFraiche: ReponsePlugin?
    /// Au moins une lecture a fini depuis le lancement (sinon la source n'a encore rien à dire).
    public var luUneFois: Bool
    /// Les sites que l'exemplaire a le droit de joindre.
    public var hotes: [HoteAutorise]
    /// Les gestes que le manifeste approuvé déclare.
    public var gestes: Set<CommandeMusique>
    /// L'instant du relevé, à l'horloge du modèle qui a jugé la fraîcheur : la position avance sur la MÊME horloge.
    public var instant: Date

    public init(nom: String, estSource: Bool, reponseFraiche: ReponsePlugin?, luUneFois: Bool,
                hotes: [HoteAutorise], gestes: Set<CommandeMusique>, instant: Date) {
        self.nom = nom; self.estSource = estSource; self.reponseFraiche = reponseFraiche; self.luUneFois = luUneFois
        self.hotes = hotes; self.gestes = gestes; self.instant = instant
    }

    /// Les gestes qu'un manifeste déclare : ses commandes dont l'identifiant est le nom de contrat d'un geste.
    public static func gestes(declares manifeste: ManifestePlugin) -> Set<CommandeMusique> {
        Set(manifeste.commandes.compactMap { CommandeMusique.depuis(nomContrat: $0.id) })
    }
}

public struct SourcePlugin: SourceMusique {
    /// La clé de l'exemplaire (`plugin#exemplaire`).
    public let cle: String
    public var identifiant: IdentifiantSource { .plugin(cle) }

    /// Le relevé de l'exemplaire dans le modèle des plugins ; nil = il n'y est plus.
    let releve: @Sendable () async -> EtatSourcePlugin?
    /// Envoie la commande déclarée du geste (filtre refait au toucher) ; `true` si elle a été prise.
    let envoyer: @Sendable (CommandeMusique) async -> Bool

    public init(cle: String, releve: @escaping @Sendable () async -> EtatSourcePlugin?,
                envoyer: @escaping @Sendable (CommandeMusique) async -> Bool) {
        self.cle = cle; self.releve = releve; self.envoyer = envoyer
    }

    public func lecture() async -> LectureEnCours? {
        guard let etat = await releve() else { return nil }
        return Self.lecture(de: etat, cle: cle)
    }

    /// Un geste que le manifeste ne déclare pas ne part pas (et le mur ne l'a pas dessiné) ; un plugin qui n'est plus une
    /// source ne reçoit rien.
    public func commander(_ commande: CommandeMusique) async -> Bool {
        guard let etat = await releve(), etat.estSource, etat.gestes.contains(commande) else { return false }
        return await envoyer(commande)
    }

    public func sante() async -> SanteSource { Self.sante(de: await releve()) }

    public func gestes() async -> Set<CommandeMusique> {
        guard let etat = await releve(), etat.estSource else { return [] }
        return etat.gestes
    }

    public func nom() async -> String? { await releve()?.nom }

    // MARK: Pur

    /// Ce que joue la source, ou nil (pas une source, réponse périmée ou sans musique, rien en lecture).
    public static func lecture(de etat: EtatSourcePlugin, cle: String) -> LectureEnCours? {
        guard etat.estSource, let reponse = etat.reponseFraiche, let l = reponse.musique?.lecture else { return nil }
        return LectureEnCours(
            titre: l.titre, artiste: l.artiste, album: l.album, enLecture: l.enLecture,
            positionSecondes: position(l, genereA: reponse.generatedAtEpoch, maintenant: etat.instant),
            dureeSecondes: l.dureeSecondes,
            urlPochette: pochette(l.pochette, hotes: etat.hotes),
            // L'identité du morceau, préfixée par l'exemplaire : deux sources qui joueraient la même clé restent deux
            // morceaux pour les paroles. Sans clé, le titre, l'artiste et l'album la font.
            cle: "plugin:\(cle):" + (l.cle ?? [l.titre, l.artiste, l.album].joined(separator: "\u{1F}")),
            identifiantSpotify: "")   // jamais un id de plugin dans une URL de paroles Spotify
    }

    /// La position à `maintenant` : celle de la réponse, plus le temps écoulé depuis l'heure qu'elle porte si le morceau
    /// joue, jamais négative, bornée à la durée connue. Une heure de réponse dans le futur (horloge du serveur en avance)
    /// n'ajoute rien.
    public static func position(_ l: LectureMusiquePlugin, genereA epoch: Int, maintenant: Date) -> Double {
        let ecoule = l.enLecture ? max(0, maintenant.timeIntervalSince1970 - Double(epoch)) : 0
        let p = max(0, l.positionSecondes + ecoule)
        return l.dureeSecondes > 0 ? min(p, l.dureeSecondes) : p
    }

    /// La pochette si c'est une adresse `https` (relue par l'analyseur strict) d'un site que l'exemplaire a le droit de
    /// joindre ; nil sinon.
    public static func pochette(_ url: String?, hotes: [HoteAutorise]) -> String? {
        guard let url, let a = AdressePlugin.analyser(url), a.schema == "https",
              hotes.contains(HoteAutorise(hote: a.hote, port: a.port)) else { return nil }
        return url
    }

    /// Pas une source → `pluginAbsent` ; jamais lue → inconnue ; réponse périmée → « ne répond plus » ; réponse fraîche
    /// sans partie musique → illisible ; sinon saine (rien en lecture compris).
    public static func sante(de etat: EtatSourcePlugin?) -> SanteSource {
        guard let etat, etat.estSource else { return .indisponible(.pluginAbsent) }
        guard let reponse = etat.reponseFraiche else { return etat.luUneFois ? .indisponible(.delai) : .inconnue }
        return reponse.musique == nil ? .indisponible(.illisible) : .saine
    }
}
