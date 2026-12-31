.PHONY: verify cdk-preflight foundation-synth runtime-synth cdk-foundation-create cdk-runtime-create cdk-foundation-destroy cdk-runtime-destroy runtime-build
export POD_NAME AWS_ACCOUNT_ID POSTGRES_CA VERSION

verify:
	shasum -a 256 -c SHA256SUMS

foundation-synth runtime-synth cdk-foundation-create cdk-runtime-create cdk-foundation-destroy cdk-runtime-destroy:
	bash cdk/run.sh $@

.PHONY: cdk-runtim-destroy
cdk-runtim-destroy: cdk-runtime-destroy

cdk-preflight:
	bash cdk/run.sh preflight

runtime-build:
	@export VERSION="$$(cat RUNTIME_VERSION)" && bash scripts/runtime-build.sh
