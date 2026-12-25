import SwiftUI
import MonitorEngine

// MARK: - Les tuiles de la page Maison, DESSINÉES (V1.7)
//
// Chaque composant fermé (lampe, interrupteur, scène, thermostat, volet) a ici sa vue « Dessin » : SANS ÉTAT, elle peint
// ce qu'on lui donne (niveau, allumage, soulèvement, remplissage d'une onde…). C'est ce qui permet de la photographier à
// n'importe quel instant d'une animation (les planches de film posent le nombre qu'un ressort a à t = 25 %) et de la
// comparer d'un thème à l'autre. Les gestes, l'optimisme et la réconciliation vivent dans `TuilesMaisonVives`.
//
// RÈGLE DE CE FICHIER (gardée par `GardeSourcesPluginsTests`) : tout texte venu d'un plugin (nom, pièce, libellé de bouton)
// passe par `Text(verbatim:)`. Les couleurs viennent de la palette du thème ; la teinte d'une lampe est la seule couleur libre.
// Aucune animation propre sauf celles qui ne dépendent que d'une valeur locale de la vue (l'interrupteur, la pression d'un
// bouton) : toutes par un jeton de `Mouvement`.

enum MesuresTuile {
    static let marge: CGFloat = 14
    static let rayon: CGFloat = Radius.widget
    /// Soulèvement d'une tuile en réglage : 1,04.
    static let echelleLevee: CGFloat = 0.04
    static let hauteurCurseur: CGFloat = 18
    static let pastille = CGSize(width: 54, height: 31)
    /// Sous cette hauteur (le plein mur avec son en-tête et ses titres : 137 pt), l'ampoule et le gros chiffre d'une lampe
    /// rétrécissent : sinon, avec la pièce sous le nom, le texte du bas montait de 5 pt sur l'ampoule (mesuré le 23/11).
    static let hauteurCompacte: CGFloat = 150
    /// Jusqu'à cette hauteur (les tuiles d'un écran en hauteur, 76 à 104 pt), le texte occupe toute la tuile : un niveau
    /// peint en hauteur le traverserait forcément. La tuile prend alors la couleur de la lampe et le niveau est une barre
    /// fine en bas.
    static let hauteurBarre: CGFloat = 110
    static let epaisseurBarre: CGFloat = 4
    /// Sous cette largeur (une tuile de la grande forme, 170 pt), le thermostat resserre son bas : consigne, mesure et boutons
    /// réunis tenaient sur 171 pt pour 142 de place, et la mesure était coupée.
    static let largeurEtroite: CGFloat = 190

    /// Où se trouve le curseur d'une lampe « détaillée » dans sa tuile : en bas, dans les marges.
    static func rectCurseur(taille: CGSize) -> CGRect {
        CGRect(x: marge, y: taille.height - marge - hauteurCurseur, width: max(0, taille.width - 2 * marge), height: hauteurCurseur)
    }
}

extension TeinteLampe {
    var couleur: Color { Color(.sRGB, red: rouge, green: vert, blue: bleu, opacity: 1) }
    /// Le haut brillant d'un remplissage : la teinte elle-même sur fond clair, éclaircie sur fond sombre.
    func bord(claire: Bool) -> Color {
        claire ? couleur : melange(vers: TeinteLampe(rouge: 1, vert: 1, bleu: 1), 0.35).couleur
    }
}

// MARK: - La surface d'une tuile

/// Le fond arrondi d'une tuile : surface du thème, ombre, soulèvement (`elevation`, 0 à 1 : échelle 1,04 et ombre plus
/// large). Le `fond` (le remplissage d'une lampe, les lames d'un volet) est rogné à l'arrondi ; le `contenu` est posé dans
/// la marge.
struct SurfaceTuile<Fond: View, Contenu: View>: View {
    let p: Palette
    let taille: CGSize
    var elevation: Double = 0
    var attenuee: Double = 1
    @ViewBuilder var fond: () -> Fond
    @ViewBuilder var contenu: () -> Contenu

    var body: some View {
        let forme = RoundedRectangle(cornerRadius: MesuresTuile.rayon, style: .continuous)
        ZStack(alignment: .topLeading) {
            fond()
            contenu()
                .padding(MesuresTuile.marge)
                .frame(width: taille.width, height: taille.height, alignment: .topLeading)
        }
        .frame(width: taille.width, height: taille.height, alignment: .topLeading)
        .clipShape(forme)
        // POURQUOI l'ombre est celle d'une FORME seule, posée derrière le contenu rogné, et non `.shadow` sur le tout : projetée
        // par l'ensemble (texte, remplissage, lames compris), l'ombre se peignait aussi PAR-DESSUS la tuile dans le rendu des
        // captures (un voile gris au pied d'une tuile claire levée). Une forme pleine ne fait pas d'ombre sur son contenu.
        .background {
            forme.fill(p.surface)
                .shadow(color: p.ombre.opacity((p.estClair ? 0.06 : 0.35) + 0.14 * elevation), radius: 14 + 10 * elevation,
                        y: 6 + 6 * elevation)
        }
        .scaleEffect(1 + MesuresTuile.echelleLevee * elevation)
        .opacity(attenuee)
    }
}

/// La phrase qu'une tuile dit quand elle n'a pas de geste (refus du manifeste, composant inconnu) : au pied de la tuile.
struct PhraseTuile: View {
    let p: Palette
    let texte: String
    var lignes: Int = 4

    var body: some View {
        Text(verbatim: texte)
            .font(Typo.sans(11.5, weight: .medium))
            .foregroundStyle(p.textMuted)
            .lineLimit(lignes)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Briques de texte

private struct NomEtLieu: View {
    let p: Palette
    let nom: String
    let lieu: String?
    var alignement: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignement, spacing: 1) {
            Text(verbatim: nom).font(Typo.sans(15.5, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
            if let lieu, !lieu.isEmpty {
                Text(verbatim: lieu).font(Typo.sans(12.5)).foregroundStyle(p.textMuted).lineLimit(1)
            }
        }
    }
}

/// Un gros nombre qui défile (jamais `.numericText()` brut : `chiffreAnime`). `cle` est la valeur dont le changement le fait défiler.
private struct GrosChiffre: View {
    let p: Palette
    let texte: String
    let cle: Int
    var taille: CGFloat = 34

    var body: some View {
        Text(verbatim: texte)
            .font(Typo.sans(taille, weight: .semibold)).monospacedDigit()
            .foregroundStyle(p.text).lineLimit(1).minimumScaleFactor(0.6)
            .chiffreAnime(cle, duree: Mouvement.Jeton.fonduCourt.duree)
    }
}

/// Une ampoule : pleine allumée, creuse éteinte, l'une se fond dans l'autre. Allumée, elle prend la teinte de SA lampe
/// (une liseuse bleutée a une ampoule bleutée), l'or du thème seulement quand la lampe ne dit pas sa couleur.
private struct Ampoule: View {
    let p: Palette
    let allume: Bool
    var teinte: TeinteLampe? = nil
    var taille: CGFloat = 28

    var body: some View {
        IconeEtat(allume: allume, plein: "lightbulb.fill", creux: "lightbulb",
                  couleurPleine: teinte.map { $0.icone(claire: p.estClair).couleur } ?? p.gold, couleurCreuse: p.textDim, taille: taille)
            // Une scène qui change la couleur de la lampe : l'ampoule se fond dans la nouvelle, sans saut.
            .animationMouvement(.fondu, value: teinte)
    }
}

/// Une prise : pleine et verte allumée (la couleur de sa piste), creuse éteinte, comme l'ampoule. Une prise n'a pas de teinte
/// propre ; une lampe qui se commande comme un interrupteur a son ampoule.
private struct Prise: View {
    let p: Palette
    let allume: Bool
    var taille: CGFloat = 28

    var body: some View {
        IconeEtat(allume: allume, plein: "powerplug.fill", creux: "powerplug", couleurPleine: p.moss, couleurCreuse: p.textDim, taille: taille)
    }
}

/// Le dessin commun d'une icône d'état : deux symboles superposés dont l'un se fond dans l'autre (plein allumé, creux éteint).
private struct IconeEtat: View {
    let allume: Bool
    let plein: String
    let creux: String
    let couleurPleine: Color
    let couleurCreuse: Color
    let taille: CGFloat

    var body: some View {
        ZStack {
            Image(systemName: plein).foregroundStyle(couleurPleine).opacity(allume ? 1 : 0)
            Image(systemName: creux).foregroundStyle(couleurCreuse).opacity(allume ? 0 : 1)
        }
        .font(.system(size: taille, weight: .regular))
        .accessibilityHidden(true)
    }
}

/// La bulle « Réglage » : montrée pendant que la tuile est soulevée.
private struct BulleReglage: View {
    let p: Palette
    let visible: Bool

    var body: some View {
        Text(L("Réglage"))
            .font(Typo.sans(11.5, weight: .semibold))
            .foregroundStyle(p.bg)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(p.text, in: Capsule())
            .opacity(visible ? 1 : 0)
            .animationMouvement(.fonduCourt, value: visible)
            .accessibilityHidden(true)
    }
}

/// Le cadre du bloc de texte du pied d'une tuile de lampe (chiffre, nom, pièce), publié par la tuile pour que son LISERÉ
/// sache où s'interrompre. Une préférence d'ancre : le cadre est lu dans la MÊME passe de mise en page (aucun état, aucune
/// seconde passe : un chiffre qui change de largeur déplace la découpe avec lui).
struct BlocTexteLampeCle: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

// MARK: - Le remplissage lumineux d'une lampe

/// Le dégradé vertical d'une lampe, du bas de la tuile jusqu'à son niveau : dans la teinte de la lampe, plus lumineux vers
/// son bord haut, UNIFORME sur toute la largeur. Son bord est un LISERÉ ADOUCI (`LisereLumineux` : une lueur floue de part et
/// d'autre, plus un filet de 1 pt translucide), jamais un trait opaque : il passe derrière le texte de la tuile (le fond se
/// peint sous le contenu) sans le barrer. Le niveau est un nombre : une vue qui l'anime (ressort du jeton, ou aucune
/// animation sous le doigt) le fait AU-DESSUS ; la hauteur et le décalage de la lueur suivent ce nombre, donc s'animent avec
/// lui.
/// `lisere: false` : le dégradé seul. La tuile d'une lampe peint son liseré À PART (`LisereLumineux`, dans la couche du texte,
/// juste derrière lui) pour pouvoir l'interrompre sous les lettres ; partout ailleurs le liseré va avec le remplissage.
struct RemplissageLumineux: View {
    let p: Palette
    let teinte: TeinteLampe
    let niveau: Double
    let taille: CGSize
    var lisere: Bool = true

    var body: some View {
        let h = taille.height * CGFloat(min(max(niveau, 0), 100) / 100)
        let t = teinte.couleur
        let haut = self.haut
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            // Le haut du dégradé est la TEINTE (jamais éclaircie vers le blanc : c'est ce qui la grisait en sombre ; saturée en
            // sombre pour ne pas virer au kaki). Dans les DEUX thèmes son opacité est la plus forte qui laisse l'encre secondaire
            // à 3,0:1 et l'encre principale à 4,5:1 (`RemplissageLampe.opaciteHautRetenue`) ; une teinte qui tient déjà garde le
            // plafond, rien ne bouge. Le liseré garde le bord clair, c'est lui qui fait la lumière.
            LinearGradient(colors: [haut.teinte.couleur.opacity(haut.opacite), t.opacity(RemplissageLampe.opaciteBas(claire: p.estClair))],
                           startPoint: .top, endPoint: .bottom)
                // Les couleurs se fondent (jeton `fondu`) pendant que la HAUTEUR, posée plus bas, garde le ressort du niveau.
                .animationMouvement(.fondu, value: teinte)
                .frame(height: h)
                // Un niveau nul ne laisse AUCUNE trace : un cadre de hauteur nulle ne rogne pas ses enfants, le dégradé bavait
                // d'un demi-point au pied de la tuile (mesuré sur la capture d'une lampe éteinte). L'opacité suit la hauteur :
                // continue, donc sans saut quand le ressort part de zéro.
                .opacity(Double(min(1, h / 2)))
        }
        .frame(width: taille.width, height: taille.height)
        .overlay {
            if lisere { LisereLumineux(p: p, teinte: teinte, niveau: niveau, taille: taille, decoupe: nil) }
        }
        .allowsHitTesting(false)
    }

    /// La teinte et l'opacité du haut du dégradé : la teinte de la lampe (saturée en sombre, `teinteHaut`), à l'opacité que
    /// permettent les encres et la surface du thème, la même règle en clair et en sombre.
    var haut: (teinte: TeinteLampe, opacite: Double) {
        func rgb(_ c: Color) -> TeinteLampe { let s = c.srgb; return TeinteLampe(rouge: s.r, vert: s.g, bleu: s.b) }
        let brute = RemplissageLampe.teinteHaut(teinte, claire: p.estClair)
        return (brute, RemplissageLampe.opaciteHautRetenue(teinte: brute, surface: rgb(p.surface),
                                                           encrePrincipale: p.text.luminance, encreSecondaire: p.textMuted.luminance,
                                                           claire: p.estClair))
    }
}

/// Le LISERÉ du bord d'un remplissage lumineux : la lueur (une bande de 2 x 7 pt centrée sur le bord, dégradée en cloche,
/// aucun flou à recalculer à chaque image : un dégradé se déplace avec la hauteur du remplissage) et son filet de 1 pt.
/// Même cadre que la tuile (`taille`), pour se superposer au remplissage pixel pour pixel.
/// `decoupe` : un trou dans le liseré, en points dans l'espace de la tuile (`RemplissageLampe.decoupe(bloc:)`), aux bords
/// fondus. C'est un MASQUE : il retire du liseré, il ne peint jamais rien par-dessus le remplissage, qui reste uniforme.
struct LisereLumineux: View {
    let p: Palette
    let teinte: TeinteLampe
    let niveau: Double
    let taille: CGSize
    let decoupe: CGRect?

    var body: some View {
        let h = taille.height * CGFloat(min(max(niveau, 0), 100) / 100)
        let bord = teinte.bord(claire: p.estClair)
        let lueur = RemplissageLampe.lueur
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Color.clear
                .frame(height: h)
                .overlay(alignment: .top) {
                    LinearGradient(stops: RemplissageLampe.profil.map {
                        .init(color: bord.opacity(RemplissageLampe.pic(claire: p.estClair) * $0.part), location: $0.position)
                    }, startPoint: .top, endPoint: .bottom)
                        .frame(height: 2 * lueur)
                        .offset(y: -lueur)
                }
                .overlay(alignment: .top) {
                    Rectangle().fill(bord.opacity(RemplissageLampe.filetOpacite)).frame(height: RemplissageLampe.filetEpaisseur)
                }
                // Même règle que le remplissage : un niveau nul ne laisse aucune trace, l'opacité suit la hauteur.
                .opacity(Double(min(1, h / 2)))
        }
        .frame(width: taille.width, height: taille.height)
        .mask { masque }
        .allowsHitTesting(false)
    }

    /// Tout est visible, sauf le trou : un rectangle arrondi flou retiré (`destinationOut`) d'un plein blanc.
    private var masque: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white)
            if let d = decoupe {
                RoundedRectangle(cornerRadius: RemplissageLampe.decoupeRayon, style: .continuous)
                    .fill(.black)
                    .frame(width: d.width, height: d.height)
                    .offset(x: d.minX, y: d.minY)
                    .blur(radius: RemplissageLampe.decoupeFondu)
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
    }
}

/// La tuile BASSE d'une lampe allumée : un aplat de sa teinte (la même opacité que le haut du dégradé, donc le même
/// contraste du texte), et son niveau en barre fine au pied, sous le nom. Un niveau nul ne laisse aucune trace.
struct AplatLampe: View {
    let p: Palette
    let teinte: TeinteLampe
    let niveau: Double
    let taille: CGSize

    var body: some View {
        let haut = RemplissageLumineux(p: p, teinte: teinte, niveau: niveau, taille: taille).haut
        let course = max(0, taille.width - 2 * MesuresTuile.marge)
        ZStack(alignment: .bottomLeading) {
            haut.teinte.couleur.opacity(haut.opacite)
                .animationMouvement(.fondu, value: teinte)
            Capsule()
                .fill(teinte.bord(claire: p.estClair))
                .frame(width: course * CGFloat(min(max(niveau, 0), 100) / 100), height: MesuresTuile.epaisseurBarre)
                .padding(.leading, MesuresTuile.marge)
                .padding(.bottom, (MesuresTuile.marge - MesuresTuile.epaisseurBarre) / 2)
        }
        .frame(width: taille.width, height: taille.height)
        .opacity(Double(min(1, max(niveau, 0))))
        .allowsHitTesting(false)
    }
}

// MARK: - Lampe : remplissage

struct DessinLampeRemplissage: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    let niveau: Double
    let allume: Bool
    let teinte: TeinteLampe
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil
    var body: some View {
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            // Le remplissage, UNIFORME sur toute la largeur : rien n'est peint par-dessus, rien n'en est retiré.
            if basse {
                AplatLampe(p: p, teinte: teinte, niveau: allume ? niveau : 0, taille: taille)
            } else {
                RemplissageLumineux(p: p, teinte: teinte, niveau: allume ? niveau : 0, taille: taille, lisere: false)
            }
        } contenu: {
            contenuTuile
                // Le liseré du bord, dans la couche du texte mais DERRIÈRE lui (un arrière-plan du contenu), pour s'interrompre
                // sous le bloc de texte : seul le liseré a un trou, jamais le remplissage. La tuile (`SurfaceTuile`) rogne le
                // tout à son arrondi. Le contenu est posé dans la marge : le liseré, lui, vise la tuile entière.
                .backgroundPreferenceValue(BlocTexteLampeCle.self) { ancre in
                    GeometryReader { g in
                        LisereLumineux(p: p, teinte: teinte, niveau: allume && !basse ? niveau : 0, taille: taille,
                                       decoupe: ancre.map {
                                           RemplissageLampe.decoupe(bloc: g[$0].offsetBy(dx: MesuresTuile.marge, dy: MesuresTuile.marge))
                                       })
                            .frame(width: taille.width, height: taille.height)
                            .offset(x: -MesuresTuile.marge, y: -MesuresTuile.marge)
                    }
                }
        }
    }

    private var basse: Bool { taille.height <= MesuresTuile.hauteurBarre }

    /// Le contenu SEUL, sans fond ni liseré : l'ampoule en haut à gauche, le chiffre et le nom TOUJOURS en bas à gauche, à une
    /// place qui ne dépend pas du niveau (le remplissage vit dans le fond, que `SurfaceTuile` peint SOUS le contenu : son bord
    /// passe derrière le texte, jamais par-dessus). Le bloc de texte publie son cadre (`BlocTexteLampeCle`) : le liseré s'y
    /// interrompt (`RemplissageLampe.decoupe`), le remplissage reste uniforme (preuve en pixels :
    /// `ContrasteLampesRemplissageTests`).
    /// Séparé du `body` pour que les tests mesurent le texte seul (rien de coupé, rien de barré par le bord du remplissage).
    @ViewBuilder var contenuTuile: some View {
        let n = Int(niveau.rounded())
        let compacte = taille.height < MesuresTuile.hauteurCompacte
        VStack(alignment: .leading, spacing: 0) {
            Ampoule(p: p, allume: allume, teinte: teinte, taille: compacte ? 22 : 28)
            Spacer(minLength: 0)
            if let phrase { PhraseTuile(p: p, texte: phrase) } else {
                VStack(alignment: .leading, spacing: 0) {
                    GrosChiffre(p: p, texte: PlanMaison.texteNiveau(allume ? n : 0, lampe: true), cle: allume ? n : -1,
                                taille: compacte ? 30 : 34)
                    NomEtLieu(p: p, nom: nom, lieu: lieu)
                }
                .anchorPreference(key: BlocTexteLampeCle.self, value: .bounds) { $0 }
            }
        }
        // La bulle se pose au coin de la TUILE : sans ce cadre plein, « topTrailing » serait celui du texte, qui est étroit.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) { BulleReglage(p: p, visible: elevation > 0.5).offset(x: 4, y: -4) }
    }
}

// MARK: - Lampe : détaillée (curseur + température)

struct DessinLampeDetaillee: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    let temperature: String?
    let niveau: Double
    let allume: Bool
    let teinte: TeinteLampe
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil

    var body: some View {
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            Color.clear
        } contenu: {
            contenuTuile
        }
    }

    @ViewBuilder var contenuTuile: some View {
        let n = Int(niveau.rounded())
        let sousTitre = [lieu, temperature].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                NomEtLieu(p: p, nom: nom, lieu: sousTitre)
                Spacer(minLength: 4)
                Ampoule(p: p, allume: allume, teinte: teinte)
            }
            Spacer(minLength: 0)
            if let phrase { PhraseTuile(p: p, texte: phrase) } else {
                GrosChiffre(p: p, texte: PlanMaison.texteNiveau(allume ? n : 0, lampe: true), cle: allume ? n : -1)
                Color.clear.frame(height: 8)
                CurseurLumineux(p: p, teinte: teinte, niveau: allume ? niveau : 0)
            }
        }
    }
}

/// Le curseur d'une lampe détaillée : une gorge, un remplissage qui porte la teinte de la lampe.
struct CurseurLumineux: View {
    let p: Palette
    let teinte: TeinteLampe
    let niveau: Double

    var body: some View {
        let t = teinte.couleur
        Capsule().fill(p.surfaceDeep)
            .frame(height: MesuresTuile.hauteurCurseur)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    let l = max(MesuresTuile.hauteurCurseur, g.size.width * CGFloat(min(max(niveau, 0), 100) / 100))
                    Capsule()
                        .fill(LinearGradient(colors: [t.opacity(0.75), t.opacity(1)], startPoint: .leading, endPoint: .trailing))
                        // Les couleurs se fondent (`fondu`) ; la largeur, posée plus bas, garde le ressort du niveau.
                        .animationMouvement(.fondu, value: teinte)
                        .frame(width: l)
                        .opacity(niveau > 0 ? 1 : 0)
                }
            }
            .clipShape(Capsule())
    }
}

// MARK: - Interrupteur (composant, et variante d'une lampe)

/// La pastille d'un interrupteur : le rond glisse au ressort du jeton `petit`, la gorge change de couleur en fondu court.
struct PastilleInterrupteur: View {
    let p: Palette
    let allume: Bool
    /// La teinte du SUJET : celle de la lampe quand l'interrupteur en est une variante ; sans elle (une prise), le vert du thème.
    var teinte: TeinteLampe? = nil

    var body: some View {
        let piste = teinte.map { $0.couleur } ?? p.moss
        ZStack(alignment: allume ? .trailing : .leading) {
            // ÉTEINTE, la piste est sa gorge (`surfaceDeep`) cernée d'un trait du thème : sans lui, en sombre, elle se fondait dans
            // la tuile (relu sur les captures du 23/11). ALLUMÉE, elle prend la teinte du sujet et une petite lueur.
            Capsule().fill(allume ? piste : p.surfaceDeep)
                .overlay { Capsule().strokeBorder(p.textDim.opacity(allume ? 0 : 0.8), lineWidth: 1.5) }
                .shadow(color: piste.opacity(allume ? 0.55 : 0), radius: 5)
                .animationMouvement(.fonduCourt, value: allume)
            Circle().fill(allume ? (p.estClair ? p.surface : p.text) : p.textMuted)
                .shadow(color: p.ombre.opacity(0.35), radius: 2, y: 1)
                .frame(width: 24, height: 24)
                .padding(3.5)
        }
        .frame(width: MesuresTuile.pastille.width, height: MesuresTuile.pastille.height)
        .animationMouvement(.petit, value: allume)
        .accessibilityHidden(true)
    }
}

struct DessinInterrupteur: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    let allume: Bool
    /// Une lampe dont la variante est « interrupteur » garde son ampoule ; un interrupteur seul a l'icône de la prise.
    var ampoule: Bool = false
    /// La teinte de la lampe (variante d'une lampe) : celle de l'ampoule et de la piste allumée. Nil : une prise.
    var teinte: TeinteLampe? = nil
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil

    var body: some View {
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            Color.clear
        } contenu: {
            contenuTuile
        }
    }

    /// En haut à gauche, l'icône de l'état (l'ampoule d'une lampe, sinon la prise) avec son mot ; au pied, le nom et la pastille.
    /// Comme la tuile d'une lampe : sans cette icône, le milieu d'une prise restait un grand vide. Sous la hauteur compacte
    /// (le plein mur avec en-tête et titres), l'icône rétrécit comme celle de la lampe.
    @ViewBuilder var contenuTuile: some View {
        let compacte = taille.height < MesuresTuile.hauteurCompacte
        let icone: CGFloat = compacte ? 22 : 28
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if ampoule {
                    Ampoule(p: p, allume: allume, teinte: teinte, taille: icone)
                } else {
                    Prise(p: p, allume: allume, taille: icone)
                }
                if phrase != nil {
                    // Un refus ou un échec garde le nom en haut : la phrase, qui prend la place du bas, ne le recouvre pas.
                    NomEtLieu(p: p, nom: nom, lieu: lieu)
                } else {
                    Text(verbatim: allume ? L("Allumée") : L("Éteinte"))
                        .font(Typo.sans(13)).foregroundStyle(p.textMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let phrase { PhraseTuile(p: p, texte: phrase) } else {
                HStack(alignment: .bottom) {
                    NomEtLieu(p: p, nom: nom, lieu: lieu)
                    Spacer(minLength: 4)
                    PastilleInterrupteur(p: p, allume: allume, teinte: teinte)
                }
            }
        }
    }
}

// MARK: - Scène

/// Un bouton de scène tel que le dessin le reçoit : son remplissage d'accent (0 vide, 1 plein) et le point d'où l'onde part.
struct BoutonSceneDessin: Identifiable, Equatable {
    var id: String { commande }
    let commande: String
    let libelle: String
    let remplissage: Double
    /// Le point du toucher dans le bouton, 0 à 1 sur chaque axe (le centre quand rien n'a été touché).
    let origine: CGPoint
    /// Les couleurs de la scène (V1.7 bis) : la maille de neuf teintes (`CouleursScene.maille`), vide quand on ne les connaît
    /// pas (le bouton garde alors son dessin d'avant : fond creux, onde d'accent).
    var maille: [TeinteLampe] = []
}

struct DessinScene: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let boutons: [BoutonSceneDessin]
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil

    /// La police et la marge d'un libellé de bouton (les tests mesurent qu'un libellé tient dans son bouton).
    static let fonteBouton = Typo.sans(13.5, weight: .medium)
    static let margeBouton: CGFloat = 9
    /// Un libellé trop large pour son bouton rétrécit jusqu'à ce facteur, jamais en dessous : il ne se coupe pas.
    static let reductionMax: Double = 0.75

    /// Les cadres des boutons dans la tuile (le repère de la tuile, marge comprise) : le dessin ET le geste les lisent.
    static func cadres(taille: CGSize, nombre: Int) -> [CGRect] {
        guard nombre > 0 else { return [] }
        let colonnes = 2, ecart: CGFloat = 8
        let lignes = (nombre + colonnes - 1) / colonnes
        let largeur = (taille.width - 2 * MesuresTuile.marge - ecart * CGFloat(colonnes - 1)) / CGFloat(colonnes)
        let zoneH = taille.height - 2 * MesuresTuile.marge - 24
        let hauteur = max(24, min(40, (zoneH - ecart * CGFloat(lignes - 1)) / CGFloat(lignes)))
        let basZone = taille.height - MesuresTuile.marge
        let haut = basZone - CGFloat(lignes) * hauteur - CGFloat(lignes - 1) * ecart
        return (0..<nombre).map { i in
            CGRect(x: MesuresTuile.marge + CGFloat(i % colonnes) * (largeur + ecart),
                   y: haut + CGFloat(i / colonnes) * (hauteur + ecart), width: largeur, height: hauteur)
        }
    }

    var body: some View {
        let cadres = Self.cadres(taille: taille, nombre: boutons.count)
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            Color.clear
        } contenu: {
            contenuTuile
        }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(boutons.enumerated()), id: \.element.id) { i, b in
                    if i < cadres.count {
                        BoutonScene(p: p, bouton: b, taille: cadres[i].size)
                            .offset(x: cadres[i].minX, y: cadres[i].minY)
                    }
                }
            }
        }
    }
}

extension DessinScene {
    /// Le texte posé en haut de la tuile (les boutons sont dessinés par-dessus, dans leurs cadres).
    @ViewBuilder var contenuTuile: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Les boutons tiennent le bas de la tuile : la phrase d'un échec prend la place du NOM, au-dessus d'eux, au lieu de
            // se glisser dessous (constaté sur la capture : texte et boutons se recouvraient).
            if let phrase {
                PhraseTuile(p: p, texte: phrase, lignes: 2)
            } else {
                Text(verbatim: nom).font(Typo.sans(15.5, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct BoutonScene: View {
    let p: Palette
    let bouton: BoutonSceneDessin
    let taille: CGSize

    var body: some View {
        let forme = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let r = OndeSceneCourbe.rayon(remplissage: bouton.remplissage,
                                      max: OndeSceneCourbe.rayonMax(origine: bouton.origine, taille: taille))
        let peint = !bouton.maille.isEmpty
        let plein = bouton.remplissage > 0.5
        // Sur une maille de couleurs, le texte d'un bouton plein se lit en sombre ou en clair selon la maille, jamais selon le
        // thème : la couleur de la scène décide du fond, donc du contraste.
        let texte: Color = {
            guard plein else { return p.text }
            guard peint else { return p.surface }
            return CouleursScene.texteSombre(sur: bouton.maille) ? Color.black.opacity(0.82) : Color.white
        }()
        ZStack(alignment: .topLeading) {
            forme.fill(p.surfaceDeep)
            if peint {
                FondBoutonScenePeint(maille: bouton.maille, claire: p.estClair,
                                     centre: CGPoint(x: bouton.origine.x * taille.width, y: bouton.origine.y * taille.height),
                                     rayon: r, taille: taille)
            } else {
                Circle().fill(p.accent)
                    .frame(width: 2 * r, height: 2 * r)
                    .offset(x: bouton.origine.x * taille.width - r, y: bouton.origine.y * taille.height - r)
            }
            Text(verbatim: bouton.libelle)
                .font(DessinScene.fonteBouton)
                .foregroundStyle(texte)
                .lineLimit(1).minimumScaleFactor(DessinScene.reductionMax)
                .padding(.horizontal, DessinScene.margeBouton)
                .frame(width: taille.width, height: taille.height, alignment: .leading)
        }
        .frame(width: taille.width, height: taille.height, alignment: .topLeading)
        .clipShape(forme)
        // La lueur d'un bouton actif déborde du bouton : elle se pose DERRIÈRE le bouton rogné, jamais dedans.
        .background {
            if peint, let l = CouleursScene.lueur(bouton.maille) {
                LueurBoutonScene(teinte: l, forme: forme, force: bouton.remplissage)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: bouton.libelle))
        .accessibilityAddTraits(bouton.remplissage > 0.5 ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Thermostat

/// L'arc d'un thermostat : de 150° et sur 240°, jusqu'à la fraction donnée.
struct ArcShape: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var chemin = Path()
        let rayon = min(rect.width, rect.height) / 2
        chemin.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rayon,
                      startAngle: .degrees(ArcThermostat.departDegres),
                      endAngle: .degrees(ArcThermostat.angleDegres(fraction: fraction)), clockwise: false)
        return chemin
    }
}

/// La jauge d'un thermostat : une gorge, un arc du frais au chaud (trois jetons du thème), un point sur la consigne et une
/// encoche sur la température mesurée.
struct JaugeThermostat: View {
    let p: Palette
    let fraction: Double
    let fractionMesure: Double?
    var cote: CGFloat = 66

    private static let epaisseur: CGFloat = 7

    var body: some View {
        let rayon = (cote - Self.epaisseur) / 2
        let centre = CGPoint(x: cote / 2, y: cote / 2)
        ZStack {
            ArcShape(fraction: 1)
                .stroke(p.surfaceDeep, style: StrokeStyle(lineWidth: Self.epaisseur, lineCap: .round))
            ArcShape(fraction: fraction)
                .stroke(AngularGradient(colors: [p.moss, p.gold, p.accent], center: .center,
                                        startAngle: .degrees(ArcThermostat.departDegres),
                                        endAngle: .degrees(ArcThermostat.departDegres + ArcThermostat.balayageDegres)),
                        style: StrokeStyle(lineWidth: Self.epaisseur, lineCap: .round))
            if let m = fractionMesure {
                let a = ArcThermostat.point(centre: centre, rayon: rayon + Self.epaisseur / 2 + 3.5, degres: ArcThermostat.angleDegres(fraction: m))
                Circle().fill(p.textMuted).frame(width: 4.5, height: 4.5).position(a)
            }
        }
        .padding(Self.epaisseur / 2)
        .frame(width: cote, height: cote)
        .accessibilityHidden(true)
    }
}

/// Un bouton rond − / + : il se réduit à 0,92 sous le doigt, au ressort du jeton `petit`.
struct StylePressionTuile: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animationMouvement(.petit, value: configuration.isPressed)
    }
}

struct BoutonPas: View {
    let p: Palette
    let symbole: String
    let libelle: String
    var diametre: CGFloat = 35
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: symbole)
                .font(Typo.sans(diametre < 35 ? 16 : 19, weight: .semibold)).foregroundStyle(p.text)
                .frame(width: diametre, height: diametre)
                .background(p.surfaceDeep, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(StylePressionTuile())
        .accessibilityLabel(Text(verbatim: libelle))
    }
}

struct DessinThermostat: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    let consigne: Double
    let mesure: Double?
    let bornes: BornesRiche?
    var pas: (haut: () -> Void, bas: () -> Void)? = nil
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil

    var body: some View {
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            Color.clear
        } contenu: {
            contenuTuile
        }
    }

    @ViewBuilder var contenuTuile: some View {
        let fraction = bornes.map { ThermostatCouleur.fraction(consigne: consigne, min: $0.min, max: $0.max) } ?? 0.5
        let fractionMesure = bornes.flatMap { b in mesure.map { ThermostatCouleur.fraction(consigne: $0, min: b.min, max: b.max) } }
        let etroite = taille.width < MesuresTuile.largeurEtroite
        if taille.height <= MesuresTuile.hauteurBarre {
            TuileBasse(p: p, taille: taille, nom: nom, lieu: lieu, valeur: PlanMaison.texteTemperature(consigne),
                       cle: Int((consigne * 10).rounded()),
                       legende: etroite ? nil : mesure.map { L("Mesure \(PlanMaison.texteTemperature($0))") }, phrase: phrase) {
                JaugeThermostat(p: p, fraction: fraction, fractionMesure: fractionMesure, cote: pas == nil ? 44 : 32)
                    .animationMouvement(.reglage, value: fraction)
                if let pas {
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        BoutonPas(p: p, symbole: "−", libelle: L("Baisser la consigne"), diametre: etroite ? 28 : 35, action: pas.bas)
                        BoutonPas(p: p, symbole: "+", libelle: L("Monter la consigne"), diametre: etroite ? 28 : 35, action: pas.haut)
                    }
                }
            }
        } else {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                NomEtLieu(p: p, nom: nom, lieu: lieu)
                Spacer(minLength: 4)
                JaugeThermostat(p: p, fraction: fraction, fractionMesure: fractionMesure, cote: JaugeThermostat.cote(tuile: taille))
                    .animationMouvement(.reglage, value: fraction)
            }
            Spacer(minLength: 0)
            if let phrase { PhraseTuile(p: p, texte: phrase) } else {
                HStack(alignment: .bottom) {
                    // La mesure sous la consigne : à côté de la pièce, dans la colonne que la jauge laisse, elle était coupée.
                    VStack(alignment: .leading, spacing: 1) {
                        GrosChiffre(p: p, texte: PlanMaison.texteTemperature(consigne), cle: Int((consigne * 10).rounded()),
                                    taille: etroite ? 26 : 34)
                        if let mesure {
                            Text(verbatim: L("Mesure \(PlanMaison.texteTemperature(mesure))"))
                                .font(Typo.sans(etroite ? 11 : 12.5)).foregroundStyle(p.textMuted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if let pas {
                        HStack(spacing: etroite ? 5 : 7) {
                            BoutonPas(p: p, symbole: "−", libelle: L("Baisser la consigne"), diametre: etroite ? 28 : 35, action: pas.bas)
                            BoutonPas(p: p, symbole: "+", libelle: L("Monter la consigne"), diametre: etroite ? 28 : 35, action: pas.haut)
                        }
                    }
                }
            }
        }
        }
    }
}

/// Le chauffage et le volet dans une tuile basse (écran en hauteur, 76 à 104 pt) : la légende passe À CÔTÉ de la valeur et
/// le dessin prend la colonne de droite. Empilés comme sur le mur, ils demandaient 125 pt et la légende collait au bord.
private struct TuileBasse<Dessin: View>: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    let valeur: String
    let cle: Int
    let legende: String?
    let phrase: String?
    @ViewBuilder let dessin: () -> Dessin

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                NomEtLieu(p: p, nom: nom, lieu: lieu)
                Spacer(minLength: 0)
                if let phrase { PhraseTuile(p: p, texte: phrase) } else {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        GrosChiffre(p: p, texte: valeur, cle: cle, taille: taille.height < 90 ? 22 : 26).fixedSize()
                        if let legende {
                            Text(verbatim: legende).font(Typo.sans(12.5)).foregroundStyle(p.textMuted)
                                .lineLimit(1).minimumScaleFactor(0.85)
                        }
                    }
                }
            }
            // La phrase d'erreur prend toute la largeur, comme sur le mur où elle remplace les boutons : à côté d'eux elle se coupait.
            if phrase == nil {
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 0) { dessin() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension JaugeThermostat {
    /// Le côté de la jauge d'un thermostat, et de la FENÊTRE d'un volet (même taille, même place : en haut à droite de la
    /// tuile). 62 pt dans une tuile de 190 pt de large ou plus, 50 sinon ; réduit quand la tuile est basse : le bas d'un
    /// thermostat (consigne 34 pt, mesure, boutons) réclame 62 pt, la jauge prend ce qui reste, sans descendre sous 40.
    static func cote(tuile: CGSize) -> CGFloat {
        let base: CGFloat = tuile.width < 190 ? 50 : 62
        let reste = tuile.height - 2 * MesuresTuile.marge - 62
        return min(base, max(40, reste))
    }
}

// MARK: - Volet

/// Le tablier d'un volet : des lames empilées depuis le haut, sur `fermeture` pour cent de la hauteur. C'est une FORME dont
/// la donnée animable est la fermeture : le tablier descend ou remonte au ressort du jeton, lame après lame, sans que la vue
/// ait à rejouer quoi que ce soit.
struct LamesShape: Shape {
    var fermeture: Double

    static let lame: CGFloat = 4
    static let jour: CGFloat = 2

    var animatableData: Double {
        get { fermeture }
        set { fermeture = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let h = rect.height * CGFloat(min(max(fermeture, 0), 100) / 100)
        var chemin = Path()
        var y: CGFloat = 0
        while y < h - 0.5 {
            // La dernière lame est rognée au tablier : jamais une lame qui dépasse sa fermeture.
            let hauteur = min(Self.lame, h - y)
            chemin.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY + y, width: rect.width, height: hauteur),
                                  cornerSize: CGSize(width: 1.5, height: 1.5))
            y += Self.lame + Self.jour
        }
        return chemin
    }
}

/// Le volet, DESSINÉ comme une petite fenêtre : un cadre arrondi dont le tablier à lames descend avec la fermeture, et un ciel
/// teinté derrière, d'autant plus lumineux que le volet est ouvert. De la taille et à la place de l'arc d'un thermostat
/// (`JaugeThermostat.cote`) : le fond de la tuile reste propre, ni lames sous le texte ni trait sur le chiffre.
struct FenetreVolet: View {
    let p: Palette
    /// 0 (fermé) à 100 (grand ouvert).
    let ouverture: Double
    var cote: CGFloat = 62

    private static let cadre: CGFloat = 2.5
    private static let jeu: CGFloat = 3

    var body: some View {
        let o = min(max(ouverture, 0), 100)
        let rayon: CGFloat = 10
        ZStack {
            // Le ciel : la lumière du jour, du thème (l'or), qui monte avec l'ouverture.
            RoundedRectangle(cornerRadius: rayon - Self.cadre, style: .continuous)
                .fill(LinearGradient(colors: [p.gold.opacity(0.10 + 0.40 * o / 100), p.gold.opacity(0.03 + 0.14 * o / 100)],
                                     startPoint: .top, endPoint: .bottom))
                .padding(Self.cadre)
            LamesShape(fermeture: 100 - o)
                .fill(p.textMuted.opacity(0.78))
                .padding(Self.cadre + Self.jeu)
            RoundedRectangle(cornerRadius: rayon, style: .continuous)
                .strokeBorder(p.textMuted, lineWidth: Self.cadre)
        }
        .frame(width: cote, height: cote)
        .accessibilityHidden(true)
    }
}

struct DessinVolet: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    let ouverture: Double
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil

    var body: some View {
        // Le fond de la tuile reste PROPRE : le volet n'est plus peint en lames sur toute la tuile (« 0 % » s'y lisait mal, et
        // à 100 % on ne voyait plus rien). Le glissé d'appui long règle toujours toute la tuile.
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            Color.clear
        } contenu: {
            contenuTuile
        }
    }

    /// Même disposition que le thermostat : le nom en haut à gauche, la fenêtre en haut à droite (la place de son arc), la
    /// valeur en bas à gauche. La bulle « Réglage » passe en bas à droite : le haut à droite est la fenêtre.
    @ViewBuilder var contenuTuile: some View {
        let n = Int(ouverture.rounded())
        let etat = n >= 100 ? L("Grand ouvert") : (n <= 0 ? L("Fermé") : L("Ouvert"))
        Group {
            if taille.height <= MesuresTuile.hauteurBarre {
                TuileBasse(p: p, taille: taille, nom: nom, lieu: lieu, valeur: "\(n) %", cle: n, legende: etat, phrase: phrase) {
                    FenetreVolet(p: p, ouverture: ouverture, cote: 44)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        NomEtLieu(p: p, nom: nom, lieu: lieu)
                        Spacer(minLength: 4)
                        FenetreVolet(p: p, ouverture: ouverture, cote: JaugeThermostat.cote(tuile: taille))
                    }
                    Spacer(minLength: 0)
                    if let phrase { PhraseTuile(p: p, texte: phrase) } else {
                        VStack(alignment: .leading, spacing: 1) {
                            GrosChiffre(p: p, texte: "\(n) %", cle: n)
                            Text(verbatim: etat).font(Typo.sans(12.5)).foregroundStyle(p.textMuted).lineLimit(1)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottomTrailing) { BulleReglage(p: p, visible: elevation > 0.5).offset(x: 4, y: 4) }
    }
}

// MARK: - Composant inconnu, éléments en trop

/// Un composant que ce Dashboard ne dessine pas : une phrase, jamais un trou.
struct DessinInconnu: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let phrase: String
    var attenuee: Double = 1

    var body: some View {
        SurfaceTuile(p: p, taille: taille, attenuee: attenuee) {
            Color.clear
        } contenu: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "questionmark.square.dashed").font(.system(size: 26)).foregroundStyle(p.textDim)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                PhraseTuile(p: p, texte: phrase)
            }
        }
    }
}

/// La tuile « N autres » : les éléments qui ne tiennent pas dans la forme choisie.
struct DessinAutres: View {
    let p: Palette
    let taille: CGSize
    let nombre: Int
    var attenuee: Double = 1

    var body: some View {
        SurfaceTuile(p: p, taille: taille, attenuee: attenuee) {
            Color.clear
        } contenu: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "ellipsis.circle").font(.system(size: 26)).foregroundStyle(p.textDim)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Text(verbatim: "+\(nombre)").font(Typo.sans(30, weight: .semibold)).foregroundStyle(p.text).monospacedDigit()
                Text(verbatim: nombre > 1 ? "autres" : "autre").font(Typo.sans(13)).foregroundStyle(p.textMuted)
            }
        }
    }
}
