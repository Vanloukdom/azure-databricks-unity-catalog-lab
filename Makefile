INFRA := terraform/01-azure-infra
UC    := terraform/02-databricks-uc

.PHONY: help bootstrap oidc fmt validate infra uc deploy run-job destroy-uc destroy-infra destroy

help: ## Affiche cette aide
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Étape 0 : crée le stockage du state distant + backend.hcl
	bash scripts/bootstrap-tfstate.sh

oidc: ## Crée l'identité OIDC GitHub -> Azure pour le déploiement continu
	bash scripts/setup-github-oidc.sh

fmt: ## Formate tout le code Terraform
	terraform fmt -recursive terraform

validate: ## Valide les deux stacks sans toucher à Azure
	cd $(INFRA) && terraform init -backend=false -input=false >/dev/null && terraform validate
	cd $(UC)    && terraform init -backend=false -input=false >/dev/null && terraform validate

infra: ## Étape 1 : déploie l'infrastructure Azure
	cd $(INFRA) && terraform init -backend-config=backend.hcl && terraform apply

uc: ## Étape 2 : déploie Unity Catalog, cluster et job
	cd $(UC) && terraform init -backend-config=backend.hcl && terraform apply

deploy: infra uc ## Déploie tout (étapes 1 puis 2)

run-job: ## Lance le job pipeline une fois (nécessite la CLI Databricks)
	databricks jobs run-now $$(cd $(UC) && terraform output -raw job_id)

destroy-uc: ## Détruit l'étape 2
	cd $(UC) && terraform destroy

destroy-infra: ## Détruit l'étape 1
	cd $(INFRA) && terraform destroy

destroy: destroy-uc destroy-infra ## Détruit tout, dans le bon ordre
