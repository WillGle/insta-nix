# Thin entrypoints. The Makefile is the human interface; scripts/insta-nix is
# the low-level dispatcher. The fast and release validation lanes remain
# scripts/validate-fast.sh and scripts/validate-release.sh.
HOST ?= laptop
HOSTS ?= laptop laptop-base minimal workspace personal
FLAKE ?= git+file://$(CURDIR)
RELEASE_ARGS ?=

.PHONY: quick check build build-all switch diff update release bench-startup install install-minimal test clean optimize

quick:
	./scripts/validate-fast.sh

check:
	INSTA_NIX_ROOT="$(CURDIR)" ./scripts/insta-nix check

build:
	INSTA_NIX_ROOT="$(CURDIR)" ./scripts/insta-nix build --apply $(HOST)

build-all:
	for host in $(HOSTS); do \
		INSTA_NIX_ROOT="$(CURDIR)" ./scripts/insta-nix build --apply $$host || exit; \
	done

switch:
	sudo nixos-rebuild switch --flake $(FLAKE)#$(HOST)

diff:
	nix build --no-write-lock-file \
		$(FLAKE)#nixosConfigurations.$(HOST).config.system.build.toplevel \
		--out-link result-new
	nix store diff-closures /run/current-system ./result-new
	rm -f result-new

update:
	nix flake update

release:
	./scripts/validate-release.sh $(RELEASE_ARGS)

bench-startup:
	nix develop --command ./scripts/bench/startup.sh

# The verified release installer owns partitioning. It is intentionally not a
# raw disko wrapper: the manifest, disk identity, and inventory checks are the
# safety boundary.
install:
	./install.sh --menu

# Wipes the disk, creates a 512 MiB ESP and ext4 root, formats both, and
# installs minimal. No swap. Keep it, switch to will, or add a custom host.
install-minimal:
	@test -n "$(disk)" || { printf 'usage: make install-minimal [host=minimal|workspace|personal] disk=/dev/...\\n' >&2; exit 2; }
	sudo ./scripts/install-minimal.sh $(if $(host),--host "$(host)") "$(disk)"

test:
	nix build --no-link --no-update-lock-file --no-write-lock-file \
		$(FLAKE)#test-host-vm

clean:
	rm -f result result-new
	sudo nix-collect-garbage --delete-older-than 14d

optimize:
	sudo nix-store --optimise
