COMPOSE := docker compose -f scala-services/compose.yaml
FTEST_COMPOSE := docker compose -f scala-services/compose-ftests.yaml

.PHONY: help db-up db-migrate db-down ftest-up ftest-run ftest-down coverage

help: ## List available commands
	@awk -F ':.*## ' '/^[a-zA-Z0-9_-]+:.*## / {printf "  make %-14s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

ftest-up: ## Start PostgreSQL and Floci for local functional tests and wait for readiness
	$(FTEST_COMPOSE) up -d --wait --wait-timeout 60
	# POSTGRES_DB only initializes a new volume.
	@printf '%s\n' "SELECT 'CREATE DATABASE retryagain_ftests' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'retryagain_ftests')" '\gexec' | \
		$(FTEST_COMPOSE) exec -T db psql -X -U postgres -d postgres -v ON_ERROR_STOP=1

.PHONY: load-test
load-test: ## Measure receiver, scheduler and bulk worker using isolated PostgreSQL
	cd scala-services && CUCUMBER_FEATURES=classpath:cucumber/features/Load.feature CUCUMBER_FILTER_TAGS=@load LOAD_ROWS=$${LOAD_ROWS:-2001} LOAD_SCHEDULER_BATCH=$${LOAD_SCHEDULER_BATCH:-100} LOAD_BULK_BATCH=$${LOAD_BULK_BATCH:-500} ./build.sh

ftest-run: ## Run the JUnit Cucumber suite against the running test database
	cd scala-services && FLOCI_ENDPOINT="http://$$(docker compose -f compose-ftests.yaml port floci 4566)" sbt --server 'cucumberTests/testOnly cucumber.features.CucumberTestRunner'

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
	cd scala-services && sbt --server migratorService/Docker/publishLocal managementService/Docker/publishLocal archiveService/Docker/publishLocal receiverService/Docker/publishLocal schedulerService/Docker/publishLocal executorService/Docker/publishLocal
	bash scripts/check-recovery.sh

.PHONY: readiness-demo
readiness-demo: export CHECK_READINESS = 1
readiness-demo: recovery-demo ## Exercise management alerts, concurrent intake and restart recovery

.PHONY: operator-demo
operator-demo: export CHECK_OPERATORS = 1
operator-demo: recovery-demo ## Verify audited pause, resume and manual replay after a timeout

.PHONY: console-build retry-console-build console-up
console-build: retry-console-build ## Build retry-console
retry-console-build: ## Compile the console
	cd retry-console && docker run --rm -v "$$PWD:/ui" -v "$$PWD/../console-login.ts:/console-login.ts:ro" -w /ui node:22-alpine sh -c 'npm ci --no-audit --no-fund && npm run build'

console-up: console-build ## Start the console and configured management and receiver APIs on localhost
	cd scala-services && sbt --server migratorService/Docker/publishLocal managementService/Docker/publishLocal archiveService/Docker/publishLocal receiverService/Docker/publishLocal
	$(COMPOSE) --profile console up -d console archive

.PHONY: console-demo
console-demo: console-build ## Launch a disposable operator console with sample transactions
	cd scala-services && sbt --server migratorService/Docker/publishLocal managementService/Docker/publishLocal archiveService/Docker/publishLocal receiverService/Docker/publishLocal
	bash scripts/console-demo.sh

.PHONY: console-down
console-down: ## Stop the console and APIs without removing database data
	$(COMPOSE) --profile console stop console management api archive

LOCAL := docker compose -f local-compose.yaml
.PHONY: local-build local-up local-down local-update local-ps local-token clients-demo
local-build: retry-console-build ## Build all local services and the console
	cd scala-services && sbt --server migratorService/Docker/publishLocal managementService/Docker/publishLocal archiveService/Docker/publishLocal receiverService/Docker/publishLocal kafkaReceiverService/Docker/publishLocal bulkRetryWorkerService/Docker/publishLocal schedulerService/Docker/publishLocal executorService/Docker/publishLocal

local-up: local-build ## Start the complete retry stack on localhost
	bash scripts/local-up.sh

local-down: ## Stop the stack and keep data
	$(LOCAL) --profile demo down

local-ps: ## Show local service status
	$(LOCAL) --profile demo ps -a

local-token: ## Show the current temporary local operator token
	@$(LOCAL) exec -T local-issuer cat /run/local/operator && echo

local-update: ## Rebuild one service with SERVICE=retry-console, retry-mgmt-service, retry-receiver, kafka-receiver, bulk-retry-worker, archive, scheduler or executor
	@bash scripts/local-update.sh "$${SERVICE:-}"

clients-demo: local-build ## Exercise local API client administration
	bash scripts/check-clients.sh

export CONFIG ENV
.PHONY: kafka-test
kafka-test: ## Exercise private TLS Kafka ACLs and broker replacement locally
	bash cdk/test/kafka.sh

.PHONY: cdk-test cdk-prerequisite-test cdk-prerequisite-synth
cdk-test: ## Validate CDK configuration and stack boundaries
	bash cdk/run.sh test

cdk-prerequisite-test: cdk-test
cdk-prerequisite-synth: ## Compatibility alias for OnPrem synthesis
	CONFIG="$${CONFIG:-$${CDK_CONFIG:+cdk/prerequisite/$$CDK_CONFIG}}" bash cdk/run.sh onprem-prerequisite-synth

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

.PHONY: onprem-runtime-publish onprem-runtime-migrate
onprem-runtime-publish: ## Publish packaged images to ECR (POSTGRES_CA=/path/to/bundle.pem, optional SERVICE)
	bash cdk/run.sh $@

onprem-runtime-migrate: ## Run the deployed Flyway task and verify its exit status
	bash cdk/run.sh $@

.PHONY: release release-check
release: ## Package an internal customer release candidate with VERSION=x.y.z[-prerelease]
	bash distribution/build.sh "$(VERSION)"

release-check: ## Exercise the extracted release in disposable Compose and synthesize OnPrem
	bash distribution/verify.sh "$(VERSION)"

.PHONY: onprem-preflight
onprem-preflight: ## Check paired first-install profiles offline (PREREQ_CONFIG and RUNTIME_CONFIG)
	@test -f "$(PREREQ_CONFIG)" && test -f "$(RUNTIME_CONFIG)" || { echo "Provide PREREQ_CONFIG and RUNTIME_CONFIG JSON paths"; exit 2; }
	docker run --rm -v "$(CURDIR)/cdk:/app" -v "$(abspath $(PREREQ_CONFIG)):/prereq.json:ro" -v "$(abspath $(RUNTIME_CONFIG)):/runtime.json:ro" -w /app node:22-alpine sh -ec 'npm ci --ignore-scripts --no-audit --no-fund && npm run build && node dist/preflight.js /prereq.json /runtime.json'

.PHONY: local-demo
local-demo: ## Create a local no-op policy and verify three attempts in the console API
	python3 scripts/local-demo.py

.PHONY: local-http-demo
local-http-demo: ## Verify one HTTP callback and automatic success acknowledgment
	python3 scripts/local-demo.py --http

.PHONY: local-kafka-demo
local-kafka-demo: ## Verify console Kafka submission, scheduling and direct Kafka SUCCESS
	python3 scripts/local-demo.py --kafka

.PHONY: local-bulk-demo
local-bulk-demo: ## Verify asynchronous retries, throttling, controls and scheduler delivery
	python3 scripts/local-demo.py --bulk

.PHONY: aws-sender-token
aws-sender-token: ## Copy the AWS pilot BillingService sender token to the macOS clipboard
	AWS_PROFILE=megaphone-admin python3 scripts/pilot-sender-token.py

.PHONY: openapi openapi-check api-docs
openapi: ## Refresh published OpenAPI and Postman files from Smithy
	cd scala-services && sbt --server 'smithydef/compile'
	python3 scripts/export-openapi.py

openapi-check: ## Check API documentation for drift without rewriting files
	cd scala-services && sbt --server 'smithydef/compile'
	python3 scripts/export-openapi.py --check
	python3 scripts/check-api-docs.py

api-docs: ## Serve interactive Swagger UI on localhost with the local stack running
	@echo "Open http://127.0.0.1:8090 (Ctrl-C to stop)"
	docker run --rm --network retryagain-local_default -p 127.0.0.1:8090:8080 \
	  -v "$(CURDIR)/docs/api:/reference:ro" --entrypoint nginx \
	  swaggerapi/swagger-ui:v5.21.0 -c /reference/nginx.conf -g 'daemon off;'
