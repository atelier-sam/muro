# Plugins du Dashboard

Un plugin ajoute une carte au mur sans toucher au code de l'application. Il **déclare** ce qu'il dessine
(`plugin.json`) et **répond** à chaque lecture (une réponse JSON). Il ne dessine rien lui-même : le Dashboard dessine
ses cinq composants dans ses six formes, avec les mêmes polices et couleurs que le reste du mur.

Ce document est la référence du contrat (schéma 1, décision D7 du 09/11 ; schéma 2 depuis la phase V1 du 16/11, voir
« Les réglages et les exemplaires »). Un manifeste de schéma 1 se lit tel quel : le schéma 2 ouvre des champs de plus,
il n'en retire aucun. Le SDK Rust (`plugin-sdk/`) en est la copie exécutable : il lit les mêmes fichiers avec les mêmes
refus, prouvés des deux côtés par les mêmes vecteurs d'or.

## Ce qu'un plugin ne décide pas (D7)

| Le plugin ne décide pas | Qui décide |
|---|---|
| Sa **place** sur le mur | la personne (Réglages > Disposition, ou le glisser sur le mur) |
| Son **importance** | personne : il n'y a plus de score, la personne range |
| Qu'il **tourne** | la personne, à l'écran d'approbation, puis l'interrupteur |
| Qu'il **passe devant** le reste en cas de panne | la personne, par UNE case à cocher, éteinte par défaut |
| Ce qu'il peut **ouvrir** | le manifeste approuvé, jamais sa réponse |

Les anciens champs `importance`, `importance_max` et `shortcuts` n'existent plus. Ils ne sont pas refusés : un champ
inconnu est ignoré, un plugin écrit avant D7 continue donc de répondre.

## Où vivent les plugins

Un plugin est un dossier :

```
~/Library/Application Support/AtelierDashboard/plugins/<id>/plugin.json
```

Le nom du dossier EST l'identifiant : un manifeste qui dit un autre `id` est refusé (deux dossiers ne peuvent pas se
disputer une approbation). Les dossiers cachés sont ignorés. La découverte ne lance rien : elle lit `plugin.json`
(64 Ko au plus). Le registre des décisions (`plugins-approbations.json`) est à côté du dossier des plugins, hors de
portée du plugin.

## Le manifeste `plugin.json`

```json
{
  "schema": 1,
  "id": "charge",
  "nom": "Charge du Mac",
  "version": "0.1.0",
  "composant": "stat",
  "formes": ["small", "medium"],
  "transport": { "type": "exec", "argv": ["{dossier}/charge"] },
  "relecture_s": 30,
  "actions_autorisees": []
}
```

**Le manifeste court.** Cinq champs suffisent : `id`, `nom`, `version`, `composant`, `transport`. Les autres ont un défaut.

**Les clés anglaises (23/12).** Chaque clé du manifeste et de la réponse a aussi son nom anglais (`name`, `component`, `sizes`,
`refresh_s`, `data`, `value`…), et chaque mot fermé le sien (`up`, `flat`, `address`…). Les clés françaises restent valables pour
toujours, et les deux langues se mêlent clé par clé. **La même clé écrite dans les deux langues dans le même objet est refusée**
(`cle_en_double`) : choisir serait deviner. La table est unique, écrite dans `equivalences.rs` (SDK) et `EquivalencesPlugin.swift`
(hôte), prouvée égale par `vecteurs/equivalences.json` ; elle est recopiée à la fin de [plugins.en.md](plugins.en.md#key-names).
L'arbre est ramené au français avant toute lecture : les règles de cette page valent telles quelles pour un document anglais.
L'approbation, elle, porte sur les **octets** du fichier : un plugin déjà approuvé le reste, et réécrire ses clés en anglais le
suspend.

```json
{
  "id": "free-space",
  "name": "Free space",
  "version": "0.1.0",
  "component": "stat",
  "transport": { "type": "exec", "argv": ["/usr/bin/python3", "{folder}/plugin.py"] }
}
```

| Champ | Règle |
|---|---|
| `schema` | `1` (par défaut) ou `2` (le 2 ouvre `reglages`, voir plus bas). Un schéma plus récent est refusé avec sa phrase. |
| `id` | `[a-z0-9][a-z0-9-]{0,39}` ; nomme le dossier. |
| `nom` | 40 caractères au plus ; texte assaini (pas de retour à la ligne, pas de caractère de contrôle). |
| `nom_traduit` | Schéma 2, facultatif (en anglais `translated_name`) : le nom dans l'autre langue, mêmes règles. La bibliothèque ne montre que des noms écrits dans le manifeste. Installé par elle, un plugin porte partout (galerie, accord, mur, Réglages) le nom de la langue en service ; posé à la main, il porte `nom`. |
| `version` | **SemVer 2.0 strict**, 64 caractères au plus (voir « La version d'une unité ») : `0.1.0` passe, `v1`, `1.0` et `beta` sont refusés avec une phrase. Jamais tronquée. |
| `composant` | `stat`, `list`, `status`, `gauge` ou `text`. |
| `formes` | Les formes que le plugin sait remplir, **la préférée d'abord**. Absentes : toutes celles du composant, la plus petite d'abord. Écrites : au moins une, toutes prises parmi celles que le composant supporte (tableau plus bas). |
| `transport` | `exec`, `http` ou `file` (ci-dessous). |
| `relecture_s` | 10 à 86 400 secondes, 300 par défaut (60 avant le 23/12). |
| `actions_autorisees` | Huit au plus : ce que la réponse pourra demander d'ouvrir, et rien d'autre. |
| `reglages` | Schéma 2 : ce que la personne règle pour chaque exemplaire (voir « Les réglages et les exemplaires »). |
| `secrets` | Schéma 2 : quatre jetons au plus, que la personne pose au trousseau de son Mac (voir « Les jetons »). |
| `connecteurs` | Schéma 2, facultatif : les comptes de la bibliothèque du Dashboard dont le plugin a besoin (voir « Les connecteurs »). |

### La version d'une unité (SemVer 2.0)

Deux versions existent, et elles ne se confondent jamais :

| | Ce que c'est | Où elle vit | Qui la monte |
|---|---|---|---|
| **Version du contrat** | Le `schema` (1 ou 2) : ce que le Dashboard sait **lire**. | `schema` du manifeste ; `versionContratPlugin` côté hôte, `VERSION_CONTRAT` côté SDK | Le Dashboard, quand le contrat grandit. |
| **Version d'une unité** | Ce que l'auteur a **livré** : un plugin, un widget natif, un gabarit de musique, un thème. | `version` du manifeste ; le registre des natifs (`MonitorEngine/Versions/RegistreVersionsNatives.swift`) ; `version` d'un gabarit ou d'un thème | L'auteur, à chaque livraison. |

La version d'une unité est du **SemVer 2.0**, lu strictement (`VersionSemVer` côté hôte, `semver.rs` côté SDK,
mêmes vecteurs d'or `vecteurs/semver.json`) :

- `majeure.mineure.correctif`, puis `-préversion` et `+construction` facultatives : `0.1.0`, `1.2.3-beta.1`,
  `1.0.0-rc.1+b5`. Aucun « v », aucune espace, aucun zéro de tête (`01.0.0` est refusé, comme `1.0.0-01`).
- Deux bornes à nous, pour que tout tienne dans un entier : **64 caractères** au plus, **9 chiffres** au plus par
  nombre. Une version trop longue est refusée, jamais tronquée.
- La **précédence** suit le §11 de la spécification : la construction ne compte pas (`1.0.0+a` et `1.0.0+b` ont la
  même précédence), une préversion précède sa version, un identifiant numérique précède un alphanumérique, les
  textes se comparent octet à octet (`Z` précède `a`).
- Refus : `version_manquante` pour l'absent ou le vide, `version_invalide` pour tout autre cas (un « v » devant,
  `1.0`, `beta`, un nombre JSON, `null`…). La phrase cite la version lue et dit quoi corriger : « La version doit
  être du SemVer 2.0 (« v1 » : retire le « v » du début). »

**Règle de compatibilité du contrat.** Un document valide hier ne devient invalide qu'avec un `schema` plus récent.
Ce durcissement est l'**exception unique et datée** à cette règle (23/11/2026) : il vaut pour les schémas 1 et 2, parce
que rien n'était encore publié (aucun catalogue, aucun plugin tiers) et que la version n'était, jusque-là, qu'un texte
libre de 20 caractères. Un plugin qui avait écrit `1.0` doit écrire `1.0.0` ; il n'est ni lancé ni effacé en
attendant, et sa carte dit la phrase. **Après la V4, tout durcissement d'un champ lu = un schéma majeur de plus.**

**Thèmes et gabarits de musique : une version FACULTATIVE.** Ces fichiers sont ceux de la personne et existent déjà sans
version : l'exiger les aurait invalidés. `version` y est donc facultative, mais **du SemVer 2.0 strict quand elle est
écrite** (même lecteur, `VersionSemVer.lireFacultative` côté hôte et `semver::lire_facultative` côté SDK, mêmes mots des
deux côtés, prouvés par `vecteurs/themes.json` et `vecteurs/gabarits-musique.json`) :

- absente : le fichier est **« non versionné »**, valide, sans version inventée (`dashboard-plugin theme verifier` et
  `gabarit verifier` écrivent `version : non versionné`) ;
- écrite et fausse (`v1`, `1.0`, `beta`, un nombre) : refus qui cite la version lue (40 caractères au plus) et dit quoi
  corriger : « Le gabarit est mal écrit : la version « v1 » n'est pas du SemVer 2.0 : retire le « v » du début. » ;
- elle ne remplace jamais la version du **format** : `schema` à la racine d'un gabarit et `theme` dans `$extensions` d'un
  thème restent ce que le Dashboard sait lire. Un thème s'écrit
  `"$extensions": { "fr.atelier-sam.dashboard": { "theme": 1, "version": "1.0.0" } }`, un gabarit
  `{ "schema": 1, "nom": "Affiche", "version": "1.0.0", … }` ;
- les exemples du SDK portent `1.0.0`, et l'« Atelier » du Dashboard lit la sienne dans le registre des natifs
  (`theme-atelier`) : un seul endroit la dit.

#### Les widgets natifs : une version, l'empreinte de leurs sources, un test qui rougit (V1.9)

Un widget natif n'a pas de manifeste : sa version vit dans **un seul registre**, un littéral JSON dans
`Sources/MonitorEngine/Versions/RegistreVersionsNatives.swift`. L'écran des Réglages, la garde (un test) et le script de
montée lisent ce même fichier ; aucun ne recopie un numéro. Dix-huit unités : musique, rendez-vous, rendez-vous Square, Echo,
caisse, météo, horloge, services, agents, serveur domestique, charge du serveur, raccourcis, tout relancer, projets, Maison, cookies fournisseurs, gestionnaire de secrets, thème Atelier. Une
table exhaustive sur `WidgetKind` (`VersionsWidgets`) dit de quelle unité est chaque widget : un widget neuf ne compile pas
sans version.

Chaque unité dit aussi **à qui elle sert** (`portee`, décision du 23/11 : « La caisse, c'est un plugin comme tous les autres. Il n'est
pas là d'office. Si on publie notre solution, il ne faut pas que les gens puissent avoir accès à ça. »). `public` : ce que tout
Dashboard publié PEUT avoir (horloge, météo, musique, rendez-vous iCal, santé des services, thème Atelier, Maison). `atelier` :
ce qui dépend d'une installation privée, avec son `origine` (un service tiers, ou le domaine d'un service de l'éditeur). Une unité `atelier` n'est
jamais un widget « livré » : les Réglages la rangent avec les plugins (« Square, installé par toi ») et aucune page commune
ne la nomme. Le lecteur refuse une portée absente ou inconnue, une unité `atelier` sans origine, une unité `public` avec une
origine.

`d_office` est un champ DISTINCT : présente dès l'installation d'un Dashboard publié. Maison est publique mais pas d'office
(Home Assistant est un produit répandu, pas l'atelier) : un plugin officiel que l'on ajoute, et les Réglages montrent
« Ajouter » tant qu'il ne l'est pas. Une unité `atelier` n'est jamais d'office : le lecteur refuse le contraire, et refuse un
`d_office` absent. Echo (`echo`, atelier) ne porte que l'adresse de retour de l'autorisation Spotify
(`EchoAutorisationSpotify.swift`) : Musique marche sans lui, la lecture passe par osascript.

Chaque unité porte `version` (SemVer 2.0 strict), `declare` (les fichiers qui la composent, ou des dossiers terminés par
`/`, pris en profondeur ; les noms cachés ne comptent pas), `fichiers` (le sha256 de chacun) et `empreinte` (le sha256 des
lignes `chemin<TAB>sha<LF>` triées par chemin, octets UTF-8). **Un test échoue si l'empreinte d'un widget change sans
que sa version monte**, et il dit quel widget et quel fichier (`GardeVersionsNativesTests` : modifié, ajouté, retiré,
déclaré mais introuvable, empreinte retouchée à la main). Ses témoins sont joués sur une racine jetable : chaque écart y est
fabriqué et doit faire rougir la garde.

Le geste de montée est un script, **à la main, jamais en silence** (ni un test, ni un hook, ni le build ne l'appelle) :

```
python3 Scripts/monter-version.py verifier [--depuis REV]      # lecture seule : code 0 ou 1
python3 Scripts/monter-version.py calculer [ID...]             # ce que le disque dit, sans rien écrire
python3 Scripts/monter-version.py amorcer ID...                # une unité neuve : version 1.0.0 et son empreinte
python3 Scripts/monter-version.py monter ID --niveau correctif|mineure|majeure   # ou --version X.Y.Z (strictement plus grande)
```

`monter` demande confirmation (il refuse sans terminal, sauf `--oui`), refuse une version qui ne monte pas ou qui n'est
pas du SemVer, refuse quand rien n'a changé (sauf `--sans-changement`), et n'écrit rien quand il refuse. `verifier
--depuis REV` ferme la dernière porte : retoucher le registre à la main (changer l'empreinte sans monter la version, ou
descendre la version) rougit, puisqu'il compare au registre d'une révision.

Ce que cette garde ne voit pas, dit une fois : une primitive **partagée** qu'aucune liste ne déclare (`Composants.swift`,
`AppModel.swift`) ; trois unités qui se partagent un fichier (`Widgets.swift`) montent ensemble ; et l'empreinte porte sur
des **octets** : une espace ou un commentaire la change aussi (on monte un correctif, c'est un geste). Après avoir fusionné
une branche qui touche un fichier déclaré, rejouer `verifier` : il dira quelle unité monter.

#### Où on les voit : Réglages › Plugins (V1.9, refondu le 23/11)

La page **Versions** de la V1.9 n'existe plus : la fenêtre des Réglages a été refaite sur la planche de la personne qui l'a dessinée (PLAN §1.10) et
chaque version est dite **dans la ligne et dans la fiche de son unité**. La page **Plugins** est UNE liste en trois groupes
(« À régler », « Ajoutés par toi », « Officiels », les problèmes d'abord) puis une fiche ; les widgets intégrés, les
plugins du dossier et les unités de l'atelier y sont ensemble, la **version** à côté du nom, « refusé » pour un manifeste
refusé (sa raison est dans la fiche). Les **thèmes** sont dans la page Thèmes (la version à côté de chaque thème, « non
versionné » quand elle manque, « Dupliquer pour modifier » pour un thème livré) et les gabarits de musique dans la page
Musique, que la fiche de la musique ouvre. La fiche dit la version **une seule fois** (dans son titre) et, **séparément**,
le second numéro qu'il ne faut jamais confondre avec elle :

- la **version de l'unité**, ce que son auteur a livré (`1.2.0`) ;
- le **contrat** ou le **format** que l'unité parle, ce que ce Dashboard sait lire : le `schema` d'un manifeste (« schema 1 :
  ce plugin parle le contrat 1 ; ce Dashboard lit jusqu'au schema 2 »), le `schema` d'un gabarit, le `theme` d'un thème. Un
  widget intégré n'en a pas : sa fiche n'en parle pas, et range ses « Sources gardées », son « Empreinte » et sa « Garde »
  sous un dépliant fermé « Détails pour le développement ».

Pour un plugin, la fiche dit « Version de ton accord » (celle que le registre d'approbations a notée quand tu as approuvé ;
« non notée » pour un accord d'avant le suivi des versions) **seulement si elle diffère** de la version installée. Elle ne
décide de rien : seule l'empreinte suspend un accord. Quand une phrase de repli ou d'erreur concerne une
version, elle la **nomme** : « Version plus ancienne que celle que tu avais approuvée (2.0.0 → 1.0.0)… », « la version « v1 » n'est pas du SemVer 2.0… »,
« « Salon » a été réglé avec la version 9.0.0 du plugin ; la version installée est la 1.0.0… ». Un gabarit ou un thème qui ne
dit pas sa version est « non versionné » (une ligne, pas une erreur) ; un fichier refusé reste dans la liste avec sa phrase.

La page ne lit que : elle relit les deux dossiers (thèmes, gabarits) et le dossier des plugins à son ouverture, n'écrit aucun
fichier et ne lance aucun plugin. Le panneau **Disposition** dit « Plugin officiel, version X » (« Plugin de l'atelier »,
« Plugin ajouté par toi ») sous le titre de la tuile choisie.

### Les quatre transports

- **`exec`** : `argv` (1 à 16 éléments). Le premier est le chemin **absolu** du programme ; jamais un shell
  (`sh`, `bash`, `zsh`, `dash`, `ksh`, `csh`, `tcsh`, `fish`, `env`, `sudo` sont refusés). `{dossier}` en tête d'un
  élément désigne le dossier du plugin, pour qu'il se déplace d'un Mac à l'autre. Le plugin écrit sa réponse sur la
  sortie standard. Le manifeste ne suffit pas : pour être **approuvé**, le lancement doit tenir dans la grammaire
  fermée décrite à « Un lancement doit montrer son code » (un exécutable du dossier du plugin, ou un interpréteur de
  la liste suivi du script du dossier). Les shells sont refusés ici par leur NOM ; la grammaire les juge, elle, sur le
  fichier que le lien désigne vraiment.
- **`http`** : un GET sur une adresse `http` ou `https`, lu par le Dashboard (jamais par le plugin). Les redirections
  ne sont pas suivies. Session partagée avec les sondes : ni cookie, ni cache, ni identifiants. En schéma 2, des
  `entetes` peuvent y porter un jeton (voir « Les jetons »).
- **`file`** : lit un fichier qu'un autre programme tient à jour (`{dossier}/reponse.json`). Fichier ordinaire
  seulement (les liens sont suivis).
- **`wasm`** (V2, schéma 2 seulement) : un composant WebAssembly du dossier du plugin, rendu dans la **boîte** du
  Dashboard (`dashboard-plugin-hote`, Contents/Helpers). Voir « La boîte WebAssembly » ci-dessous.

#### La boîte WebAssembly (`wasm`, V2)

```json
"transport": {"type": "wasm", "module": "plugin.wasm",
              "hotes": ["nas.local:8123"],
              "entetes": {"Authorization": "Bearer {secret.jeton}"}}
```

- **`module`** : le NOM d'un fichier du dossier du plugin, 6 à 64 octets, minuscules, chiffres et `. _ -`, sans point
  en tête, terminé par `.wasm`. Jamais un chemin : `a/b.wasm`, `.x.wasm`, `Plugin.wasm` sont refusés
  (`module_invalide`). Le module pèse 16 Mo au plus ; il est COPIÉ dans un instantané privé avant chaque rendu, son
  empreinte jugée sur la copie, et l'hôte revérifie ce sha256 sur les octets qu'il compile.
- **`hotes`** (facultatif, `[]` par défaut) : les sites que le module peut lire, 8 au plus, écrits `site` ou
  `site:port` (même grammaire que les sites d'un jeton), normalisés en minuscules, doublons retirés, jamais rognés
  (`hote_invalide`). Un réglage de type `adresse` ajoute le site que la personne y écrit. Les commandes n'en héritent
  pas : une commande ne joint que le site qu'elle écrit elle-même.
- **`entetes`** (facultatif) : les mêmes modèles qu'en `http`. Le module ne voit jamais une valeur : à chaque lecture,
  il NOMME les en-têtes qu'il veut (`authorization`) ; le Dashboard les forme, jeton lu dans le trousseau APRÈS avoir
  jugé le site. Un nom que le manifeste ne déclare pas refuse la lecture entière.
- En schéma 1, `wasm` est un `transport_inconnu` (« wasm demande « schema »: 2 »). Ordre des refus : module, sites,
  en-têtes.

#### Les lectures déclarées (`lectures` / `reads`, 23/12)

Certains serveurs ne répondent à une question que par `POST` (`/api/template` de Home Assistant). Un module ne peut pas
écrire ce corps lui-même : une lecture deviendrait une écriture que personne n'a approuvée. Le **manifeste** l'écrit, et le
module ne fait que demander la lecture par son nom.

```json
"lectures": [{ "id": "maison", "methode": "POST", "url": "{reglage.serveur.origine}/api/template",
               "corps": { "template": "{{ states | count }}" },
               "entetes": { "Authorization": "Bearer {secret.jeton}" } }]
```

- **Quatre au plus**, avec le transport `wasm` seulement. `id` : l'alphabet d'une clé de réglage, unique.
- **`url`** : jugée comme celle d'une commande ; son site est l'un des `hotes`, ou un réglage de type `adresse`. Elle n'appelle
  **jamais un service** (`/api/services/…`, sous n'importe quelle écriture : `%2F`, `//`, `/./`), même en `GET`. Jugée au
  manifeste, puis une fois remplie : un réglage ne peut pas en faire un service. En `POST`, tout `/api/` est refusé sauf
  `/api/template` : un webhook, un évènement ou une phrase à l'assistant agiraient à chaque relecture. Les en-têtes `X-Original-URL` et
  `X-Rewrite-URL`, qui remplacent l'adresse derrière un relais, sont refusés.
- **`corps`** : un objet ou une liste JSON, avec `POST` seulement. **FIXE** : aucun gabarit, dans aucune des deux langues
  (`{{ … }}` d'un modèle Jinja n'en est pas un) ; entiers, 64 valeurs, 4 niveaux, 8 Ko sous sa forme **canonique** (clés
  triées, sans espace). Cette forme est à la fois ce qui part, ce que l'écran d'approbation montre et ce dont la
  capacité porte l'empreinte : il ne peut pas y avoir d'écart entre les trois.
- **Le module la demande par une adresse réservée**, `http-get("lecture:maison", "")` ; en Rust, `http::lire("maison")`. Il ne
  nomme aucun en-tête : ceux de la lecture sont écrits. La boîte garde sa version `2.0.0`, aucun module n'est à recompiler,
  et une app plus ancienne refuse la lecture proprement.
- **Un `POST` ne part qu'une fois par rendu** : le module qui redemande la même lecture reçoit un refus. Un `GET` se relit.
- Tout le reste est celui d'une lecture : seize par rendu en tout, jeton lu APRÈS avoir jugé le site et masqué dans la
  réponse, aucune redirection, 1 Mo, 10 s.
- **Ce que l'approbation dit** : le site, la méthode, « contenu fixe », l'adresse entière, tous les en-têtes et ce contenu. ⚠ Un `POST` peut agir
  sur le serveur, et une lecture part **sans toucher**, à chaque relecture : c'est écrit sur l'écran.
- Un plugin qui n'a que des lectures déclarées n'a pas besoin d'`entetes` dans son transport : sans eux, son module ne peut
  envoyer le jeton nulle part ailleurs.

Codes : `lecture_invalide`, `lectures_trop_nombreuses`. En enregistrement (`run --reponses`), une lecture déclarée se range
sous l'adresse où elle part, ou sous `lecture:<id>`.

#### Ce que la boîte fait d'un rendu

L'hôte n'a ni fichier, ni réseau, ni horloge précise, ni environnement : seuls les
imports du paquet `dashboard:plugin@2.0.0` (`plugin-sdk/wit/`) sont fournis, tout autre import refuse le module
(`acces-refuse`). Par rendu : 2 s de calcul, 32 Mo de mémoire, 512 Ko de pile, 30 s en tout, 16 lectures, une
réponse de 256 Ko, 100 lignes de journal (lues par `dashboard-plugin run`, jamais montrées par l'application). Une
lecture `http-get(url, entetes)` du module (`entetes` : les NOMS d'en-têtes déclarés, séparés par des virgules, 8 au
plus, 64 caractères chacun) devient une ligne vers l'application, qui la juge (`adresseDeBoite` : schéma http ou https,
site déclaré ou choisi), forme les en-têtes nommés (le jeton d'une connexion OAuth ne part que vers https), l'envoie
par la session des sondes (sans cookie, sans redirection, corps de 1 Mo au plus) et rend statut, en-têtes (32 au plus,
sans `set-cookie`) et corps. 10 s pour TOUTE la lecture, rafraîchissement du jeton compris : le GET n'a que ce qui
reste. **Un jeton ne traverse jamais l'hôte, et le module ne le voit jamais**, même quand son service le lui renvoie :
chaque valeur de jeton posée pendant le rendu est remplacée par `•••` dans la réponse (corps et en-têtes, telle
quelle, échappée en JSON ou encodée pour cent) AVANT de lui être remise, et une lecture dont l'adresse en contient une
est refusée sans partir (« Cette lecture recopie un jeton dans son adresse : elle n'est pas envoyée. »).
`dashboard-plugin run` applique les deux mêmes règles. L'heure : `heure-murale` (à la seconde) et `decalage-a(epoque-s)`,
le décalage du fuseau du Mac à n'importe quel instant, exact sur 400 jours de part et d'autre du rendu, changements
d'heure compris (l'application envoie la table des changements ; l'hôte n'a pas de base de fuseaux). Deux rendus au
plus en même temps, tous
transports confondus (le limiteur des `exec`). L'hôte s'arrête après deux minutes sans rendu ; trois hôtes perdus de
suite le mettent hors service dix minutes, avec sa raison sur la carte.

### Les actions autorisées

```json
"actions_autorisees": [
  { "type": "url", "schemas": ["https"], "hotes": ["exemple.fr", "*.exemple.fr"] },
  { "type": "app", "ids": ["com.apple.Notes"] }
]
```

`*.exemple.fr` couvre les sous-domaines, jamais `exemple.fr` lui-même. Aucun port ne se déclare : le **site** est
l'unité de confiance. Les schémas `file`, `javascript`, `data`, `vbscript`, `blob` et `about` sont refusés dans tous
les cas, quel que soit le manifeste.

## Les réglages et les exemplaires (schéma 2)

Un plugin de schéma 2 déclare ce que la personne règle **pour lui** : un serveur, une entité, un seuil. Chaque jeu de
valeurs est un **exemplaire** ; un plugin en a huit au plus (la lampe du salon, celle de la cave), chacun avec sa carte
sur le mur et sa place à lui.

```json
{
  "schema": 2,
  "id": "lampe",
  "nom": "Lampe",
  "version": "0.1.0",
  "composant": "status",
  "formes": ["small", "medium"],
  "transport": { "type": "http", "url": "http://{reglage.serveur}/api/states/{reglage.entite}" },
  "relecture_s": 30,
  "actions_autorisees": [],
  "reglages": [
    { "cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true },
    { "cle": "entite", "type": "texte", "libelle": "Entité", "requis": true }
  ]
}
```

| Champ d'un réglage | Règle |
|---|---|
| `cle` | `[a-z][a-z0-9_]{0,31}`, unique dans le manifeste. Douze réglages au plus. |
| `type` | `texte` (200 caractères au plus), `nombre`, `booleen`, `choix` ou `adresse`. |
| `libelle` | Le mot que la personne lit au formulaire (32 caractères, assaini). |
| `requis` | Vrai : tant que la valeur manque, l'exemplaire est « à régler », jamais lu, jamais posé au mur. |
| `defaut` | La valeur proposée, du bon type. **Jamais pour une `adresse`** : voir plus bas. |
| `choix` | Pour le type `choix` seulement : 1 à 16 valeurs (40 caractères), la valeur par défaut en fait partie. |
| `aide` | Facultatif : une phrase montrée sous le champ, qui dit où trouver ce qu'il faut écrire. Voir « L'aide d'un champ ». |

### L'aide d'un champ (`aide` / `help`, 24/12)

Un réglage et un jeton acceptent une `aide` : une phrase, une ligne, 200 caractères au plus (assainie, coupée au-delà ; un autre
type que du texte est refusé). C'est du texte nu : une adresse y reste du texte, rien n'est cliquable. Elle se lit sous le champ dans
« Connecter » et dans « Gérer » ; quand le champ est refusé, l'erreur prend sa place. Elle n'entre jamais dans l'accord : c'est ta
parole, pas ce que l'application garantit. Dis le chemin exact (« Ouvre ton profil, puis « Sécurité » ») : `validate` conseille une
aide à chaque jeton à coller qui n'en a pas.

**Une app plus ancienne** l'ignore. La version publique 0.1.2 ne regarde, dans un réglage ou un jeton, que les champs qu'elle connaît :
le plugin s'installe et marche, sans la phrase.

### Une adresse est choisie par la personne

Un réglage `adresse` est un site et un port éventuel (`nas.local:8123`), avec ou sans protocole (`https://ha.exemple.fr`),
jamais un chemin, un identifiant ni des crochets. **Le manifeste ne peut pas la désigner seul** : pas de `defaut`, jamais. Le formulaire « Ajouter un
exemplaire » (Réglages > Plugins) dit ce que la personne accorde avant qu'elle ne l'ajoute : « Ce plugin pourra joindre
« nas.local:8123 » pour cet exemplaire, et rien d'autre. » Les sites qu'un exemplaire peut joindre sont : celui que le
manifeste écrit en clair, plus ceux que la personne a choisis POUR CET EXEMPLAIRE. La cave n'hérite pas du site du
salon.

**Le protocole (23/12).** `{reglage.serveur}` rend le site seul, comme avant. `{reglage.serveur.origine}`
(`{setting.server.origin}`) rend le protocole ET le site, et ne s'écrit qu'en tête d'une adresse. Sans protocole tapé :
`https`, **sauf** pour la maison, où c'est `http` : une adresse privée (les trois plages de la RFC 1918), `localhost`,
`127/8`, un nom en `.local`. Une écriture douteuse (`010.0.0.1`, `10.1`, un nom d'un seul mot, `100.64/10`) n'est pas la
maison : `https`. Le formulaire montre l'origine retenue avant d'ajouter l'exemplaire. Les 52 cas sont dans
`vecteurs/adresses-reglage.json`.

### Où une valeur peut entrer dans une adresse

Le transport `http` d'un plugin de schéma 2 peut citer un réglage par `{reglage.cle}` à deux endroits, et nulle part
ailleurs (un manifeste qui s'y essaie est refusé à la lecture) :

- dans le **chemin ou la requête** : la valeur y est **encodée** (seuls `A-Z a-z 0-9 - . _ ~` restent tels quels, le
  reste est pourcentage-encodé en UTF-8). `a/b?c=d&e#f` ne change ni le chemin, ni la requête, ni le site ;
- comme **tout le site** (`http://{reglage.serveur}/api`), et alors seulement si le réglage est une adresse. Un jeton
  au milieu d'un site (`http://api.{reglage.x}.fr`) est refusé.

L'adresse remplie est relue par l'analyseur strict, doit rester `http` ou `https`, tenir en 2 048 caractères, et son
site doit être l'un de ceux que l'exemplaire peut joindre : sinon une phrase, jamais une requête.

### Ce que reçoit un plugin `exec`

Sur son entrée standard, un seul objet JSON, clés triées, 8 Ko au plus (au-delà, le plugin n'est pas lancé) :

```json
{"exemplaire":"salon","reglages":{"entite":"light.salon","serveur":"nas.local:8123"},"schema":2}
```

Le plugin le lit jusqu'à la fin de fichier. Rien d'autre n'y passe : jamais un jeton (ni sur l'entrée, ni dans
l'environnement : voir « Les jetons »), pas de chemin de la personne. Un plugin de schéma 1 garde `/dev/null`.

Quand le manifeste déclare un `abonnement` (voir « Le temps réel »), un lancement déclenché par une **poussée** du serveur
reçoit en plus la clé `evenement` : l'état des entités affichées, que l'hôte a reçu sur la connexion qu'il tient. Le plugin
dessine alors sa réponse **sans refaire de requête HTTP**.

```json
{"evenement":{"changees":["light.salon"],"entites":{"light.salon":{"a":{"brightness":200},"s":"on"},"lock.porte":{"a":{},"s":"locked"}},"type":"homeassistant"},"exemplaire":"salon","reglages":{…},"schema":2}
```

`entites` est le miroir **entier** des entités affichées (le plugin dessine toute la page), `changees` ce qui vient de bouger.
Les attributs sont ceux que le manifeste déclare (`abonnement.attributs`), jamais les autres. L'ensemble tient dans les
8 Ko de l'entrée : au-delà de 6 Ko d'évènement, l'hôte ne le passe pas et relit le plugin normalement.

### Où sont les valeurs

Dans `~/Library/Application Support/AtelierDashboard/exemplaires.json` (version 1) : des réglages, **jamais un
secret**. Il se lit exemplaire par exemplaire : un exemplaire mal écrit, en double ou au-delà du huitième est laissé de
côté ET dit, il ne défait pas les autres. Un fichier illisible ou d'une version plus récente n'est ni deviné ni écrasé
(copie `exemplaires.json.illisible`).

#### La version posée (`version_posee`, V1.9)

Chaque exemplaire PEUT porter `"version_posee": "1.2.0"` : la version du plugin installée quand la personne a saisi ses
réglages. Le fichier reste en version 1 (une clé de plus ; un Dashboard d'avant l'ignore, et la perd à sa première
écriture). `mur.json` fait de même, une note par place (`{"ref": "plugin.lampe#salon", …, "version_posee": "1.2.0"}`), sans
changer sa version 2. Les règles sont les mêmes :

| Cas | Ce qui se passe |
|---|---|
| Un geste de la personne sur CET exemplaire (ajouter, modifier) ou CETTE place (déplacer, changer de forme, masquer) | La note passe à la version installée, **si celle-ci est plus récente** que l'ancienne note. |
| Une écriture pour une autre raison (un autre exemplaire retouché, une autre place déplacée) | La note reste ce que le fichier disait. (Une réparation qui DÉPLACE une place change cette place : sa note est renouvelée comme pour un geste.) |
| Pas de note (fichier d'avant la V1.9) | Aucune n'est ajoutée en passant : on ne devine pas qui l'avait écrit. Un geste sur la place la note. |
| Note **plus ancienne ou égale** à la version installée | Rien à dire ; la construction (`+abc`) ne compte pas. |
| Note **plus récente** que la version installée | Exemplaire : `plusRecent`, **ni lu, ni lancé, ni posable, ni modifiable** (seul « Retirer » reste), ses réglages gardés octet pour octet ; phrase « « Salon » a été réglé avec la version 2.0.0 du plugin ; la version installée est la 1.0.0… ». Place du mur : lue telle quelle, phrase qui nomme les deux versions. |
| Note qui **n'est pas du SemVer** (`beta`) | Gardée telle quelle et dite ; remplacée seulement par un geste sur sa place. |
| Version installée **inconnue** (registre ou manifeste illisible) | Rien n'est comparé, aucune note n'est changée. |

La note **ne baisse jamais** : une version plus ancienne qui écrit laisse la note plus récente. Pourquoi ne pas lire des
réglages d'une version plus récente : un champ qu'elle a ajouté ou dont elle a changé le sens serait deviné par un plugin
qui ne le connaît pas. Ce que cette règle ne voit pas : un fichier écrit par un Dashboard d'avant la V1.9 n'a aucune note,
donc rien à comparer (c'est le cas de tous les fichiers existants le jour de la mise à jour). Prouvé par
`NoteVersionPoseeTests`, `VersionPoseeExemplairesTests`, `VersionPoseeMurTests` et les mutants `O01`–`O28`.

### Sur le mur

La clé d'une place passe de `plugin.<id>` (version 1 de `mur.json`) à `plugin.<id>#<exemplaire>` (version 2). Le
premier lancement qui lit un `mur.json` de version 1 le réécrit en version 2, l'ancien plugin devenant l'exemplaire
`principal`, **et garde l'ancien fichier octet pour octet** à côté (`mur.json.v1`, une fois : une copie déjà là est la
plus ancienne et n'est jamais remplacée). La phrase de l'alerte du mur dit où il est. Un plugin de schéma 1 n'a que cet
exemplaire `principal`, sans rien à saisir.

**Le titre d'une carte** dit l'exemplaire dès qu'il en a un nom : « Lampe · Cave », « Lampe · Salon » (le nom du plugin,
puis le nom que la personne a donné) : deux exemplaires nommés différemment se lisent différemment. Rien ne force les
noms à être distincts (c'est du texte libre, l'identifiant est la clé) : deux exemplaires qui portent le même nom portent
le même titre. Un plugin qui n'a
jamais reçu de réglage garde le sien tel qu'avant (« Lampe » : son exemplaire `principal` n'a pas de nom, rien ne s'y
ajoute) ; cela vaut aussi pour un plugin de schéma 1. Le titre se fait dans `EntreePlugin.nomComplet`, prouvé par
`ExemplairesModeleTests` et les mutants `A01`–`A03`.

## Les jetons (schéma 2)

Un plugin qui parle à un serveur protégé (un jeton Home Assistant, une clé d'API) **ne reçoit jamais la valeur**. Il
déclare un jeton, dit à quels sites il peut partir, et l'écrit dans l'en-tête de sa requête ; c'est le Dashboard qui
remplit l'en-tête, au moment de la requête, depuis le trousseau du Mac.

```json
"transport": {
  "type": "http",
  "url": "https://{reglage.serveur}/api/states/{reglage.entite}",
  "entetes": { "Authorization": "Bearer {secret.jeton}" }
},
"secrets": [
  { "nom": "jeton", "libelle": "Jeton Home Assistant", "hotes": "adresse:serveur" }
]
```

| Champ d'un jeton | Règle |
|---|---|
| `nom` | Même alphabet qu'une clé de réglage (`[a-z][a-z0-9_]{0,31}`), unique. Quatre jetons au plus. |
| `libelle` | Le mot que la personne lit au formulaire et à l'écran d'approbation (assaini). |
| `aide` | Facultatif : où trouver ce jeton, en une phrase (voir « L'aide d'un champ »). |
| `hotes` | **Les sites où le jeton peut partir**, et nulle part ailleurs : soit une liste de sites exacts (`["nas.local:8123"]`, quatre au plus, jamais un motif `*.exemple.fr`, jamais un schéma ni un chemin), soit `adresse:<cle>` : le site que la personne a choisi POUR CET EXEMPLAIRE, dans un réglage de type `adresse`. |

**Les en-têtes.** Huit au plus, dans le transport `http` d'un plugin de schéma 2 seulement (un `entetes` sur un `exec` ou
un `file` est refusé : l'auteur croirait son jeton envoyé). Le nom est un jeton HTTP (64 caractères). Sont refusés
`Host`, `Cookie`, `Set-Cookie`, `Content-Length`, `Content-Encoding`, `Transfer-Encoding`, `Connection`, `Keep-Alive`,
`Upgrade`, `TE`, `Trailer`, `Expect`, `User-Agent`, `Accept-Encoding`, et tout ce qui commence par `Proxy-` ou `Sec-` :
l'hôte les pose lui-même, ou ils changeraient le sens de la requête. La valeur tient en 512 caractères ASCII imprimables ;
ses seuls gabarits sont `{secret.nom}` (un jeton déclaré) et `{reglage.cle}` (un réglage déclaré qui n'est PAS une adresse).

**Où vit la valeur : au trousseau, rien qu'au trousseau.** Service
`<identifiant du paquet>.plugin.<id>.<exemplaire>`, compte = le nom du jeton : un exemplaire n'atteint jamais le jeton
d'un autre (la cave n'hérite pas du jeton du salon). Elle se saisit dans un champ **masqué** du formulaire de l'exemplaire,
n'est **jamais réaffichée** (le champ dit seulement « posé »), se **remplace** en en tapant un autre, s'**efface** d'un
bouton, et part avec l'exemplaire quand on le retire. Un jeton tapé s'écrit sans espace, en ASCII visible, 512 caractères
au plus ; ce qui est refusé l'est par une phrase qui ne cite jamais ce qui a été collé.

**Où elle ne passe jamais.** Ni dans le manifeste, ni dans `exemplaires.json` (seuls les réglages que le manifeste
déclare y sont écrits), ni sur l'entrée d'un plugin `exec` (8 Ko de réglages, voir plus haut), ni dans son environnement
(`PATH` et `HOME` seulement), ni dans une phrase d'échec, ni dans un journal. Un plugin `exec` qui déclare un jeton ne
le reçoit donc jamais ; seul le transport `http`, lu par le Dashboard, s'en sert.

**Pour quelle adresse elle a été donnée (24/12).** Une clé dont les sites sont `adresse:<cle>` est rangée avec le site que la personne
avait écrit : protocole, hôte, port. À chaque envoi (lecture, commande, écoute, essai), le Dashboard compare ce site à l'adresse de
l'exemplaire. S'ils diffèrent, rien ne part, et la carte dit que la clé est à redonner. Changer l'adresse redemande donc la clé ; changer un
autre réglage, écrire le port par défaut ou des majuscules, non. Quand l'adresse est facultative et laissée vide, la clé ne part nulle part :
les requêtes qui la portent échouent, les autres lectures continuent, et le formulaire le dit sous la clé. Des sites écrits dans le manifeste ne redemandent rien : la personne
les a acceptés.

**Où elle part.** Avant de lire le trousseau, le Dashboard compare le site de la requête (hôte ET port, égalité exacte)
aux sites du jeton. Hors de cette liste : la requête ne part pas, le trousseau n'est pas lu, la phrase nomme le jeton et
le site refusé. Les redirections ne sont pas suivies (un `302` ne mène pas le jeton chez un autre), et la session ne
garde aucun cookie. Une valeur remplie qui ne serait pas de l'ASCII imprimable (ou qui dépasserait 1 024 caractères)
n'est pas envoyée non plus.

**Le protocole compte aussi (23/12).** Pour un jeton lié à `adresse:<cle>`, le Dashboard compare aussi le protocole : celui que
la personne a tapé, ou le défaut ci-dessus si le manifeste cite `{reglage.<cle>.origine}`. L'égalité est exacte et jugée avant
de lire le trousseau : un jeton accordé en `https` ne part jamais en `http`, ni par une lecture, ni par une commande, ni par
l'abonnement (qui parle `wss` dès que l'adresse est en `https`). Un manifeste d'avant, pour une adresse sans protocole, garde
son sens : le site seul.

**Un exemplaire sans son jeton n'est pas lu.** Si un en-tête cite un jeton que le trousseau n'a pas, l'exemplaire est
« à régler » (la phrase nomme le libellé du jeton, jamais sa valeur), jamais lancé, jamais posé au mur. Un jeton déclaré
mais qu'aucun en-tête ne cite reste facultatif.

**Ce que la personne lit avant d'approuver.** L'écran d'approbation liste, pour chaque jeton, son libellé, son nom, les
sites où il peut partir, les en-têtes qui le portent, et une mise en garde quand l'adresse est en `http` (le jeton
circulerait en clair sur le réseau). Le formulaire d'exemplaire redit, sous le champ, « Ne part que vers « … » et nulle
part ailleurs », avec le site écrit pour un jeton lié à une adresse. **Ajouter un jeton à un plugin déjà approuvé le
suspend** (l'empreinte du manifeste change) : il revient avec son écran, à réapprouver.

**Ce qui reste vrai.** Un plugin `http` ne voit pas la valeur, mais le serveur d'un site listé la reçoit, c'est le but.
Un jeton lié à `adresse:<cle>` part vers l'adresse que la personne écrira plus tard pour cet exemplaire : c'est elle qui
choisit où, et le formulaire le lui montre en toutes lettres. Prends, côté serveur, un jeton à portée limitée (pour
Home Assistant, un utilisateur dédié sans droits d'administration) : le trousseau protège la valeur du plugin, pas du
serveur auquel on la destine.

### Un jeton obtenu par OAuth 2 (`oauth2`, V2 §2.4)

Un service qui ne donne pas de jeton à coller (Spotify, Google, un service cloud) délivre le sien au bout d'une
**autorisation** : la personne se connecte chez lui, accepte, et le service rend un jeton. Un jeton peut le déclarer :

```json
"secrets": [{
  "nom": "jeton", "libelle": "Compte du service",
  "hotes": ["api.exemple.fr"],
  "oauth2": {
    "autorisation": "https://compte.exemple.fr/authorize",
    "jeton": "https://compte.exemple.fr/api/token",
    "portees": ["lecture-du-lecteur", "commande-du-lecteur"],
    "client_id": "identifiant-public-de-l-application"
  }
}]
```

C'est **l'application** qui mène l'autorisation (PKCE, la même machinerie que la connexion Spotify du Dashboard), jamais le
plugin : il ne voit ni le jeton, ni son rafraîchissement, ni la page de connexion. Aucun secret client n'existe dans le
manifeste (PKCE n'en demande pas : un secret écrit dans un fichier public n'en serait pas un). Le jeton obtenu vit au
trousseau comme un jeton collé, et part vers les mêmes `hotes`, par les mêmes en-têtes.

| Champ | Règle |
|---|---|
| `autorisation`, `jeton` | Adresses `https` lues par l'analyseur strict, 2 048 caractères au plus, sans identifiant ni fragment, dans l'alphabet de RFC 3986 ; chaque `%` suivi de deux chiffres hexadécimaux. |
| `autorisation` seulement | Aucun paramètre que l'application pose elle-même (`response_type`, `client_id`, `redirect_uri`, `scope`, `state`, `code_challenge`, `code_challenge_method`, casse ignorée), et aucun nom de paramètre encodé (`%73cope` se lirait `scope` chez le fournisseur). |
| `portees` | Facultatif, seize au plus, chacune de 1 à 100 caractères ASCII visibles sans espace, guillemet ni barre oblique inverse (RFC 6749) ; doublons retirés dans l'ordre. |
| `client_id` | Obligatoire, 1 à 200 caractères ASCII visibles. Il est public par nature : c'est l'identité de l'application chez le fournisseur. |

Refusés (`secret_invalide`, le détail nomme le champ, ex. « jeton : oauth2.portees ») : `oauth2` à `null` (une absence
s'écrit en omettant le champ) et `oauth2` sur un jeton lié à `adresse:<cle>` : les adresses du fournisseur et les sites où
part son jeton sont écrits dans le manifeste, donc couverts par l'approbation, jamais choisis après. Les deux côtés lisent
les mêmes vecteurs (`manifestes-v2.json`), et un banc Swift vérifie que toute déclaration acceptée par le contrat se
construit dans `ConfigOAuth`, celle qui fabrique l'adresse d'autorisation : le contrat n'accepte rien que l'application
refuserait ensuite.

#### Ce que vit la personne (V2 §2.4f)

- **À l'approbation**, une phrase par connexion : chez qui (le site de `autorisation`), pour quelle application
  (`client_id`), avec quels accès (`portees`, ou « sans accès nommé »), où le jeton part, et chez qui il est rafraîchi
  (« chez le même fournisseur », ou « auprès de <site du point de jeton> » s'il diffère).
- **Dans le formulaire de l'exemplaire**, une connexion n'a pas de champ à remplir. Un exemplaire neuf s'enregistre
  d'abord : ses jetons vivent dans SON service du trousseau, qui n'existe pas avant. Ensuite, le bouton dépend de l'état :
  « Se connecter » (le navigateur s'ouvre chez le fournisseur), « Annuler la connexion » pendant l'attente (le même nom
  que pour Spotify dans Réglages › Connexions ; « Annuler » seul ferme le formulaire), « Déconnecter » une fois
  connecté. Un échec s'écrit en ambre, avec sa cause (refus, navigateur, fournisseur injoignable…). Fermer le formulaire
  ne coupe pas l'attente : le récepteur se ferme seul au bout de cinq minutes. Une seconde demande remplace la première.
- **Dans Réglages › Connexions**, la ligne dit « connexion chez <site> » et, tant qu'elle n'est pas faite, « Pas
  connecté : utilisée par <plugin> ». Toucher la ligne ouvre le plugin : on se connecte depuis le formulaire, jamais depuis
  deux endroits.
- **L'adresse de retour** à inscrire chez le fournisseur est celle de l'application :
  `http://127.0.0.1/retour-oauth` (boucle locale, port choisi à chaque connexion, comme le permet RFC 8252).

#### Ce que fait le Dashboard

- **Les jetons**, au trousseau, dans le service de l'exemplaire, compte `oauth2:<nom>`, avec l'**empreinte** de la
  déclaration qui les a obtenus (autorisation, point de jeton, `client_id`, portées). Une mise à jour du plugin qui change
  la déclaration ne retrouve pas les jetons de l'ancienne : rien n'est rafraîchi vers un point de jeton auquel la personne
  ne s'est pas connectée. Elle se reconnecte, et c'est dit.
- **Le rafraîchissement**, juste avant chaque requête qui porte le jeton (lecture, boîte, commande, abonnement). Le site
  de la requête est jugé d'abord : une requête vers un autre site ne joint aucun fournisseur. Il y a un seul client par
  connexion, donc un seul rafraîchissement à la fois.
- **Sans jeton, rien ne part.** « La connexion « X » n'est pas faite : touche « Se connecter » dans le formulaire de cet
  exemplaire. Rien n'est lu. », ou « … est à refaire » quand le fournisseur a retiré l'autorisation. L'exemplaire reste
  « à régler » tant que la connexion manque.
- **Déconnecter** efface les jetons du trousseau. Le fournisseur garde son autorisation : on la retire dans son compte si
  on le veut. Retirer l'exemplaire efface ses connexions avec ses jetons.

## Les connecteurs (`connecteurs`, schéma 2, bibliothèque du 30/11)

Un jeton de `secrets` appartient à UN plugin. Un **connecteur** est un compte que le Dashboard garde une fois pour tous
les plugins qui en ont besoin : Square sert la caisse et les rendez-vous de l'atelier, il se connecte et se retire en un
geste, à un endroit (Réglages › Connexions). Un plugin le **cite**, il ne l'embarque pas :

```json
"connecteurs": ["square"]
```

Règles, dans l'ordre où elles refusent (`connecteur_invalide`) : une liste ; huit identifiants au plus ; chacun suit la
grammaire d'un `id` de plugin ; aucun doublon. Absent ou vide : rien n'est cité (et le champ n'apparaît pas dans l'arbre
normalisé). Un identifiant que le Dashboard ne connaît pas reste valable au contrat : c'est l'hôte qui dit, dans la fiche,
« « x » (pas livré avec ce Dashboard) », sans lien. Dans un manifeste de schéma 1, `connecteurs` est un champ inconnu.

Les connecteurs livrés : `square`, `agenda` (Google Agenda, adresse iCal privée), `telegram`, `homeassistant`.
Ce que le Dashboard en fait :

- **Retirer** efface les secrets du compte du trousseau ET note le connecteur comme retiré : aucune couche (trousseau,
  variable d'environnement, source de secrets de développement) ne les sert plus tant qu'il n'est pas reconnecté. Les tuiles livrées
  qui en dépendent (Caisse, Rendez-vous) disent « Connexion à Square retirée · Reconnecter », jamais une panne, jamais
  une alerte ; « Reconnecter » ouvre la fiche du connecteur. La fiche Connexions d'un connecteur liste qui s'en sert, plugins
  du dossier compris. La tuile d'un plugin du DOSSIER ne le dit pas encore (elle ne reçoit pas le secret du connecteur :
  voir plus bas).
- **Utilise** : la fiche d'un plugin (livré ou du dossier) liste ses connecteurs avec leur état (« Square (connecté) ») et
  mène à leur fiche.
- Ce que le champ ne fait PAS encore : passer le secret du connecteur au plugin (un gabarit `{connecteur.square}`). Un
  plugin du dossier qui en a besoin garde aujourd'hui son jeton dans `secrets` ; le champ dit seulement de quel compte il
  dépend.

## Les commandes (schéma 2)

Un plugin **lit**. Pour qu'un bouton de sa carte **fasse** quelque chose (allumer une lampe, relancer un service), il
déclare une *commande* : une requête `POST` ou `PUT` que le manifeste écrit d'avance, et que le Dashboard envoie depuis ce
Mac **seulement quand tu touches le bouton**. Jamais seule, jamais en boucle, jamais rejouée après un échec.

```json
"reglages": [{ "cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true },
             { "cle": "entite",  "type": "texte",   "libelle": "Lampe",   "requis": true }],
"secrets":  [{ "nom": "jeton", "libelle": "Jeton Home Assistant", "hotes": "adresse:serveur" }],
"commandes": [{
  "id": "basculer", "libelle": "Basculer", "methode": "POST",
  "url": "http://{reglage.serveur}/api/services/light/toggle",
  "corps": { "entity_id": "{reglage.entite}" },
  "entetes": { "Authorization": "Bearer {secret.jeton}" }
}]
```

La réponse du plugin ne fait que **citer** la commande par son identifiant : `{"type": "commande", "id": "basculer"}`.
Elle ne porte ni adresse, ni corps, ni en-tête, ni même le texte du bouton (c'est le `libelle` du manifeste, que tu as
approuvé). Une commande que le manifeste ne déclare pas est refusée (`commande_hors_manifeste`) ; avec un manifeste sans
commande, `action_non_declaree`.

| Champ d'une commande | Règle |
|---|---|
| `id` | Même alphabet qu'une clé de réglage, unique. Douze commandes au plus (huit avant le 23/12). |
| `libelle` | Le texte du bouton : 24 caractères, assaini. |
| `methode` | `POST` ou `PUT`. Jamais une lecture ni une suppression. |
| `url` | Jugée comme l'adresse d'un transport `http` : `http` ou `https`, gabarits `{reglage.cle}` dans le chemin et la requête (valeur encodée), ou comme TOUT le site (un réglage de type `adresse`). Aucune adresse d'un manifeste (commande, lecture, transport, connexion) ne contient `..`, écrit ou encodé. |
| `corps` | Facultatif : un objet ou une liste JSON. 64 valeurs au plus, 4 niveaux, des **entiers** seulement (une valeur réglée se cite par gabarit), des chaînes de 256 caractères au plus dont les seuls gabarits sont `{reglage.cle}` (jamais `{secret.…}`, jamais une adresse). Une chaîne qui n'est QUE un gabarit prend le **type** du réglage : un réglage `nombre` envoie `128`, un `booleen` envoie `true`. Rempli, il ne dépasse pas 16 Ko. |
| `entetes` | Comme ceux d'un transport `http` (un jeton s'y cite), **sans** `Content-Type` : l'hôte pose `application/json` quand il y a un corps. |
| `parametres` | Facultatif, **un seul** : `{ "niveau": { "type": "entier", "min": 0, "max": 100, "pas": 1 } }`. Fait de la commande une commande **à valeur** : voir plus bas. |

| `domaines` | Facultatif : les familles d'appareils que la commande pilote. Fait d'elle une commande **sur l'élément touché** : voir ci-dessous. |

**Rien venu de la réponse du plugin n'entre dans une commande, à une exception près : l'entité de l'élément touché.** Les
gabarits ne lisent que ce que la personne a saisi, exemplaire par exemplaire, et, pour une commande à valeur, ce que ton
**geste** a posé.

### La commande sur l'élément touché (`domaines` / `domains`, 23/12)

Sans elle, une lampe de plus demande un réglage et une commande de plus. Avec elle, une commande vaut pour toutes les lampes
que la réponse montre :

```json
{ "id": "basculer", "libelle": "Basculer", "methode": "POST",
  "url": "{reglage.serveur.origine}/api/services/light/toggle",
  "domaines": ["light"],
  "corps": { "entity_id": "{element.entite}" },
  "entetes": { "Authorization": "Bearer {secret.jeton}" } }
```

- **`domaines`** : de une à huit familles, parmi `light`, `switch`, `input_boolean`, `cover`, `climate`, `fan`, `lock`,
  `media_player`, `scene`, `script`, `vacuum`, `input_select`, `select`. Une commande qui cite `{element.entite}`
  (`{element.entity}`) les déclare, et l'inverse.
- **`{element.entite}`** n'existe que dans le **corps**, et doit être TOUTE la chaîne. Dans l'adresse, un en-tête, un morceau de
  texte ou une commande sans `domaines` : manifeste refusé.
- **Une seule cible.** « Pilote tes lampes » n'est vrai que si la requête ne peut rien viser d'autre :
  - `"entity_id": "{element.entite}"` est à la **racine** du corps, une seule fois ;
  - aucune autre clé de cible, à aucune profondeur : `entity_id`, `area_id`, `device_id`, `label_id`, `floor_id`, `target` ;
  - aucun texte ni nom de champ qui ait la forme d'une entité (`lock.entree`, `song.mp3` aussi : dans le doute, refusé). Un
    réglage dont la valeur en a la forme arrête la commande au toucher ;
  - un script n'a que `turn_on`, `turn_off` et `toggle` : `script/ouvrir_porte` lancerait CE script, quoi qu'on touche. `reload` est
    refusé pour toutes les familles ;
  - l'adresse est exactement `/api/services/<famille>/<service>`, d'une famille déclarée. `homeassistant` n'en est pas une :
    `homeassistant.toggle` agirait sur toutes. Une bascule pour cinq familles s'écrit donc en cinq commandes.
- **Ce qui part est l'entité de l'élément que la personne a VU.** Elle est figée au moment où la tuile se dessine, puis rejugée
  à l'envoi : `^[a-z_]+\.[a-z0-9_]+$`, 128 caractères au plus, minuscules exigées (jamais corrigées), famille déclarée, et
  encore présente dans la réponse courante de CET exemplaire, sur un élément qui cite cette commande. Sinon rien ne part, le
  trousseau n'est pas lu, et une phrase le dit. Un élément dont l'entité change entre l'affichage et le toucher est refusé, et
  sa confirmation en attente tombe.
- Un élément sans entité, ou d'une famille non déclarée, se montre **sans geste**, avec sa phrase
  (`commande_riche_sans_entite`, `commande_riche_hors_domaines`). Un simple bouton de la réponse (`actions`) n'a pas
  d'élément : il ne peut pas citer une telle commande.
- **L'approbation le dit** : « Pilote n'importe quel appareil de ces familles sur … : lampes, prises… ». Une famille de plus est
  une capacité en hausse : nouvel accord.

### La confirmation demandée par l'app

Sous `/api/` (Home Assistant), l'app **demande une confirmation, sauf si elle prouve que la commande est sans danger**. C'est **l'hôte**
qui la pose, à partir de la requête qui va partir, réglages remplis. Le plugin ne peut pas l'éviter, avec ou sans `domaines`, depuis une
tuile, un bouton ou un geste. Sans réponse en 30 s, rien ne part ; un oui donné moins d'une demi-seconde après la question est ignoré
(le second toucher d'un double toucher).

Une commande part **sans question** quand tout ceci est vrai à la fois :

- son adresse est exactement `/api/services/<famille>/<service>`, écrite en entier dans le manifeste : aucun réglage dans le chemin, ni
  `%`, ni `//`, ni requête (seule exception : `?return_response`) ;
- le service n'est ni `reload` (il relit toute la famille), ni `play_media` (une enceinte Alexa **obéit** à la phrase qu'on lui
  envoie) ;
- aucun en-tête n'a un effet que l'app ignore : `Authorization`, `Accept`, `Accept-Language` passent, et ceux dont la valeur est un jeton
  **seul**, précédé au plus d'un mot (`Bearer {secret.jeton}`). `X-HTTP-Method-Override` non, ni un jeton au milieu d'un texte ;
- la cible est l'une des deux :
  - pour `light`, `fan`, `climate`, `humidifier` et `media_player` : **n'importe laquelle** de la famille (une entité, une liste, un
    groupe, une pièce, `all`, un réglage). Le corps ne nomme aucun appareil d'une autre famille ;
  - pour `switch`, `scene`, `input_boolean`, `input_number`, `input_select`, `number`, `select` et `vacuum` : **une** entité de cette
    famille, `"entity_id"` à la racine du corps, touchée ou écrite en clair. `{reglage.…}` n'en est pas une : la question est posée, et la
    personne peut la retenir.

Tout le reste demande : script, webhook, évènement, assistant, intention, plusieurs prises à la fois, `homeassistant.*`, automatisation,
`button`, `valve`, services d'une intégration (`mqtt.publish`, `zwave_js.*`, `shell_command.*`).

- **Une serrure (`lock`) ou une alarme (`alarm_control_panel`)** : à chaque fois, sans exception, même hors de `/api/`, dès que la
  requête en cite une, en-têtes compris.
- **Un ouvrant** (`cover` : volet, store, garage, portail) : de même, où qu'il soit cité.
- Le `confirmer` d'une `action` reste utile pour le reste ; quand l'app pose sa question, il s'efface.

**Ce que dit la question.** Les faits d'abord, écrits par l'app et tirés de la requête ; tes mots ensuite, à part.

| Ligne | Contenu |
|---|---|
| Titre et bouton | le verbe du **service** qui part (« Déverrouiller ? »), pour `lock`, `cover`, `valve`, `alarm_control_panel`, `button` et `input_button`. Sinon « Envoyer cette commande ? » |
| Appareil | l'entité réelle, entière, et « d'autres que la commande ne nomme pas » pour une pièce, un groupe ou « tout » |
| Commande | l'adresse après le site, toujours |
| Contenu | le corps rempli, s'il dit autre chose que l'entité |
| En-têtes | ceux à l'effet inconnu, avec leur valeur, un jeton cité par son nom |
| Plugin | le libellé de ton bouton et le nom que tu donnes à l'appareil, sans leurs guillemets |

Sans verbe connu, la question ajoute « L'app ne sait pas tout ce que cela peut changer chez toi. »

**« Ne plus demander »** retient, pour un exemplaire :

- **le site, le service et l'entité**, si la commande vise UNE entité et rien d'autre, d'une famille citée plus haut ou `cover`. Fermer le
  garage ne vaut pas l'ouvrir. Le reste du corps n'en fait pas partie : retenir `cover/set_cover_position` vaut pour toutes les positions ;
- **la commande exacte** (méthode, adresse, corps et en-têtes remplis, à l'octet près) pour `play_media`, `button/press`,
  `input_button/press`, et pour un serveur sous `/api/` dont l'adresse n'est pas une route de Home Assistant (un pont Hue).

Jamais pour une serrure, une alarme, un script, une automatisation, un webhook, l'assistant, un évènement ou un service inconnu. Le choix se
retire dans la fiche du plugin (« Redemander »), et tombe si l'exemplaire est réglé autrement, si l'accord est retiré, ou si une mise à
jour ajoute une capacité.

**L'écran d'accord l'annonce**, une ligne par commande : « L'app te demandera d'abord. » ou « Part dès que tu touches, sans autre
question. »

⚠ **Ce que cette règle ne couvre pas** : une prise (`switch`), une ambiance (`scene`), un interrupteur, un nombre ou une liste
(`input_boolean`, `input_number`, `input_select`, `number`, `select`) **qui commande** une serrure ou un portail, directement ou par une
automatisation. L'app voit partir `switch.portail` et ne sait pas ce qu'il ouvre ; montre-la en `action` avec `confirmer`. L'écran d'accord
ajoute à ces commandes « même si l'appareil commande une porte ». Ni un serveur qui n'est pas sous
`/api/` : un relais (Node-RED, Homebridge) fait ce qu'il veut de ce qu'il reçoit, l'app ne reconnaît que les noms qu'elle y lit. Ni une
lecture `GET` : un webhook que tu as ouvert au `GET` agit dès qu'un module le lit.

Vecteurs : `entites-commande.json` (27 cas), et les cas « élément » de `manifestes-v2.json` et `commandes-riches.json`.

### Les commandes à valeur (V1.7)

Une lampe qui se règle (« luminosité 63 % »), un thermostat (« consigne 20,5 ° ») : la commande déclare un **paramètre** et
cite `{valeur.niveau}` dans son corps.

```json
{ "id": "regler", "libelle": "Luminosité", "methode": "POST",
  "url": "http://{reglage.serveur}/api/services/light/turn_on",
  "corps": { "entity_id": "{reglage.entite}", "brightness_pct": "{valeur.niveau}" },
  "parametres": { "niveau": { "type": "entier", "min": 0, "max": 100, "pas": 5 } } }
```

- **D'où vient la valeur** : de ton geste (glisser sur la tuile, molette, flèches), jamais de la réponse du plugin. L'**hôte** borne la valeur à `[min, max]`
  et la pose sur la grille `min + k × pas` (moitié vers le haut, jamais au-delà de la dernière marche entière) : un geste
  énorme donne le maximum, un geste infini ou « pas un nombre » **ne part pas**.
- **Les types** : `entier` (nombres entiers) ou `decimal` (au millième : `min`, `max` et `pas` sont des multiples de
  0,001, et la valeur s'écrit exacte : `20.5`, jamais `20.499999`). Bornes à 1 000 000 en valeur absolue, `pas` > 0, `min` < `max`.
- **Le gabarit `{valeur.nom}`** n'existe que dans le **corps**. Une chaîne qui n'est QUE ce gabarit devient un **nombre** JSON
  (`"brightness_pct": 65`) ; mêlé à du texte (`"cible {valeur.niveau} degrés"`), il s'écrit en texte. Il est refusé dans
  l'adresse (`commande_invalide`) et dans les en-têtes (`entete_invalide`). Chaque paramètre déclaré doit être cité au
  moins une fois, et un gabarit ne cite que ce qui est déclaré.
- **L'écran d'approbation le dit** : « …qui porte une valeur « niveau » que tu règles au geste (de 0 à 100, par pas de 5) :
  c'est le Dashboard qui la borne, jamais le plugin. »
- **Les vecteurs d'or** `plugin-sdk/vecteurs/valeurs-commande.json` (51 cas, calculés à la main) et les cas « valeur : … »
  de `manifestes-v2.json` sont lus par le SDK Rust et par l'app : les deux côtés bornent à l'identique.

**Où une commande peut partir.** Vers le site qu'elle écrit en clair dans sa propre `url`, ou vers l'adresse que la
personne a choisie pour l'exemplaire. Le site de la **lecture** du plugin ne s'y ajoute pas : une commande ne s'étend pas
à un serveur qu'elle ne nomme pas. Le jeton qu'elle cite suit la règle des jetons (site comparé AVANT le trousseau :
hors liste, rien n'est lu ni envoyé).

**Ce que fait l'hôte.** Il refait le filtre à l'instant du toucher (plugin suspendu ou commande retirée : refus en
phrase), forme la requête avec les réglages de cet exemplaire, l'envoie **une seule fois** sur la session des sondes
(aucun cookie, aucun cache, redirections refusées : un `POST` suivi vers un autre site y emporterait son corps et son
jeton), avec une échéance totale de **10 s**. Le verdict est le **code** : 2xx, c'est fait, et le plugin est relu pour que
la carte montre le nouvel état ; tout autre code se dit en une phrase sous la carte pendant 8 s, **sans** recopier un mot
de la réponse du serveur, et ne relit rien. Une seule requête est en route par commande et par exemplaire : un second
toucher dit « déjà en route ». Un délai dépassé se dit tel quel : on ne sait pas si le serveur a pris la commande.

**Ce que la personne lit avant d'approuver.** Un bloc « Les commandes qu'il pourra envoyer » : ce qu'est une commande
(envoyée à ton toucher, jamais seule, jamais en boucle), puis, pour chaque commande : le bouton, l'adresse entière
telle que le manifeste l'écrit, tous ses en-têtes et son corps exact, et une mise en garde si un jeton peut partir sans
chiffrement. **Tout ce qui part fait partie de l'accord** (format 4 des capacités, 23/12) : le corps, les en-têtes, le texte du bouton, les bornes d'une
valeur, et le **défaut** de chaque réglage que la requête cite (un champ laissé vide suit le défaut du manifeste du jour ; l'écran dit
« si tu laisses « Lampe » vide, c'est "light.salon" qui part »). En changer un est une capacité en hausse, donc un accord complet. Un plugin approuvé et inchangé reste en service ; son accord passe au nouveau format sans rien demander. **Ajouter une commande à un plugin déjà approuvé le suspend** (l'empreinte du manifeste change).

**Le cas Home Assistant.** `POST /api/services/light/toggle` avec `{"entity_id": "light.salon"}` et un jeton « longue
durée ». Crée pour cela, côté Home Assistant, un **utilisateur dédié sans droits d'administration** qui ne peut piloter
que ce qu'il doit : la commande est une requête signée de ton jeton, et le jeton protège la valeur du plugin, pas le
serveur contre ce qu'on lui demande.

**Ce qui reste vrai.** Une commande agit sur un serveur réel avec ton jeton : un plugin approuvé qui déclare une
commande vers `http://{reglage.serveur}/…` peut, à ton toucher, envoyer ce corps à l'adresse que tu as écrite. C'est le
but ; l'écran d'approbation le dit en toutes lettres.

### Les commandes riches (V1.7, schéma 2)

Une réponse de **schéma 2** peut décrire des **objets** que le Dashboard dessine lui-même : une lampe qui se règle,
un interrupteur, une scène, un thermostat, un volet. Le plugin dit l'**état** ; le Dashboard dessine, et envoie les
commandes du manifeste quand la personne touche ou glisse. `donnees` reste obligatoire : c'est la carte de repli.

```json
{ "schema": 2, "generated_at_epoch": 1788960000, "status": "ok",
  "donnees": { "valeur": "2", "libelle": "Lampes allumées" },
  "commandes_riches": [
    { "composant": "variateur", "id": "salon", "libelle": "Salon", "piece": "Séjour",
      "variantes": ["remplissage", "detaillee", "interrupteur"],
      "etat": { "allume": true, "niveau": 63, "rgb": [255, 180, 80] },
      "basculer": "basculer", "regler": "regler" },
    { "composant": "scene", "id": "ambiances", "libelle": "Ambiances",
      "boutons": ["calme", "film", "diner"], "etat": { "active": "film" } } ] }
```

| Composant | `etat` | Commandes citées |
|---|---|---|
| `variateur` | `allume` (obligatoire), `niveau` 0–100 (entier ; absent = 100 si allumé, 0 sinon), `rgb` `[r, g, b]` **ou** `kelvin` 1 000–10 000 (les deux = élément écarté) | `basculer` sans valeur, `regler` entier de 0 à 100 |
| `interrupteur` | `allume` | `basculer` sans valeur |
| `scene` | `active` (l'un des `boutons`), facultatif ; `boutons` : de 2 à 6, chacun un identifiant **ou** un objet `{commande, membres?, couleurs?}` (voir « La scène peinte à ses couleurs ») | chaque bouton, sans valeur ; le texte du bouton est celui du **manifeste** |
| `thermostat` | `consigne` (obligatoire), `mesure` | `regler`, dont les bornes et le pas sont **ceux du manifeste** |
| `volet` | `ouverture` 0–100 | `regler` entier de 0 à 100 |
| `accessoire` | `texte` **ou** `valeur` (+ `unite`), `teinte` ; `icone` ; `controles` : de 0 à 2 (voir « L'accessoire universel ») | celles de ses contrôles, sans valeur sauf `valeur` |

Tout élément peut porter `entite` (`domaine.objet`, `light.salon`) : l'entité du serveur qu'il montre. C'est la **liste
fermée** de ce que l'abonnement écoute (voir « Le temps réel »), et ce qu'une commande sur l'élément touché envoie (128 caractères
au plus) ; sans elle l'élément se lit comme avant et reste hors du flux.

- **La réponse cite, elle n'écrit pas.** Aucune adresse, aucun corps, aucun texte de bouton : seulement des identifiants de
  commandes du manifeste. La **valeur** d'un réglage vient du geste, bornée par l'hôte (règle des commandes à valeur) ;
  les bornes d'un thermostat sont celles de sa commande `regler`, jamais celles que la réponse annoncerait.
- **Un élément mal écrit est écarté seul** (identifiant invalide, état manquant ou hors bornes, composant sans nom connu), comme une
  ligne de liste : le reste de la réponse tient. **Vingt-quatre éléments au plus** ; un identifiant répété : le premier garde la place.
- **Une citation refusée désactive son élément seul**, qui reste à l'écran avec sa phrase : `commande_hors_manifeste` (le
  manifeste ne la déclare pas), `commande_riche_avec_valeur` (un bouton qui attend une valeur),
  `commande_riche_sans_valeur` (une commande de réglage qui n'a pas la forme du composant), `commande_riche_manquante`
  (un thermostat sans `regler`), `commande_riche_sans_entite` et `commande_riche_hors_domaines` (une commande sur l'élément
  touché que cet élément ne permet pas).
- **Un composant inconnu** (un nom que ce Dashboard ne connaît pas) n'est pas un trou : la carte le dit en phrase. Les
  composants sont **fermés** : le plugin choisit lequel, le Dashboard le dessine.
- **Les variantes** d'un variateur sont des préférences (`remplissage`, `detaillee`, `interrupteur`), la première qui tient
  dans la tuile est dessinée ; une variante que les commandes citées ne permettent pas disparaît (sans `basculer`,
  pas d'`interrupteur` ; sans `regler`, ni remplissage ni détaillée).
- **Schéma 1** : `commandes_riches` est ignoré, comme tout champ inconnu de sa version.
- **Les vecteurs d'or** `plugin-sdk/vecteurs/commandes-riches.json` (130 cas, calculés à la main) sont lus par le SDK Rust
  (`riche.rs`) et par l'app (`RichePlugin.swift`) : les deux côtés rendent le même arbre. `accessoires-icones.json` fixe la
  liste fermée des icônes, que l'app vérifie existante sur ce Mac.

#### La scène peinte à ses couleurs (V1.7 bis)

Un bouton de scène peut être écrit `{"commande": "calme", "membres": ["salon", "lampadaire"], "couleurs": [[255,170,80],[255,120,40]]}` :

- `membres` : de 1 à 12 identifiants d'**éléments de la réponse** (les tuiles de lampes que la scène règle), jamais des
  entités du serveur. Un membre que la réponse n'affiche pas est sans effet.
- `couleurs` : de 1 à 6 triplets sRGB entiers de 0 à 255, quand le plugin les connaît.

Le bouton se peint dans l'ordre : les couleurs **déclarées** ; sinon celles que le Dashboard a **mémorisées** (les lampes
membres allumées, relevées dans la réponse qui suit l'activation de la scène : six secondes de fenêtre, la dernière réponse
gagne) ; sinon il reste neutre. La mémoire est un cache (`couleurs-scenes.json`, à côté de `exemplaires.json`, jamais
`state.json`) : la supprimer ne perd que des couleurs que la prochaine activation remplit. Aucune requête de plus : le
Dashboard ne suppose rien de ce qu'un compte non administrateur peut lire sur le serveur, il ne lit que ce que **le plugin
a montré**. Actif, le bouton est plein et lumineux (maille de couleurs, lueur) ; inactif, atténué.

#### L'accessoire universel (V1.7 bis)

Un seul composant pour tout ce qui n'est ni lampe, ni interrupteur, ni scène, ni thermostat, ni volet : une **icône** d'une
liste fermée de symboles SF (`generique` pour tout autre nom, jamais une erreur), un **état** court (`{"texte":"Verrouillée"}` de
24 caractères au plus, ou `{"valeur":21.5,"unite":"°C"}`), une **teinte** (`ok`, `alerte`, `danger`, `actif`, `inactif` ; `inactif` par défaut),
et de 0 à 2 **contrôles** pris dans une liste fermée, chacun citant des commandes du manifeste :

| Contrôle | Forme | Commandes citées |
|---|---|---|
| `bascule` | `{"type":"bascule","commande":"…","actif":true}` | une commande sans valeur |
| `valeur` | `{"type":"valeur","commande":"…","valeur":40}` | une commande à valeur ; les **bornes et le pas sont ceux du manifeste**, le geste est celui du variateur |
| `choix` | `{"type":"choix","options":["a","b","c"],"choisi":"a"}` | de 2 à 6 commandes sans valeur, le texte de chacune vient du manifeste |
| `action` | `{"type":"action","commande":"…","confirmer":true}` | une commande sans valeur ; `confirmer` : un premier toucher arme le bouton (« Confirmer ? », 4 s), le second envoie |

Un composant que ce Dashboard ne connaît pas n'est « inconnu » que pour une version future du contrat : un accessoire
bien formé se dessine toujours. Les correspondances **témoins** (ce que le plugin écrit pour chaque famille d'appareils) :

| Appareil | Icône | État | Teinte | Contrôles |
|---|---|---|---|---|
| Capteur (`sensor.*`) | `thermometer.medium`, `humidity.fill`… | `valeur` + `unite` | `ok` | aucun |
| Serrure (`lock.*`) | `lock.fill` / `lock.open.fill` | `texte` « Verrouillée » | `ok` verrouillée, `alerte` ouverte | deux `action`, `deverrouiller` avec `confirmer` |
| Ventilateur (`fan.*`) | `fan.fill` | `texte` « Vitesse 40 % » | `actif` / `inactif` | `bascule` + `valeur` (vitesse) |
| Aspirateur (`vacuum.*`) | `sparkles` | `texte` « Nettoie » | `actif` | `action` démarrer, `action` retour à la base |
| Sélecteur (`select.*`, `input_select.*`) | `leaf.fill`… | `texte` l'option | `actif` | un `choix` de 2 à 6 options |
| Lecteur multimédia (`media_player.*`) | `hifispeaker.fill`, `tv.fill` | `texte` titre ou « En pause » | `actif` / `inactif` | `bascule` + `valeur` (volume) |

Les gestes d'un accessoire montrent leur valeur tout de suite (valeur demandée **par contrôle**, rendue au plugin à la réponse
suivante ou à l'échec), comme une lampe.

### Le temps réel : `abonnement` (V1.7 bis, schéma 2)

Sur la page Maison, un ordre est suivi d'**une relecture immédiate**, puis d'une seconde à environ 2 s (le serveur met parfois
un instant à appliquer). Un plugin qui sait écouter son serveur peut aller plus loin : le **manifeste** déclare un `abonnement`,
et c'est l'**hôte**, jamais le plugin, qui tient la connexion.

```json
"abonnement": { "type": "homeassistant", "hote": "adresse:serveur", "secret": "jeton", "attributs": ["brightness", "rgb_color"] }
```

- `type` : `homeassistant` pour l'instant (WebSocket `/api/websocket`, abonnement `subscribe_entities`). `hote` : un site
  `nom[:port]` **ou** `adresse:<clé>` (l'adresse que la personne a choisie dans les réglages : même règle que le transport
  `http`). `secret` : le nom d'un secret du manifeste, **lu par l'hôte** dans le trousseau, jamais passé au plugin ni écrit
  ailleurs, et seulement vers un site que ce jeton nomme (le manifeste est refusé sinon). `securise` : `wss` plutôt que `ws`
  (faux par défaut : un Home Assistant du réseau local parle en `ws` ; une adresse accordée en `https` parle toujours `wss`). `attributs` : douze au plus, ceux que le plugin lit.
- **Filtré aux entités affichées** : l'abonnement ne demande que les `entite` de la dernière réponse, rien d'autre.
- **Seulement quand la page est regardée** : la connexion s'ouvre quand une tuile Maison est visible et que l'app n'est pas
  occultée, et se ferme sinon. Rien ne tourne en tâche de fond pour un mur éteint.
- **Antirebond au bord montant, 300 ms** : un changement **isolé** (le premier après 300 ms de calme) est servi **tout de suite**,
  rien ne le retient, et aucune relecture ne le suit. Une **rafale** (une scène qui change dix lampes en 200 ms) donne une lecture
  **immédiate** au premier changement, puis **une** relecture finale 300 ms après le dernier (1 s au plus de retard) : deux services
  ne sont jamais plus proches que 300 ms, et la scène se dessine donc **deux fois**, jamais dix. Un interrupteur répond au doigt ;
  le prix est un second dessin quand les changements arrivent en rafale.
- **Selon le transport** : un plugin `exec` reçoit l'évènement (clé `evenement`, voir plus haut) et rend la page sans requête ;
  un plugin `http` ou `file` ne le reçoit pas, il est **relu par son adresse** (ou son fichier) à chaque groupe de
  changements. Dans les deux cas, un évènement trop gros pour tenir dans les 8 Ko d'entrée est laissé de côté et le plugin
  est relu normalement : jamais une entrée tronquée.
- **Au repos, zéro** : une connexion ouverte, aucune requête, aucun réveil de l'app hors du « ping » du serveur (une fois par
  minute). Un évènement qui ne change ni l'état ni un attribut retenu (`last_updated` seul) ne réveille rien.
- **Connexion tombée** : relecture complète à la reconnexion, retards de 1, 2, 4… 60 s au plus. Pendant la coupure, le
  plugin est relu à sa cadence habituelle. Un **jeton refusé** arrête l'abonnement sans réessayer (la carte garde la
  relecture normale ; le jeton se corrige dans les réglages).
- **Chaque changement s'anime** : niveau au ressort, teinte, halo, ampoule et fond en fondu (`fondu`), jamais un saut.
- Erreur de manifeste : `abonnement_invalide` (type inconnu, hôte ou secret qui ne se résout pas, plus de douze attributs).

La preuve de ce qu'il coûte est un banc rejouable : `BANC_TEMPS_REEL=1 swift test --filter BancTempsReelMaisonTests` (vraie
passerelle, vrai transport sur loopback, vrai antirebond, contre `Scripts/ha-factice.py` en processus séparé ; `BANC_TEMPS_REEL_DIR`
écrit `temps-reel.txt`). Mesuré le 23/11/2026 (Mac mini M4 Pro, charge élevée : le plancher du processus de test est ≈ 550
interruptions/min) : au repos, la connexion ouverte ajoute 3 interruptions en 70 s (+0,5 %, dans le bruit de la machine ; le
compteur de réveils « inactifs » reste à 0 dans les deux cas, donc muet ici) et aucun processeur mesurable (59 ms contre 61 ms
sur 70 s) ; le serveur n'a reçu qu'une trame `ping` en 70 s. **Un changement isolé** arrive dans le modèle en **8 ms** (médiane de
10, maximum 35 ms) du message du serveur au modèle publié, dont 1 ms (maximum 7 ms) jusqu'à la demande faite au plugin. **Une scène**
de cinq lampes à 40 ms d'écart fait **deux** lectures : la première **immédiate** (0 ms après le premier changement), la finale
304 ms après le dernier. Hors chiffres : le lancement d'un vrai plugin `exec` (que la médiane ne contient pas : le plugin du banc
est simulé) et l'image SwiftUI (≈ 16 ms à 60 Hz) ; la cible « sous 300 ms » se lit donc du changement au modèle pour un geste
isolé, et « une lecture immédiate puis une relecture finale » pour une rafale.

## Les thèmes (une donnée, jamais du code)

Un thème change les **couleurs** et les **deux familles de police** du mur, rien d'autre. C'est un fichier JSON, pas un
plugin : il n'a ni programme, ni réseau, ni approbation à demander, et le Dashboard ne le lit que pour en tirer douze
couleurs et deux noms de police. Il se pose dans ton propre dossier :

```
~/Library/Application Support/AtelierDashboard/themes/<nom>.theme.json
```

On le choisit dans **Réglages › Thèmes** (le bouton « Ouvrir le dossier des thèmes » crée le dossier et l'ouvre dans le
Finder ; « Relire le dossier » reprend les fichiers). Le choix est appliqué tout de suite, et « Atelier » (celui du
Dashboard, toujours là, même dossier vide) est à un toucher. Un aperçu du mur sur des données fictives, clair et
sombre, montre le thème avant de s'y fier.

Le format est du **DTCG restreint** (couleurs au format 2025.10 : `colorSpace` `srgb`, `components`, `alpha` en option,
`hex` en option mais cohérent avec les composantes). Un exemple complet : `plugin-sdk/exemples/themes/ardoise.theme.json`.

```json
{
  "$description": "Ardoise",
  "$extensions": { "fr.atelier-sam.dashboard": { "theme": 1 } },
  "clair":  { "fond": { "$type": "color", "$value": { "colorSpace": "srgb", "components": [0.93, 0.95, 0.96] } }, "…": "…" },
  "sombre": { "…": "…" },
  "typo": {
    "titres": { "$type": "fontFamily", "$value": "Playfair Display" },
    "corps":  { "$type": "fontFamily", "$value": "Poppins" }
  }
}
```

| Règle | Valeur |
|---|---|
| Les douze jetons, dans `clair` ET dans `sombre` | `fond`, `surface`, `surface-profonde`, `texte`, `texte-secondaire`, `texte-tertiaire`, `accent`, `succes`, `alerte`, `danger`, `trait`, `ombre` |
| Opacité | les dix premiers sont **opaques** ; `trait` et `ombre` peuvent être translucides (`alpha`) |
| Polices | `titres` et `corps`, **parmi les polices embarquées** : `Inter`, `Poppins`, `Playfair Display`. Un thème ne charge jamais une police : une police externe serait du code et du réseau |
| Nom | `$description`, 1 à 40 caractères, sans blanc au bord |
| Version | `$extensions["fr.atelier-sam.dashboard"].theme` = 1 ; un nombre plus grand est dit « plus récent que ce Dashboard » |
| Taille | 16 Ko au plus ; une clé inconnue, un doublon de clé, un jeton en trop sont refusés |
| Contrastes (WCAG 2) | `texte` sur `fond` ≥ 4,5:1 ; `texte` sur `surface` ≥ 4,5:1 ; `texte-secondaire` sur `surface` ≥ 4,5:1 ; `accent` sur `fond` ≥ 3:1, dans les deux modes |

Le rapport de contraste se dit **tronqué** au dixième, jamais arrondi : un thème à 4,478 est refusé en disant « 4,4:1 »
(et non « 4,5:1 », qui laisserait croire qu'il passe de justesse). Chaque refus est une phrase en français avec un code
stable : `json_illisible`, `taille_excessive`, `theme_invalide`, `theme_jeton_manquant`, `theme_couleur_invalide`,
`theme_police_refusee`, `theme_contraste_insuffisant`. L'ordre des vérifications est fixe (JSON, taille, structure, nom,
version, clair, sombre, typographie, polices, contrastes) : un fichier cassé dit sa PREMIÈRE faute.

**Le dossier.** Seuls les vrais fichiers `*.theme.json` du dossier sont lus (un lien est refusé avec sa phrase : il
pourrait désigner n'importe quoi sur le disque ; un fichier caché ou un sous-dossier est ignoré), 32 au plus (le pied de
la liste dit combien ne sont pas lus), triés par les octets UTF-8 du nom. La taille se juge sur les attributs du fichier :
un fichier de 16 Ko + 1 n'est jamais lu en entier. Un fichier refusé n'est pas caché : il apparaît dans la liste avec la
phrase de son refus en rouge, et ne se choisit pas.

**Quand le thème choisi ne peut plus servir** (fichier effacé, retouché en refus), le mur peint l'Atelier et Réglages le
dit en une phrase (« Le thème « x » ne peut pas servir : … L'Atelier est utilisé en attendant. »). Le choix n'est
**jamais effacé** : un fichier réparé reprend sa place au prochain « Relire le dossier ».

**Ce que le Dashboard n'en fait pas.** `trait`, `ombre` et `danger` sont lus mais peu d'écrans s'en servent encore (la
plupart des ombres restent un noir fixe) ; les écrans qui écrivent « Inter » en dur (raccourcis, paroles) ne suivent pas
encore les polices du thème. Ce sont des écarts connus, pas des promesses.

```sh
dashboard-plugin theme verifier ~/…/themes/ardoise.theme.json
# Thème « Ardoise »
#   clair : texte sur fond 13,8:1 (≥ 4,5) ; texte sur surface 15,6:1 (≥ 4,5) ; … ; accent sur fond 5,4:1 (≥ 3,0)
#   sombre : …
#   polices : titres Playfair Display, corps Poppins
# Thème valide.
```

`theme verifier` applique le contrat mot pour mot, avec les mêmes refus que l'application (sortie 0 : valide ; 1 : refusé,
avec sa phrase et son code ; 2 : fichier illisible). Les 68 cas de `vecteurs/themes.json` sont lus par `cargo test` ET par
`ThemeJetonsTests.swift` : si le Swift et le Rust ne disent pas la même chose d'un thème, l'un des deux tests rougit.

## La source de musique (ce qui n'est pas un plugin)

Le bloc musique du mur lit **une source**, choisie dans Réglages › Musique. Deux sont dans l'application (un plugin qui
remplit `musique.source@1` peut en être une autre, cf « Choisir un plugin comme source »).
Elles ne sont pas du code tiers que tu approuves ; on les décrit ici parce que la question
« d'où vient ce qui joue » est la même que celle d'un plugin, et que leur contrat est le même : une lecture, quatre gestes,
une santé.

| Source | Ce qu'elle lit | Ce qu'elle sait faire |
|---|---|---|
| Spotify | l'application Spotify du Mac, par `osascript` borné | lecture, pause, suivant, précédent, volume, position, aléatoire, répétition, paroles si tu les acceptes |
| ce qui joue sur le Mac | ce que macOS annonce (Apple Music, un navigateur, un lecteur de fichiers), par `mediaremote-adapter` 0.9.1 embarqué | titre, artiste, pochette, progression ; lecture, pause, suivant, précédent SI l'application les annonce (`supportedCommands`) ; ni volume, ni playlist, ni file d'attente, ni paroles |

**Le réglage (M3).** Par défaut **Automatique** : le mur montre ce qui joue (`ArbitreMusique`, pur et testé). Spotify qui
joue gagne ; le Mac qui annonce Spotify lui-même est montré par la source Spotify (sauf Spotify en panne : la lecture vue par
le Mac, « Spotify ne répond pas ») ; sinon ce qui joue sur le Mac ; rien ne joue = Spotify, sauf une lecture du Mac déjà à
l'écran et mise en pause, qui reste. « Spotify seulement » et « Le Mac seulement » forcent une source ; « Le Mac seulement »
n'est pas proposé quand l'adaptateur ne peut pas marcher. L'ancien choix exclusif migre : « spotify » devient Automatique,
« mac » et un plugin restent forcés (`ChoixSourceMusique.relire`).

Le mur ne dessine que ces gestes-là : sur la seconde source, ni curseur ni boutons de volume, ni aléatoire, ni répétition, et
la barre de progression ne se touche pas (une règle unique, `accepteTousLesGestes`, que lisent la commande et l'écran).

Le contrat Swift est `SourceMusique` (`lecture()`, `commander(_:)`, `sante()`, et `gestes()` / `nom()` qu'une source plugin
renseigne : les intégrées gardent les quatre gestes et pas de nom). Trois règles : une source ne lance jamais
une lecture d'elle-même (un geste de la personne seulement) ; une source qui ne répond pas **le dit** (« Source
indisponible » et la cause, sur le mur et dans Réglages, avec l'autre source proposée en un geste), jamais un bloc muet qui
ressemble à un silence ; l'id Spotify n'existe que pour Spotify (vide ailleurs), parce qu'il part dans une URL de paroles.

**Ce que fait l'adaptateur, et ce qui peut casser.** Depuis macOS 15.4, le cadre privé MediaRemote refuse de répondre aux
applications tierces. `mediaremote-adapter` (BSD-3, Jonas van den Berg et contributeurs) contourne ce refus : il fait lire
MediaRemote par `/usr/bin/perl`, un binaire d'Apple dont l'identifiant de paquet (`com.apple.perl`) y a droit, qui charge un
petit cadre tiers. Ce n'est pas une API publique ; **une mise à jour de macOS peut le fermer sans préavis**. Le Dashboard
le sonde (`test`) avant de l'écouter, puis toutes les 10 minutes TANT QUE rien n'y joue (une lecture montrée prouve déjà
qu'il marche, et la sonde peut faire apparaître un instant une entrée factice). Il l'écoute par UN processus (`stream`, pas
des `get` répétés : mesuré le 30/11, un `get` coûte ~60 ms de processeur, le flux 20 ms en 12 s démarrage compris), arrêté
quand le réglage ne lit plus le Mac et à la fermeture de l'app. Il ferme la source sur une sonde en échec, une ligne que le
décodeur strict ne reconnaît pas, ou trois morts du flux de suite, et le dit : « La source « ce qui joue sur le Mac » ne
répond plus sous macOS X. » (jamais « depuis » : on ne sait pas depuis quand).

**Livraison (M3).** L'adaptateur 0.9.1 est vendu dans `Vendor/mediaremote-adapter/` (tag `v0.9.1`, commit
`ca788dc4375c50433e64c7891a8002eda2018a3d`, archive SHA-256 `f8f5e10fe179740d33fe5f70742e8fd042a2879241877e750be6c74c13a0e385`,
licence BSD-3 livrée avec lui), chaque fichier sous empreinte (`EMPREINTES.sha256`). `Scripts/embarquer-mediaremote.sh` (appelé
par `dev-build.sh`) vérifie les empreintes, le construit avec CMake et le pose, signé avec l'identité de l'app, dans
`Resources/mediaremote-adapter/` (`mediaremote-adapter.pl`, `MediaRemoteAdapter.framework`, `MediaRemoteAdapterTestClient`) ;
`AdaptateurMediaRemote.chercher` n'en trouve aucun si UN des trois manque. La 0.9.1 plutôt que la 0.7.7 de la sonde du 28/11 :
elle rend `bundleIdentifier` pour Spotify (absent en 0.7.7) et `supportedCommands`.

### Les fournisseurs, présentés comme des plugins (V1.7)

Dans Réglages › Musique, Automatique (« Par défaut »), puis « Spotify seulement » et « Le Mac seulement » montrés comme des
**plugins intégrés** : la même carte (un nom, ce qu'ils savent faire, la mention « Plugin intégré »), un choix en un geste.
Techniquement rien ne change : ils restent dans l'application, sans approbation, et ne s'exécutent pas comme un plugin
`exec`. La présentation (`MusiquePlan.fournisseurs`) ne dit que ce que le plan sait (`accepteTousLesGestes`, la raison pour
laquelle le Mac ne peut pas marcher).

## Les points d'extension (`points`, schéma 2, V2 §2.4)

Un module du Dashboard peut **ouvrir un point** : un contrat nommé et versionné qu'un plugin remplit ou lit, sans toucher
au code du module. Le seul point de cette version est `musique.source@1`, le contrat de `SourceMusique` ci-dessus.

```json
"points": { "remplit": ["musique.source@1"] }
"points": { "lit": ["musique.source@1"], "commande": ["musique.source@1"] }
```

| Rôle | Ce que le plugin obtient |
|---|---|
| `remplit` | Il **est** une source de musique : sa réponse porte `musique` (ci-dessous), et ses gestes sont ses commandes déclarées nommées `lecture`, `pause`, `suivant`, `precedent`. |
| `lit` | Il reçoit la lecture **en cours**, quelle que soit la source choisie, pour dessiner son propre affichage. Il ne joint jamais le fournisseur et ne voit aucun jeton : c'est l'hôte qui lit. `exec` et `wasm` seulement (les deux seuls transports qui ont une entrée). |
| `commande` | Il peut **demander** un geste à la musique en cours (`{"type": "musique", "geste": "pause"}`), au toucher seulement. Ne porte qu'un point que le plugin lit. |

Règles, dans l'ordre où elles refusent : `points` est un objet ; chaque rôle, une liste de quatre noms au plus (comptés
avant les doublons, qui sont retirés) ; un nom mal écrit est `point_invalide`, un nom bien écrit que ce Dashboard
n'ouvre pas est `point_inconnu` (un plugin écrit pour un Dashboard plus récent le dit, au lieu d'avoir l'air cassé) ; les
rôles se lisent `remplit`, `lit`, `commande` ; `lit` sur `http` ou `file` est refusé ; `commande` sans le `lit` du même
point est refusé ; un plugin ne remplit pas un point qu'il lit (il lirait sa propre lecture). Un nom s'écrit
`domaine.nom@version` : au moins deux segments de minuscules et de chiffres commençant par une lettre, séparés par des
points, puis `@` et une version majeure de 1 à 9999 sans zéro en tête, 64 caractères en tout. Un rôle vide ne s'écrit pas
dans l'arbre normalisé, ni `points` s'il n'en reste aucun. Dans un manifeste de schéma 1, `points` est un champ inconnu.

**Lire et commander sont deux capacités.** Un afficheur de paroles qui lit n'obtient pas la pause : le filtre d'actions
n'accorde un geste de musique qu'au manifeste qui **commande** `musique.source@1` (sinon `action_non_declaree`, même s'il
déclare des adresses ou des commandes, même s'il est la source). Une commande du manifeste nommée `pause` reste une
commande du manifeste (une requête), jamais un geste à la musique des autres.

**Ce qu'une source rend.** La réponse d'un plugin qui remplit le point porte, en plus de ses `donnees` (sa carte de repli) :

```json
"musique": {
  "lecture": {
    "titre": "Nocturne", "artiste": "Quatuor", "album": "Nuits",
    "en_lecture": true, "position_s": 74.5, "duree_s": 312,
    "pochette": "https://images.exemple.fr/nuits.jpg", "cle": "piste-8812"
  }
}
```

`"lecture": null` dit que rien ne joue. Règles (`musique_invalide` sinon, la réponse ENTIÈRE est refusée : une source
qui se trompe ne doit pas passer pour un silence) : `musique` est un objet et `null` est refusé ; `lecture` est présente ;
`titre` est un texte non vide une fois assaini, 200 caractères au plus ; `artiste` et `album` sont des textes ou absents
(`null` vaut absent) ; `en_lecture` est un booléen ; `position_s` et `duree_s` sont des nombres finis de 0 à 10⁹, absents
ou `null` valant 0 (une durée 0 est un flux). Écartés seuls, sans refuser la réponse : une `pochette` qui n'est pas une
adresse `https` lue par l'analyseur strict (l'hôte vérifie EN PLUS son site contre ceux du plugin avant de la charger), une
`cle` vide une fois assainie. Une réponse de schéma 1 qui écrit `musique` le voit ignoré.

**Le geste demandé.** `{"type": "musique", "geste": "<geste>"}` dans `actions`, avec `lecture`, `pause`, `suivant` ou
`precedent` ; un autre geste écarte cette action seule. Le bouton porte le nom du geste écrit par le Dashboard (« Pause »),
jamais un texte que la réponse choisirait.

### Choisir un plugin comme source (V2 §2.4d)

Un exemplaire qui **remplit** `musique.source@1` apparaît dans Réglages › Musique sous les deux plugins intégrés, avec la
mention « Plugin » et ce qu'il sait faire, dit d'après les commandes que son manifeste approuvé déclare (« Lecture, pause et
morceau suivant, par ce plugin. »). Il n'y est que s'il est approuvé, allumé, réglé et que son manifeste approuvé remplit le
point : un manifeste modifié depuis l'approbation le retire de la liste. Le choix s'enregistre sous `plugin:<plugin>#<exemplaire>`
(clé d'exemplaire relue strictement : ASCII imprimable, un seul `#`, 200 octets au plus ; une valeur abîmée se relit comme
Spotify, le comportement d'avant).

- **Le mur le lit à la cadence du plugin, pas plus.** Le bloc musique relit la source toutes les 3 s, mais la source ne lance
  rien : elle relève la dernière réponse **fraîche** que le modèle des plugins a lue (même filtre, même fraîcheur qu'une
  carte). La position avance entre deux réponses depuis l'heure qu'elle porte (`generated_at_epoch`), bornée à la durée ;
  une heure dans le futur n'ajoute rien. Une réponse périmée ne dit plus ce qui joue : jamais un morceau d'il y a dix minutes
  affiché comme en cours.
- **Les gestes sont ses commandes, et seulement celles-là.** Ses commandes nommées `lecture`, `pause`, `suivant`,
  `precedent` partent par le chemin d'un bouton de carte : filtre refait au toucher, une requête, relecture. Le mur ne
  **dessine** que les boutons déclarés (une radio sans « suivant » n'a pas de bouton « suivant ») ; pas de volume, de
  position, d'aléatoire ni de répétition. Tant que la première lecture n'a rien dit, aucun bouton.
- **La pochette ne s'affiche que d'un site que l'exemplaire a le droit de joindre.** Sinon une image servirait de canal vers
  un site que personne n'a approuvé (un plugin `wasm` sortirait de sa boîte par elle). Conséquence : un plugin `exec` ou
  `file`, qui n'a pas de sites, n'a pas de pochette, sauf d'un site que tu as choisi dans ses réglages.
- **Un plugin qui n'est plus une source le dit.** Retiré, suspendu, à régler ou modifié depuis son approbation : « Le plugin
  « Radio · Salon » n'est plus une source de musique : … Choisis « Spotify » dans Réglages › Plugins › Musique. », sur le mur
  et dans Réglages, avec le bouton pour passer sur Spotify. Le mur ne retombe **jamais** en silence sur une autre source.
  Sa ligne reste dans la liste (« Plugin « radio » », le nom de son dossier quand son manifeste n'est plus lisible). Une
  réponse fraîche sans partie `musique` se dit « ne dit plus ce qui joue », une réponse périmée « ne répond plus ».

### Lire ce que joue le mur, demander un geste (V2 §2.4e)

Un plugin qui **lit** `musique.source@1` reçoit, sur son entrée, ce que joue le mur à cet instant, quelle que soit la source
choisie (Spotify, « ce qui joue sur le Mac », un plugin source). La clé `musique` est **toujours** là pour lui, et pour lui
seul : un plugin qui ne lit pas le point ne la reçoit jamais, même s'il remplit le point.

```json
{"exemplaire":"principal","musique":{"lecture":{"album":"Nuits","artiste":"Quatuor","duree_s":312,"en_lecture":true,"position_s":84.5,"titre":"Nocturne"}},"reglages":{},"schema":2}
```

- **Six champs, jamais la pochette ni la clé du morceau.** La pochette est une adresse que le plugin pourrait joindre sans
  approbation ; la clé est un identifiant de service (Spotify) qu'il glisserait dans une URL. Les textes sont assainis et
  bornés comme ceux d'une source (200 caractères). `"lecture": null` : rien ne joue, la source se tait ou ne répond pas.
- **La position est celle du lancement.** L'hôte la fait avancer depuis son relevé tant que ça joue, bornée à la durée
  (sans borne pour un flux, durée 0), au dixième de seconde.
- **Relu au changement de morceau, pas à chaque relevé.** Le mur relève la musique toutes les 3 s ; le plugin n'est relu
  que quand le morceau change ou passe de lecture à pause (une rafale de « suivant » fait une relecture, du dernier
  morceau, une seconde après). Entre deux, il est lu à sa cadence (`relecture_s`), avec la position du moment. Un plugin
  déjà en cours de lecture est relu dès qu'il rend la main, jamais deux fois à la fois.
- **Une place réservée.** La musique prend au plus 2 600 octets de l'entrée (trois textes de 200 caractères de 4 octets) :
  une configuration qui ne laisse pas cette place est trop longue, **quel que soit** le morceau, plutôt qu'un plugin qui ne
  se lancerait plus le jour d'un titre long. Dans les 8 Ko : la configuration, puis la musique, puis l'évènement d'un
  abonnement (lâché d'abord, ce n'est qu'un raccourci).
- **`wasm`** : la même chaîne, sans fin de ligne ni évènement, est la configuration que `rendre` reçoit. Dans le SDK Rust,
  `Entree::musique()` la rend lue par les règles de la musique d'une source (`None` : rien ne joue) ; l'outil
  `dashboard-plugin` passe `"musique":{"lecture":null}` à un plugin qui lit le point, comme le Dashboard quand rien ne joue.

Un plugin qui **commande** le point (et le lit) peut mettre un bouton de geste dans ses `actions`. Au toucher, le filtre est
refait (le manifeste approuvé commande-t-il le point ?), puis le geste passe par **la garde des boutons du mur** : ce que
l'écran ne dessine pas pour la source choisie ne part pas non plus d'une carte (« suivant » vers une radio qui n'a pas de
« suivant » : « « Suivant » : la source de musique choisie ne prend pas ce geste. »). Tant que la première lecture de la
source n'a rien dit, aucun geste ne part.

## Les gabarits de musique (une donnée, jamais du dessin)

Un **gabarit** dispose les blocs que le Dashboard sait déjà dessiner (pochette, titre, artiste, paroles, onde, contrôles,
progression, néon) sur deux surfaces : la **tuile** musique du tableau de bord et l'**ambient** (la page plein cadre). Il
dit où chaque bloc se pose, la place qu'il prend, et quelques réglages d'une liste fermée. Il ne dessine jamais : un
fichier ne peut ni peindre, ni charger une image ou une police, ni appeler quoi que ce soit. Comme un thème, c'est un fichier
JSON de ton dossier, sans approbation :

```
~/Library/Application Support/AtelierDashboard/gabarits-musique/<nom>.gabarit.json
```

On le choisit dans **Réglages › Musique** (« Ouvrir le dossier » crée le dossier et l'ouvre dans le Finder ; « Relire le
dossier » reprend les fichiers). « Gabarit du Dashboard » est toujours là, même dossier vide. Un exemple complet :
`plugin-sdk/exemples/gabarits-musique/affiche.gabarit.json`.

```json
{ "schema": 1, "nom": "Affiche",
  "tuile":   [ { "bloc": "pochette", "place": [0, 0, 5, 6], "rayon": 18 },
               { "bloc": "titre",    "place": [5, 0, 7, 2], "lignes": 2, "taille": "grand" }, "…" ],
  "ambient": [ { "bloc": "neon",     "place": [0, 0, 12, 6], "intensite": "doux" }, "…" ] }
```

| Règle | Valeur |
|---|---|
| Grille | 12 colonnes × 6 lignes qui couvrent la surface ; `place` = `[colonne, ligne, colonnes, lignes]`, quatre entiers, le bloc ne sort pas de la grille |
| Ordre | celui du tableau (lecture et peinture) |
| Blocs | `pochette`, `titre`, `artiste`, `paroles`, `onde`, `controles`, `progression`, `neon` ; **chacun une fois** par surface |
| Superposition | aucun bloc sur un autre ; le `neon` (fond de lumière) est la seule exception |
| Titre | **obligatoire** sur chaque surface décrite (une surface qui ne dit pas ce qui joue n'est pas une surface de musique) |
| Onde | `ambient` seulement : elle anime sans cesse, et la tuile du Dashboard n'a aucune animation perpétuelle (règle CPU de la musique) |
| Réglages (liste fermée) | `pochette` : `rayon` 0 à 32 ; `titre` : `lignes` 1 à 3, `taille` petit / moyen / grand ; `artiste` : `taille` ; `controles` : `volume` vrai/faux ; `progression` : `temps` vrai/faux ; `neon` : `intensite` doux / normal / fort. Une clé d'un autre bloc, ou inconnue, est refusée |
| Alignement du texte | le `titre` s'aligne sur le **bas** de son cadre, l'`artiste` sur le **haut** du sien : posés l'un sous l'autre, ils forment une paire serrée que le titre tienne sur une ligne ou deux. Le `neon` s'éteint exactement au bord de son cadre (jamais un rectangle à bord net) |
| Une surface non décrite | garde le dessin du Dashboard, sans reproche |
| Taille, nom, version | 16 Ko au plus ; nom 1 à 40 caractères ; `schema` 1 (un nombre plus grand est dit « plus récent que ce Dashboard ») |

Chaque refus est une phrase en français avec un code stable : `json_illisible`, `taille_excessive`, `gabarit_invalide`,
`gabarit_schema_trop_recent`, `gabarit_bloc_inconnu`, `gabarit_bloc_interdit`, `gabarit_bloc_en_double`,
`gabarit_place_invalide`, `gabarit_parametre_invalide`, `gabarit_superposition`, `gabarit_titre_manquant`. L'ordre des
vérifications est fixe (taille, JSON, racine, clés de la racine, schéma, nom, puis la tuile et l'ambient, chacune bloc par
bloc : objet, nom, clés, permis sur la surface, doublon, place, réglages ; puis les superpositions ; puis le titre) : un
fichier cassé dit sa PREMIÈRE faute.

**Le dossier** suit les règles des thèmes (vrais fichiers seulement, un lien refusé avec sa phrase, 32 au plus, triés par les
octets UTF-8 du nom, la taille jugée sur les attributs). Un fichier refusé est listé dans Réglages avec sa phrase.

**Quand le gabarit choisi ne peut pas servir**, le Dashboard garde le sien sur la surface concernée et **le dit** en une
phrase, jamais un bloc vide ni un gabarit rogné : fichier disparu (« Le gabarit « x » n'est plus dans le dossier des gabarits
de musique. Le Dashboard utilise le sien. »), fichier illisible (la phrase de son refus), ou qui **ne tient pas** sur l'écran
(un bloc plus petit que son minimum lisible : « Le gabarit « x » ne tient pas. Sur la tuile, … : le Dashboard garde le
sien. »). Le choix n'est jamais effacé : un fichier réparé reprend sa place au prochain « Relire le dossier ».

**Le passage de la tuile à l'ambient.** Avec le gabarit du Dashboard, c'est le glissement de page que le mur fait déjà.
Avec un gabarit de plugin, les blocs de MÊME identité (la pochette, le titre, l'artiste) glissent d'un cadre à l'autre en
position et en taille, sans jamais se fondre ; ceux qui n'existent que d'un côté se fondent sur place, sans jamais se
superposer : ce qui part s'efface sur la première moitié du trajet, ce qui arrive remonte et apparaît sur la seconde. Le plan
est pur et testé (`PlanGlissementMusique`, `PlanVolMusique`).

**Le film dans le défilement de pages.** Les blocs partagés ne voyagent pas avec la bande du carrousel : une couche posée
AU-DESSUS de la bande (`VolMusiqueCouche`) les peint à leur place du moment, dans la même transaction que la bande (une seule
spring, celle du jeton `page`). Les deux surfaces mesurent leur cadre dans le repère de leur page, les copies de la tuile et
de l'Ambient se taisent pendant le film et reprennent leur place à l'arrivée (au pixel : mêmes cadres, même plan). Le film ne
se joue que pour un passage DIRECT entre la page de la tuile et l'Ambient, quand les deux surfaces ont un gabarit de plugin ;
tout autre passage (Agents, Serveur, une tuile sur la page 2 depuis le Dashboard) glisse comme sans gabarit. Sous « Réduire les
animations », la bande ne bouge pas, les pages se fondent l'une dans l'autre et le film n'est pas joué. Il se prouve par des
captures du VRAI carrousel figé à un instant de la courbe (`PlanVolMusique.Fige`, `\.volMusiqueFige`), pas par une vue dédiée.

```sh
dashboard-plugin gabarit verifier ~/…/gabarits-musique/affiche.gabarit.json
# Gabarit « Affiche »
#   tuile : pochette [0, 0, 5, 6] ; titre [5, 0, 7, 2] ; artiste [5, 2, 7, 1] ; progression [5, 3, 7, 1] ; controles [5, 4, 7, 2]
#   ambient : neon [0, 0, 12, 6] ; pochette [0, 0, 4, 5] ; titre [4, 0, 8, 2] ; … ; onde [0, 5, 12, 1]
# Gabarit valide.
```

`gabarit verifier` applique le contrat mot pour mot (sortie 0 : valide ; 1 : refusé, avec sa phrase et son code ; 2 : fichier
illisible). Les cas de `vecteurs/gabarits-musique.json` sont lus par `cargo test` ET par `GabaritMusiqueTests.swift`.

## La réponse

```json
{
  "schema": 1,
  "generated_at_epoch": 1788960000,
  "status": "ok",
  "donnees": { "valeur": "42", "unite": "%", "libelle": "Processeur", "tendance": "hausse" },
  "actions": []
}
```

- `status` (`ok`, `warn`, `fail`, `unknown`) est obligatoire : sans lui la réponse entière est refusée.
- `generated_at_epoch` (secondes depuis 1970) est l'heure de la mesure. Un `exec` peut l'omettre : son programme vient d'être
  lancé, l'absence vaut « maintenant ». Pour `file`, `http` et `wasm` il est obligatoire : un fichier ou une adresse peut servir
  une vieille réponse, qui passerait pour neuve.
- `donnees` suit le composant déclaré dans le manifeste (tableau suivant).
- `actions` : cinq au plus. Une action mal écrite est **écartée seule**, comme une ligne mal écrite d'une liste : le
  plugin ne perd pas le reste pour une erreur.
- Un champ inconnu est ignoré. Une réponse de plus de **256 Ko** est refusée.

| Composant | Champs de `donnees` (bornes en caractères) |
|---|---|
| `stat` | `valeur` (12, obligatoire), `unite` (8), `libelle` (32), `detail` (64), `tendance` (`hausse`, `baisse`, `stable`) |
| `gauge` | `valeur` (nombre), `min` (0), `max` (100, strictement supérieur à `min`), `libelle` (32), `unite` (8), `texte` (16) |
| `status` | `titre` (40, obligatoire), `message` (80) |
| `list` | `titre` (40), `lignes` (12 au plus) : `texte` (48), `valeur` (16), `statut`, `places` (schéma 2, 8 au plus : `{etat, courte?}`, dessinées en ronds) |
| `text` | `titre` (40), `texte` (280, sauts de ligne gardés) |

Un texte trop long est **coupé**, pas refusé. Tout texte du plugin est une **donnée** : il est assaini (contrôles,
retours à la ligne, caractères d'inversion de sens) et posé en `Text(verbatim:)`, donc jamais lu comme du Markdown, un
lien ou un format. Un plugin ne peut pas faire lire autre chose que ce qu'il a écrit.

## Les composants dans leurs formes

Le mur est une grille de 5 colonnes × 2 lignes. Un plugin déclare les formes qu'il remplit ; la personne choisit celle
qu'elle lui donne parmi elles.

| Forme | Cases | Taille (pt) | `stat` | `gauge` | `status` | `list` | `text` |
|---|---|---|---|---|---|---|---|
| `small` | 1 × 1 | 169,6 × 174 | chiffre 46, empilé | anneau 84 | pictogramme + titre | – | – |
| `medium` | 2 × 1 | 355,2 × 174 | chiffre 60 à gauche, texte à droite | barre | pictogramme, titre, message | 1 colonne | 15 pt |
| `wide` | 3 × 1 | 540,8 × 174 | chiffre 72, tendance en mots | barre | idem, plus grand | 2 colonnes | 16 pt |
| `tall` | 2 × 2 | 355,2 × 364 | chiffre 84, empilé, actions | anneau 190 | empilé, 6 lignes de message | 1 colonne | 18 pt |
| `large` | 3 × 2 | 540,8 × 364 | chiffre 110, actions | anneau 210 + texte | horizontal | 1 colonne | 19 pt |
| `full` | 5 × 2 | 912 × 364 | chiffre 130 à gauche | anneau 210 + texte | horizontal | 2 colonnes | 22 pt |

`list` et `text` n'ont pas de rendu dans une seule case (une ligne n'y tient pas) : un manifeste qui les déclare en
`small` est refusé (`forme_hors_composant`). Une liste qui ne tient pas dit « et N autres » plutôt que de couper une
ligne. Les **boutons d'action** (trois au plus) n'existent que dans `tall`, `large` et `full` ; dans les autres formes,
la fenêtre des Réglages liste les actions.

Un statut n'est jamais dit par la couleur seule : chaque statut a son pictogramme et son mot (« En ordre », « À
surveiller », « En panne », « Inconnu »). Le plugin muet est traité plus bas.

## La carte détaillée (`carte`, schéma 2, 15/12)

Une tuile dit l'essentiel ; la **carte** est ce que le Dashboard ouvre en plein écran quand la personne la touche. Le
plugin ne la dessine pas : il la **décrit** par des pièces fermées, que le Dashboard dessine dans la charte du mur
(polices, couleurs, clair et sombre, jamais de défilement). Pas de HTML, de Markdown ni de SVG envoyés par le plugin :
une page libre serait une surface d'attaque (liens, images distantes, texte qui imite l'interface) et sortirait de la
charte. Jumeaux : `carte.rs` (SDK) et `CartePlugin.swift` (hôte), mêmes vecteurs d'or (`plugin-sdk/vecteurs/cartes.json`).

```json
"carte": {
  "phrase":   {"texte": "Tout attend la sauvegarde : reprise à", "accent": "04:41"},
  "frise":    {"debut": 1797289200, "fin": 1797332400, "maintenant": 1797296700,
               "rails": [{"plages": [{"debut": 1797294600, "fin": 1797303660, "nature": "pause"}]}]},
  "colonnes": [{"titre": "Mac", "sous_titre": "libre", "icone": "desktopcomputer",
                "pieces": [{"type": "places", "places": [{"etat": "libre", "titre": "place 1"}]},
                           {"type": "phrase", "texte": "Personne n'attend."}]}],
  "pied":     [{"type": "barres", "valeurs": [12, 40, null], "libelles": ["lun", "mar", "auj"], "surlignee": 2}]
}
```

| Zone | Contenu (bornes en caractères) |
|---|---|
| `phrase` | en-tête : `texte` (120, obligatoire), `accent` (24, en terracotta), `suite` (60) ; joints par une espace |
| `frise` | `debut`, `fin` (48 h au plus après `debut`), `maintenant` ; `rails` (1 ou 2) : `libelle` (16), `plages` (6 au plus) : `debut`, `fin`, `nature` (`pause`, `incertaine` = peut-être prolongée, plus pâle), `libelle` (24). Instants en secondes depuis 1970, heures écrites par le Dashboard |
| `colonnes` | 3 au plus : `titre` (24, obligatoire), `sous_titre` (48), `icone`, `pieces` (6 au plus : `places`, `liste`, `phrase`) |
| `pied` | 3 pièces au plus : `barres`, `chiffres`, `phrase` |

| Pièce | Champs |
|---|---|
| `places` | `titre` (24), `places` (1 à 8) : `cle` (64, facultative), `etat` (`libre`, `prise`, `surveiller`, `panne`, `suspendue`, `inconnue`), `titre` (24), `precision` (24), `duree` (12), `icone`, `courte` (booléen, place plus étroite), `details` (facultatif, voir plus bas) |
| `liste` | `titre` (24), `lignes` (50 lues) : `cle` (64, facultative), `rang` (1 à 9 999), `icone`, `titre` (40, obligatoire), `precision` (40), `etiquettes` (3 au plus parmi `priorite`, `court`, `suspendu`, `longue`, `a_vide`, `pret`, `equite`), `duree` (12), `statut`, `details` (facultatif) ; `autres` (combien la réponse n'écrit pas), `pied` (60) |
| `phrase` | `texte` (120), `accent` (24), `suite` (60), `statut` |
| `barres` | `valeurs` (1 à 24, nombres ≥ 0 ou `null` = non mesuré, jamais dessiné comme zéro), `libelles` (autant que de valeurs, 6), `surlignee` (indice), `legende` (60), `details` (facultatif : une entrée `[paires] \| null` par barre, voir plus bas) |
| `chiffres` | `chiffres` (1 à 4) : `valeur` (12), `libelle` (32) |

`icone` est une liste **fermée** de SF Symbols (`carte::ICONES`, la même des deux côtés) ; un autre nom fait dessiner
l'élément sans icône. Les étiquettes sont écrites par le Dashboard (mot et symbole), jamais par le plugin.

**Tolérance.** La carte ne fait jamais refuser la réponse : absente, `null`, d'un autre type ou vide, il n'y a pas de
carte et la tuile ne s'ouvre pas. Une pièce **mal écrite** (champ obligatoire absent, champ mal typé, valeur hors de sa
liste, pièce hors de sa zone) est écartée **seule**, et la carte le dit en phrase (« Une pièce « places » est mal écrite
par le plugin : elle est écartée. ») ; un élément mal écrit écarte toute sa pièce (une rangée qui perdrait une place
dirait un faux nombre de places). Un `type` inconnu est dit de même (« … inconnue de ce Dashboard »). Un champ inconnu est
ignoré, un texte trop long coupé, le surplus au-delà des plafonds ignoré ; les lignes d'une liste au-delà de cinquante
s'ajoutent à `autres`. Le Dashboard montre les lignes qui tiennent, puis « + N autres ».

En Rust : `Reponse::nouvelle(…).avec_carte(Carte { … })` (la réponse passe en schéma 2).

**Le détail d'une place ou d'une ligne (`details`, 17/12).** Une place ou une ligne peut porter `details` : 1 à 6 paires
`{"libelle": "mémoire", "valeur": "pic 3,1 Go (mesuré)"}` (libellé 16, valeur 40 caractères). Le Dashboard rend alors
l'élément **touchable** et, au toucher, ouvre un petit panneau ancré à lui : son titre, son état (mot et symbole), puis les
paires en deux colonnes. Le plugin n'écrit que les paires ; le panneau, sa place, son mouvement et sa fermeture sont ceux de
l'hôte. Même tolérance que `cle` : `details` d'un autre type, vide ou `null` = aucun détail (l'élément ne se touche pas) ; une
paire mal écrite (pas un objet, libellé ou valeur absent, mal typé ou vide) tombe **seule** ; au-delà de six, les suivantes
sont ignorées ; jamais la pièce écartée. Écris ce que la case ne peut pas dire (le projet entier, la machine, la mémoire et
sa source, le pid), jamais ce qu'elle dit déjà, et « non mesuré » plutôt qu'un zéro. En Rust : `carte::Detail::nouveau(libellé,
valeur)` dans `Place::details` ou `Ligne::details`.

Côté hôte (`Model/Plugins/PanneauDetailPlugin.swift`, pur et testé ; `UI/Plugins/PanneauDetailPluginVue.swift`) : la cible
fait au moins 44 pt de haut (une ligne de 27 pt déborde sans rien déplacer), l'état pressé est discret ; un seul panneau à la
fois, posé sous l'élément et retourné au-dessus ou vers la gauche s'il sortait de la carte ; il grandit depuis l'élément
(`Mouvement.changer(.petit)`, surface `pluginDetailPanneau`, V1e). Ouvert, TOUT geste le ferme d'abord et ne va pas plus
loin (clic ailleurs, sur lui ou sur l'élément, Échap, ⌘←, bouton « précédent ») : un retour remonte d'un niveau, la carte
n'est jamais photographiée pour sa fermeture avec un panneau ouvert ; un glissé horizontal le retire sec. Il suit son élément
par son chemin d'identité (colonne, pièce, `cle`) : ses valeurs neuves s'y lisent ; l'élément parti de la réponse, ou sans
détail, ou la réponse périmée, le ferment.

**Le détail d'une barre (`barres.details`, 17/12).** Des barres peuvent porter `details` : une entrée par valeur, chacune
une liste de paires (comme une place) ou `null` (barre sans détail). Même tolérance : entrées en trop ignorées, entrées
manquantes ou mal écrites = barres sans détail, aucune paire lue nulle part = pas de `details` (la pièce n'est jamais
écartée). Une barre qui a un détail s'éclaire un peu et ouvre le même panneau **au survol** de la souris (après ~150 ms ;
d'une barre à sa voisine, le panneau glisse sans se fermer ; il se ferme à la sortie) et au toucher. Un panneau ouvert au
toucher n'est jamais pris par un survol. Barres sans détail : rien ne change. Le plafond passe de 14 à 24 valeurs (une
rangée des vingt-quatre heures) : au-delà de 14, l'hôte dessine des barres étroites et un libellé sur quatre, comptés depuis
la dernière. En Rust : `Piece::Barres { details: vec![…], … }` (vide = aucun détail). Un plugin qui écrit 24 barres pour un
Dashboard plus ancien (plafond 14) voit cette pièce écartée, dite en phrase : le reste de la carte se dessine.

**Ce qui ne tient pas se touche (17/12).** Dans une colonne, l'ordre de priorité est : les places, puis chaque liste à
`min(n, 3)` lignes, puis les phrases sur UNE ligne chacune (coupées au mot avec « … » ; coupées, elles se touchent et le
panneau dit le texte entier), puis le reste agrandit les listes. La longueur d'une phrase ne change donc jamais le nombre de
lignes d'une file. Quand une colonne manque de hauteur, des rangées de places consécutives (les places et la voie longue)
passent côte à côte. « + N autres » se touche : le panneau liste les lignes cachées (il défile au-delà de 320 pt). Une pièce
qui ne tient pas du tout n'est jamais perdue en silence : une ligne la nomme (« + 2 : file de la voie longue, La file
garde… ») et, touchée, le panneau la montre. Le pied se dessine sur une rangée (les légendes tombent avant qu'une seconde
rangée ne vienne : le survol d'une barre dit ce qu'elle mesure).

**Une place courte garde douze caractères (17/12).** Une place `courte` fait les deux tiers d'une lourde quand la colonne a la
place, jamais moins que de quoi écrire douze caractères (`largeurCourteMin`, mesurée en Inter), jamais plus qu'une lourde ;
son éclair est au pied de la case, pas devant le titre. Un titre plus long se replie aux mots, jamais au milieu d'un mot.

**Au toucher.** Le fond de la tuile ouvre la carte, en plein écran, seulement si la dernière réponse **fraîche** en
décrit une ; sinon il ne fait rien, comme avant. Les boutons d'action passent avant le fond. Mêmes retours que les
cartes natives (Échap, ⌘←, bouton « Retour », glissé). Ouverte, la carte est relue toutes les 10 s contre la fraîcheur :
une réponse devenue périmée ne montre plus ses données, la carte dit depuis quand elle ne sait plus. Mise en page :
`PlanCarteDetailPlugin` (pur, testé), dessin : `CarteDetailPluginVue` ; trois colonnes au plus, places en cases
(pointillé = libre, gris = je ne sais pas, terracotta = à surveiller), liste bornée par « + N autres », barres dont le
non mesuré est un contour pointillé, jamais une barre à zéro. Rien sous 14 pt.

**Les places d'une ligne de liste.** En schéma 2, une ligne du composant `list` peut porter `places` : huit au plus,
`{"etat": "prise", "courte": true}` (même vocabulaire que la pièce `places`). La tuile les dessine en ronds entre le
texte et la valeur (« Mac ●○■ libre ») : plein = prise, terracotta = à surveiller, carré = place courte. Mal écrites,
elles sont absentes et la ligne reste (comme une valeur mal typée).

**Le mouvement des cartes : c'est l'hôte qui l'anime, jamais le plugin.** Un plugin n'écrit aucune animation : il envoie
des données, le Dashboard fait arriver, partir, glisser et changer d'état (`docs/regles/animations.md`). Une place qui se
libère change de fond et de contour sans sauter, une place ou une ligne qui s'ajoute monte, une qui part redescend, le
chiffre d'une durée ou d'un compte défile, la barre d'une jauge et l'arc d'un anneau glissent vers leur nouvelle valeur.
Sous « Réduire les animations », tout devient un fondu court. Rien ne tourne en boucle : le signe de vie d'une place est
sa durée qui avance.

Pour reconnaître UNE place ou UNE ligne d'une réponse à l'autre, l'hôte lit, dans l'ordre :
1. **`cle`** (facultative, sur une place ou une ligne de `carte`) : une chaîne de 64 caractères au plus, stable d'une réponse
   à l'autre (l'identifiant de la tâche pour une place tenue, « place-mac-2 » pour une place vide, la même clé qu'elle soit
   libre ou fermée : une clé qui change d'un état à l'autre fait partir une place et en arriver une autre au même endroit,
   au lieu d'un changement d'état sur place). Trop longue, vide ou
   d'un autre type, elle est **ignorée seule** (jamais tronquée, jamais un refus de la pièce). Deux éléments d'une même
   pièce qui portent la même clé : le premier la garde, les suivants la perdent ;
2. sinon le **titre** et le rang d'occurrence de ce titre (« Karn » deux fois : le premier puis le second) ;
3. sinon la **position**.
Sans `cle`, une place qui se libère en tête fait donc glisser les suivantes depuis leur titre ; avec `cle`, c'est bien CETTE
place qui change. À écrire dès que deux éléments peuvent porter le même titre ou changer de titre en gardant leur identité.
Les lignes d'une tuile (`list`) et ses ronds de places n'ont pas de `cle` (le contrat de la tuile ne change pas) : le texte
et son rang d'occurrence suffisent. Côté code, la garde `SurfacesPlugin` associe chaque type de donnée à la surface du
registre qui l'anime : un composant ou une pièce neufs ne compilent pas sans elle.

## Quand le plugin se tait : la fraîcheur

Un fichier statique ne peut pas signaler sa propre mort : le programme qui l'écrit tombe, le fichier reste, et
montrerait « tout va bien » indéfiniment. La fraîcheur se mesure donc sur `generated_at_epoch`, contre l'heure de ce
Mac :

| État | Condition | Affiché |
|---|---|---|
| frais | réponse de 3 × `relecture_s` au plus (deux lectures ratées sont tolérées) | le statut du plugin |
| périmé | plus vieille | « muet depuis X », statut inconnu |
| horloge en avance | date dans le futur de plus de 120 s | statut inconnu, jamais frais |
| jamais répondu | aucune réponse valable | statut inconnu |

Le statut affiché d'un plugin qui n'est pas frais est toujours `unknown` : jamais `ok`, jamais un `warn` hérité d'hier.

## L'approbation

Un plugin jamais approuvé n'est **jamais** lancé ni lu, pas même pour un essai. À sa découverte, il apparaît dans
Réglages > Plugins avec un écran qui dit, en phrases :

- ce qui sera lancé ou lu, avec ses arguments (la commande complète pour un `exec`) ;
- les fichiers **empreints** (nom, chemin, douze premiers caractères du sha256) ;
- ce que le plugin pourra demander d'ouvrir, et rien d'autre ;
- les jetons qu'il utilisera (schéma 2) : leur libellé, leur nom, les sites où ils partent, les en-têtes qui les
  portent ;
- les lectures déclarées : leur site, leur méthode, leur contenu fixe, et les familles d'appareils qu'une commande peut piloter ;
- qu'il ne choisit ni sa place ni son importance ;
- UNE question, éteinte par défaut : « peut-il passer devant le reste du mur quand il répond en panne ? ».

**L'empreinte.** À l'approbation, le Dashboard enregistre le sha256 du manifeste et, pour un `exec`, celui des
fichiers que la grammaire ci-dessous **désigne** : le programme (`argv[0]`), le script d'un interpréteur (sans cela,
`/usr/bin/python3 script.py` ferait approuver Python et laisserait le script, le vrai code, changer sans que personne
le voie), et l'interpréteur d'un shebang (`#!/bin/sh` : le shell qui lira le script est empreint avec lui).
`script.py`, `./script.py` et `{dossier}/script.py` sont une seule empreinte. Les **arguments libres** qui suivent ne sont
ni empreints, ni copiés, ni réécrits : un mot qui est aussi le nom d'un fichier (`check.sh disk`, avec un fichier
`disk` dans le dossier) reste un mot. Pour `http` et `file`, le manifeste seul. Les empreintes sont recalculées avant
chaque lancement ; **la moindre différence suspend le plugin** et l'écran revient avec la liste de ce qui a changé.
Aucune approbation n'est mise à jour en silence. Un registre illisible ne vaut jamais approbation.

**La version dans l'approbation (V1.9) : l'approbation lie (id, version, SHA-256).** Le registre note, à côté de l'empreinte,
la `version` du manifeste approuvé et la liste de ses **capacités** (ce que le plugin peut faire : le programme lancé, l'adresse
ou le fichier lu, chaque adresse ou application qu'il peut demander d'ouvrir, chaque jeton avec chacun de ses sites, chaque
commande avec ses familles, chaque lecture déclarée avec l'empreinte de son corps, l'écoute d'un serveur). Un accord donné par une
version de Muro qui ne savait pas montrer les lectures déclarées est suspendu si le manifeste en porte. Trois règles :

- **La version n'autorise jamais, l'empreinte décide.** Une version qui change change le manifeste, donc son empreinte, donc
  l'écran revient : à capacités égales aussi (aucun numéro ne passe en silence). La version dit CE qui a changé : la première
  phrase de l'écran est « La version est passée de 1.0.0 à 1.1.0. », avant le détail. Une approbation d'avant la V1.9 ne
  note pas de version : elle n'est ni devinée ni complétée, la phrase se contente de « le manifeste a changé ».
- **Une version qui DESCEND est refusée sans geste explicite.** Plus ancienne que celle approuvée (précédence SemVer :
  `10.0.0` > `9.9.9`, `1.0.0-rc.1` < `1.0.0`, la construction `+x` ne compte pas), elle suspend le plugin comme toute
  autre, avec la phrase « Version plus ancienne que celle que tu avais approuvée (2.0.0 → 1.0.0). L'approuver demande un geste à part. » ; l'approuver demande de cocher « J'accepte une version
  plus ancienne : de 2.0.0 à 1.0.0 » (éteinte par défaut). La règle vit dans le **registre**
  (`ApprobationsPlugins.approuver` lève `ErreurApprobation.versionDescend` et n'écrit rien sans le geste), pas dans la
  vue : une vue qui oublierait la case n'ouvrirait rien. Le geste ne vaut que pour CETTE approbation ; descendre encore
  demande un nouveau geste. Refusé, oublié ou jamais vu : il n'y a rien à descendre.
- **Préparé pour le catalogue (V5), pas construit.** `PolitiqueVersionPlugin.verdict` (pur) dit : jamais approuvé,
  version non notée, identique, même version autre contenu, mise à jour (avec ce qu'elle change aux capacités : égales,
  en hausse, en baisse), descente. `CapacitesPlugin` rend la liste, triée et comparable. Rien ne télécharge, ne propose ni
  n'autorise : un catalogue pourra dire « mise à jour à capacités égales », la personne approuvera toujours.

**Un lancement doit montrer son code : une grammaire fermée.** Le programme est jugé sur ce que le noyau lancera
**vraiment** : la cible du lien (`realpath`) et ses premiers octets, jamais le nom écrit dans le manifeste (un lien
`runner` vers python se lit python). Une première version refusait des OPTIONS d'interpréteur une à une (`-m`, `-M`,
`-I`, `-e`…) ; une revue indépendante (12/11) a reproduit cinq contournements (`perl -eCODE` collé, `arch`/`xcrun`/
`nohup` qui lancent un interpréteur, un dossier en guise de script, `env` sous un autre nom, l'interpréteur d'un
shebang) : une liste de refus est un jeu sans fin. On a donc **fermé la grammaire** : une commande n'est approuvable que
sous l'une de ces deux formes, et tout le reste est refusé, avec une phrase.

- **(A) Un exécutable du dossier du plugin**, empreint : un Mach-O ou un script à shebang, suivi d'arguments **libres**.
  Son code est lui-même. Un script à shebang est jugé à son tour (ci-dessous).
- **(B) Un interpréteur de la liste fermée, suivi IMMÉDIATEMENT du script** : le premier argument est un fichier
  **ordinaire** du dossier du plugin (ni un dossier, ni un fichier absent, ni une adresse), empreint ; puis des
  arguments libres. L'interpréteur est reconnu sur son **chemin réel**, jamais sur son nom : `python3`, `perl`, `ruby`,
  `node`, `bash`, `sh`, `zsh` (système, Homebrew, Python.org, outils en ligne de commande d'Apple). Entre l'interpréteur
  et le script, **aucune option**, sauf une toute petite liste inoffensive et sans valeur par famille : shells `-e -u -x
  -f` ; python `-u -B -I -E -s -S` ; perl `-w -T` ; ruby `-w` ; node `--no-warnings --no-deprecation`.

Ce qui est **refusé**, et pourquoi (l'écran dit la phrase) :

| Refusé | Pourquoi |
|---|---|
| une option d'interpréteur avant le script (`-c`, `-e`, `-m`, `-M`, `-r`, `--`, une option collée `-eCODE`, une grappe `-uc`) | elle fait exécuter ou charger du code qu'aucune empreinte ne couvre. Le code en ligne et les modules se lancent par un script du dossier |
| un « script » qui est un dossier, un fichier absent, une adresse | `python3 pkg` lancerait `pkg/__main__.py` ; rien d'approuvé ne tournerait |
| un script dont le chemin réel sort du dossier du plugin (même derrière un lien du dossier) | seuls les fichiers du dossier sont empreints ET copiés ; un fichier d'ailleurs ne pourrait être ni l'un ni l'autre sans casser ses voisins. Mets-le dans le dossier |
| `arch`, `xcrun`, `nohup`, `java`, `python3.13t`, `pypy3`, tout autre exécutable système hors liste | un lanceur système lance ce que ses arguments disent (`arch -arm64 python3 -m foo`) ; « son code est lui-même » ne vaut que pour un code qu'on empreint et qu'on copie |
| `env`, **quel que soit son nom ou son lien** (on juge le chemin réel) | il pose des variables (`PERL5OPT`, `PYTHONSTARTUP`, `NODE_OPTIONS`) qui font charger du code non empreint. Le processus reçoit déjà `PATH` et `HOME` |
| php, lua, osascript, deno, bun, et les interpréteurs de nvm, pyenv, conda | hors de la liste fermée. Le plugin les appelle depuis un script du dossier (forme A), qui est alors son propre code |
| un lien `clang → /usr/bin/python3` | `/usr/bin/python3` est le shim d'Xcode, qui choisit son outil d'après le NOM sous lequel on l'appelle : le nom écrit doit être `python3` |
| un programme qui n'est pas un chemin absolu, un texte sans `#!`, un fichier vide | le noyau ne saurait pas le lancer |
| un interpréteur Python lancé **depuis un environnement virtuel** : un `pyvenv.cfg` à côté de l'exécutable tel qu'on l'a écrit (son dossier, ou celui du dessus), même quand le lien mène à un vrai Python de la liste (`{dossier}/.venv/bin/python3 → /opt/homebrew/bin/python3`) ; idem pour un exécutable natif du dossier, ou un `#!{dossier}/.venv/bin/python3` | au démarrage, CPython lit ce `pyvenv.cfg` puis exécute les lignes `import` des `*.pth` du `site-packages` du venv, **même sous `-I` et `-E`** : du code qu'aucune empreinte ne couvre (témoin de la contre-revue de 270269e, reproduit dans les tests). CPython cherche le fichier à côté du chemin APPELÉ, jamais de son realpath : c'est donc l'écriture du chemin qu'on regarde, avec sa clé et son realpath, sans suivre le lien. Sa seule présence suffit, on ne juge pas ce que Python en ferait. Appelle l'interpréteur du système par son chemin réel, suivi d'un script du dossier ; ses dépendances se posent **à côté du script** (voir les limites) |
| un `<exécutable>._pth` ou un `pybuilddir.txt` à côté d'un interpréteur Python tel qu'on l'a écrit (`{dossier}/bin/python3` + `{dossier}/bin/python3._pth`), même quand le lien mène à un vrai Python de la liste ; idem pour un exécutable natif du dossier, ou par shebang | CPython lit `<chemin APPELÉ>._pth` au démarrage, **même sous `-I` et `-E`**, et y prend sa bibliothèque standard : un `encodings/__init__.py` du dossier du plugin tourne alors avant tout code du script (témoin de la contre-revue de 4c174d4, N1bis, reproduit dans les tests avec le vrai Python de Homebrew). Le fichier n'est lu qu'au nom EXACT du chemin écrit (`python3.15._pth`, `python._pth` et `Python._pth` à côté d'un lien `python3` ne sont pas lus : sondé, 3.15.2), et lancer le chemin réel l'ignore. C'est une **deuxième ceinture** : le lanceur ne lance plus l'interpréteur par le chemin écrit (ci-dessous), mais ce refus dit à l'auteur du plugin pourquoi son montage ne sera jamais approuvé, et il tient pour un exécutable natif du dossier, lancé tel quel. `pybuilddir.txt` (le marqueur d'un CPython compilé dans ses sources) n'a eu **aucun effet constaté** sur le Python de Homebrew : refusé par prudence, de la même famille, sans usage légitime à côté d'un exécutable de plugin |

**Un interpréteur se lance par son chemin RÉEL, jamais par celui que le plugin a écrit** (contre-revue de 4c174d4, N1bis).
Quand la grammaire reconnaît un interpréteur de la liste (par son realpath), **ce realpath est la clé de l'empreinte, ce que
l'instantané épingle, et ce qui remplace `argv[0]`** : un lien du dossier (`{dossier}/bin/python3 → /opt/homebrew/bin/python3`)
n'est ni lancé ni épinglé, c'est le fichier installé qui l'est. Pourquoi : un interpréteur lancé sous un chemin qui n'est pas
le sien lit les fichiers voisins de CE chemin (`pyvenv.cfg`, `<chemin>._pth`) que le plugin a posés et qu'aucune empreinte ne
couvre. Même règle pour le shebang : `#!/bin/sh` (le chemin réel écrit tel quel) reste au noyau, comme avant ; tout autre
(un lien, `#!/opt/homebrew/bin/python3`, un `..`, une **copie** du dossier) est lancé **explicitement** par le chemin réel de
l'interpréteur installé, `interpréteur [option] script args…`, ce que le noyau aurait fait (`FichierEnJeu.avantLeScript`). Et une
copie ou un lien en dur d'un interpréteur installé, jugé en forme (B), est lancé par l'interpréteur **installé**, pas par la copie.
Conséquences à connaître : **(1)** ce que l'interpréteur dit de lui-même reflète le chemin réel, pas le lien du dossier : `$BASH`
d'un shell (constaté : le lien du dossier avant, `/bin/bash` après), et de façon générale tout ce qu'un interpréteur déduit de
son `argv[0]` (non sondé pour les autres familles). Python 3.15.2 ramène déjà
`sys.executable` au chemin de son cadre quel que soit le chemin appelé (constaté) : rien ne change pour lui. Un plugin qui se sert
de ce chemin pour chercher une bibliothèque à côté de son interpréteur ne trouvera plus le voisinage du lien : c'est précisément
le canal qu'on ferme, et un venv voulu est de toute façon refusé ; **(2)** la clé
de l'empreinte change : une approbation donnée pour un interpréteur lié ou copié dans le dossier est **suspendue une fois** (le
fichier d'origine « disparaît », le chemin réel « s'ajoute »), à réapprouver ; un `/bin/sh` ou `/usr/bin/python3` écrit tel quel
garde sa clé ; un `/opt/homebrew/bin/python3` prend désormais celle du Cellar (`…/Cellar/python@3.15/3.15.2/…/python3.15`), comme sa mise
à jour la suspendait déjà par le changement d'octets.

**Le shebang d'un script (A) est jugé comme un programme**, et son interpréteur est **empreint avec le script** (un
`#!/bin/sh` qui change après une mise à jour du système suspend le plugin). Un `#!{dossier}/.venv/bin/python` n'est PAS
couvert par cette empreinte : un environnement virtuel n'est pas qu'un exécutable, il lit son `pyvenv.cfg` et ses `.pth`
au démarrage, et un `pyvenv.cfg` à côté de l'interpréteur le fait **refuser** (tableau ci-dessus). La ligne
se lit comme le noyau la lit : `#!`, l'interpréteur par un chemin **absolu**, **au plus un argument**, dans les 512
premiers octets ; un `#` dans la ligne, un octet nul ou deux arguments sont ambigus d'un système à l'autre : refusés.
Un interpréteur de la liste ne prend que les options de la liste blanche ; un exécutable natif du dossier n'en prend
aucune ; un interpréteur qui est lui-même un script, ou qui n'est ni de la liste ni du dossier, est refusé.
**`#!/usr/bin/env python3` est refusé** (choix tenu) : `env` cherche dans le `PATH`, rien ne dit quel interpréteur
tournerait ; écris `#!/usr/bin/python3`.

Les approbations accordées avant cette règle, et celles d'un plugin qui passait par une option ou un fichier d'ailleurs,
reviennent **suspendues** avec la phrase de leur refus, à corriger puis réapprouver une fois.

**Le fil principal ne hache jamais.** Juger un plugin, c'est lire ses fichiers et en calculer le sha256 (jusqu'à 64 Mo
chacun pour un fichier copié, 256 Mo pour un fichier épinglé : voir plus bas) : le Dashboard le fait hors du fil principal, et ne publie le résultat que s'il est encore le plus récent (un
examen lent, dépassé par un plus récent, est jeté). La fenêtre de Réglages ne gèle donc pas devant un gros programme, et
un état ancien n'écrase jamais l'état qu'une approbation vient d'écrire.

**Les octets vérifiés sont les octets lancés.** Une empreinte juste ne sert à rien si le fichier peut être remplacé
entre le contrôle et l'exécution (le script, l'exécutable, la cible d'un lien : l'interpréteur ouvre même son script
après le lancement). Au moment de lancer, le Dashboard lit donc chaque fichier **une seule fois** et en fait en même
temps une **copie privée** : un dossier neuf (0700) par lancement dans le dossier temporaire de la personne, des fichiers
en lecture seule. L'empreinte jugée est celle des octets **écrits dans la copie**, et `argv` est réécrit pour que le
programme et son script désignent la copie : le processus ne rouvre jamais l'original. **Seuls** les fichiers que la
grammaire désigne sont copiés et réécrits, et tous viennent du dossier du plugin ; un argument libre reste le mot
qu'il est. Le dossier du plugin
reste le répertoire de travail, et ses autres entrées sont reflétées par des liens dans la copie : un plugin qui lit
`$(dirname "$0")/donnees.txt` ou qui fait `import voisin` retrouve ses voisins (qui restent hors empreinte, voir la limite
ci-dessous). Un plugin qui cherche ses fichiers par `$0` voit donc le dossier de la copie, pas celui du plugin ; pour
écrire quelque part, il utilise son répertoire de travail. La copie est détruite à la fin du lancement ; ce qu'un
plantage en laisse est retiré au démarrage suivant. Ce balayage est lui-même gardé : il ne supprime rien dans un dossier
racine qui n'est pas **un vrai dossier à la personne, fermé aux autres (0700)** (un lien posé à la place de la racine
ne mène pas la suppression ailleurs), et il ne retire que des entrées qui sont de vrais dossiers à elle.

Ce qui n'est **pas copié** est **épinglé** : l'identité du fichier (volume, inode, taille, dates de modification et de
changement) est relevée à la lecture et relue juste avant `posix_spawn`, et un fichier qui n'est plus le même empêche le
lancement. Cela concerne les interpréteurs (un interpréteur signé cherche sa bibliothèque à côté de son chemin réel, une
copie ne tourne plus : c'est son script qui est copié ; l'interpréteur d'un shebang, `/bin/sh` compris, est épinglé et
empreint ; l'épingle est celle du fichier INSTALLÉ qu'on lance, par son chemin réel, jamais celle d'un lien ou d'une copie du
dossier) et tout fichier que la personne ne peut pas remplacer (le système tue la copie d'un binaire de plate-forme
Apple : constaté, code 137, sur `arch`, `nohup`, `env`). Les copies sont épinglées aussi. Deux résidus dits : la fenêtre
entre cette relecture et l'exécution d'un interpréteur ou d'un binaire système épinglé est de l'ordre de la
microseconde ; et les voisins reflétés par des liens (bibliothèques à côté d'un binaire, données, modules) restent hors
empreinte.

**Deux plafonds, une seule règle de décision** (contre-revue de 270269e, N3). Un fichier COPIÉ est borné à **64 Mo** : on
écrit ses octets dans le dossier privé, il ne faut pas remplir le disque ni geler le lancement. Un fichier ÉPINGLÉ n'est
pas copié : il n'est que lu et haché, il n'y a rien à écrire, et un interpréteur ou un binaire système pèse vite plus
(`/usr/local/bin/node` : 74 Mo, identifié puis refusé à l'empreinte par la première version : incohérent). Il a donc son
propre plafond, de **256 Mo** : c'est un choix, pas une mesure, large pour un Node ou un Python complet, assez court pour
qu'un fichier de plusieurs gigaoctets ne fige pas le jugement. La phrase de refus donne le plafond qui a joué. Qu'un
fichier soit épinglé ou copié se décide à UN seul endroit (`InstantanesPlugins.estEpingle` : un interpréteur, ou un fichier
que la personne ne peut pas remplacer), lu par le jugement du lancement, par l'empreinte du registre et par la copie : ils
ne peuvent plus se contredire.

**Limites assumées.** Un fichier que le programme lit sans que la grammaire le désigne (un `import` voisin, un fichier
de configuration ouvert par le script, un module nommé dans le script, un argument libre) n'est pas couvert. On approuve
un programme, son manifeste et les fichiers que celui-ci NOMME, pas tout ce qu'il ira lire. **Les dépendances d'un
script Python se posent à côté de lui** (un `import voisin` lit le dossier du script, hors empreinte : c'est la limite dite
ci-dessus) ; un environnement virtuel n'est PAS une manière de les ranger, il est refusé (tableau des refus). Trois cas en
découlent :

- un exécutable **natif du dossier** est son propre code, mais une **copie ou un lien en dur** d'un interpréteur installé
  (la liste des interpréteurs que `Famille.installes()` énumère : chemins fixes, Cellar de Homebrew, python.org, outils
  d'Apple, lanceur `Python.app`) est jugé comme l'interpréteur lui-même, donc par la forme (B) : mêmes options, script
  obligatoire (contre-revue de 270269e, N2 : `-m foo` repassait par la forme A), **et lancé par l'interpréteur installé**, pas
  par la copie (N1bis : la copie lancée par son chemin lirait ses voisins ; le système, de plus, tue la copie d'un binaire Apple).
  Le test est l'inode (lien en dur) ou les
  octets (même taille, puis même sha256). **Reste hors de cette règle** : une copie MODIFIÉE (un octet change), une autre
  construction du même interpréteur, une tranche d'un binaire universel : ce sont d'autres octets, donc un autre code, qui est
  empreint comme tel mais dont on ne juge pas ce qu'il fera de ses arguments (la copie d'un binaire de plate-forme Apple
  est de toute façon tuée par le système) ;
- un fichier natif du dossier qui est dans un environnement virtuel Python (un `pyvenv.cfg`, un `<exécutable>._pth` ou un
  `pybuilddir.txt` à côté) est refusé, qu'il soit ou non un interpréteur : on ne sait pas, d'un exécutable, s'il est CPython.
  Les autres fichiers de démarrage de CPython 3.15 sous macOS : sondés, seuls `pyvenv.cfg` et `<chemin appelé>._pth` ont un
  effet (`pybuilddir.txt` n'en a aucun, refusé par prudence) ; les autres familles n'en ont pas (sonde ci-dessous) ;
- un interpréteur hors liste (nvm, pyenv, conda) n'est approuvable que par un script du dossier qui l'appelle.

**Les autres familles n'ont pas de fichier de démarrage implicite** (sonde du 12/11, environnement `PATH` + `HOME`, répertoire
de travail = le dossier du plugin, appâts posés à côté : `node.config.json` qui précharge un module, un `strict.pm` pour
perl, un `set.rb` et un `rubygems_plugin.rb` pour ruby, `.bashrc` `.bash_profile` `.profile` `.zshenv` `.zshrc` `.zprofile`
`.zlogin` pour les shells, `sitecustomize.py` et `usercustomize.py` pour Python) : node 26.11 et 14.16, perl 5.34, ruby 2.6,
bash, sh et zsh n'en exécutent aucun (`.` n'est dans ni `@INC` ni `$LOAD_PATH` ; `node.config.json` n'est lu que sur
demande ; un shell non interactif ne lit pas ses fichiers de démarrage). Python HORS d'un venv non plus (3.15 sondé) : le
dossier du script n'entre dans `sys.path` qu'après `site`. Le test `autresFamillesSansFichierDeDemarrage` rejoue cette
sonde sur les interpréteurs installés : une version qui en introduirait un sortirait en rouge, au lieu d'être crue sur
parole. Ce qui n'est PAS sondé : les variables d'environnement (`PERL5OPT`, `NODE_OPTIONS`, `PYTHONSTARTUP`…), puisque le
processus ne reçoit que `PATH` et `HOME`. Un `#!/bin/sh` empreint suspend le plugin quand une mise à jour du système change `/bin/sh` : c'est le prix de
l'empreinte de l'interpréteur, et la phrase le dit. Le registre n'est pas signé : un logiciel qui tourne avec les droits de la personne peut l'écrire ;
l'approbation protège d'un plugin qui CHANGE (mise à jour, dépôt compromis) et d'un lancement par accident, pas d'un
logiciel malveillant déjà installé.

## Le catalogue (V5) : des plugins publiés, signés, installés d'un geste

Réglages › Plugins › « Catalogue » liste les plugins PUBLIÉS. Le catalogue n'ajoute aucun accord : un plugin installé par lui
arrive dans le dossier des plugins et attend l'approbation de sa fiche, comme un plugin déposé à la main.

**L'adresse et les clés.** Le produit déclare l'adresse de `index.json` (`CatalogueDuProduit`) ; le cœur porte les clés
publiques de confiance (`ConfigurationCatalogue.officielle`,
`Sources/MonitorEngine/Plugins/Catalogue/ConfigurationCatalogue.swift`). La clé privée ne vit jamais dans le dépôt ni dans
l'application. Un produit sans adresse https dit « Le catalogue n'est pas encore publié. » et AUCUNE requête ne part. Une
adresse qui ne répond pas se dit calmement, et se retente dans l'heure.

**L'index** est `index.json` et sa signature détachée `index.json.sig` (ed25519, 64 octets en base64, à la même adresse +
`.sig`) :

```json
{ "schema": 2, "genere": 1798070000,
  "plugins": [
    { "type": "carte", "id": "flux-exemple", "version": "1.1.0", "auteur": "…", "source": "https://…", "commit": "<40 ou 64 hex>",
      "wasm": "https://…/plugin.wasm", "sha256": "<64 hex>", "publie_le": 1798060000,
      "nom": { "fr": "Flux d'exemple", "en": "Sample feed" },
      "description": { "fr": "Les titres d'un site.", "en": "Headlines from a site." },
      "mots_cles": { "fr": ["actualités", "journal", "rss"], "en": ["news", "headlines", "rss"] }, "categorie": "infos",
      "nouveautes": { "fr": "Lit aussi Atom.", "en": "Reads Atom too." },
      "exemple": { …une réponse datée… }, "controles": { "reconstruit": true, "failles": 0, "relu": true },
      "manifeste": { …le plugin.json entier… } } ],
  "retraits": [
    { "id": "flux-exemple", "versions": ["1.0.0"], "modules": ["<64 hex>"], "raison": { "fr": "…", "en": "…" }, "le": 1798065000 } ] }
```

| Champ | Règle |
|---|---|
| `type` | `carte`, `connecteur`, `theme`, `presentation_musique` ou `source_musique`. Seuls `carte` et `source_musique` (un plugin qui remplit `musique.source@1`) se publient aujourd'hui. L'app passe une fiche dont elle ne lit pas le type, et garde le reste de l'index. |
| `auteur` | Un compte GitHub. |
| `nom` | 30 caractères au plus par langue : lettres latines (accents compris, écrits en un seul caractère), chiffres, espaces et ponctuation courante. Tout autre caractère est refusé, et nommé dans le message. Les deux noms sont exactement ceux de `plugin.json` : `nom`, et `nom_traduit` si l'autre langue en a un différent. Un `nom_traduit` que la fiche n'emploie pas est refusé. |
| `description` | Une phrase par langue, 80 caractères au plus. |
| `mots_cles` | De 3 à 6 par langue, 24 caractères au plus chacun, sans doublon. |
| `categorie` | `maison`, `musique`, `infos`, `mac`, `travail` ou `autre`. |
| `nouveautes` | Ce que cette version apporte : une ligne par langue, 120 caractères au plus. |
| `exemple` | Une réponse jugée comme une vraie, et assez pleine pour chaque taille de `formes` (tableau ci-dessous). |
| `publie_le`, `le` | Des secondes depuis 1970, jamais après `genere`. |
| `controles` | `reconstruit` : le code, au commit dit, redonne le même module. `failles` : failles connues des dépendances. `relu` : une personne a lu cette version. |
| `versions` | Une liste, comparée mot pour mot, ou `"toutes"` (passées et à venir). |
| `modules` | Obligatoire. Les empreintes (`sha256`, 64 caractères hexadécimaux minuscules) des modules que ce retrait arrête, 1000 au plus, chacune une fois. L'outil les remplit. Vide seulement avec `modules_inconnus`. |
| `modules_inconnus` | `true`, ou absent. L'empreinte d'une version visée est introuvable, et l'éditeur l'a retirée quand même : elle ne s'arrête que par son nom. |
| `raison` | 280 caractères au plus par langue. L'app la montre. |

Un texte est nu : ni `<`, `>`, `*`, `_`, `` ` ``, `[`, `]`, `{`, `}`, `\`, `|`, `~`, `#`, ni adresse, ni retour à la ligne. Il est
refusé, jamais réparé. `retraits` est obligatoire, même vide. Une version, ou un module, que le même index retire n'est pas proposé.

**Une fiche illisible ne coûte qu'elle.** L'app lit d'abord la forme de l'index et `retraits`, puis chaque fiche seule. Une fiche
refusée n'est ni montrée, ni installable, ni proposée en mise à jour ; le journal du moteur dit combien et pourquoi ; un plugin déjà
posé continue de marcher. Deux fiches du même `id` sont écartées toutes les deux. `retraits` ou une forme illisibles refusent l'index
entier, et l'app garde le précédent. Le SDK, qui publie, refuse tout l'index à la première fiche fausse.

**Les textes se comparent octet par octet** (UTF-8), en Swift (`TexteExact`) comme en Rust : « é » en un caractère et « é » en deux sont
deux clés d'objet, deux valeurs d'un `choix`, deux libellés. L'égalité ordinaire de Swift les confondrait, et une fiche publiée serait
illisible dans l'app.

**Aucune image de l'auteur.** Les aperçus se dessinent avec la vraie carte (`--render-plugin`) et la réponse d'exemple, une fois
par taille. L'exemple doit donc remplir chacune :

| Composant | `medium` | `wide` | `tall`, `large` | `full` |
|---|---|---|---|---|
| `stat` | `libelle` | et `detail` | et `detail` | et `detail` |
| `gauge` | `libelle` | `libelle` | et `texte` | et `texte` |
| `status` | `message` | `message` | `message` | `message` |
| `text` | – | – | `titre` | `titre` |
| `list` | 3 lignes | 4 lignes | 6 lignes | 8 lignes |

`small` ne demande rien de plus que le contrat. L'exemple peut porter la grande carte (`carte`) : si elle ne se lit pas, il est
refusé. Une pochette de musique est une image : elle est refusée dans l'exemple.

Des règles strictes, des deux côtés (Swift `IndexCatalogue`, Rust `dashboard_plugin::catalogue`, prouvés par les mêmes vecteurs
`plugin-sdk/vecteurs/catalogue.json`) : clé inconnue ou en double refusée, adresses en https seulement, `id` et `version` égaux
à ceux du manifeste, transport `wasm` seulement (un `exec` publié serait du code natif hors de la boîte). La signature est
vérifiée AVANT de lire le JSON. `genere` ne recule jamais : un index plus ancien que le dernier accepté est refusé (rejeu), même
si la copie gardée a été effacée. Un index d'un autre schéma est refusé en entier, retraits compris : un schéma 3 se publierait à
une AUTRE adresse, et celui-ci continuerait d'être signé pour les apps qui le lisent.

**Une lecture par jour au plus** (en fond, et à l'ouverture de la galerie au plus toutes les dix minutes), une par heure après
un échec. Hors ligne, la dernière copie SIGNÉE gardée (dossier `catalogue/` de l'app) est montrée, et re-vérifiée à chaque
lecture : une copie dont la signature ne passe plus (altérée, clé retirée de l'application) est jetée.

**Une version retirée s'arrête** à la lecture suivante, si c'est la bibliothèque qui l'a posée (marque `.catalogue`). L'app dit la
raison, ne supprime rien, et ne relance jamais : ni l'interrupteur ni « Oublier » n'y changent rien. L'arrêt est noté dans le
registre des approbations : il tient sans réseau et après une relance. Une nouvelle version demande l'approbation complète. Un
retrait levé par un index plus récent laisse éteinte la version qu'il visait : la personne la rallume. Une autre version, approuvée
depuis, n'est pas touchée. Une marque `.catalogue` illisible reste celle de la bibliothèque : le retrait se juge sur la version du
manifeste, et la mise à jour suivante demande l'approbation complète. Les retraits se relisent aussi juste après une
pose : un index arrivé pendant le téléchargement a pu retirer cette version, qui ne tourne alors pas. Une note d'arrêt restée pour un
plugin sans marque (la personne l'a posé elle-même) est levée.

**Un module retiré s'arrête sous n'importe quel nom.** Le même fichier `.wasm`, redonné dans un dossier d'un autre nom, avec une autre
version ou sans marque, s'arrête aussi, et ne peut pas être ajouté à la main : l'app dit la raison avant de demander l'accord. Elle garde
les empreintes retirées dans le registre des approbations, donc aussi hors ligne. Un plugin `exec` n'est jamais concerné. Changer un octet
du module change son empreinte. Ce lot arrête la redistribution du même fichier, pas un auteur décidé à recommencer : contre lui, il y a
l'accord de la personne, la boîte du plugin et la relecture.

**Un index a 30 jours.** Un réseau hostile pourrait bloquer l'index, ou resservir sans fin celui d'avant un retrait. L'âge se
compte donc depuis `genere`, que la signature couvre, pas depuis la dernière lecture. Passé 30 jours, l'app n'installe ni ne met rien à jour.
Dès qu'un plugin de la bibliothèque ou un module `.wasm` posé à la main est là, elle dit aussi depuis combien de temps la liste des
retraits n'a pas été vérifiée. Elle n'arrête aucun plugin : elle ne distingue pas une attaque d'une panne. Un `genere` à plus d'un jour dans le FUTUR prouve que l'heure du Mac est fausse : l'âge ne se
connaît plus, l'index vaut comme périmé, et l'app dit « L'heure de ce Mac semble fausse. » **Qui tient la bibliothèque signe donc un index neuf chaque semaine, même sans
changement.**

**Un lien `muro://plugin/<id>`** amène le plugin jusqu'à la demande d'accord (`ModeleCatalogue.preparer`) : l'app trouve la fiche,
télécharge le module et le vérifie, puis s'arrête. Rien n'est écrit dans le dossier des plugins ni approuvé : le module attend en
mémoire, et il est jeté si la personne s'en va. Le lien est comparé mot pour mot (`plugin-sdk/vecteurs/liens.json`) ; tout autre
lien est ignoré. Un site qui en enchaîne n'obtient qu'une préparation à la fois. Un plugin absent, retiré ou injoignable se dit
en une phrase, sans jamais montrer la fiche d'un autre à sa place.

**Chercher** (`RecherchePlugins`) se fait sur le Mac, dans l'index gardé et les plugins du dossier : nom, mots clés, auteur,
description, dans les deux langues, sans accents ni casse, avec une faute légère. Aucun mot cherché ne sort du Mac.

**Installer** : le module est téléchargé (https, 16 Mio au plus), son SHA-256 comparé à la fiche, une archive refusée ; le
manifeste que le module PORTE (section `dashboard-plugin/manifeste`, posée par `dashboard-plugin build`) doit égaler celui de
la fiche, octet pour octet après lecture. Le SHA-256 du module couvre donc le code ET ce qu'il déclare. Le dossier est posé
avec une marque `.catalogue` ; un dossier du même nom SANS marque (un plugin de la personne) n'est jamais remplacé.

**Mettre à jour** n'est jamais automatique. Les capacités de la nouvelle version (sites, jetons et où ils vont, commandes,
points, connecteurs, connexions) sont comparées à celles que le registre a notées à l'accord :

- égales ou en baisse, accord actif : un « Confirmer » dans la galerie suffit ; tout est rejugé sur le disque avant
  d'enregistrer l'accord (manifeste, empreinte du module, capacités) ;
- en hausse, ou qu'on ne sait pas comparer (accord d'avant la V1.9, plugin éteint ou refusé) : la fiche du plugin s'ouvre sur
  l'approbation complète, et « Ce qui s'ajoute depuis ton accord » y est dit en rouge, en premier ;
- autre `auteur` ou autre `source` que ceux de l'accord (le registre les note, `PublicationApprouvee`) : l'approbation complète aussi,
  quelles que soient les capacités, avec « Ce plugin a changé d'auteur : X, avant Y. » en rouge ;
- un jeton dont le `libelle` a changé : l'approbation complète, avec « Le jeton « X » s'appelle maintenant « Y ». » ;
- un réglage de texte ou de nombre de plus (clé ou libellé) : la confirmation simple le nomme, « Demande un nouveau réglage : « … » ».

### Publier dans la bibliothèque

Tout le monde peut proposer un plugin, avec un compte GitHub. Il n'y a pas de compte Muro, et rien à acheter. On propose depuis la page
« Proposer un plugin » du site de Muro, qui ouvre le formulaire.

1. Écris un plugin `wasm` (`muro-plugin init mon-plugin --modele rust`) : la bibliothèque ne publie rien d'autre. Il faut Rust. Le
   dossier créé prend le kit dans le dépôt public de Muro, par une étiquette, et porte une licence MIT, que tu peux changer.
2. Remplis `publication.toml` : type, nom, description, mots clés, catégorie, nouveautés, en français et en anglais. Garde dans
   `exemple.json` des données d'exemple, jamais les tiennes : tout le monde les verra. Aucune image n'est acceptée, ta carte se
   dessine avec cet exemple.
3. `muro-plugin build .`, puis `muro-plugin catalogue verifier .` relit la présentation et dit ce que ton plugin demandera.
   `muro-plugin build . --locked` construit comme le robot : depuis zéro, avec les versions exactes de `Cargo.lock`. Il refuse de partir
   si un dossier `target` existe déjà.
4. Pousse le code dans un dépôt public, `Cargo.lock` compris, avec l'étiquette de la version. Donne ensuite au formulaire l'adresse du
   dépôt et la version. Le reste se lit dans le plugin.

Le module construit ne porte pas les chemins de ta machine, donc pas le nom de ta session, même quand tu prends le kit dans un
dossier. Seule exception : un chemin que ton code écrit lui-même, par exemple avec `env!("CARGO_MANIFEST_DIR")`.

Le robot juge tout le dépôt, pas seulement le dossier du plugin. Il refuse, où que ce soit : `build.rs`, une clé `build` dans un
`Cargo.toml`, `.cargo`, `rust-toolchain`, un sous-module, un lien symbolique qui sort du dépôt, un dossier `target` livré avec le code,
et une dépendance qui ne vient ni de crates.io ni du kit de Muro. Il refuse aussi un second `Cargo.lock`, une seconde table
`[workspace]`, `workspace.exclude`, une clé de `[package]` ou de `[workspace]` qu'il ne connaît pas, et un `.gitattributes` qui porte
`working-tree-encoding`, `filter`, `ident` ou `eol` : le code récupéré est, à l'octet près, celui du commit. Le dossier du plugin s'écrit avec
des lettres sans accent, des chiffres, `.`, `_` et `-`. Un dépôt porte un seul plugin, 5 000 fichiers et 50 Mio au plus.

Ce qui se passe ensuite :

- **Un robot contrôle chaque version.** Il construit le module depuis ton code sur deux machines neuves, qui doivent donner le même, valide le manifeste,
  cherche les failles connues des dépendances et fait tourner le plugin dans la boîte. Il écrit le résultat sur ta demande, avec
  la raison d'un refus.
- **Une personne relit** toute première version, et toute version qui change ce que le plugin peut faire (un site, un jeton, une
  commande), son auteur, son dépôt, son nom, ses réglages ou le libellé d'un jeton.
- **Ton nom ne doit pas se confondre avec un autre** : casse, accents et espaces ne comptent pas, `I`, `l` et `1` se valent, `O` et
  `0` aussi.
- **Une mise à jour qui ne change rien de cela** paraît après les contrôles et 48 h d'attente : un compte volé se découvre en général avant.
- **Une version peut être retirée.** L'app l'arrête alors et dit la raison. Une version corrigée se propose comme une autre.

La limite, à savoir avant d'installer : un plugin accepté reste dans la boîte, mais il peut afficher une information fausse, ou
envoyer aux sites qu'il annonce ce que tu y as saisi. C'est pourquoi l'app montre ces sites et demande ton accord.

### Tenir la bibliothèque

```bash
dashboard-plugin catalogue verifier plugins/mon-plugin.toml --precedent index.json
dashboard-plugin catalogue indexer plugins/ --precedent index.json --retraits retraits.toml --sortie index.json
dashboard-plugin catalogue indexer plugins/ --premier-index --sortie index.json   # une seule fois : il n'existe encore aucun index
dashboard-plugin catalogue signer index.json --cle /chemin/de/la/cle   # ou --cle - (entrée standard)
```

`verifier` télécharge le module, compare l'empreinte, refuse une archive, valide le manifeste et dit les capacités qui
montent ou baissent par rapport à l'index précédent. `indexer` refuse un module qui ne se reconstruit pas à l'identique, une
première version que personne n'a relue, ou une version non relue dont changent les capacités, l'auteur, le dépôt, le nom ou les
réglages, des nouveautés recopiées de la version d'avant, et un retrait publié qui aurait disparu. Un retrait se lève exprès, version par version : `--lever <id>@<version>`, ou `<id>@toutes`
pour un retrait de toutes les versions ; le rapport écrit chaque version levée. Une version levée libère son module, sauf si un autre
retrait le cite encore. `indexer` complète `modules` avec les empreintes que l'index précédent connaît. Un jeton modifié demande aussi une relecture.
Deux plugins dont les noms se confondent à l'œil (sans casse, accents ni espaces ; `I`, `l`, `1` et `|` se valent, `O` et `0` aussi),
dans une langue ou l'autre, sont refusés, avec leurs deux identifiants.

**Un module introuvable n'arrête pas l'index** : la fiche déjà publiée reste (sauf si sa version est retirée), une fiche neuve est
laissée de côté. L'index est écrit et se signe ; la commande le dit et finit avec le code 3. Les autres : 0 tout est à jour, 1 une
fiche ou un retrait est refusé, 2 mauvais appel ou lecture impossible. Dans ces deux cas, rien n'est écrit.

`--precedent` est obligatoire : l'oublier perdrait les retraits. Une fiche dont la version, l'empreinte et l'adresse sont
celles de l'index précédent est reprise telle quelle, contrôles du jour compris, sans retélécharger le module : un hébergement disparu
n'empêche pas de publier un retrait. Pour corriger un de ses textes, il faut donc une version neuve. La clé privée se lit d'un fichier ou de l'entrée standard, jamais d'un argument. Le vecteur croisé `plugin-sdk/vecteurs/catalogue/` (index produit et signé par la CLI avec une clé de TEST publique,
sans valeur) est vérifié par l'application (`CatalogueCroiseTests`).

## Où arrive un plugin sur le mur

Un plugin approuvé arrive **hors du mur** (« Hors du mur » dans Réglages > Disposition), dans sa forme préférée. Le Dashboard
ne le range jamais de lui-même sur une page : pas la page 1, qui est à la personne même vide, et pas une page 2 que son
arrivée ferait naître (le mur par défaut n'a qu'une page ; approuver un plugin ne la change pas). La personne le pose
dans Réglages > Disposition, et c'est alors, et alors seulement, qu'une page 2 peut apparaître. L'écran d'approbation le
dit avant l'accord.

Sa place survit aux relances, à l'interrupteur et à une modification suspendue : elle est gardée de côté tant que le
plugin n'est pas déclaré, jamais effacée. Si sa case a été prise pendant son absence, il ne prend la place de personne
et ressort du mur, avec sa phrase.

Seul son **échec** peut le faire passer devant, et seulement si la personne a coché la case à l'approbation. Il revient
alors le temps de l'alerte, même hors du mur (comme les services et les agents : une panne se voit toujours). Ce passage
est un échange temporaire (60 s après la fin de l'alerte, tout revient) et n'est jamais écrit dans `mur.json`.

## Ce que le Dashboard fait d'un `exec`

Le Dashboard lance du code tiers : chaque limite est une garde.

- `posix_spawn` direct : `argv` exact, **jamais un shell**, rien n'est interprété ;
- environnement = `PATH` (`/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin`) et `HOME`, point ;
- entrée standard = `/dev/null`, sauf pour un exemplaire de schéma 2 qui reçoit sa configuration (voir « Les réglages
  et les exemplaires ») : un tube déjà rempli et déjà fermé, 8 Ko au plus, que le plugin lit jusqu'à la fin. Jamais un
  tube ouvert, jamais le clavier. Le fils n'hérite d'**aucun** descripteur du Dashboard ;
- dossier de travail = le dossier du plugin ; le programme et son script sont lancés depuis une **copie privée** des
  octets vérifiés (voir « Les octets vérifiés sont les octets lancés ») ;
- **groupe de processus à part** : l'arrêt frappe le plugin et ses enfants, jamais le groupe du Dashboard ;
- sortie standard plafonnée à **256 Ko** (exactement 262 144 octets passent, un de plus tue le groupe) ;
- sortie d'erreur lue jusqu'au bout mais seuls 16 Ko sont gardés (au-delà d'un Mo, le plugin est tué) ; ce que le
  plugin y écrit n'est jamais affiché tel quel : une ligne assainie et bornée, dans la phrase d'erreur ;
- **délai de 10 s** : SIGTERM au groupe, puis SIGKILL 2 s plus tard ;
- **deux lancements simultanés** au plus pour tout le Dashboard : un plugin lent n'affame pas les autres. Le plugin
  prend son tour **d'abord**, et l'approbation (empreintes recalculées) est vérifiée **ensuite**, juste avant le
  lancement : un plugin que tu désactives, refuses ou qui est modifié pendant qu'il attend ne part pas, et un
  plugin en cours de lecture que tu coupes est arrêté.

**Ce qui n'est pas fait.** Le plugin n'est pas enfermé (pas de bac à sable) : approuvé, il tourne avec les droits de la
personne. Un plugin qui quitte volontairement son groupe (`setsid`, démon) n'est pas rattrapé. Cela se dit à l'écran
d'approbation : approuver un plugin, c'est autoriser ce programme à tourner sur ce Mac.

## Les actions : demandées, jamais obtenues

Une réponse peut **demander** d'ouvrir une adresse ou une application. Elle ne l'obtient que si, ensemble :

1. le plugin est approuvé (non suspendu, non refusé, non coupé) ;
2. le manifeste approuvé déclare cette action : type, schéma et site pour une adresse, identifiant de paquet pour une
   application ;
3. l'adresse est lue **sans ambiguïté** : l'analyseur étroit du contrat et `URLComponents` (celui qui ouvrira
   vraiment) s'accordent sur le schéma, le site et l'absence d'identifiant (`user@` dans l'adresse est refusé).

Le troisième point refuse aussi, sans le dire en ces termes, un site écrit en **punycode** (`xn--…`) : l'analyseur étroit
l'accepte, mais le système le lit décodé (« bücher.example »), donc un autre site que celui du manifeste (`url_ambigue`).
C'est le différentiel que ce second avis existe pour attraper ; `dashboard-plugin validate` ne peut pas le prévoir (le SDK
n'a pas l'analyseur du système), seule l'application le refuse.

Le filtre est rejoué **au toucher**, pas à la réponse : un plugin suspendu entre-temps ne peut plus rien ouvrir. Un
refus dit sa phrase. Codes stables : `schema_interdit`, `url_invalide`, `action_non_declaree`,
`schema_hors_manifeste`, `hote_hors_manifeste`, `url_ambigue`, `app_invalide`, `app_hors_manifeste`,
`commande_hors_manifeste` (schéma 2 : voir « Les commandes »), et, propre à l'application, `plugin_non_approuve`.

## Le SDK Rust (`plugin-sdk/`)

Un espace de travail Rust (édition 2024, rustc 1.88 ou plus) :

| Membre | Rôle |
|---|---|
| `crates/dashboard-plugin` | Le contrat en Rust : manifeste, réponse, filtre d'actions, fraîcheur, texte assaini. Sans accès au réseau ni aux processus. Les types servent à écrire un plugin Rust (`Reponse::nouvelle(...).en_json()`). |
| `crates/dashboard-plugin-cli` | L'exécutable `dashboard-plugin`, livré dans Muro sous le nom `muro-plugin` : `init` (`--modele python`, `fichier`, `shell` ou `rust`), `validate`, `build`, `run`, `render`, `install`, `mcp`, `theme verifier`, `gabarit verifier`. |
| `crates/dashboard-plugin-hote` | La boîte WebAssembly (V2) : wasmtime, interpréteur Pulley, imports `dashboard:plugin@2.0.0` seulement. L'application la lance (Contents/Helpers) ; `dashboard-plugin run` rend un plugin wasm dans la MÊME boîte. |
| `crates/dashboard-plugin-pdk` | Ce qu'un plugin wasm écrit en Rust importe : `exporter!(rendre)`, `http::get`, `http::lire` (une lecture déclarée), réglages, journal, les types du contrat, et `temps` : les dates RFC 3339 et RFC 822 lues en secondes depuis 1970, le jour local d'un instant et son vrai minuit (trait `Fuseau` : le fuseau du Mac par `decalage-a`, ou un fuseau fixe dans les tests ; un minuit sauté par un changement d'heure donne le premier instant du jour, un minuit double le premier), l'écriture d'un instant en RFC 3339 UTC. `decalage_minutes()` reste pour écrire une heure murale. |
| `exemples/stat-rust`, `exemples/disque-fichier` | Deux plugins complets : un `exec` écrit en Rust (`charge`, composant `stat`) et un `file` (jauge de disque, `ecrire.sh` tient le fichier à jour). |
| `exemples/home-assistant`, `exemples/flux-rss` | Deux plugins wasm (hors de l'espace de travail : cible `wasm32-unknown-unknown`, chacun son `[workspace]`). Home Assistant (1.0.0) : la maison entière, pièce par pièce, par une lecture déclarée et des commandes sur l'élément touché ; aucune entité à recopier. Flux RSS : un flux RSS ou Atom d'un site choisi, en liste. Chacun a ses réponses enregistrées (`essai/reponses.json`) : `dashboard-plugin run exemples/home-assistant --reponses exemples/home-assistant/essai/reponses.json --reglage server=ha.local:8123`. |

Les exemples wasm sont construits puis rendus de bout en bout par `crates/dashboard-plugin-cli/tests/exemples_wasm.rs`
(le vrai binaire, `build --hors-ligne` puis `run`) : sur leurs réponses enregistrées, et Home Assistant contre un faux
serveur en boucle locale qui vérifie `Bearer <jeton>` ; le jeton n'apparaît jamais dans ce que la commande écrit. Aucun
vrai Home Assistant n'est joint par les tests.

Les schémas JSON (`schemas/plugin.schema.json`, `schemas/reponse.schema.json`) sont **dérivés** des types par schemars
et versionnés ; un test échoue s'ils dérivent. Les **vecteurs d'or** (`vecteurs/*.json` : manifestes, manifestes de
schéma 2, réponses, clés anglaises, textes, adresses, filtre d'actions, fraîcheur, JSON, thèmes, valeurs et commandes riches, gabarits de
musique) sont lus par `cargo test` ET par les tests Swift (`ContratPluginTests.swift`, `ThemeJetonsTests.swift`,
`GabaritMusiqueTests.swift`) : si le Swift et le Rust ne disent pas la
même chose d'un document, l'un des deux tests rougit. Un fichier que seul un côté lirait prouverait la moitié du contrat
en ayant l'air de la prouver toute : deux gardes jumelles (`tests/vecteurs_deux_cotes.rs` et
`VecteursDesDeuxCotesTests.swift`) listent le DOSSIER `vecteurs/` (jamais une constante qu'on oublierait) et exigent que le
nom de chaque fichier soit cité entre guillemets dans les sources de lecture des DEUX côtés ; elles ont chacune un
contrôle positif (un vecteur que personne ne cite est vu). Un fichier de vecteurs ajouté sans lecteur d'un côté fait
rougir les deux gardes ; retirer l'une des deux, l'autre tient.

**Livré avec Muro.** L'outil est dans `/Applications/Muro.app/Contents/Helpers/muro-plugin` : ni Rust ni ce dépôt pour un plugin
en script, en fichier ou par adresse. Le compiler ici reste utile pour un plugin wasm.

```sh
cargo build --release -p dashboard-plugin-cli          # le binaire est target/release/dashboard-plugin
dashboard-plugin init ~/mes-plugins/place-libre --modele python   # deux fichiers, manifeste court, clés anglaises
dashboard-plugin install ~/mes-plugins/place-libre                # vérifie, puis copie chez Muro (n'approuve jamais)
dashboard-plugin init ~/mes-plugins/horloge --composant stat --formes small,medium
dashboard-plugin validate ~/mes-plugins/horloge                 # le manifeste, avec les refus de l'application
dashboard-plugin run ~/mes-plugins/horloge                      # lance comme le Dashboard, dit ce qu'il en comprendrait
dashboard-plugin render ~/mes-plugins/horloge --forme medium --theme sombre --sortie horloge.png
```

Codes de sortie : **0** tout va bien ; **1** le plugin est refusé (manifeste, réponse, lancement, fraîcheur, action) ;
**2** la commande est mal appelée, ou un fichier, ou le Dashboard, ne répond pas.

- `validate` applique le contrat mot pour mot, avec les mêmes codes de refus que l'application. Avec `--reponse f`
  (ou `-` pour l'entrée standard), il vérifie aussi une réponse et dit sa fraîcheur.
- `run` reproduit l'exécuteur du Dashboard : mêmes limites, même environnement, même groupe de processus. Il **ne
  demande aucune approbation** (c'est votre machine, votre plugin) mais dit ce que l'application en comprendrait.
  Comme l'hôte, il frappe le groupe entier à CHAQUE sortie, y compris normale (un `sleep 600 &` laissé derrière le
  plugin ne lui survit pas), et ne réape le plugin qu'APRÈS le dernier coup (`waitid` sans réaper, jamais `try_wait`) :
  tant qu'il n'est pas réapé son PID ne peut pas être repris par un inconnu. Le transport `file` ouvre le fichier UNE
  fois, juge le descripteur et lit 256 Ko + 1 au plus ; un tube nommé est refusé sans bloquer.
- Pour un plugin `wasm`, `run` le rend dans la boîte de l'application. `--reglage cle=valeur` (répétable) et
  `--exemplaire` règlent l'exemplaire ; `--reponses f` sert des réponses enregistrées à la place du réseau (rien ne part,
  les en-têtes de jeton sont nommés sans être remplis) ; sans lui, les jetons viennent de l'environnement
  (`DASHBOARD_SECRET_<NOM>`). `--horloge SECONDES` fixe l'heure que lit le plugin, et le fuseau se choisit par
  `--fuseau ZONE` (nom IANA, `Europe/Paris`, changements d'heure compris) ou `--decalage MINUTES` (un écart constant
  toute l'année), jamais les deux ; sans eux, le fuseau de la machine. Pour rejouer des réponses dont les adresses
  dépendent du jour, la fraîcheur se juge alors à cette heure.
  `--brut` écrit aussi la réponse telle que le module l'a donnée, avant le bilan.
- `render` demande le dessin à l'application : voir ci-dessous.
- `install` vérifie le plugin (manifeste, fichiers nommés, module wasm jugé), puis le copie dans
  `~/Library/Application Support/Muro/plugins/<id>`. **Il n'approuve jamais** et ne lit ni n'écrit le registre des approbations :
  la personne le fait dans Réglages > Plugins. Tout lien symbolique, à la source ou à l'arrivée, est refusé ; les fichiers
  cachés, `target`, `node_modules` et `__pycache__` ne sont pas copiés. `--forcer` remplace une version installée, sauf celle
  que le catalogue a posée.
- Les messages de ces commandes suivent la langue du système (`LC_ALL`, `LC_MESSAGES`, `LANG`) : français s'il est français,
  anglais sinon ; `--lang fr|en` tranche. Chaque option a son nom anglais (`--template`, `--sizes`, `--response`, `--output`…).

### Le serveur MCP (`mcp`)

`muro-plugin mcp` est un serveur [MCP](https://modelcontextprotocol.io) sur l'entrée et la sortie standard : un agent y trouve le
guide (`guide`) et les gestes (`create_plugin`, `validate_plugin`, `run_plugin`, `render_plugin` qui rend l'image PNG,
`install_plugin`, `list_plugins`). Noms, descriptions et erreurs en anglais.

```sh
claude mcp add --scope user muro -- /Applications/Muro.app/Contents/Helpers/muro-plugin mcp
codex mcp add muro -- /Applications/Muro.app/Contents/Helpers/muro-plugin mcp
```

Il parle la version `2026-07-28` du protocole (chaque requête porte sa version, sans poignée de main) et les versions à
`initialize` jusqu'à `2025-11-25`. **Trois interdits** : il n'approuve jamais un plugin ; il ne lit aucun jeton (ni trousseau, ni
`DASHBOARD_SECRET_…`, que `run` lit pour une personne à son terminal) ; il n'écrit que dans le dossier nommé et dans celui des
plugins (chemin absolu, sans `..`, jamais à travers un lien). L'image d'un aperçu passe par un dossier temporaire retiré
aussitôt. `run_plugin` et `render_plugin` lancent le programme du plugin avec les droits de la personne : c'est à l'agent de
demander l'accord que son hôte prévoit.

### Le mode `--render-plugin` de l'application

```
AtelierDashboard --render-plugin <plugin.json> [--reponse f] [--forme f] [--theme clair|sombre] \
                 [--maintenant epoch] --sortie o.png
```

Un outil, pas un second Dashboard : il lit deux fichiers (le manifeste, une réponse), dessine avec `CartePluginVue`, donc
avec les MÊMES composants que le mur, écrit un PNG (échelle 2, marge de 24 pt) et quitte. Il **ne lance jamais le
plugin**, ne touche ni le registre des approbations ni les préférences, n'ouvre ni fenêtre ni réseau : l'aperçu
n'approuve rien. Sans `--reponse`, il dessine l'état « première lecture ». Avec `--maintenant` (secondes depuis 1970),
on voit comment le plugin se montre quand il se tait. Codes : 64 mauvais appel, 65 manifeste ou réponse refusés, 70
dessin impossible, 73 écriture impossible.

`dashboard-plugin render` cherche d'abord, dans le binaire de l'application, le marqueur
`atelier-dashboard-render-plugin/1` : un Dashboard plus ancien qui ignorerait `--render-plugin` ouvrirait toute
l'application (fenêtre, moteur, réseau) au lieu de dessiner. Le binaire est pris dans `--hote`, sinon
`ATELIER_DASHBOARD_BIN`, sinon l'app qui contient l'outil, sinon `/Applications/Muro.app`, sinon `/Applications/AtelierDashboard.app`.

## Ce qui est prouvé, et comment

- Les mêmes vecteurs d'or côté Swift et côté Rust (contrat, textes, adresses, filtre, fraîcheur).
- Chaque règle de l'exécuteur (`ProcessusPlugin`, `ExecuteurPlugin`) et du filtre d'actions (`FiltreActionsPlugin`) a un
  test qui **échoue quand la règle est altérée** : le banc de mutations (`Scripts/mutations-plugins.py`) modifie le source (un opérateur, une garde, un
  drapeau), rejoue le test visé et exige qu'il rougisse. Les mutations survivantes ont chacune renforcé un test. Trois restent
  vivantes PAR CONSTRUCTION et le banc les dit (`EQUIVALENTES`) : le second avis du filtre lit l'adresse deux fois
  (`URLComponents` puis `URL`), si bien que retirer UNE des deux lectures de l'identifiant ou du port ne change aucun verdict ;
  retirer les deux ensemble est tué par un test.
- La grammaire des lancements (`GrammaireLancementTests`, `FamilleInterpreteursTests`) a **un test rouge par
  contournement** reproduit par la revue du 12/11 (perl `-eCODE` collé, `arch`/`xcrun`/`nohup`, un dossier en guise de
  script, `env` sous un autre nom, l'interpréteur d'un shebang, un argument libre qui porte le nom d'un fichier, un
  script d'ailleurs, un lien comme racine du balayage), plus les tables de la liste fermée prises une à une. Les mutants
  `L01`–`L25` (grammaire), `T02`, `T07`, `T12`, `T13` (copie et réécriture) et `Z01`–`Z07` (balayage : la racine et chaque
  entrée jugées SEULES, par `racineSure` et `entreeRetirable`, avec la couture `uid:`) du banc cassent chacune de ces
  règles et exigent qu'un test rougisse ; la dernière passe les tue toutes. Le banc ne rejoue un fichier visé qu'à partir
  d'un dépôt dont ce fichier est commité : il le restaure par `git checkout` après chaque mutation.
- La contre-revue de 270269e (N1 à N3) a **un test rouge par constat** et trente et un mutants de plus : `V01`–`V10` (le
  `pyvenv.cfg` : chaque site de refus, `lstat`, le dossier et celui du dessus, le realpath, et la règle propre à Python),
  `C01`–`C11` (une copie ou un lien en dur d'un interpréteur installé : l'inode, le tri par la taille, le sha256, chaque route
  vers la forme B, la liste des installés), `H01`–`H10` (les deux plafonds et la règle unique qui décide d'épingler ou de
  copier). Le témoin du `.pth` est REJOUÉ pour de vrai (`lePthTourneVraiment` lance Python sous `-I -E`) : la menace n'est
  pas supposée. Au total 138 mutants : **135 tués, 3 équivalentes dites** (`F07`, `F08`, `F09`). Dernière passe : les 31 neufs
  ET les 41 anciens qui visent les trois fichiers touchés (`LancementIdentifiable`, `EmpreintesPlugin`, `InstantanePlugin`),
  tous tués ; les 66 autres visent des fichiers inchangés (leur dernière passe date du code à 3f0c691).
- La contre-revue de 4c174d4 (N1bis : `<lien>._pth` voisin d'un lien vers un Python listé) a **un test rouge par point**
  (`GrammaireLancementTests`, section « N1bis » ; `InstantanePluginTests` pour la fenêtre de remplacement) et seize mutants
  de plus, `Q01`–`Q16` : le chemin épinglé et écrit dans `argv[0]` est le realpath (formes B, shebang, copie N2), le
  lancement explicite d'un shebang (l'interpréteur réel en tête, l'option du noyau conservée), et la recherche de
  `<exécutable>._pth` et de `pybuilddir.txt` à côté de chaque écriture du chemin (écrit, clé, realpath, `lstat`). Les motifs
  `V01`–`V10` et `C01`–`C06` ont suivi le code (`demarragePythonAutour`, `interpreteurInstalleIdentique` rend l'installé).
  Le témoin est REJOUÉ pour de vrai : le `._pth` du relecteur tourne sous `-I -E` quand on lance le lien, ne tourne pas quand on
  lance le realpath, et bash dit `$BASH` = `/bin/bash` (pas le lien du dossier) pour un montage lancé par `preparer`. Au total
  154 mutants : **151 tués, 3 équivalentes dites** (`F07`, `F08`, `F09`). Dernière passe : les 82 qui visent
  `LancementIdentifiable` et `InstantanePlugin` (les 16 neufs, 27 de N1 à N3, 39 anciens), tous tués, après UN test de
  plus : `Q16` (un lien pendant nommé `pybuilddir.txt`) avait survécu, il est tué par l'ajout de ce cas ; les 72 autres visent
  des fichiers inchangés.
- Les captures des cinq composants dans toutes leurs formes, en clair et en sombre, de l'écran d'approbation et du
  plugin muet : `swift test --filter PluginsSnapshotTests` (fixtures fictives, sortie locale dans `build/snapshots/p4`).
- **Le contrat v2 (phase V1, un commit par paragraphe)** est prouvé par les mêmes moyens, plus quatre :
  - *Les vecteurs d'or sont lus des DEUX côtés, et une garde le vérifie* (`vecteurs_deux_cotes.rs`,
    `VecteursDesDeuxCotesTests`, voir « Le SDK Rust »). Les manifestes v2, la réponse, le filtre d'actions, les adresses et
    les thèmes (68 cas) rendent le même verdict en Rust et en Swift.
  - *Un test rouge par règle neuve, et des mutants pour le prouver* : `E10` (§1.1, une retouche des réglages annule la
    lecture commencée avec les anciennes valeurs), `J01`–`J30` et `E11` (§1.2, jetons : le trousseau, les hôtes, le masque,
    l'en-tête), `K01`–`K36` (§1.3, commandes : méthode, corps, redirections, délai, une seule à la fois), `W01`–`W45`
    (§1.4, thème : 40 mutants, contrastes, plafonds, repli sur l'Atelier, redessin, persistance), `Y01`–`Y62` (§1.5, source de
    musique : décodeur, sonde, panne, commandes, phrases) et `A01`–`A10` (§1.6, titre d'une carte, gestes que le mur
    dessine). Chaque famille a été rejouée dans un arbre jetable, sur un arbre COMMITÉ : celui de son paragraphe, sauf `E08`,
    `E10`, `E11` et `J01`–`J30`, rejoués sur celui de la fin de V1. Les mutants qui visent un fichier retouché ensuite l'ont
    été une seconde fois sur le dernier commit : `Settings.swift` (`W33`–`W39`), `SourceMusique.swift` (`Y40`–`Y43`) et
    `AppModel.swift` (`Y53`–`Y59`). **180 mutants, 180 tués, aucune équivalente déclarée.** Ils ont d'abord laissé survivre
    `K23`, `K33`, `K35`, `E10` et `E11` : chacun a donné un vecteur d'or lu des deux côtés ou un test de plus. Les gestes
    dessinés (`A07`–`A10`) ne sont prouvés que par le rendu : la zone sensible de la barre de progression
    (`allowsHitTesting`) n'a pas de mutant, la commande ignorant de toute façon le geste d'une source qui ne le fait pas
    (`Y53`).
  - *L'Atelier est inchangé par les thèmes en jetons* : le banc `AtelierAvantApresTests` (qui n'utilise que l'API d'avant) pris
    sur le dernier commit AVANT la phase des thèmes (`f1c9333`), puis sur le dernier arbre de V1 : les huit pages (tableau de
    bord, ambiance, agents, serveur, clair et sombre) sont **identiques octet pour octet** (`cmp`).
  - *Les secrets et les commandes ne se testent que sur des FAUX* : un service de trousseau de test
    (un préfixe `.test.` propre aux épreuves), des valeurs fictives, chaque entrée effacée dans un `defer` ; aucune requête
    réelle, aucun jeton réel, aucune lecture de musique lancée.
  - *Ce qui n'est PAS prouvé* : la source « ce qui joue sur le Mac » n'a jamais parlé au vrai `mediaremote-adapter` (non livré
    dans cette version, voir « La source de musique ») : sa lecture, sa commande et sa sonde sont éprouvées contre un
    faux lanceur seulement, d'après le README. La preuve avec une VRAIE lecture (Apple Music, puis Spotify sur ce Mac) reste à
    faire, et demande que la personne lance la musique.
- Les captures de V1 (le formulaire d'un exemplaire, l'approbation avec ses jetons et ses commandes, deux exemplaires, le
  thème Atelier avant et après et un thème fictif, la source de musique sur le mur et dans Réglages) :
  `PluginsV1CapturesTests`, `ReglagesSnapshotTests`, `MusiqueSnapshotTests`, `ThemeCapturesTests` et `AtelierAvantApresTests`
  (fixtures fictives, 1 280 × 720, clair et sombre ; sorties locales sous `build/snapshots/`, jamais publiées avec de vrais
  noms).
- **Le moteur de la future boîte WebAssembly est mesuré, pas supposé** (phase V2, § 2.0 ; banc jetable
  `plugin-sdk/essais/moteur-wasm/`, rejouable par `mesurer.sh`, wasmtime 51.0.0). Sous runtime durci, Cranelift (code natif)
  est tué par le système avec `allow-jit` seul : il faut `allow-unsigned-executable-memory`, qui lève la protection des pages
  pour tout le processus qui exécute le code des autres. L'interpréteur **Pulley ne demande aucune permission** : il est
  retenu pour l'hôte. Son prix, mesuré : un rendu type (25 Ko de JSON lus et mis en forme) en 4 à 5 ms contre 0,13 ms, 30 à 40
  fois plus lent en calcul pur, donc invisible devant l'attente du réseau ; une boucle sans fin est tuée par l'échéance de
  2 s dans les deux moteurs. L'hôte (`crates/dashboard-plugin-hote`) est bâti sur ce choix ; ses bornes sont prouvées par
  `tests/boite.rs` (échéances, annulation, mémoire, pile, imports refusés) et par
  `les_propositions_qui_ouvrent_des_portes_sont_refusees` (fils, exceptions, GC, mémoire 64 bits).
- **La boîte est prouvée de bout en bout, à la demande** : `BOITE_REELLE=1 swift test --filter BoiteReelleTests`, après
  `cargo build --release --locked -p dashboard-plugin-hote --manifest-path plugin-sdk/Cargo.toml` et
  `cargo test --manifest-path plugin-sdk/Cargo.toml -p dashboard-plugin-cli --test exemples_wasm` (qui construit le module
  dans `plugin-sdk/target/tmp/exemples-wasm/`). Le chemin est celui de l'app : manifeste découvert, approbation, copie
  privée du module, VRAI hôte Rust, VRAI module Home Assistant, lecture jugée et envoyée par l'app vers un faux Home
  Assistant en boucle locale (jeton fictif, trousseau de test). Mesuré le 25/11 : la lampe lue (« 63 % », un objet
  pilotable confronté aux commandes du manifeste), UNE requête `GET /api/states/light.salon` portant `Bearer <jeton>`, le
  jeton absent de la réponse ; un 401 rend la phrase du module avec « 401 », sans le jeton ; dix lancements de l'hôte et
  vingt rendus laissent les descripteurs de l'app à 18 → 18. Aucun vrai Home Assistant n'est joint.
