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
