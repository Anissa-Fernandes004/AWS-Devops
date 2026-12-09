# OpsDeck shortcuts. Needs AWS credentials in the environment for infra targets
# (no AWS CLI required: Terraform reads AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY
# or AWS_PROFILE directly). The same actions run from GitHub Actions too.
ENV ?= dev
TF := terraform -chdir=infra/envs/$(ENV)
STATE_BUCKET ?= $(TF_STATE_BUCKET)
REGION ?= ap-south-1

.PHONY: init plan up down demo-reset lint test web snapshot

init:
	$(TF) init -backend-config="bucket=$(STATE_BUCKET)" -backend-config="region=$(REGION)"

plan: init
	$(TF) plan

up: init
	$(TF) apply
	@echo "Reminder: $(ENV) costs ~\$$0.016/h per instance. Run 'make down ENV=$(ENV)' when done."

down: init
	@if [ "$(ENV)" = "prod" ]; then echo "Refusing to destroy prod from make; use the Terraform workflow."; exit 1; fi
	$(TF) destroy

lint:
	terraform fmt -check -recursive infra
	pre-commit run --all-files

test:
	cd dashboard/api && uv run --python 3.12 --with pytest python -m pytest -q
	cd dashboard/web && npm test

web:
	cd dashboard/web && npm install && npm run dev

snapshot:
	cd dashboard/web && npm run snapshot
