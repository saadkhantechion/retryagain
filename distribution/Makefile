.PHONY: verify cdk-preflight foundation-synth foundation-deploy runtime-synth runtime-deploy runtime-build
export POD_NAME AWS_ACCOUNT_ID POSTGRES_CA VERSION

verify:
	shasum -a 256 -c SHA256SUMS

foundation-synth foundation-deploy runtime-synth runtime-deploy:
	bash cdk/run.sh $@

cdk-preflight:
	bash cdk/run.sh preflight

runtime-build:
	@export VERSION="$$(cat RUNTIME_VERSION)" && bash cdk/run.sh runtime-build && echo "VERSION=$$VERSION"
