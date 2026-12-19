# Lab DataOps Azure : Terraform + ADLS Gen2 + Databricks + Unity Catalog

![Terraform](https://img.shields.io/badge/Terraform-%3E%3D1.6-7B42BC?logo=terraform)
![Azure](https://img.shields.io/badge/Azure-ADLS%20Gen2%20%7C%20Databricks-0078D4?logo=microsoftazure)
![Databricks](https://img.shields.io/badge/Databricks-Unity%20Catalog-FF3621?logo=databricks)
![CI](https://github.com/Vanloukdom/azure-databricks-unity-catalog-lab/actions/workflows/terraform-ci.yml/badge.svg)

Ce lab prépare de bout en bout, **entièrement en Infrastructure as Code**, une plateforme Big Data Azure prête à être exploitée :

- un **Data Lake ADLS Gen2** ;
- un **workspace Azure Databricks Premium** ;
- une **gouvernance Unity Catalog** (credential, external location, catalogue, schémas médaillon, droits d'accès) ;
- un **cluster encadré par une cluster policy** (coûts et sécurité maîtrisés) ;
- un **job planifié** qui exécute un pipeline bronze → silver → gold avec contrôles de qualité ;
- la **supervision** (logs de diagnostic vers Log Analytics, requêtes KQL, budget avec alertes) ;
- un **state Terraform distant** dans Azure Storage, verrouillé automatiquement ;
- une **CI GitHub Actions** (fmt, validate, tflint, checkov) ;
- un **déploiement continu** de l'infrastructure : `plan` commenté sur chaque PR, `apply` après approbation, authentification **OIDC sans aucun secret**.

L'objectif est de reproduire le quotidien d'un **ingénieur Ops / DataOps** : rendre des services data *déployables, administrables et supervisables*, puis les transmettre à l'exploitation.

---

## Résultats obtenus

Le lab a été déployé de bout en bout le 20/12/2026 sur un abonnement Azure. Les captures ci-dessous montrent le résultat, de l'Infrastructure as Code jusqu'aux données exploitées.

### Unity Catalog déployé par Terraform

La couche `02-databricks-uc` crée en un seul `terraform apply` 13 ressources : storage credential, external location, catalogue `lab_dataops`, schémas médaillon, volume, droits d'accès et job.

![terraform apply de la couche 02-databricks-uc](docs/images/01-terraform-apply-unity-catalog.png)

### Architecture médaillon dans Unity Catalog

Le catalogue `lab_dataops` et ses schémas `bronze`, `silver` et `gold`, tous déclarés dans le code.

![Catalogue lab_dataops et schémas médaillon dans Catalog Explorer](docs/images/02-catalog-explorer-medaillon.png)

### Pipeline exécuté avec succès

Le job `job-lab_dataops-pipeline-nyctaxi`, créé par Terraform, traite les données de bronze à gold en 52 secondes, contrôles de qualité compris. Unity Catalog trace automatiquement le lignage des tables lues et écrites.

![Exécution réussie du job pipeline_medaillon](docs/images/03-job-pipeline-succeeded.png)

### Données gold exploitables

La table `lab_dataops.gold.daily_kpis` contient les KPI quotidiens (nombre de courses, chiffre d'affaires, distance et durée moyennes), interrogés depuis le SQL Editor avec un SQL Warehouse serverless.

![Requête sur lab_dataops.gold.daily_kpis](docs/images/04-requete-gold-daily-kpis.png)

### Gouvernance des accès vérifiée

`SHOW GRANTS` confirme le modèle déclaré dans `grants.tf` : tous les droits pour le propriétaire sur le catalogue, et la lecture seule (`SELECT`) sur le schéma `gold` pour `account users`.

![Résultat de SHOW GRANTS sur le catalogue et le schéma gold](docs/images/05-gouvernance-grants.png)

### Notebook publié par Terraform

Le notebook du pipeline est déployé par Terraform dans le workspace (dossier `lab-dataops/`), sans aucune copie manuelle.

![Notebook du pipeline dans le workspace Databricks](docs/images/06-workspace-notebook.png)

---

## Sommaire

0. [Résultats obtenus](#résultats-obtenus)
1. [Architecture](#1-architecture)
2. [Structure du dépôt](#2-structure-du-dépôt)
3. [Prérequis](#3-prérequis)
4. [Coûts et garde-fous](#4-coûts-et-garde-fous)
5. [Déploiement pas à pas](#5-déploiement-pas-à-pas)
6. [Vérifier la gouvernance Unity Catalog](#6-vérifier-la-gouvernance-unity-catalog)
7. [Supervision](#7-supervision)
8. [Intégration continue](#8-intégration-continue)
   - [8 bis. Déploiement continu avec OIDC](#8-bis-déploiement-continu-avec-oidc)
9. [Tout détruire](#9-tout-détruire)
10. [Dépannage](#10-dépannage)
11. [Correspondance AWS ↔ Azure](#11-correspondance-aws--azure)
12. [Choix techniques expliqués](#12-choix-techniques-expliqués)
13. [Pistes d'amélioration](#13-pistes-damélioration)

---

## 1. Architecture

```mermaid
flowchart LR
    subgraph RG["Groupe de ressources rg-dataops-dev"]
        direction LR
        ADLS[("ADLS Gen2<br/>conteneur unity-catalog")]
        AC["Access Connector<br/>(identité managée)"]
        DBW["Workspace Databricks<br/>Premium"]
        LAW["Log Analytics"]
        BUD["Budget + alertes e-mail"]
    end

    AC -- "Storage Blob Data Contributor" --> ADLS
    DBW -- "logs de diagnostic" --> LAW

    subgraph UC["Unity Catalog (dans le workspace)"]
        SC["Storage credential"] --> EL["External location<br/>abfss://..."]
        EL --> CAT["Catalogue lab_dataops"]
        CAT --> B["bronze"] & S["silver"] & G["gold"]
        B --> VOL["Volume landing"]
    end

    SC -. "utilise" .-> AC
    EL -. "pointe vers" .-> ADLS

    subgraph COMPUTE["Exécution"]
        POL["Cluster policy"] --> CL["Cluster mono-nœud"]
        CL --> JOB["Job planifié<br/>pipeline_nyctaxi"]
    end

    JOB -- "écrit les tables" --> CAT
```

Le déploiement se fait en **deux couches Terraform indépendantes** :

| Couche | Dossier | Provider | Contenu |
|---|---|---|---|
| 01 | `terraform/01-azure-infra` | `azurerm` | Ressources Azure : RG, ADLS Gen2, workspace, Access Connector, RBAC, Log Analytics, budget |
| 02 | `terraform/02-databricks-uc` | `databricks` | Objets dans le workspace : Unity Catalog, droits, policy, cluster, notebook, job |

> **Pourquoi deux couches ?** Le provider `databricks` a besoin de l'URL d'un workspace qui n'existe pas encore au moment du premier `plan`. Séparer les couches évite ce problème de dépendance. Cela découpe aussi les responsabilités (équipe infra / équipe plateforme data) et réduit le *blast radius* : casser un droit Unity Catalog ne peut pas détruire le Data Lake.

---

## 2. Structure du dépôt

```
.
├── .github/workflows/
│   ├── terraform-ci.yml                 # CI : fmt, validate, tflint, checkov
│   └── terraform-cd.yml                 # CD : plan sur PR, apply après approbation (OIDC)
├── .tflint.hcl
├── Makefile                             # Raccourcis : make bootstrap, make infra, make uc, make destroy...
├── docs/
│   ├── governance_checks.sql            # Requêtes SQL de vérification Unity Catalog
│   └── log_analytics_queries.kql        # Requêtes KQL de supervision
├── notebooks/
│   └── pipeline_nyctaxi.py              # Pipeline bronze → silver → gold
├── scripts/
│   ├── bootstrap-tfstate.sh             # Crée le stockage du state distant + backend.hcl
│   └── setup-github-oidc.sh             # Crée l'identité OIDC GitHub -> Azure
└── terraform/
    ├── 01-azure-infra/
    │   ├── versions.tf                  # Providers + backend azurerm
    │   ├── variables.tf
    │   ├── main.tf                      # Nommage + groupe de ressources
    │   ├── storage.tf                   # ADLS Gen2 + conteneur
    │   ├── databricks.tf                # Workspace + Access Connector + RBAC
    │   ├── monitoring.tf                # Log Analytics + diagnostic + budget
    │   ├── outputs.tf
    │   ├── backend.hcl.example          # backend.hcl réel généré par le script
    │   └── terraform.tfvars.example
    └── 02-databricks-uc/
        ├── versions.tf                  # Provider Databricks + backend + lecture du state 01
        ├── variables.tf
        ├── unity_catalog.tf             # Credential, external location, catalogue, schémas, volume
        ├── grants.tf                    # Droits d'accès
        ├── compute.tf                   # Cluster policy + cluster
        ├── jobs.tf                      # Notebook + job planifié
        ├── outputs.tf
        ├── backend.hcl.example
        └── terraform.tfvars.example
```

---

## 3. Prérequis

| Outil | Version | Vérification |
|---|---|---|
| Abonnement Azure | **Paiement à l'utilisation** recommandé (voir encadré) | `az account show` |
| Azure CLI | ≥ 2.60 | `az version` |
| Terraform | ≥ 1.6 | `terraform version` |
| Git | — | `git --version` |
| Databricks CLI *(optionnel)* | ≥ 0.200 | `databricks --version` |
| make *(optionnel)* | — | `make --version` |

**Droits Azure nécessaires** : `Owner` sur l'abonnement, ou `Contributor` + `User Access Administrator`. Le second rôle est indispensable car Terraform crée une **attribution de rôle** (RBAC).

> ⚠️ **Compte Azure gratuit** : son quota est limité (souvent 4 vCPU par région) et il ne permet pas toujours de lancer un cluster Databricks. Si le cluster refuse de démarrer, passez l'abonnement en paiement à l'utilisation (vous gardez le crédit offert) ou demandez une hausse de quota.

---

## 4. Coûts et garde-fous

Le lab est conçu pour coûter **quelques euros** s'il est détruit après usage.

| Ressource | Coût indicatif | Garde-fou |
|---|---|---|
| Workspace Databricks | Gratuit sans calcul. Essai Premium de 14 jours sur les DBU | — |
| Cluster mono-nœud 4 vCPU | ≈ 0,5 à 1 €/h (VM + DBU) | Arrêt auto après 15 min, imposé par la policy (60 min max) |
| Job planifié | Coût du cluster pendant l'exécution (≈ 5 min) | Planification **en pause** par défaut |
| ADLS Gen2, Log Analytics | Quelques centimes | Rétention des logs : 30 jours |
| Stockage du state Terraform | Quelques centimes par mois | Conservé entre les sessions (voir section 9) |
| Budget | Gratuit | Alertes e-mail à 50 % et 90 % du budget |

> 💡 **Réflexe** : `make destroy` à la fin de chaque session de travail. Tout est en code, donc tout se recrée en une quinzaine de minutes.

---

## 5. Déploiement pas à pas

### Étape 0 — Cloner le dépôt

```bash
git clone https://github.com/Vanloukdom/azure-databricks-unity-catalog-lab.git
cd azure-databricks-unity-catalog-lab
```

### Étape 1 — Se connecter à Azure

```bash
az login
az account list -o table                      # repérer le bon abonnement
az account set --subscription "<ID_ABONNEMENT>"
az account show --query id -o tsv             # à copier pour l'étape 2
```

Enregistrez les fournisseurs de ressources (une seule fois par abonnement) :

```bash
az provider register --namespace Microsoft.Databricks
az provider register --namespace Microsoft.Storage
az provider register --namespace Microsoft.OperationalInsights
az provider register --namespace Microsoft.Consumption
```

> **Pourquoi ?** Un abonnement neuf n'a pas tous les services activés. Sans cet enregistrement, `terraform apply` échoue avec `MissingSubscriptionRegistration`.

### Étape 1 bis — Créer le backend distant du state Terraform

Par défaut, Terraform enregistre l'état de l'infrastructure (`terraform.tfstate`) dans un fichier local. Ce lab le stocke plutôt **dans Azure**, comme en entreprise :

| Problème du state local | Solution apportée par le backend `azurerm` |
|---|---|
| Perdu si le poste tombe en panne | Stocké dans un compte de stockage avec **versioning** et **corbeille de 7 jours** |
| Impossible à partager (collègue, CI) | Accessible à toute identité qui a le rôle `Storage Blob Data Contributor` |
| Deux `apply` simultanés corrompent le state | **Verrou automatique** : un *lease* est posé sur le blob pendant chaque `plan`/`apply` |
| Contient des valeurs sensibles en clair sur le disque | Chiffré au repos par Azure, accès contrôlé par Entra ID (`use_azuread_auth`) |

Ce stockage est créé **par un script, en dehors de Terraform**. S'il était géré par le lab lui-même, `terraform destroy` supprimerait le state en même temps que l'infrastructure.

**1. Lancer le script** (depuis la racine du dépôt) :

```bash
./scripts/bootstrap-tfstate.sh
# ou : make bootstrap
# autre région : LOCATION=westeurope ./scripts/bootstrap-tfstate.sh
```

Le script, **idempotent** (on peut le relancer sans risque) :

1. crée le groupe de ressources `rg-tfstate` ;
2. crée un compte de stockage `sttfstateXXXXXXXX` (TLS 1.2, HTTPS seul, aucun accès public) ;
3. active le **versioning** et la **suppression réversible** (7 jours) : un state corrompu ou supprimé se récupère ;
4. vous attribue le rôle **Storage Blob Data Contributor**. Terraform s'authentifie avec votre identité Entra ID, **sans clé de compte** ;
5. crée le conteneur `tfstate`, en réessayant le temps que le rôle se propage (1 à 5 minutes) ;
6. pose un **verrou de ressource `CanNotDelete`** sur `rg-tfstate`, qui empêche toute suppression accidentelle ;
7. génère `backend.hcl` dans les deux couches, et `tfstate.auto.tfvars` dans la couche 02.

Ces fichiers générés sont ignorés par Git : chacun les régénère pour son propre compte Azure. Les fichiers `backend.hcl.example` montrent leur contenu.

**2. Comprendre la configuration.** Le bloc backend est **partiel** dans `versions.tf` :

```hcl
backend "azurerm" {}
```

Les valeurs sont injectées à l'initialisation par `backend.hcl` :

```hcl
resource_group_name  = "rg-tfstate"
storage_account_name = "sttfstateXXXXXXXX"
container_name       = "tfstate"
key                  = "01-azure-infra.tfstate"   # 02-databricks-uc.tfstate pour la couche 02
use_azuread_auth     = true
```

Les deux couches partagent le même conteneur, avec **une clé (un fichier) par couche**. La couche 02 lit les sorties de la couche 01 grâce à `terraform_remote_state` configuré sur ce même stockage.

> **Déjà déployé avec un state local ?** Lancez le script, puis dans chaque couche `terraform init -backend-config=backend.hcl -migrate-state` et répondez `yes`. Terraform copie le state local vers Azure.

### Étape 2 — Configurer la couche 01

```bash
cd terraform/01-azure-infra
cp terraform.tfvars.example terraform.tfvars
```

Éditez `terraform.tfvars` :

```hcl
subscription_id    = "<ID copié à l'étape 1>"
project            = "dataops"
environment        = "dev"
location           = "francecentral"
budget_amount      = 30
budget_alert_email = "votre.email@example.com"
```

### Étape 3 — Déployer l'infrastructure Azure

```bash
terraform init -backend-config=backend.hcl   # providers + connexion au state distant
terraform fmt       # formate le code
terraform validate  # vérifie la syntaxe
terraform plan -out=infra.tfplan
```

Le message `Successfully configured the backend "azurerm"!` confirme que le state est stocké dans Azure.

Lisez le plan : **environ 10 ressources** doivent être créées. Ce sont le groupe de ressources, le compte de stockage, le conteneur, le workspace, l'Access Connector, l'attribution de rôle, Log Analytics, le paramètre de diagnostic, le budget et le suffixe aléatoire.

```bash
terraform apply infra.tfplan
```

⏱️ Durée : **5 à 8 minutes** (le workspace Databricks est la ressource la plus lente).

Vérifiez que le state est bien dans Azure :

```bash
az storage blob list --account-name <sttfstateXXXXXXXX> -c tfstate --auth-mode login -o table
```

Consultez les sorties :

```bash
terraform output
```

Vous obtenez notamment `databricks_workspace_url` et `abfss_root_url`.

**Ce qui vient d'être créé, et pourquoi :**

- **ADLS Gen2** = un compte de stockage avec `is_hns_enabled = true`. L'espace de noms hiérarchique apporte de vrais répertoires et des ACL POSIX, indispensables pour un Data Lake.
- **Access Connector** = une ressource Azure qui porte une **identité managée**. Unity Catalog s'en servira pour accéder au Data Lake **sans clé ni secret**.
- **Attribution de rôle** = l'identité reçoit uniquement `Storage Blob Data Contributor`, et seulement sur ce compte de stockage (moindre privilège).
- **Workspace Premium** : le SKU Premium est obligatoire pour Unity Catalog et les logs de diagnostic.

### Étape 4 — Ouvrir le workspace une première fois

1. Dans le portail Azure, ouvrez le workspace `dbw-dataops-dev` puis cliquez sur **Launch Workspace**.
2. Vérifiez que Unity Catalog est actif : menu **Catalog** → un metastore doit apparaître, avec le catalogue `samples` visible.

> Les nouveaux workspaces Azure sont **automatiquement rattachés** au metastore Unity Catalog de la région. Si ce n'est pas le cas, voir le [dépannage](#10-dépannage).

Cette première connexion crée aussi votre utilisateur dans le workspace (vous en êtes administrateur).

### Étape 5 — Déployer Unity Catalog, le cluster et le job

```bash
cd ../02-databricks-uc
# Optionnel : cp terraform.tfvars.example terraform.tfvars
terraform init -backend-config=backend.hcl
terraform plan -out=uc.tfplan
terraform apply uc.tfplan
```

⏱️ Durée : **1 à 3 minutes**.

**Ce qui vient d'être créé, dans l'ordre logique :**

| # | Ressource | Rôle |
|---|---|---|
| 1 | `databricks_storage_credential` | Déclare l'identité de l'Access Connector auprès d'Unity Catalog |
| 2 | `databricks_external_location` | Autorise UC à utiliser `abfss://unity-catalog@<compte>.dfs.core.windows.net/` avec ce credential. **Databricks teste l'accès** : si le RBAC est faux, la création échoue (c'est un excellent test de bout en bout) |
| 3 | `databricks_catalog` | Catalogue `lab_dataops` dont les tables managées sont stockées dans **votre** Data Lake (`storage_root`) |
| 4 | `databricks_schema` ×3 | Couches `bronze`, `silver` et `gold` (architecture médaillon) |
| 5 | `databricks_volume` | `bronze.landing` : zone de dépôt de fichiers, gouvernée elle aussi |
| 6 | `databricks_grants` | Droits d'accès (voir section 6) |
| 7 | `databricks_cluster_policy` | Règles imposées : mono-nœud, arrêt auto ≤ 60 min, mode `SINGLE_USER` (Unity Catalog), type de VM autorisé, tag de coût |
| 8 | `databricks_cluster` | Cluster conforme à la policy |
| 9 | `databricks_notebook` | Déploie `notebooks/pipeline_nyctaxi.py` dans votre espace |
| 10 | `databricks_job` | Job quotidien à 6h (en pause), avec alerte e-mail en cas d'échec |

### Étape 6 — Exécuter le pipeline

**Option A — interface :** menu **Workflows** → `job-lab_dataops-pipeline-nyctaxi` → **Run now**.

**Option B — CLI :**

```bash
databricks auth login --host "$(terraform output -raw workspace_url)"
databricks jobs run-now "$(terraform output -raw job_id)"
```

Le premier lancement prend **5 à 7 minutes**, dont environ 4 pour le démarrage du cluster. Le notebook :

1. copie `samples.nyctaxi.trips` dans `bronze.trips_raw`, avec la date d'ingestion ;
2. nettoie et enrichit les données dans `silver.trips_clean` (durée, prix au mile, lignes incohérentes écartées) ;
3. agrège les KPI quotidiens dans `gold.daily_kpis` ;
4. **exécute des contrôles de qualité** et fait échouer le job si l'un d'eux échoue. Cela déclenche l'e-mail d'alerte et laisse une trace dans Log Analytics.

### Étape 7 — Constater le résultat

- **Catalog** → `lab_dataops` → `gold` → `daily_kpis` : onglets *Sample data*, *Lineage* (lignage automatique bronze → silver → gold) et *Permissions*.
- Portail Azure → compte de stockage → conteneur `unity-catalog` : les fichiers Delta (Parquet + `_delta_log`) sont bien **dans votre Data Lake**.

---

## 6. Vérifier la gouvernance Unity Catalog

Modèle de droits déployé par `grants.tf` :

| Principal | Catalogue | bronze / silver | gold |
|---|---|---|---|
| Vous (créateur) | `ALL_PRIVILEGES` (propriétaire) | propriétaire | propriétaire |
| Groupe data engineers *(optionnel)* | `USE_CATALOG` | lecture + écriture + volumes | lecture + écriture |
| `account users` (tout le monde) | `USE_CATALOG` | ❌ aucun accès | `USE_SCHEMA` + `SELECT` |

Exécutez les requêtes de [`docs/governance_checks.sql`](docs/governance_checks.sql) dans le **SQL Editor** :

```sql
SHOW GRANTS ON SCHEMA lab_dataops.gold;
DESCRIBE DETAIL lab_dataops.gold.daily_kpis;   -- "location" = votre ADLS Gen2
```

**Test de dérive (à montrer en entretien) :**

1. Dans l'interface, ajoutez à la main un droit `SELECT` sur `silver` pour `account users`.
2. Relancez `terraform plan` dans `02-databricks-uc` : Terraform **détecte la dérive** et propose de supprimer ce droit.
3. `terraform apply` rétablit l'état déclaré.

C'est la démonstration que **le code est la source de vérité** de la gouvernance, et non l'interface graphique.

**Ajouter un groupe data engineers :**

1. Sur `https://accounts.azuredatabricks.net`, créez un groupe `data-engineers` au **niveau du compte** et rattachez-le au workspace.
2. Dans `terraform.tfvars` : `data_engineers_group = "data-engineers"`.
3. `terraform apply` : les blocs `dynamic "grant"` créent automatiquement les droits correspondants.

---

## 7. Supervision

### Logs de diagnostic

`monitoring.tf` envoie **toutes les catégories de logs** du workspace (jobs, clusters, unityCatalog, notebook, accounts...) vers Log Analytics. La liste est récupérée dynamiquement par `azurerm_monitor_diagnostic_categories`, donc rien n'est codé en dur.

Portail Azure → `log-dataops-dev` → **Logs**, puis collez les requêtes de [`docs/log_analytics_queries.kql`](docs/log_analytics_queries.kql) :

```kql
DatabricksJobs
| where TimeGenerated > ago(1d)
| project TimeGenerated, ActionName, Identity, RequestParams
| order by TimeGenerated desc
```

> Les premiers logs arrivent **10 à 15 minutes** après les actions.

### Créer une alerte sur les échecs de job

1. Exécutez la requête n°5 du fichier KQL.
2. Cliquez sur **New alert rule** → condition `echecs > 0`, fréquence de 15 min.
3. Ajoutez un *action group* qui envoie un e-mail.

*(Amélioration possible : coder cette alerte en Terraform avec `azurerm_monitor_scheduled_query_rules_alert_v2`.)*

### Les autres garde-fous en place

- **E-mail Databricks** si le job échoue (`email_notifications.on_failure`)
- **Budget Azure** avec alertes à 50 % et 90 %
- **Contrôles de qualité** dans le notebook (le job échoue s'ils ne passent pas)

---

## 8. Intégration continue

À chaque `push` ou *pull request*, `.github/workflows/terraform-ci.yml` exécute pour chaque couche :

| Étape | Ce qui est vérifié |
|---|---|
| `terraform fmt -check` | Formatage standard |
| `terraform init -backend=false` + `validate` | Syntaxe et cohérence, **sans aucun accès à Azure** |
| `tflint` | Bonnes pratiques (variables inutilisées, typage...) |
| `checkov` | Analyse de sécurité de l'IaC (en mode non bloquant pour le lab) |

**Avant de pousser**, lancez localement :

```bash
make fmt
make validate
```

Pensez aussi à versionner le fichier `.terraform.lock.hcl` généré par `terraform init` : il fige les versions exactes des providers. Il ne faut pas le confondre avec le **verrou du state**, géré par le backend distant. Si vous travaillez sous Windows ou macOS alors que la CI tourne sous Linux, ajoutez les empreintes de toutes les plateformes :

```bash
terraform providers lock -platform=linux_amd64 -platform=windows_amd64 -platform=darwin_arm64
```

La CI utilise `terraform init -backend=false` : elle valide le code **sans** se connecter au state distant, donc sans identifiants Azure.

### Tester le verrouillage du state

1. Ouvrez deux terminaux dans `terraform/01-azure-infra`.
2. Lancez `terraform apply` dans le premier et laissez-le en attente de confirmation.
3. Lancez `terraform plan` dans le second. Il doit échouer avec `Error acquiring the state lock`, l'identifiant du verrou et le nom de son détenteur.

Pendant ce temps, le blob apparaît comme verrouillé :

```bash
az storage blob show --account-name <sttfstateXXXXXXXX> -c tfstate \
  -n 01-azure-infra.tfstate --auth-mode login --query properties.lease -o table
# state = leased
```

Si un `apply` est interrompu brutalement (Ctrl+C, coupure réseau), le verrou peut rester actif. Après avoir vérifié que plus personne n'exécute Terraform :

```bash
terraform force-unlock <LOCK_ID>
```

> La CI ne touche jamais à Azure. Le déploiement est l'affaire d'un second workflow, décrit juste après.

---

## 8 bis. Déploiement continu avec OIDC

### Pourquoi deux workflows ?

| Workflow | Rôle | Accès à Azure | Déclenchement |
|---|---|---|---|
| `terraform-ci.yml` | **Vérifier** le code (format, syntaxe, lint, sécurité) | Aucun | Chaque push et chaque PR |
| `terraform-cd.yml` | **Planifier puis appliquer** les changements de la couche 01 | Oui, par OIDC | PR et merge sur `main` modifiant `terraform/01-azure-infra/` |

Séparer les deux permet de valider le code de n'importe quelle branche sans jamais exposer d'accès au cloud.

### Le principe d'OIDC : aucun secret stocké

```mermaid
sequenceDiagram
    participant GH as GitHub Actions
    participant ENTRA as Entra ID
    participant AZ as Azure (ARM + state)
    GH->>GH: génère un jeton OIDC signé<br/>(sujet = repo:Vanloukdom/...:pull_request)
    GH->>ENTRA: échange le jeton OIDC
    ENTRA->>ENTRA: vérifie l'émetteur et le sujet<br/>(identifiants fédérés)
    ENTRA-->>GH: jeton Azure valable ~1 h
    GH->>AZ: terraform plan / apply
```

Il n'existe **ni mot de passe ni clé** à faire tourner ou qui pourrait fuiter. Entra ID n'accepte que les jetons émis par GitHub **pour ce dépôt précis**, et seulement dans trois contextes (les « sujets ») :

| Identifiant fédéré | Sujet du jeton GitHub | Utilisé par |
|---|---|---|
| `gh-pull-request` | `repo:Vanloukdom/azure-databricks-unity-catalog-lab:pull_request` | Job `plan` d'une PR |
| `gh-main` | `repo:Vanloukdom/azure-databricks-unity-catalog-lab:ref:refs/heads/main` | Job `plan` après un merge |
| `gh-env-production` | `repo:Vanloukdom/azure-databricks-unity-catalog-lab:environment:production` | Job `apply` |

C'est l'équivalent exact d'un rôle IAM assumé par `AssumeRoleWithWebIdentity` sur AWS.

### Le déroulement

1. **Vous ouvrez une PR** qui modifie la couche 01 → le job `plan` s'exécute et **publie le plan en commentaire** de la PR.
2. **Vous relisez le plan** dans la PR, puis vous la fusionnez.
3. **Sur `main`**, le job `plan` recalcule le plan et le **conserve comme artefact**.
4. Le job `apply` **attend votre approbation** (environment `production`).
5. Après approbation, il applique **exactement le plan conservé**. Si le state a changé entre-temps, Terraform refuse (`Saved plan is stale`) : rien d'imprévu ne peut être appliqué.

### Étape A — Prérequis

- Le dépôt est poussé sur GitHub.
- Le backend distant est créé (`make bootstrap`, étape 1 bis).
- La couche 01 a été appliquée au moins une fois, ou ne l'a jamais été (les deux fonctionnent).
- `.terraform.lock.hcl` de la couche 01 est **commité**, pour que la CI utilise exactement les mêmes versions de providers que vous :

```bash
cd terraform/01-azure-infra
terraform providers lock -platform=linux_amd64 -platform=windows_amd64 -platform=darwin_arm64
git add .terraform.lock.hcl && git commit -m "chore: lock file des providers"
```

- *(Recommandé)* La CLI GitHub installée et connectée : `gh auth login`. Le script configurera alors GitHub automatiquement.

### Étape B — Créer l'identité OIDC

Depuis la racine du dépôt, connecté avec le compte **administrateur de l'annuaire** :

```bash
az login
BUDGET_ALERT_EMAIL="votre.email@example.com" ./scripts/setup-github-oidc.sh
# ou : make oidc
```

Le script, **idempotent** :

1. crée l'inscription d'application `gh-oidc-azure-databricks-lab` et son **service principal** ;
2. ajoute les **trois identifiants fédérés** du tableau ci-dessus ;
3. attribue les **rôles Azure** :

| Rôle | Portée | Pourquoi |
|---|---|---|
| `Contributor` | Abonnement | Créer et modifier les ressources du lab |
| `Role Based Access Control Administrator` | Abonnement | Le lab crée une attribution de rôle (Access Connector → Data Lake) |
| `Storage Blob Data Contributor` | Compte du state | Lire et écrire le state, poser le verrou |

4. si `gh` est connecté : crée les **variables du dépôt** et l'**environment `production`** avec vous comme approbateur.

### Étape C — Vérifier la configuration GitHub

Dans le dépôt : **Settings → Secrets and variables → Actions → onglet Variables**. Vous devez y voir :

| Variable | Contenu |
|---|---|
| `AZURE_CLIENT_ID` | ID de l'application (client) |
| `AZURE_TENANT_ID` | ID de l'annuaire |
| `AZURE_SUBSCRIPTION_ID` | ID de l'abonnement |
| `TFSTATE_RESOURCE_GROUP` | `rg-tfstate` |
| `TFSTATE_STORAGE_ACCOUNT` | `sttfstateXXXXXXXX` |
| `BUDGET_ALERT_EMAIL` | *(facultatif)* e-mail des alertes de budget |

Ce sont des **variables**, pas des secrets : aucune n'est sensible, car sans jeton OIDC valide elles ne donnent accès à rien.

Puis **Settings → Environments → production** : la case **Required reviewers** doit être cochée, avec votre compte. Si le script n'a pas pu la cocher, faites-le à la main.

> Sur un **dépôt privé** avec un compte GitHub gratuit, les *required reviewers* ne sont pas disponibles. Le lab étant destiné à être public, ce n'est pas un problème.

### Étape D — Tester de bout en bout

```bash
git checkout -b test/cd-tag
```

Ajoutez un tag dans `terraform/01-azure-infra/variables.tf` (variable `tags`, par exemple `cost_center = "lab"`), puis :

```bash
git commit -am "test: ajout d'un tag pour tester le CD"
git push -u origin test/cd-tag
gh pr create --fill          # ou créer la PR dans l'interface GitHub
```

1. Onglet **Actions** : `terraform-ci` et `terraform-cd` s'exécutent.
2. Dans la PR : un commentaire **« Terraform plan : 01-azure-infra »** montre les ressources modifiées en place (`~ update in-place`).
3. Fusionnez la PR → le workflow `terraform-cd` sur `main` s'arrête sur **« Waiting for review »**.
4. Cliquez sur **Review deployments → production → Approve and deploy**.
5. Le job `apply` applique le plan. Le tag apparaît sur les ressources dans le portail Azure.

**À partir de là, la couche 01 ne se modifie plus que par pull request.** Évitez les `terraform apply` locaux sur cette couche. Le verrou du state empêche les exécutions simultanées, mais deux sources de changements rendent l'historique difficile à suivre.

### Pourquoi la couche 02 n'est pas déployée par le CD

Dans Unity Catalog, **le créateur d'un objet en devient le propriétaire**. Si le service principal du CD appliquait la couche 02 :

- il deviendrait propriétaire du catalogue, des schémas et du storage credential ;
- `data.databricks_current_user` désignerait le service principal et non vous : vous perdriez vos droits, le cluster `SINGLE_USER` lui serait attribué et les e-mails d'échec du job ne vous parviendraient plus.

Le faire proprement demande de séparer « l'identité qui déploie » de « l'utilisateur administrateur » (variable dédiée, `run_as` sur le job, transfert de propriété). C'est une piste d'amélioration listée en section 13. Pour un lab, la couche 02 reste appliquée à la main. C'est d'ailleurs fréquent en entreprise : l'infrastructure cloud et la configuration de la plateforme data suivent souvent deux cycles de déploiement distincts.

### Sécurité : ce qu'on ferait de plus en production

- **Deux identités** : une pour `plan` (lecture seule + accès au state), une pour `apply` (droits d'écriture), utilisable uniquement depuis l'environment `production`.
- **Restreindre `Role Based Access Control Administrator`** par une condition ABAC, pour qu'il ne puisse attribuer **que** `Storage Blob Data Contributor`. Sans condition, ce rôle pourrait s'attribuer `Owner`.
- **Portée au groupe de ressources** plutôt qu'à l'abonnement, une fois le groupe créé.
- **Protection de la branche `main`** : PR obligatoire, CI verte obligatoire avant fusion.
- Les PR venant de *forks* ne reçoivent pas de jeton OIDC : un inconnu ne peut pas exécuter de `plan` sur votre abonnement.

---

## 9. Tout détruire

**Toujours dans cet ordre** (la couche 02 dépend de la 01) :

```bash
cd terraform/02-databricks-uc && terraform destroy
cd ../01-azure-infra          && terraform destroy
```

ou simplement :

```bash
make destroy
```

Vérification finale : `az group list -o table` ne doit plus afficher `rg-dataops-dev` ni `rg-dataops-dev-dbw-managed`.

Le stockage du state (`rg-tfstate`) **n'est pas détruit** : il ne coûte que quelques centimes et sert à la session suivante. Pour le supprimer définitivement, quand vous abandonnez le lab :

```bash
az lock delete --name lock-tfstate --resource-group rg-tfstate
az group delete --name rg-tfstate --yes
```

> `force_destroy = true` sur le catalogue et les schémas permet de les supprimer même s'ils contiennent des tables. C'est acceptable pour un lab, mais **à proscrire en production**.

---

## 10. Dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| `MissingSubscriptionRegistration` | Fournisseur de ressources non enregistré | Commandes `az provider register` de l'étape 1 |
| `AuthorizationFailed` sur `azurerm_role_assignment` | Pas le droit de créer des rôles | Il faut `Owner` ou `User Access Administrator` |
| `StorageAccountAlreadyTaken` | Nom déjà pris dans Azure | Peu probable grâce au suffixe aléatoire : changez `project` |
| `terraform init` : `Backend configuration changed` | Passage d'un state local au state distant | `terraform init -backend-config=backend.hcl -migrate-state` |
| `terraform init` : `AuthorizationPermissionMismatch` (403) | Rôle `Storage Blob Data Contributor` absent ou pas encore propagé | Attendre quelques minutes, ou relancer `./scripts/bootstrap-tfstate.sh` |
| `Error acquiring the state lock` | Un autre `plan`/`apply` tourne, ou un verrou est resté après une interruption | Attendre la fin de l'autre exécution, sinon `terraform force-unlock <LOCK_ID>` |
| `ScopeLocked` en supprimant `rg-tfstate` | Verrou `CanNotDelete` posé par le script | `az lock delete --name lock-tfstate --resource-group rg-tfstate` |
| Couche 02 : `Unable to find remote state` ou sorties vides | La couche 01 n'est pas déployée, ou `tfstate.auto.tfvars` est absent | Faire l'étape 3 d'abord ; relancer le script de l'étape 1 bis |
| CD : `AADSTS700213` ou `AADSTS70021: No matching federated identity record found` | Le sujet du jeton GitHub ne correspond à aucun identifiant fédéré (nom du dépôt, branche ou environment différent) | Vérifier `REPO` et relancer `./scripts/setup-github-oidc.sh` ; le sujet exact apparaît dans le message d'erreur |
| CD : `AuthorizationFailed` | Rôle du service principal absent ou pas encore propagé | Relancer `./scripts/setup-github-oidc.sh`, attendre quelques minutes |
| CD : `Saved plan is stale` | Le state a changé entre le `plan` et l'`apply` | Relancer le workflow (*Re-run all jobs*) pour recalculer le plan |
| CD : le job `apply` ne se lance pas | Aucun changement (`exitcode` 0) ou approbation en attente | Normal si le plan est vide ; sinon, approuver dans l'onglet Actions |
| Couche 02 : erreur d'authentification | Session Azure CLI expirée ou workspace jamais ouvert | `az login`, puis ouvrir le workspace une fois (étape 4) |
| `PERMISSION_DENIED` à la création du storage credential ou du catalogue | Workspace non rattaché automatiquement à un metastore, ou droits insuffisants sur le metastore | Se connecter à `https://accounts.azuredatabricks.net` (le *Global Administrator* du tenant Entra ID y est admin du compte), vérifier qu'un metastore existe dans la région et qu'il est assigné au workspace, puis se donner `CREATE CATALOG`, `CREATE EXTERNAL LOCATION` et `CREATE STORAGE CREDENTIAL` |
| External location : `Failed to access ... 403` | Attribution de rôle pas encore propagée | Attendre 2 à 5 minutes et relancer `terraform apply` |
| Le cluster ne démarre pas (`QuotaExceeded`) | Quota de vCPU de l'abonnement | Portail → *Quotas* → demander une hausse, ou forcer un `node_type_id` plus petit |
| `samples.nyctaxi.trips` introuvable | Catalogue `samples` non visible | Vérifier que le workspace est bien sous Unity Catalog (étape 4) |
| `terraform plan` propose toujours de modifier les grants | Droit ajouté à la main dans l'interface | Comportement normal : c'est la détection de dérive |

---

## 11. Correspondance AWS ↔ Azure

Pour qui vient d'AWS (c'est mon cas : Glue, Athena, Lake Formation chez Safran) :

| Besoin | AWS | Azure |
|---|---|---|
| Data Lake | S3 | ADLS Gen2 (Storage Account + HNS) |
| Identité de service sans secret | Rôle IAM assumé | Identité managée (Access Connector) |
| Donner un accès au stockage | Politique IAM / bucket policy | Attribution de rôle RBAC (`Storage Blob Data Contributor`) |
| Catalogue et gouvernance | Glue Data Catalog + Lake Formation | Unity Catalog |
| Droits fins sur les tables | Lake Formation grants | `GRANT` Unity Catalog (`databricks_grants`) |
| Calcul Spark | Glue jobs / EMR | Clusters et jobs Databricks |
| Orchestration | Step Functions | Databricks Workflows (ou Azure Data Factory) |
| Logs et métriques | CloudWatch Logs | Azure Monitor / Log Analytics (KQL) |
| Audit | CloudTrail | Activity Log + logs de diagnostic + `system.access.audit` |
| Budget | AWS Budgets | Azure Cost Management Budgets |
| Identité CI/CD sans secret | OIDC GitHub → rôle IAM | OIDC GitHub → Entra ID (fédération) |

---

## 12. Choix techniques expliqués

- **Identité managée plutôt que clé de compte ou service principal avec secret** : rien à faire tourner, rien qui puisse fuiter dans un dépôt Git.
- **`storage_root` au niveau du catalogue** : les données du lab restent dans un stockage que l'on maîtrise (chiffrement, réseau, cycle de vie). On ne dépend pas du stockage par défaut du metastore.
- **`databricks_grants` (autoritaire) plutôt que `databricks_grant`** : l'ensemble des droits d'un objet est entièrement décrit dans le code. Toute dérive est donc détectée.
- **Cluster policy** : c'est l'outil d'exploitation qui empêche un utilisateur de lancer un cluster de 20 nœuds sans arrêt automatique. La gouvernance porte sur le calcul autant que sur la donnée.
- **Mode d'accès `SINGLE_USER`** : compatible Unity Catalog ; les droits sont évalués pour l'utilisateur du cluster.
- **Job en pause par défaut** : un environnement de lab ne doit pas générer de coûts tout seul.
- **Contrôles de qualité qui font échouer le job** : un pipeline qui « réussit » avec des données fausses est pire qu'un pipeline qui échoue et alerte.
- **Deux couches Terraform** : dépendance de provider, séparation des responsabilités, réduction du *blast radius*.

---

## 13. Pistes d'amélioration

- [x] Backend Terraform distant (`azurerm`) avec verrouillage du state
- [x] `terraform plan` / `apply` dans GitHub Actions via OIDC, avec approbation manuelle (couche 01)
- [ ] Déploiement de la couche 02 par le CD : identité de déploiement distincte de l'administrateur, `run_as` sur le job
- [ ] Identités séparées pour `plan` et `apply`, condition ABAC sur le rôle d'administration RBAC
- [ ] Réseau privé : VNet injection du workspace, Private Endpoints sur ADLS, pare-feu du stockage en `Deny`
- [ ] Alerte KQL codée en Terraform (`azurerm_monitor_scheduled_query_rules_alert_v2`)
- [ ] Remplacer le notebook par un **Databricks Asset Bundle** (`databricks.yml`) déployé en CI
- [ ] Ingestion incrémentale avec Auto Loader depuis le volume `landing`
- [ ] Modules Terraform réutilisables et multi-environnements (dev / rec / prod)
- [ ] Dossier d'exploitation (runbook) : procédures de relance, contacts, SLA

---

## Auteur

**Van Sorel Loukdom** — Ingénieur DevOps / Cloud & Data
Certifications : AWS Solutions Architect Associate · HashiCorp Terraform Associate · AWS Cloud Practitioner
GitHub : [@Vanloukdom](https://github.com/Vanloukdom)
