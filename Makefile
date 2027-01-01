.DEFAULT_GOAL := help
SHELL = bash
.ONESHELL:

EXPERIMENTAL_FEATURES = nix-command flakes ca-derivations
DARWIN_SOURCE ?= .
DARWIN_HOST ?= $(shell uname --nodename)
DARWIN_SYSTEM = $(DARWIN_SOURCE)\#darwinConfigurations.$(DARWIN_HOST).system
HM_SOURCE ?= ./
HM_HOST ?= $(shell uname --nodename)
HM_BUILD_FLAGS ?=
HM_PROFILE = $${XDG_STATE_HOME:-$$HOME/.local/state}/nix/profiles/home-manager

.PHONY: flake-update
flake-update:
	nix flake lock --update-input

.PHONY: hm/apply
## hm/apply: build and activate current user
hm/apply: hm/generate
	./result/activate

.PHONY: host/apply
## host/apply: build and activate current system
host/apply: host/generate
	if [[ "$$(uname -o)" == "Darwin" ]]; then
		nvd diff /run/current-system ./result && \
			./result/sw/bin/darwin-rebuild switch --sudo --no-write-lock-file --flake '$(DARWIN_SOURCE)#$(DARWIN_HOST)'
	else
		sudo nixos-rebuild switch --flake .#$$(uname --nodename)
	fi

.PHONY: hm/generate
## hm/generate: build current user
hm/generate:
	nix build $(HM_BUILD_FLAGS) "$(HM_SOURCE)#homeConfigurations.$$USER@$(HM_HOST).activationPackage"

.PHONY: hm/generate-diff
## hm/generate-diff: build current user and show diff
hm/generate-diff: hm/generate
	if [[ -e "$(HM_PROFILE)" ]]; then
		nvd diff "$(HM_PROFILE)" ./result
	else
		echo 'No active Home Manager generation to compare against.'
	fi

.PHONY: host/generate
## host/generate: build current system
host/generate:
	if [[ "$$(uname -o)" == "Darwin" ]]; then
		nix build --no-write-lock-file '$(DARWIN_SYSTEM)'
	else
		sudo nixos-rebuild build --flake .#$$(uname --nodename)
	fi

.PHONY: host/generate-diff
## host/generate-diff: build current system and show diff
host/generate-diff: host/generate
	nvd diff /run/current-system ./result

.PHONY: falcon/apply
## falcon/apply: apply configuration to falcon server
falcon/apply:
	nixos-rebuild --target-host admin@10.0.0.50 --sudo --flake '.#falcon' switch

.PHONY: falcon/generate
## falcon/generate: build falcon current system
falcon/generate:
	nixos-rebuild build --flake '.#falcon'

.PHONY: falcon/generate-diff
## falcon/generate-diff: build falcon current system and show diff
falcon/generate-diff:
	nixos-rebuild build --flake '.#falcon' && nvd diff /run/current-system ./result

.PHONY: dev-mac/apply dev-mac/generate dev-mac/generate-diff
## dev-mac/apply: build, show diff, and apply dev-mac over SSH (or locally on dev-mac)
## dev-mac/generate: build dev-mac without activation
## dev-mac/generate-diff: build dev-mac and compare against its running system
dev-mac/apply dev-mac/generate dev-mac/generate-diff:
	if [[ "$$(uname -o)" == Darwin && "$$(uname --nodename)" == dev-mac ]]; then
		$(MAKE) host/$(@F)
	else
		bash scripts/dev-mac/apply.sh '$(@F)'
	fi

.PHONY: dev-mac/hm-apply dev-mac/hm-generate dev-mac/hm-generate-diff
## dev-mac/hm-apply: build, show diff, and activate Home Manager on dev-mac over SSH (or locally on dev-mac)
## dev-mac/hm-generate: build dev-mac Home Manager without activation
## dev-mac/hm-generate-diff: build dev-mac Home Manager and compare against its active generation
dev-mac/hm-generate: HM_TARGETS = hm/generate
dev-mac/hm-generate-diff: HM_TARGETS = hm/generate-diff
dev-mac/hm-apply: HM_TARGETS = hm/generate-diff hm/apply
dev-mac/hm-apply dev-mac/hm-generate dev-mac/hm-generate-diff:
	if [[ "$$(uname -o)" == Darwin && "$$(uname --nodename)" == dev-mac ]]; then
		$(MAKE) $(HM_TARGETS)
	else
		bash scripts/dev-mac/apply.sh '$(@F)'
	fi

.PHONY: check/linux check/darwin test/all
## check/linux: run Linux module tests and isolated Home Manager module sweep
check/linux:
	nix build --no-link '.#checks.x86_64-linux.module-tests'
	nix develop -c python3 checks/isolated-modules.py x86_64-linux checks/isolated-modules.py

## check/darwin: run aarch64-darwin module tests, isolation sweep, and dev-mac system build (locally on Darwin, or on dev-mac over SSH)
check/darwin:
	if [[ "$$(uname -o)" == Darwin ]]; then
		src_dir="$(patsubst path:%,%,$(DARWIN_SOURCE))"
		nix build --no-write-lock-file --no-link \
			'$(DARWIN_SOURCE)#checks.aarch64-darwin.module-tests' \
			'$(DARWIN_SOURCE)#checks.aarch64-darwin.darwin-dev-mac'
		(cd "$$src_dir" && python3 checks/isolated-modules.py aarch64-darwin checks/isolated-modules.py)
	else
		bash scripts/dev-mac/check.sh
	fi

## test/all: run both Linux and macOS (dev-mac) test suites
test/all: check/linux check/darwin

.PHONY: hm/install
## hm/install: install nix for home-manager
hm/install:
	sh <(curl -L https://nixos.org/nix/install) --daemon
	PATH=$$PATH:/nix/var/nix/profiles/default/bin nix-env -iA nixpkgs.nixFlakes
	@echo "TODO: need to source /nix/var/nix/profiles/default/etc/profile.d/nix.sh"

.PHONY: darwin/install
## darwin/install: install nix darwin
darwin/install:
	sh <(curl -L https://nixos.org/nix/install) --daemon
	PATH=$$PATH:/nix/var/nix/profiles/default/bin nix-env -iA nixpkgs.nixFlakes
	sudo sh -c "echo 'experimental-features = \"$(EXPERIMENTAL_FEATURES)\"' >> /etc/nix/nix.conf"
	echo "TODO: need to source /nix/var/nix/profiles/default/etc/profile.d/nix.sh"

.PHONY: darwin-install-brew
## darwin-install-brew: install brew
darwin-install-brew:
	/bin/bash -c "$$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

.PHONY: docker/vm-builder
## docker/vm-builder: build docker image to build a vm dev instance from darwin
docker/vm-builder:
	docker image load < $$(nix build '.#vmBuilderImage' --no-link --json | jq '.[].outputs.out' -Mr)

.PHONY: build/dev-vm
## build/dev-vm: build vmware vm. param output_path, default pwd
build/dev-vm:
	out_path=$$output_path
	if [[ $$out_path == "" ]]; then
		out_path=$$(pwd)
	fi
	vm_builder_image="nix-builder:latest"
	docker run -it --rm -v $$out_path:/output:rw $$vm_builder_image /bin/create-vm 'github:vdesjardins/nix-config/feat-linux-vm#os-images.vmware.dev-vm'

.PHONY: builder/start
## builder/start: start a darwin builder vm https://nixos.org/manual/nixpkgs/stable/#sec-darwin-builder
# To exit, Ctrl-a + c to open qemu prompt and type quit
builder/start:
	nix run 'nixpkgs#darwin.linux-builder'

.PHONY: builder/dev-vm
## builder/dev-vm: build vmware vm directly using a darwin builder
builder/dev-vm:
	nix build ".#nixosConfigurations.dev-vm.config.formats.vmware"

.PHONY: help
## help: Prints this help message
help:
	@echo "Usage: \n"
	@sed -n 's/^##//p' ${MAKEFILE_LIST} | column -t -s ':' |  sed -e 's/^/ /'
