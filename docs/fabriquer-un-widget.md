# Fabriquer un widget pour le Dashboard

> La recette, dans l'ordre. Le contrat complet est dans `docs/plugins.md` (référence, long) ; cette page dit QUOI faire et
> OÙ lire. Écrite le 17/12/2026 après une critique de l'usage : « Quand une nouvelle place se libère ou s'ajoute, il n'y a
> aucune animation. » Tout auteur, humain ou agent, la suit ; le skill `/widget-dashboard` y renvoie.

## 0. Ce que tu peux faire aujourd'hui, et ce qui n'existe pas encore

| Tu veux | Plugin (externe) | Unité native (Swift, dans ce dépôt) |
|---|---|---|
| Une tuile sur le mur (`stat`, `gauge`, `status`, `list`, `text`) | oui | oui |
| Une carte détaillée au toucher (`carte` : phrase, frise, colonnes, pied) | oui | oui |
| Des réglages par exemplaire (adresse, texte, nombre, jeton) | oui | oui |
| Des boutons (commandes, actions) | oui, déclarés | oui |
| Un élément dans l'en-tête, une page de Réglages, un onglet | **pas encore** (étape 3 du chantier de personnalisation) | oui |

Un plugin ne dessine rien : il **décrit** des données dans des pièces fermées, et le Dashboard les dessine dans la charte
(polices, couleurs, clair/sombre, mouvement). C'est voulu : c'est ce qui garantit qu'un widget écrit par n'importe qui est
lisible à 90 cm, sûr, et animé.

## 1. Démarrer

```bash
# depuis plugin-sdk/
cargo run -p dashboard-plugin-cli -- init plugins/mon-widget --composant list --formes medium,large   # exec, données fictives
cargo run -p dashboard-plugin-cli -- init plugins/mon-widget --transport wasm
```

`init` rend un plugin qui marche. Pars de l'exemple le plus proche (`plugin-sdk/exemples/`) : `stat-rust` (un chiffre),
`flux-rss` (une liste) et `home-assistant` (des commandes).

## 2. Choisir le composant et les formes

Une forme par usage réel, pas toutes par principe. Le tableau des formes (`small` 1×1 … `full` 5×2) et ce que chaque
composant y dessine : `docs/plugins.md` § « Les composants dans leurs formes ». À chaque forme déclarée, pose-toi la
question de la critique #90 : **qu'est-ce que la personne perd quand la carte rétrécit ?** Une forme qui ne garde pas
l'essentiel ne se déclare pas.

## 3. Écrire les données : les six règles qui font un bon widget

1. **Une identité stable.** Toute place et toute ligne d'une `carte` qui peut changer de rang, de titre ou d'état porte
   une `cle` (64 caractères au plus) **stable d'une réponse à l'autre** : l'identifiant de la chose réelle (« job-4182-…
   »), jamais son rang. Une case vide garde SA clé quel que soit son état (« place-mac-2 », libre ou fermée). Sans clé,
   l'hôte retombe sur le titre puis la position : une place qui se libère en tête ferait glisser les autres au lieu de
   changer sur place.
2. **Jamais de zéro pour « je ne sais pas ».** `null` dans `barres`, état `inconnue` pour une place, statut `unknown`.
   « Rien » et « je ne sais pas » sont deux dessins.
3. **Les bornes sont des bornes de sens.** Un texte trop long est coupé par l'hôte : écris court d'abord (`borne::*` dans
   `carte.rs`). Si deux versions peuvent tenir, donne la courte toi-même plutôt qu'une coupure en plein mot.
   Le titre d'une place courte tient jusqu'à douze caractères.
4. **Le statut se mérite.** `warn` et `fail` sont des alertes vues de loin : seulement pour ce qui demande un geste.
   Une mesure n'est pas une alerte.
5. **Vocabulaire fermé.** Icônes (`carte::ICONES`), étiquettes (`priorite`, `court`, …), états : la liste fermée, sinon
   l'élément est dessiné sans, ou écarté seul.
6. **Le détail au toucher dit ce que la case ne dit pas.** `details` (1 à 6 paires libellé / valeur) sur une place ou une
   ligne la rend touchable : le projet entier, la machine, la mémoire et sa source, le pid. Jamais un chemin ni un argv,
   jamais ce que la case montre déjà, « non mesuré » plutôt qu'un zéro (`docs/plugins.md` § « Le détail d'une place »).
   Une barre aussi (`barres.details`, une entrée par barre ou `null`) : son jour ou son heure en toutes lettres et ce que la
   hauteur ne dit pas ; le panneau s'ouvre au survol.
7. **Une phrase de colonne tient sur une ligne.** L'hôte la coupe au mot et met le texte entier au toucher : la file passe
   avant. N'écris une phrase que pour une anomalie ou un geste ; ce que dit une place (sa cause de fermeture) va dans son
   `details`.

## 4. Le mouvement : tu n'écris rien, tu le rends possible

L'hôte anime tout, pour tout plugin (`docs/plugins.md` § « Le mouvement des cartes ») : arrivée qui monte, départ,
glissement, changement d'état sur place, chiffres qui défilent, jauge et anneau qui glissent, « Réduire les animations »
respecté. Ce qui dépend de toi : **les clés** (règle 1) et **des valeurs qui changent pour de vrai** (une durée « 12 min »
qui devient « 13 min » défile ; un texte réécrit à l'identique ne bouge pas). Rien ne tourne en boucle sur le mur : le
signe de vie, c'est une donnée qui avance.

## 5. Prouver

```bash
cargo run -p dashboard-plugin-cli -- validate plugins/mon-widget [--reponse r.json]   # le contrat, mot pour mot
cargo run -p dashboard-plugin-cli -- run plugins/mon-widget                           # ce que l'app comprendrait
cargo run -p dashboard-plugin-cli -- render plugins/mon-widget                        # dessiné par le moteur du mur
```

- **Une situation = une carte d'or** (`tests/cartes/NN-nom.json`), régénérée par une variable d'environnement, relue au
  diff à chaque changement : seul ce que tu voulais changer change.
- **Les états difficiles d'abord** : vide, inconnu, source muette, nom trop long, file très longue.
- **Une transition = deux réponses** : écris la réponse « avant » et « après » (une place qui se libère, une ligne qui
  arrive) et vérifie que les clés suivent la chose réelle.

## 6. Livrer

Version SemVer dans `plugin.json` (et `Cargo.toml`) : correctif pour un défaut, mineure pour une capacité. L'approbation
reste le geste de la personne (`docs/plugins.md` § « L'approbation ») ; l'empreinte change à chaque binaire, donc une
installation demande une nouvelle approbation et un redémarrage de l'app (approbations lues au démarrage).

## 7. Une unité NATIVE (Swift) : en plus de tout ce qui précède

- Lire `AGENTS.md` (interdits), puis la page du domaine dans `docs/regles/`.
- Mouvement : **tout** passe par `Design/Mouvement.swift` (jetons, jamais un littéral) ; un affichage qui apparaît ou
  disparaît a sa porte dans `SurfacesAnimees.swift` et sa preuve dans `SurfacesAnimeesTests` ; un `ForEach` sur des
  données qui changent a une identité stable, jamais `\.offset` ; les chiffres passent par `ChiffreAnime`
  (`docs/regles/animations.md`, `animations-cpu.md` pour les budgets).
- Chaque forme a sa maquette AVANT le code, faite par l'orchestrateur.
- Une unité modifiée monte sa version (`scripts/monter-version.py`).
