#!/usr/bin/env bash
# =============================================================================
# setup-github-oidc.sh
#
# Crée l'identité qui permet à GitHub Actions de déployer sur Azure
# SANS AUCUN SECRET, par fédération d'identité OIDC :
#
#   GitHub Actions --(jeton OIDC signé par GitHub)--> Entra ID
#                  <--(jeton Azure de courte durée)--
#
# Le script :
#   1. crée une inscription d'application + son service principal ;
#   2. ajoute 3 identifiants fédérés (branche main, pull requests,
#      environment "production") limités à VOTRE dépôt ;
#   3. attribue les rôles Azure nécessaires ;
#   4. si la CLI GitHub (gh) est connectée : crée les variables du dépôt
#      et l'environment "production" avec vous comme approbateur.
#
# Idempotent : peut être relancé sans risque.
#
# Prérequis : az login (compte administrateur de l'annuaire),
#             ./scripts/bootstrap-tfstate.sh déjà exécuté.
#
# Usage :
#   BUDGET_ALERT_EMAIL=moi@example.com ./scripts/setup-github-oidc.sh
#   REPO=autre-compte/autre-depot ./scripts/setup-github-oidc.sh
# =============================================================================
set -euo pipefail

REPO="${REPO:-Vanloukdom/azure-databricks-unity-catalog-lab}"
APP_NAME="${APP_NAME:-gh-oidc-azure-databricks-lab}"
TFSTATE_RG="${TFSTATE_RG:-rg-tfstate}"
BUDGET_ALERT_EMAIL="${BUDGET_ALERT_EMAIL:-}"
ENVIRONMENT="production"

log()  { printf '\033[36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[!]\033[0m %s\n' "$*"; }

# --- 0. Contexte ---------------------------------------------------------------
az account show >/dev/null 2>&1 || { echo "Non connecté : lancez 'az login'." >&2; exit 1; }
SUB_ID="$(az account show --query id -o tsv)"
TENANT_ID="$(az account show --query tenantId -o tsv)"
log "Abonnement : $(az account show --query name -o tsv) (${SUB_ID})"
log "Dépôt GitHub autorisé : ${REPO}"

TFSTATE_SA="$(az storage account list -g "$TFSTATE_RG" --query "[0].name" -o tsv 2>/dev/null || true)"
if [[ -z "$TFSTATE_SA" ]]; then
  echo "Aucun stockage de state trouvé dans ${TFSTATE_RG}. Lancez d'abord ./scripts/bootstrap-tfstate.sh" >&2
  exit 1
fi

# --- 1. Inscription d'application + service principal -------------------------
APP_ID="$(az ad app list --display-name "$APP_NAME" --query "[0].appId" -o tsv)"
if [[ -z "$APP_ID" ]]; then
  log "Création de l'inscription d'application ${APP_NAME}"
  APP_ID="$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)"
else
  log "Inscription d'application existante réutilisée : ${APP_ID}"
fi

if ! az ad sp show --id "$APP_ID" >/dev/null 2>&1; then
  log "Création du service principal"
  az ad sp create --id "$APP_ID" -o none
fi
SP_ID="$(az ad sp show --id "$APP_ID" --query id -o tsv)"

# --- 2. Identifiants fédérés (un par "sujet" de jeton GitHub) ------------------
# Le "subject" du jeton GitHub dépend du contexte d'exécution du job :
#   - job sans environment sur main  -> repo:OWNER/REPO:ref:refs/heads/main
#   - job déclenché par une PR       -> repo:OWNER/REPO:pull_request
#   - job avec "environment: production" -> repo:OWNER/REPO:environment:production
add_federated_credential() {
  local name="$1" subject="$2"
  local count
  count="$(az ad app federated-credential list --id "$APP_ID" \
    --query "length([?name=='${name}'])" -o tsv)"
  if [[ "$count" == "0" ]]; then
    log "Identifiant fédéré ${name} -> ${subject}"
    az ad app federated-credential create --id "$APP_ID" --parameters "{
      \"name\": \"${name}\",
      \"issuer\": \"https://token.actions.githubusercontent.com\",
      \"subject\": \"${subject}\",
      \"audiences\": [\"api://AzureADTokenExchange\"]
    }" -o none
  else
    log "Identifiant fédéré ${name} déjà présent"
  fi
}

add_federated_credential "gh-main"           "repo:${REPO}:ref:refs/heads/main"
add_federated_credential "gh-pull-request"   "repo:${REPO}:pull_request"
add_federated_credential "gh-env-production" "repo:${REPO}:environment:${ENVIRONMENT}"

# --- 3. Rôles Azure ------------------------------------------------------------
# Réessais : un service principal tout juste créé met parfois une minute
# à être visible par Azure RBAC.
assign_role() {
  local role="$1" scope="$2" count attempt
  count="$(az role assignment list --scope "$scope" \
    --query "length([?principalId=='${SP_ID}' && roleDefinitionName=='${role}'])" -o tsv)"
  if [[ "$count" != "0" ]]; then
    log "Rôle « ${role} » déjà attribué"
    return
  fi
  log "Attribution du rôle « ${role} »"
  for attempt in $(seq 1 10); do
    if az role assignment create --assignee-object-id "$SP_ID" \
         --assignee-principal-type ServicePrincipal \
         --role "$role" --scope "$scope" -o none 2>/dev/null; then
      return
    fi
    [[ "$attempt" == "10" ]] && { echo "Échec de l'attribution du rôle ${role}" >&2; exit 1; }
    sleep 15
  done
}

# Créer et modifier les ressources du lab
assign_role "Contributor" "/subscriptions/${SUB_ID}"
# Le lab crée une attribution de rôle (Access Connector -> Data Lake)
assign_role "Role Based Access Control Administrator" "/subscriptions/${SUB_ID}"
# Lire/écrire le state distant et poser le verrou
TFSTATE_SA_ID="$(az storage account show -n "$TFSTATE_SA" -g "$TFSTATE_RG" --query id -o tsv)"
assign_role "Storage Blob Data Contributor" "$TFSTATE_SA_ID"

# --- 4. Configuration GitHub (si gh est disponible) ----------------------------
declare -A VARS=(
  [AZURE_CLIENT_ID]="$APP_ID"
  [AZURE_TENANT_ID]="$TENANT_ID"
  [AZURE_SUBSCRIPTION_ID]="$SUB_ID"
  [TFSTATE_RESOURCE_GROUP]="$TFSTATE_RG"
  [TFSTATE_STORAGE_ACCOUNT]="$TFSTATE_SA"
)
[[ -n "$BUDGET_ALERT_EMAIL" ]] && VARS[BUDGET_ALERT_EMAIL]="$BUDGET_ALERT_EMAIL"

if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  log "Création des variables du dépôt GitHub"
  for key in "${!VARS[@]}"; do
    gh variable set "$key" --repo "$REPO" --body "${VARS[$key]}"
  done

  log "Création de l'environment « ${ENVIRONMENT} » avec approbation manuelle"
  GH_USER_ID="$(gh api user --jq .id)"
  if ! gh api -X PUT "repos/${REPO}/environments/${ENVIRONMENT}" --input - >/dev/null <<EOF
{ "reviewers": [ { "type": "User", "id": ${GH_USER_ID} } ] }
EOF
  then
    warn "Approbateur non configuré (dépôt privé sur un plan gratuit ?)."
    warn "Créez l'environment à la main : Settings > Environments > New environment."
    gh api -X PUT "repos/${REPO}/environments/${ENVIRONMENT}" >/dev/null || true
  fi
else
  warn "CLI GitHub (gh) absente ou non connectée : configuration manuelle nécessaire."
  echo
  echo "Dans GitHub : Settings > Secrets and variables > Actions > onglet Variables :"
  for key in "${!VARS[@]}"; do
    printf '  %-26s %s\n' "$key" "${VARS[$key]}"
  done
  [[ -z "$BUDGET_ALERT_EMAIL" ]] && echo "  BUDGET_ALERT_EMAIL         <votre e-mail> (facultatif)"
  echo
  echo "Puis : Settings > Environments > New environment « ${ENVIRONMENT} »"
  echo "       > cocher « Required reviewers » et vous ajouter."
fi

cat <<EOF

Identité OIDC prête.
  Application (client) ID : ${APP_ID}
  Tenant ID               : ${TENANT_ID}
  Aucun secret n'a été créé : GitHub s'authentifie par fédération d'identité.
EOF
