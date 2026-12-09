<h1 align="center">
  <img src="design/icon-mac.png" alt="TagSync" width="128"><br>
  TagSync
</h1>

<p align="center">
  Parcours ta bibliothèque Rekordbox, écoute, tague et prépare tes sets.<br>
  Tout est écrit dans Rekordbox, avec une sauvegarde avant chaque écriture.
</p>

<p align="center">
  <a href="https://github.com/guillaume-requena/TagSync/releases/latest/download/TagSync.dmg">
    <img src="https://img.shields.io/badge/T%C3%A9l%C3%A9charger-pour%20macOS-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Télécharger pour macOS" height="44">
  </a>
</p>

TagSync est une app Mac pour parcourir ta bibliothèque Rekordbox, écouter tes morceaux,
les taguer (My Tags, label, note) et préparer tes sets, qui apparaissent ensuite dans Rekordbox.
Une app iPhone existe aussi, en option, pour taguer depuis ton téléphone.

---

## Installation

**Il te faut :**
- un Mac avec une puce Apple (M1 ou plus récent)
- **macOS 26** ou plus récent
- **Rekordbox 6 ou 7**, ouvert au moins une fois sur ce Mac (pour que ta bibliothèque existe)

Rien d'autre à installer : pas de Python, rien à configurer.

### 1. Télécharger et installer

Clique sur **Télécharger pour macOS** ci-dessus, ouvre `TagSync.dmg` et glisse **TagSync**
sur le dossier **Applications**. Éjecte ensuite le DMG.

> [!IMPORTANT]
> TagSync ne passe pas par l'App Store (pas de compte développeur Apple payant), donc au
> premier lancement macOS dit qu'il vient d'un « développeur non identifié ». C'est normal.
> Il faut l'autoriser **une seule fois**, avec l'une des deux méthodes ci-dessous.

### 2. Autoriser TagSync (une seule fois)

#### Méthode conseillée : le Terminal (marche à tous les coups)

Une fois TagSync dans Applications, ouvre l'app **Terminal**, colle cette ligne et appuie sur Entrée :

```bash
xattr -dr com.apple.quarantine /Applications/TagSync.app
```

Ensuite, ouvre TagSync normalement depuis Applications.

#### Autre méthode : Réglages Système

> [!NOTE]
> Ça ne marche pas chez tout le monde. Si besoin, utilise la méthode Terminal ci-dessus.

1. Ouvre TagSync depuis Applications : un message de sécurité s'affiche.
2. Clique **OK** (ou **Terminé**).
3. Ouvre **Réglages Système › Confidentialité et sécurité**.
4. Tout en bas, à côté de « TagSync a été bloqué », clique **Ouvrir quand même**.
5. Confirme avec ton mot de passe (ou Touch ID).

> [!TIP]
> Ouvre toujours TagSync depuis **Applications**, pas depuis le DMG ni Téléchargements :
> l'app te le rappellera sinon.

---

## Premier lancement

TagSync lit ta bibliothèque Rekordbox tout seul : le premier chargement peut prendre
quelques secondes.

- Si macOS demande que **python3** contrôle **Musique**, tu peux accepter
  (TagSync garde alors l'app Musique à jour quand tu renommes un morceau) ou refuser :
  l'app marche sans.
- Ouvre les réglages avec **⌘,** pour la suite.

### Réglages

- **Tags** : chaque section de tags de TagSync est reliée à une catégorie My Tag de ton
  Rekordbox. Choisis-les une fois au début. Tu peux renommer, ajouter ou fusionner des tags.
- **Labels** : ta liste de labels, proposée quand tu choisis le label d'un morceau.
  Le bouton « Ajouter les labels de ma bibliothèque » la remplit à partir de Rekordbox.
- **Apparence** : thème de l'app.
- **iPhone** : le code pour connecter l'app iPhone (voir plus bas).

---

## Au quotidien

- **Parcourir** : Morceaux, Ajouts récents, Hors playlists, tes playlists Rekordbox,
  tes artistes, albums, genres et labels. La barre de filtres combine tags, BPM et
  tonalités compatibles avec le morceau en cours.
- **Écouter** : double-clique un morceau. La forme d'onde en bas permet de te déplacer.
- **Taguer** : sélectionne un ou plusieurs morceaux et ouvre le panneau **Infos**.
- **Préparer un set** : « Nouveau set » dans la barre latérale, puis glisse des morceaux
  dedans. Tes sets apparaissent dans Rekordbox, dans le dossier « TagSync ».

### Quand c'est écrit dans Rekordbox ?

Rekordbox ne supporte pas qu'on modifie sa bibliothèque pendant qu'il tourne. Donc :

- **Rekordbox fermé** : tes changements sont écrits au bout de quelques secondes.
- **Rekordbox ouvert** : ils attendent, et sont écrits dès que tu le quittes.

L'icône TagSync dans la barre des menus montre ce qui est en attente.
Avant chaque écriture, TagSync fait une copie de ta bibliothèque (les 10 dernières sont gardées).

### Ta clé USB

Branche ta clé Rekordbox : un symbole de clé apparaît à droite de « Rekordbox », dans la
barre latérale. Clique dessus pour comparer la clé à ta bibliothèque :

- **En orange** : les playlists (et leurs dossiers) qui sont sur la clé.
- **🔄** : la playlist n'a pas les mêmes morceaux sur la clé. Clique dessus pour voir
  lesquels exporter, lesquels ne sont que sur la clé, et ceux qui ont juste été renommés.
  Sur un dossier, le 🔄 ouvre un onglet par playlist à mettre à jour.
- Après un export depuis Rekordbox, **« Relire la clé »** dans cette fenêtre vérifie que
  c'est réglé.

TagSync lit la base que lisent les XDJ et les CDJ, et n'écrit jamais sur la clé :
c'est Rekordbox qui exporte. Une copie est gardée, donc tu vois tes playlists même
clé débranchée (le ⓘ donne la date du dernier branchement).

---

## App iPhone (en option)

L'app iPhone n'est pas sur l'App Store : elle s'installe depuis Xcode, il faut me demander.

Pour la connecter :

1. Le Mac et l'iPhone sont sur le **même Wi-Fi**, et TagSync est installé sur le Mac.
2. Sur le Mac : **TagSync › Réglages › iPhone**, copie le code.
3. Sur l'iPhone : onglet **Sync**, colle le code dans **Token**. C'est à faire une seule fois.

L'iPhone trouve le Mac tout seul sur le réseau, pas besoin d'adresse IP.

---

## Questions fréquentes

**Il manque des morceaux.**
Seuls les morceaux qui sont des fichiers sur ton Mac apparaissent. Les morceaux en
streaming dans Rekordbox (SoundCloud, Beatport, Tidal…) ne sont pas affichés.

**Il faut utiliser l'app Musique (iTunes) ?**
Non. TagSync lit Rekordbox. Si tu as l'app Musique, TagSync la garde à jour, sinon il s'en passe.
L'app iPhone, elle, a besoin de tes morceaux dans Musique.

**« Rekordbox introuvable ».**
Ouvre Rekordbox une fois pour qu'il crée ta bibliothèque, puis clique « Réessayer ».

**« Pont TagSync injoignable ».**
Quitte et rouvre TagSync. Si ça continue, envoie-moi le fichier
`~/Library/Logs/TagSync/bridge.log` (dans le Finder : **Aller › Aller au dossier…**, colle le chemin).

**Où sont mes données TagSync ?**
Dans `~/Library/Application Support/TagSync/data` : réglages, historique et
sauvegardes de ta bibliothèque Rekordbox (`backups/`).

**Mettre à jour TagSync.**
Quitte TagSync, télécharge la nouvelle version et remplace l'ancienne dans Applications,
puis refais l'étape 2 (la commande Terminal). Tes réglages sont gardés.

**Désinstaller.**
Mets TagSync à la corbeille. Pour tout enlever, supprime aussi
`~/Library/Application Support/TagSync`, `~/Library/Logs/TagSync` et
`~/Library/LaunchAgents/com.tagsync.bridge.plist`.

---

Pour les développeurs : voir [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
