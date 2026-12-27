.PHONY: verify onprem-prerequisite-synth onprem-prerequisite-deploy onprem-runtime-synth onprem-runtime-deploy onprem-runtime-publish onprem-runtime-migrate
export ENV CONFIG POSTGRES_CA SERVICE

verify:
	shasum -a 256 -c SHA256SUMS

onprem-prerequisite-synth onprem-prerequisite-deploy onprem-runtime-synth onprem-runtime-deploy onprem-runtime-publish onprem-runtime-migrate:
	bash cdk/run.sh $@
