COMPOSE := docker compose -f scala-services/compose.yaml
FTEST_COMPOSE := docker compose -f scala-services/compose-ftests.yaml

.PHONY: help db-up db-migrate db-down ftest-up ftest-run ftest-down coverage

help: ## List available commands
	@awk -F ':.*## ' '/^[a-zA-Z0-9_-]+:.*## / {printf "  make %-14s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

ftest-up: ## Start PostgreSQL for local functional tests and wait for readiness
	$(FTEST_COMPOSE) up -d --wait --wait-timeout 60
	# POSTGRES_DB only initializes a new volume.
	@printf '%s\n' "SELECT 'CREATE DATABASE retryagain_ftests' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'retryagain_ftests')" '\gexec' | \
		$(FTEST_COMPOSE) exec -T db psql -X -U postgres -d postgres -v ON_ERROR_STOP=1

ftest-run: ## Run the JUnit Cucumber suite against the running test database
	cd scala-services && sbt --server 'acceptanceTests/testOnly cucumber.features.CucumberTestRunner'

coverage: ## Run functional tests with coverage and open the aggregate HTML report
	cd scala-services && sbt --server ftest-coverage
	open scala-services/target/out/jvm/scala-*/root/classes/scoverage-report/index.html

ftest-down: ## Stop the local test stack and keep its database volume
	$(FTEST_COMPOSE) down

db-up: ## Start development PostgreSQL and wait for readiness
	$(COMPOSE) up -d --wait --wait-timeout 60 db

db-migrate: db-up ## Apply pending Flyway migrations and exit
	$(COMPOSE) run --rm --no-deps migrator

db-down: ## Stop development PostgreSQL and retain its volume
	$(COMPOSE) stop db

.PHONY: recovery-demo
recovery-demo: ## Build and verify the full recovery loop in a disposable Compose project
	cd scala-services && sbt --server migrator/Docker/publishLocal management/Docker/publishLocal receiver/Docker/publishLocal scheduler/Docker/publishLocal executor/Docker/publishLocal
	bash scripts/check-recovery.sh

.PHONY: readiness-demo
readiness-demo: export CHECK_READINESS = 1
readiness-demo: recovery-demo ## Exercise management alerts, concurrent intake and restart recovery

.PHONY: operator-demo
operator-demo: export CHECK_OPERATORS = 1
operator-demo: recovery-demo ## Verify audited pause, resume and manual replay after a timeout

.PHONY: console-build console-up tenant-console-build platform-console-build
console-build: tenant-console-build ## Build the tenant console

tenant-console-build: ## Compile tenant-console
platform-console-build: ## Compile platform-console
tenant-console-build platform-console-build:
	cd $(patsubst %-build,%,$@) && docker run --rm -v "$$PWD:/ui" -v "$$PWD/../console-login.ts:/console-login.ts:ro" -w /ui node:22-alpine sh -c 'npm ci --no-audit --no-fund && npm run build'

console-up: console-build ## Start the console and configured management and receiver APIs on localhost
	cd scala-services && sbt --server migrator/Docker/publishLocal management/Docker/publishLocal receiver/Docker/publishLocal
	$(COMPOSE) --profile console up -d console

.PHONY: console-demo
console-demo: console-build ## Launch a disposable operator console with sample transactions
	cd scala-services && sbt --server migrator/Docker/publishLocal management/Docker/publishLocal receiver/Docker/publishLocal
	bash scripts/console-demo.sh

.PHONY: console-down
console-down: ## Stop the console and APIs without removing database data
	$(COMPOSE) --profile console stop console management api

LOCAL_SAAS := docker compose -f local-saas-compose.yaml

.PHONY: localsaas-up localsaas-down
localsaas-up: tenant-console-build platform-console-build ## Build and start both SaaS consoles and their services
	cd scala-services && sbt --server migrator/Docker/publishLocal management/Docker/publishLocal platform/Docker/publishLocal receiver/Docker/publishLocal
	bash scripts/localsaas-up.sh

localsaas-down: ## Stop the local SaaS stack and retain PostgreSQL data
	$(LOCAL_SAAS) down

.PHONY: localsaas-update localsaas-help
localsaas-update: ## Rebuild one running service, e.g. make localsaas-update SERVICE=retry-mgmt-service
	@bash scripts/localsaas-update.sh "$${SERVICE:-}"

localsaas-help: ## Show local SaaS commands and available service names
	@printf '%s\n' \
		'make localsaas-up                                  Start the full stack' \
		'make localsaas-update SERVICE=retry-mgmt-service   Rebuild the management API' \
		'make localsaas-update SERVICE=retry-receiver       Rebuild the HTTP receiver' \
		'make localsaas-update SERVICE=retry-console        Rebuild the tenant console' \
		'make localsaas-update SERVICE=platform-console     Rebuild the platform console' \
		'make localsaas-update SERVICE=retry-platform-service  Rebuild the platform API' \
		'make localsaas-down                                Stop the stack and retain the database' \
		'Updates keep current ports and credentials. The migrator and database stay untouched.'

.PHONY: clients-demo
clients-demo: tenant-console-build platform-console-build ## Verify client grants and credential rotation in a disposable local stack
	cd scala-services && sbt --server migrator/Docker/publishLocal management/Docker/publishLocal platform/Docker/publishLocal receiver/Docker/publishLocal
	bash scripts/check-clients.sh

.PHONY: tenant-recovery-demo
tenant-recovery-demo: ## Verify shared tenant isolation across worker restarts and Kafka replay
	cd scala-services && sbt --server migrator/Docker/publishLocal receiver/Docker/publishLocal scheduler/Docker/publishLocal executor/Docker/publishLocal
	bash scripts/check-tenant-recovery.sh


export CONFIG ENV
.PHONY: kafka-test
kafka-test: ## Exercise private TLS Kafka ACLs and broker replacement locally
	bash cdk/test/kafka.sh

.PHONY: cdk-test cdk-prerequisite-test cdk-prerequisite-synth
cdk-test: ## Validate CDK configuration and stack boundaries
	bash cdk/run.sh test

cdk-prerequisite-test: cdk-test
cdk-prerequisite-synth: ## Compatibility alias for OnPrem synthesis
	CONFIG="$${CONFIG:-$${CDK_CONFIG:+cdk/onprem/prerequisite/$$CDK_CONFIG}}" bash cdk/run.sh onprem-prerequisite-synth

.PHONY: saas-platform-prerequisite-synth saas-platform-prerequisite-deploy
saas-platform-prerequisite-synth: ## Synthesize saas-platform-prerequisite with ENV or CONFIG
	bash cdk/run.sh $@
saas-platform-prerequisite-deploy: ## Verify AWS account and deploy saas-platform-prerequisite
	bash cdk/run.sh $@

.PHONY: saas-platform-runtime-synth saas-platform-runtime-deploy
saas-platform-runtime-synth: ## Synthesize saas-platform-runtime with ENV or CONFIG
	bash cdk/run.sh $@
saas-platform-runtime-deploy: ## Verify AWS account and deploy saas-platform-runtime
	bash cdk/run.sh $@

.PHONY: saas-tenant-prerequisite-synth saas-tenant-prerequisite-deploy
saas-tenant-prerequisite-synth: ## Synthesize saas-tenant-prerequisite with ENV or CONFIG
	bash cdk/run.sh $@
saas-tenant-prerequisite-deploy: ## Verify AWS account and deploy saas-tenant-prerequisite
	bash cdk/run.sh $@

.PHONY: saas-tenant-runtime-synth saas-tenant-runtime-deploy
saas-tenant-runtime-synth: ## Synthesize saas-tenant-runtime with ENV or CONFIG
	bash cdk/run.sh $@
saas-tenant-runtime-deploy: ## Verify AWS account and deploy saas-tenant-runtime
	bash cdk/run.sh $@

.PHONY: onprem-prerequisite-synth onprem-prerequisite-deploy
onprem-prerequisite-synth: ## Synthesize onprem-prerequisite with ENV or CONFIG
	bash cdk/run.sh $@
onprem-prerequisite-deploy: ## Verify AWS account and deploy onprem-prerequisite
	bash cdk/run.sh $@

.PHONY: onprem-runtime-synth onprem-runtime-deploy
onprem-runtime-synth: ## Synthesize onprem-runtime with ENV or CONFIG
	bash cdk/run.sh $@
onprem-runtime-deploy: ## Verify AWS account and deploy onprem-runtime
	bash cdk/run.sh $@

.PHONY: onprem-runtime-publish saas-platform-runtime-publish saas-tenant-runtime-publish onprem-runtime-migrate saas-platform-runtime-migrate
onprem-runtime-publish saas-platform-runtime-publish saas-tenant-runtime-publish: ## Publish packaged images to ECR (POSTGRES_CA=/path/to/bundle.pem, optional SERVICE)
	bash cdk/run.sh $@

onprem-runtime-migrate saas-platform-runtime-migrate: ## Run the deployed Flyway task and verify its exit status
	bash cdk/run.sh $@

.PHONY: release release-check
release: ## Package an internal customer release candidate with VERSION=x.y.z[-prerelease]
	bash distribution/build.sh "$(VERSION)"

release-check: ## Exercise the extracted release in disposable Compose and synthesize OnPrem
	bash distribution/verify.sh "$(VERSION)"

.PHONY: onprem-preflight
onprem-preflight: ## Check paired first-install profiles offline (PREREQ_CONFIG and RUNTIME_CONFIG)
	@test -f "$(PREREQ_CONFIG)" && test -f "$(RUNTIME_CONFIG)" || { echo "Provide PREREQ_CONFIG and RUNTIME_CONFIG JSON paths"; exit 2; }
	docker run --rm -v "$(CURDIR)/cdk:/app" -v "$(abspath $(PREREQ_CONFIG)):/prereq.json:ro" -v "$(abspath $(RUNTIME_CONFIG)):/runtime.json:ro" -w /app node:22-alpine sh -ec 'npm ci --ignore-scripts --no-audit --no-fund && npm run build && node dist/onprem/preflight.js /prereq.json /runtime.json'
