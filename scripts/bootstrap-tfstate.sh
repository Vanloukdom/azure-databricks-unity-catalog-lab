#!/usr/bin/env bash
# =============================================================================
# bootstrap-tfstate.sh
#
# Crée (une seule fois) le stockage du state Terraform distant sur Azure,
# puis génère les fichiers de configuration du backend des deux couches.
#
# Ce stockage est volontairement créé HORS de Terraform : sinon il serait
# supprimé par "terraform destroy" (problème de la poule et de l'œuf).
#
# Le script est idempotent : on peut le relancer sans risque, il réutilise
# le compte de stockage existant.
#
# Usage :
#   ./scripts/bootstrap-tfstate.sh
#   LOCATION=westeurope ./scripts/bootstrap-tfstate.sh
# =============================================================================
set -euo pipefail

LOCATION="${LOCATION:-francecentral}"
RG="${RG:-rg-tfstate}"
CONTAINER="${CONTAINER:-tfstate}"
SA="${SA:-}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFRA_DIR="${ROOT_DIR}/terraform/01-azure-infra"
UC_DIR="${ROOT_DIR}/terraform/02-databricks-uc"

log() { printf '\033[36m==>\033[0m %s\n' "$*"; }

# --- 0. Vérifications ---------------------------------------------------------
command -v az >/dev/null || { echo "Azure CLI introuvable." >&2; exit 1; }
az account show >/dev/null 2>&1 || { echo "Non connecté : lancez 'az login'." >&2; exit 1; }

SUB_NAME="$(az account show --query name -o tsv)"
SUB_ID="$(az account show --query id -o tsv)"
USER_ID="$(az ad signed-in-user show --query id -o tsv)"
log "Abonnement : ${SUB_NAME} (${SUB_ID})"

# --- 1. Groupe de ressources --------------------------------------------------
log "Groupe de ressources ${RG} (${LOCATION})"
az group create --name "$RG" --location "$LOCATION" \
  --tags purpose=terraform-state managed_by=script -o none

# --- 2. Compte de stockage (réutilisé s'il existe déjà) -----------------------
if [[ -z "$SA" ]]; then
  SA="$(az storage account list -g "$RG" --query "[0].name" -o tsv)"
fi
if [[ -z "$SA" ]]; then
  SA="sttfstate$(printf '%04d%04d' $((RANDOM % 10000)) $((RANDOM % 10000)))"
fi

if az storage account show -n "$SA" -g "$RG" >/dev/null 2>&1; then
  log "Compte de stockage existant réutilisé : ${SA}"
else
  log "Création du compte de stockage ${SA}"
  az storage account create \
    --name "$SA" --resource-group "$RG" --location "$LOCATION" \
    --sku Standard_LRS --kind StorageV2 \
    --min-tls-version TLS1_2 \
    --allow-blob-public-access false \
    --https-only true \
    -o none
fi

# --- 3. Protection des données : versioning + corbeille -----------------------
log "Activation du versioning et de la suppression réversible (7 jours)"
az storage account blob-service-properties update \
  --account-name "$SA" --resource-group "$RG" \
  --enable-versioning true \
  --enable-delete-retention true --delete-retention-days 7 \
  --enable-container-delete-retention true --container-delete-retention-days 7 \
  -o none

# --- 4. Droit d'accès "data plane" via Entra ID (pas de clé de compte) --------
SA_ID="$(az storage account show -n "$SA" -g "$RG" --query id -o tsv)"
EXISTING="$(az role assignment list --assignee "$USER_ID" --scope "$SA_ID" \
  --role "Storage Blob Data Contributor" --query "length(@)" -o tsv)"

if [[ "$EXISTING" == "0" ]]; then
  log "Attribution du rôle Storage Blob Data Contributor à l'utilisateur courant"
  az role assignment create \
    --assignee-object-id "$USER_ID" --assignee-principal-type User \
    --role "Storage Blob Data Contributor" --scope "$SA_ID" -o none
else
  log "Rôle Storage Blob Data Contributor déjà attribué"
fi

# --- 5. Conteneur (avec réessais : la propagation RBAC prend 1 à 5 minutes) ---
log "Création du conteneur ${CONTAINER} (attente de la propagation du rôle)"
for attempt in $(seq 1 20); do
  if az storage container create --name "$CONTAINER" --account-name "$SA" \
       --auth-mode login -o none 2>/dev/null; then
    break
  fi
  if [[ "$attempt" == "20" ]]; then
    echo "Échec : le rôle n'est toujours pas actif. Relancez le script dans quelques minutes." >&2
    exit 1
  fi
  sleep 15
done

# --- 6. Verrou de ressource : empêche la suppression accidentelle -------------
log "Pose d'un verrou CanNotDelete sur ${RG}"
az lock create --name lock-tfstate --lock-type CanNotDelete \
  --resource-group "$RG" \
  --notes "Contient le state Terraform - ne pas supprimer" -o none

# --- 7. Génération des fichiers de backend ------------------------------------
write_backend() {
  local dir="$1" key="$2"
  cat > "${dir}/backend.hcl" <<EOF
# Généré par scripts/bootstrap-tfstate.sh - ignoré par Git
resource_group_name  = "${RG}"
storage_account_name = "${SA}"
container_name       = "${CONTAINER}"
key                  = "${key}"
use_azuread_auth     = true
EOF
  log "Écrit : ${dir#"$ROOT_DIR"/}/backend.hcl"
}

write_backend "$INFRA_DIR" "01-azure-infra.tfstate"
write_backend "$UC_DIR" "02-databricks-uc.tfstate"

# La couche 02 lit les sorties de la couche 01 dans ce même stockage.
cat > "${UC_DIR}/tfstate.auto.tfvars" <<EOF
# Généré par scripts/bootstrap-tfstate.sh - ignoré par Git
tfstate_resource_group_name  = "${RG}"
tfstate_storage_account_name = "${SA}"
tfstate_container_name       = "${CONTAINER}"
EOF
log "Écrit : terraform/02-databricks-uc/tfstate.auto.tfvars"

cat <<EOF

Backend distant prêt.
  Compte de stockage : ${SA}
  Conteneur          : ${CONTAINER}

Étape suivante :
  cd terraform/01-azure-infra
  terraform init -backend-config=backend.hcl
EOF
