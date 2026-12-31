# MuseTerm

[Site officiel](https://museterm.app/) · [Installation sur Mac (en anglais)](https://museterm.app/help-start.html) · [Voir la démonstration](https://museterm.app/terminal-handoff.html)

```sh
brew install --cask niuwoai/tap/museterm
```

[English](README.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [Español](README.es.md) | **Français**

**Un terminal macOS conçu pour l'ère de l'IA — raccourcis d'enregistrement rapide, gestion multi-harness, aide aux commandes par double appui sur Control, tunnelisation de sessions, et mises à jour du runtime sans interruption, le tout dans une seule app native.**

MuseTerm est un terminal multi-onglets macOS léger et rapide, construit avec SwiftUI et propulsé par SwiftTerm. Ce n'est pas un simple émulateur de terminal supplémentaire : lorsque vous gérez plusieurs agents IA, sautez entre plusieurs serveurs et passez d'opérations répétitives à des commandes ponctuelles, MuseTerm supprime un à un les points de friction qui vous ralentissent réellement.

## Aperçu vidéo

[![Aperçu vidéo MuseTerm : votre terminal symbiotique avec l'IA](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP-poster.jpg)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)

Cliquez sur la vignette ci-dessus ou lisez directement : **[Regarder la vidéo d'introduction HD d'1 minute (1080p MP4)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)**

- `00:00` Introduction : MuseTerm · Votre terminal symbiotique avec l'IA
- `00:09` **01 Orchestration MCP** : confiez un onglet terminal authentifié à l'IA avec verrouillage de saisie et reprise manuelle en un clic
- `00:37` **02 Continuité mobile** : associez Android WillDeep à votre Mac par QR code pour afficher et contrôler les terminaux depuis votre téléphone
- `00:54` **03 Boîte à outils d'exploitation** : transferts de fichiers `rz/sz` intégrés et opérations de session dans la barre latérale
- `01:04` Obtenir MuseTerm

## Fonctionnalités clés

### 1. Raccourcis d'enregistrement rapide + transfert rz/sz + tunnelisation de sessions

Trois choses ralentissent constamment le développement et l'exploitation quotidiens : ressaisir des commandes répétitives, peiner à transférer des fichiers et atteindre des services enfouis au plus profond des réseaux privés.

- **Raccourcis terminal enregistrés** : enregistrez la saisie directement depuis votre terminal actuel et relancez-la en un clic en préservant le timing d'origine. Prend en charge la vérification Touch ID, l'interdiction de rejeu par l'IA, l'édition JSON et le regroupement par tags. Les saisies sensibles sont chiffrées en AES-GCM, et les fichiers JSON ne stockent que des références.
- **Transfert de fichiers rz/sz** : téléchargez et uploadez directement depuis la barre latérale, avec vérification automatique des dépendances `lrzsz` distantes et progression du transfert en direct. Ne perdez plus jamais votre flux parce que `lrzsz` n'était pas installé.
- **Tunnelisation de sessions** : après avoir manuellement sauté via SSH sur deux ou trois machines bastion, transférez un port local `127.0.0.1` vers MySQL, PostgreSQL, Redis ou tout service TCP du réseau interne le plus profond en un clic. Téléverse automatiquement un helper statique Go en premier, avec repli sur Python 3. L'inspecteur du côté droit affiche les routes en direct, le trafic et les connexions actives.

![Interface principale de MuseTerm : barre latérale projet et terminal](docs/media/museterm-overview.png)

### 2. Gestion unifiée multi-harness / agents de codage

Lorsque vous exécutez simultanément Claude Code, Codex et WillDeep, quel onglet exécute quoi, quel état a chaque agent et qui attend votre saisie ? La barre latérale de MuseTerm répond à tout cela d'un coup d'œil.

- **Identité d'agent en direct dans la barre latérale gauche** : icônes de marque et badges d'état en cours d'exécution/en attente/terminé, avec les noms complets et les détails de détection au survol. Les lignes d'onglets affichent également des badges de shell courts (`zsh`/`bash`/`fish`) et des tags d'environnement (`DEV`/`STG`/`PROD`).
- **Titres de session clairs d'un coup d'œil** : les onglets locaux affichent le nom du répertoire courant, les onglets SSH conservent `utilisateur@hôte`, et les noms de tâches d'agent apparaissent au survol.
- **Ne manquez jamais les alertes en attente** : lorsqu'un agent a besoin d'une réponse ou d'une approbation, les points rouges de la barre latérale sont synchronisés avec les notifications. Les invites consultées restent visibles jusqu'à ce que vous repreniez explicitement le travail au lieu de disparaître après un coup d'œil rapide. Les échecs de commandes, les tâches longues terminées et les fins de processus sont agrégés dans la même liste. [Événements de session et intégration des agents](docs/AGENT_STATE_EVENTS.md)

### 3. Contrôle de terminal mobile et continuité de session inter-onglets

Connectez une application Android WillDeep appairée compatible à MuseTerm sur votre Mac via Internet ou LAN, affichant chaque terminal et l'état des agents avec un modèle épuré « 1 onglet = 1 session ».

- **Affichage et basculement inter-onglets** : choisissez quel onglet regarder et avec quelle session continuer à discuter directement depuis votre téléphone — pas besoin de rester collé à votre bureau.
- **Contrôle en langage naturel** : après avoir activé **Autoriser la création d'onglets de terminal** et **Autoriser le contrôle des onglets de terminal** sur la carte de votre appareil Mac, votre téléphone peut ouvrir de nouveaux onglets shell locaux via le hub WillDeep et les contrôler en langage naturel (changer de répertoires, lancer `agy` / `codex` / `claude` / `willdeep`, et continuer la conversation).
- **Isolation des autorisations par appareil** : la saisie du terminal et la création d'onglets ne sont jamais accordées automatiquement par simple scan de QR code ; le coffre-fort de secrets, les raccourcis, les lanceurs de profils SSH et les événements souris restent isolés. Les autorisations LAN héritées de visualisation, d'envoi et de création restent autorisées indépendamment par appareil sur le Mac.

Sur votre Mac, vous pouvez également détacher n'importe quel onglet en cours d'exécution dans un **panneau flottant sans bordure** tout en gardant le processus actif — épinglez-le au premier plan, réintégrez-le dans la fenêtre principale, ou fermez-le. Surveillez la sortie de construction dans un coin tout en discutant avec un agent sans encombrier une seule fenêtre.

[Guide d'accès mobile](docs/MOBILE_LAN_CONTINUATION.md)

### 4. Double appui sur Control : aide aux commandes IA instantanée

Double-appuyez sur `Control` dans n'importe quel terminal pour faire apparaître la barre d'aide IA en bas. Décrivez ce que vous souhaitez en langage simple, et MuseTerm utilise votre répertoire courant, la cible SSH, l'utilisateur et le contexte du shell pour suggérer jusqu'à deux commandes prêtes à insérer.

Par exemple, tapez « trouver les fichiers plus grands que 20 Mo » et obtenez la commande `find` correspondante avec une explication et un niveau de risque. Cliquer sur **Remplir le terminal actuel** n'écrit que le texte sans appuyer sur Entrée — l'exécution reste toujours entre vos mains. Vous pouvez basculer le raccourci vers la double appui sur `Shift` ou le désactiver dans **Réglages › Comportement**.

### 5. Contrôle de terminal par IA : vous vous connectez, l'IA exécute

Via MCP, les agents IA peuvent lire la sortie du terminal, prendre le contrôle d'un onglet spécifique et exécuter des commandes — tandis que tout reste **100 % visible** dans MuseTerm.

Flux de travail typique : vous vous connectez en SSH à un serveur, et un agent IA déploie, exécute des tests ou inspecte les journaux dans ce même onglet. Lorsqu'une invite password ou une confirmation à haut risque survient, l'IA rend le contrôle — ou vous cliquez sur **Déverrouiller et reprendre la main** à tout moment. Le déverrouillage ne reprend que la saisie clavier et ne tue jamais les commandes en cours.

- **Verrouillage de saisie visible pendant la reprise**, empêchant la collision entre frappes humaines et saisie IA
- **L'IA peut volontairement libérer le contrôle**, et vous pouvez déverrouiller manuellement à tout moment
- **Libération automatique après 120 secondes d'inactivité**, avec renouvellement du bail pour les tâches longues
- **L'écriture est désactivée par défaut**, nécessitant un appairage Keychain par client révocable à tout moment
- **Toutes les opérations sont journalisées localement** avec les permissions de fichier `0600`

Voir [Partager un terminal avec l'IA](#partager-un-terminal-avec-lia) ci-dessous pour les détails de configuration.

### 6. Gestion des secrets intégrée : l'IA ne voit jamais le texte en clair

MuseTerm inclut une gestion des secrets intégrée pour que **les modèles ne reçoivent jamais de secrets gérés en texte en clair**.

- **Générer et stocker** : générez ou importez des secrets dans **Réglages › Automatisation › Secrets**. Les valeurs sont stockées dans un trousseau macOS Data Protection isolé avec synchronisation désactivée, accessible uniquement sur cet appareil.
- **Isolation par référence** : les secrets sont référencés sous la forme `muse-secret-ref:<uuid>`. Les outils CLI et MCP ne peuvent obtenir que des références, et aucun outil ne peut échanger une référence contre du texte en clair. L'IA ne reçoit jamais qu'une poignée de référence, jamais l'identifiant lui-même.
- **Interception d'écriture** : les points d'entrée d'écriture standard du terminal et MCP inspectent les charges avant de les valider ; les identifiants en texte en clair soupçonnés sont rejetés sans répercuter la valeur d'origine.
- **Lectures masquées** : les instantanés d'écran et les sorties de commandes passent par une projection de masquage avant d'atteindre la couche d'outils IA, masquant les jetons courants, clés d'API, identifiants d'URL et blocs de clés privées.

[Frontières de lecture/écriture des secrets](docs/MUSETERM_SECRET_BOUNDARY.md)

### 7. UI et Runtime découplés : des mises à jour sans interruption qui gardent chaque onglet en vie

Mettre à niveau un terminal ordinaire impose un redémarrage complet de l'app — anéantissant les constructions à moitié terminées, les chaînes de saut SSH longues et les agents IA actifs. MuseTerm sépare proprement **l'UI frontend** du **démon d'arrière-plan terminal runtime** :

- **Le Runtime héberge les sessions indépendamment** : les PTYs de terminal, shells locaux, connexions SSH et tâches en cours sont tous possédés par le processus d'arrière-plan autonome `museterm-runtime`, indépendant du cycle de vie de la fenêtre UI.
- **Mettre à niveau l'UI sans toucher au cœur** : la mise à niveau de MuseTerm ne remplace que l'app frontend sans forcer la fermeture ni le redémarrage du runtime d'arrière-plan actif pour aligner les versions.
- **Relancer et se reconnecter sans coutures** : quittez et rouvrez l'app mise à jour, et chaque onglet, disposition en division, contexte de défilement, session SSH et agent actif est exactement là où vous l'avez laissé. Les processus ne se terminent que lorsque vous fermez explicitement un onglet ou un volet divisé.

[Guide de mise à niveau et de persistance des sessions](docs/UPGRADING_QTERM_RUNTIME.md)

## Partager un terminal avec l'IA

Connectez des outils IA comme Claude Code via MCP pour lire le contenu du terminal, prendre le contrôle d'un onglet désigné et exécuter des commandes. Chaque action est visible dans MuseTerm, et vous pouvez cliquer sur **Déverrouiller et reprendre la main** à tout moment pour reprendre le clavier.

![Le MCP prend le contrôle d'un terminal, exécute des tests et rend le contrôle après déverrouillage manuel](docs/media/mcp-ai-takeover.gif)

Séquence de démo : **Reprise du terminal cible → Exécution de tests Ruby d'exemple → Déverrouillage manuel → Reprise de la saisie**. Ce GIF a été converti à partir d'un enregistrement réel de fenêtre d'app piloté par script via le pont d'outils MCP intégré ; aucun modèle n'a été invoqué et aucune réponse de Claude Code n'a été simulée. [Voir le MP4](docs/media/mcp-ai-takeover.mp4) · [Notes sur les médias](docs/media/README.md)

![État de reprise par l'IA et bouton de déverrouillage manuel](docs/media/ai-input-lock.png)

Pendant que le terminal est contrôlé par l'IA, il affiche un verrouillage de saisie pour que les frappes humaines et la saisie IA ne se percutent jamais. Le déverrouillage ne reprend que le contrôle de la saisie sans interrompre les commandes en cours, et l'IA peut aussi libérer le contrôle de sa propre initiative.

### Connecter Claude Code

1. Ouvrez **Réglages → MCP et ligne de commande** dans MuseTerm et cliquez sur **Installer la CLI**.
2. Enregistrez le serveur MCP dans votre terminal :

    ```bash
    claude mcp add --transport stdio --scope user museterm -- "$HOME/.local/bin/museterm" mcp
    ```

3. Exécutez `/mcp` dans Claude Code pour vérifier que `museterm` est connecté. `--scope user` rend le serveur disponible pour tous les projets de votre compte utilisateur.
4. Pour autoriser l'IA à envoyer la saisie du terminal, activez **Autoriser les clients appairés à écrire** sur la même page de réglages MuseTerm, puis cliquez sur **Appairer la CLI museterm**.

Exemple d'invite que vous pouvez donner à Claude Code :

> En utilisant le MCP MuseTerm, listez d'abord les onglets et lisez le terminal de démo. Une fois confirmé, prenez le contrôle de cet onglet, exécutez `pwd` et `git status --short`, lisez la sortie, puis libérez le contrôle. Ne touchez à aucun autre onglet.

Le flux de travail MCP standard est `help` → `list_tabs` → `read_screen` → `takeover_tab` → `send_text` / `send_key` → `release_tab`. La reprise et les opérations ultérieures doivent référencer le même UUID d'onglet explicite au sein de la même connexion MCP. Pour les tâches longues, appelez `renew_tab_control` pour étendre le bail ; le contrôle est libéré automatiquement après 120 secondes sans saisie ou renouvellement réussi.

Pour interagir avec des TUI activant la souris, appelez `send_mouse(tab, colonne, ligne, bouton)` après avoir pris le contrôle d'un onglet. `colonne` et `ligne` sont des coordonnées de cellule de terminal basées sur 1, et `bouton` peut être `left`, `middle` ou `right` (par défaut `left`). Le TUI cible doit avoir le suivi de souris activé, et **Réglages → Comportement → Transmettre le rapport de souris** doit être activé dans MuseTerm. L'encodage X10 prend en charge jusqu'à la colonne/ligne 223 et renvoie une erreur explicite si dépassé ; le mode SGR-pixel envoie des coordonnées de pixels centrées sur la cellule cible. Cet outil envoie les rapports de souris du terminal et ne déplace ni ne clique sur le curseur système macOS.

D'autres clients MCP compatibles stdio peuvent également configurer `$HOME/.local/bin/museterm` comme commande avec `mcp` comme argument. Pour les détails sur le statut des agents et les éléments en attente, voir [Événements de session et intégration des agents](docs/AGENT_STATE_EVENTS.md).

## Capacités principales

- **Terminal multi-onglets** : raccourcis clavier pour créer, changer et fermer des onglets ; sautez directement avec `Cmd+1` à `Cmd+9`, ou parcourez avec `Cmd+Shift+[` / `]`.
- **Regroupement par projet et volets divisés** : divisions horizontales/verticales avec focus indépendant, ratios redimensionnables, déplacement et restauration ; largeur de barre latérale redimensionnable (`220–420pt`) enregistrée automatiquement.
- **UI et Runtime découplés (mises à jour sans interruption)** : les PTYs de terminal sont hébergés par un runtime d'arrière-plan indépendant ; la mise à niveau de l'UI ne redémarre pas le cœur, préservant tous les onglets, divisions et sessions entre les relancements. Le statut natif WillDeep, les éléments en attente et les attentes CLI/MCP partagent la même identité de session.
- **Images inline natives** : Kitty Graphics Protocol, iTerm2 Inline Images et Sixel, avec budgets de cache configurables par onglet.
- **Aperçu image et Markdown dans la barre latérale** : fenêtre d'aperçu autonome, zoom, basculement source, et points d'entrée `museterm preview` / MCP. [Guide d'aperçu](docs/MEDIA_PREVIEW.md)
- **Gestionnaire d'hôtes SSH** : hôtes de saut multi-sauts, clés par hôte, et commandes de démarrage après connexion ; importe les entrées `Host` de `~/.ssh/config` avec expansion `Include` et correspondance `glob`.
- **Panneaux de terminal flottants** : détachez n'importe quel onglet en cours dans un panneau flottant sans bordure avec persistance de processus en direct — épinglé au premier plan, retour à la fenêtre principale, ou fermé.
- **Recherche de commandes et diagnostics** : blocs de commandes structurés, première ligne de diagnostic pour les commandes échouées, jetons de filtre comme `risk:dangerous`, et Explication IA.
- **Panneau Tâches et ports** : scanneur de ports d'écoute locaux, recherche de processus, inspection de PID, et actions d'insertion rapide pour les scans de ports, listes de processus, `SIGTERM` et `SIGKILL`.
- **Aide aux commandes IA en langage naturel** : double-appuyez sur `Control` dans n'importe quel terminal pour faire apparaître la barre de saisie inférieure ; décrivez les objectifs en langage simple (p. ex., « trouver les fichiers plus grands que 20 Mo ») pour générer des candidats de commande avec contexte, explications et niveaux de risque — remplis sans exécution automatique.
- **Export et rejeu de runbook** : transformez les blocs de commandes en Markdown, générez des scripts de rejeu paramétrés, masquez les sorties sensibles, et confirmez étape par étape.
- **40 thèmes** : Catppuccin, Tokyo Night, Rosé Pine, Gruvbox, et plus, avec palettes ANSI 16 couleurs synchronisées.
- **Garde-fous de sécurité** : confirmation de collage multi-lignes, règles de commandes dangereuses, et menu de sélection au clic droit (Copier / Échap / Explication IA).
- **CLI / pont d'outils MCP** : lecture seule par défaut ; les écritures nécessitent un appairage Keychain par client. Prise en charge AppleScript pour les opérations d'onglets et l'exécution synchrone.
- **Mises à jour automatiques** : appcast signé Sparkle 2.

## Exécution locale

1. Ouvrez `museterm.xcodeproj`
2. Sélectionnez le schéma `museterm`
3. Exécutez dans Xcode

## Opérations courantes

Si vous avez coché **Ne plus demander** lors de la fermeture d'un onglet en cours, macOS enregistre cette préférence localement. Pour restaurer la boîte de dialogue de confirmation de fermeture, exécutez :

```bash
defaults delete im.some.museterm terminal.skipRunningTabCloseConfirmation
```

## Version

Version actuelle : `v1.274.4`

Pour passer des anciennes versions et préserver les sessions actives, voir le [Guide de mise à niveau](docs/UPGRADING_QTERM_RUNTIME.md).

Pour les événements de session, le statut des agents, l'agrégation des éléments en attente et les attentes conditionnelles CLI/MCP, voir [Événements de session et intégration des agents](docs/AGENT_STATE_EVENTS.md).
