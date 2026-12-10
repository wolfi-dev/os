# Now in Stereo!
#
# Useful environment variables:
#
# - ARCH - One of aarch64 or x86_64; run the make on and for this architecture;
#          running aarch64 on x86 is *extremely* slow, so you probably want to
#          use an ARM Workstation instead. Defaults to the current architecture.
#
# - MELANGE_EXTRA_OPTS - Extra command-line options to pass to melange.
#
# - MELANGE_RUNNER - Runner used to build/test packages. One of qemu, docker,
#                    or bubblewrap. qemu is usually the best choice, bubblewrap
#                    uses less resources, and docker might be required for some
#                    tests to work. We should make that consistent.
#
# - MELANGE_TMPDIR - Directory for melange cache and build files. Defaults to
#                    $TMPDIR or /tmp if that isn't set.
#
# - USE_PODMAN - Set to true when the `docker` command is an alias to podman,
#                running in "rootless" mode. This adds appropriate modifications
#                to `docker` commands and other utilities that require different
#                behavior when running as a non-root Linux process. Note that
#                some of these modifications may be specific to podman, or require
#                additional external configuration (ex: install the `podman-docker`
#                package on Fedora).
#
# Useful make targets:
#
# - make debug/{foo} - Builds the {foo} package in debug mode; if a pipeline
#                      command fails, you'll be dropped into a shell running
#                      inside the container for further investigation.
#
# - make local-wolfi - Boot a local container with access to and locally-built
#                      APKs.
#
# - make package/{foo} - Builds the {foo} package.
#
# - make test/{foo} - Tests the {foo} package; if you have a local APK built,
#                     it'll test with that, otherwise it will download it from
#                     the package repo.
#
# - make test-debug/{foo} - Tests the {foo} package in debug mode; if a test
#                           pipeline command fails, you'll be dropped into a
#                           shell running inside the container for debugging.

ARCH ?= $(shell uname -m)
ifeq ($(ARCH), arm64)
	ARCH = aarch64
else ifeq ($(ARCH), amd64)
	ARCH = x86_64
endif

include $(dir $(lastword $(MAKEFILE_LIST)))melange-dirs.mk

MELANGE_TMPDIR := $(if $(MELANGE_TMPDIR),$(MELANGE_TMPDIR),$(if $(TMPDIR),$(TMPDIR),/tmp))
CACHEDIR = $(MELANGE_TMPDIR)/melange-cache
TARGETDIR = packages/$(ARCH)

MELANGE ?= $(shell which melange)
WOLFICTL ?= $(shell which wolfictl)
KEY ?= local-melange.rsa
REPO ?= $(shell pwd)/packages
QEMU_KERNEL_REPO := https://apk.cgr.dev/chainguard-private/

MELANGE_RUNNER ?= qemu
MELANGE_OPTS += --runner=$(MELANGE_RUNNER)
MELANGE_TEST_OPTS += --runner=$(MELANGE_RUNNER)
QEMU_KERNEL_IMAGE ?= kernel/$(ARCH)/vmlinuz
ifeq ($(MELANGE_RUNNER),qemu)
	QEMU_KERNEL_DEP = $(QEMU_KERNEL_IMAGE)
	export QEMU_KERNEL_IMAGE
endif

MELANGE_OPTS += --apk-cache-dir=$(CACHEDIR)
MELANGE_OPTS += --arch=$(ARCH)
MELANGE_OPTS += --cache-dir=$(CACHEDIR)
MELANGE_OPTS += --cleanup
MELANGE_OPTS += $(foreach d,$(MELANGE_ENV_DIRS),--env-file=$(d)/build-$(ARCH).env --env-file=$(d)/build-common.env)
MELANGE_OPTS += --git-repo-url=https://github.com/wolfi-dev/os
MELANGE_OPTS += --keyring-append=$(KEY).pub
MELANGE_OPTS += --license=Apache-2.0
MELANGE_OPTS += --namespace=wolfi
MELANGE_OPTS += --package-append=busybox
MELANGE_OPTS += $(addprefix --pipeline-dirs=,$(MELANGE_PIPELINE_DIRS))
MELANGE_OPTS += --repository-append=$(REPO)
MELANGE_OPTS += --repository-append=https://apk.cgr.dev/chainguard
MELANGE_OPTS += --signing-key=$(KEY)
MELANGE_OPTS += $(MELANGE_EXTRA_OPTS)

# Enter interactive mode on failure for debug
MELANGE_DEBUG_OPTS += --debug
MELANGE_DEBUG_OPTS += --interactive
MELANGE_DEBUG_OPTS += --package-append=apk-tools
MELANGE_DEBUG_OPTS += $(MELANGE_OPTS)

# Enter interactive mode on test failure for debug
MELANGE_DEBUG_TEST_OPTS += --interactive

# These are separate from MELANGE_OPTS because for building we need additional
# ones that are not defined for tests.
MELANGE_TEST_OPTS += --repository-append=$(REPO)
MELANGE_TEST_OPTS += --keyring-append=$(KEY).pub
MELANGE_TEST_OPTS += --arch=$(ARCH)
MELANGE_TEST_OPTS += $(addprefix --pipeline-dirs=,$(MELANGE_PIPELINE_DIRS))
MELANGE_TEST_OPTS += --repository-append=https://apk.cgr.dev/chainguard
MELANGE_TEST_OPTS += --test-package-append=wolfi-base
MELANGE_TEST_OPTS += --debug
MELANGE_TEST_OPTS += $(MELANGE_EXTRA_OPTS)

ifeq ($(LINT), yes)
	MELANGE_OPTS += --fail-on-lint-warning
endif

SOURCE_DATE_EPOCH := $(shell git --no-pager log -1 --pretty=%ct 2>/dev/null || jj log -r @ --no-graph -T 'committer.timestamp().utc().format("%s")' 2>/dev/null || echo 0)
ifeq ($(SOURCE_DATE_EPOCH),0)
  $(error setting SOURCE_DATE_EPOCH failed - $(SOURCE_DATE_EPOCH))
endif
export SOURCE_DATE_EPOCH

DOCKER_PLATFORM_ARG := $(shell \
  case $(ARCH) in \
	(aarch64) darch=arm64;; \
	(x86_64) darch=amd64;; \
	(*) echo "unknown-docker-platform-arch-$(ARCH)"; exit 1;; \
  esac ; \
  echo "--platform=linux/$$darch" \
)

# Rootless podman on an SELinux-enforcing host cannot read host directories
# shared with a container unless they are relabeled first. Set USE_PODMAN to
# true to append "relabel=private" to --mount arguments and ":Z" to --volume
# arguments, which relabels the source paths on the host. Docker rejects
# "relabel", hence the default of false.
USE_PODMAN ?= false
ifeq ($(filter true yes 1,$(USE_PODMAN)),)
MOUNT_RELABEL_OPT :=
VOLUME_RELABEL_OPT :=
else
MOUNT_RELABEL_OPT := ,relabel=private
VOLUME_RELABEL_OPT := :Z
endif



$(KEY):
	$(MELANGE) keygen $(KEY)

.PHONY: cache
cache:
	mkdir -p $(CACHEDIR)

.PHONY: clean
clean:
	rm -rf packages/$(ARCH)
	rm -rf kernel/

.PHONY: clean-cache
clean-cache:
	rm -rf $(CACHEDIR)

.PHONY: fetch-kernel
fetch-kernel:
	rm -rf kernel/$(ARCH)
	$(MAKE) kernel/$(ARCH)/vmlinuz

kernel/%/APKINDEX.tar.gz:
	@$(call authget,apk.cgr.dev,$@,$(QEMU_KERNEL_REPO)/$(ARCH)/APKINDEX.tar.gz)

kernel/%/APKINDEX: kernel/%/APKINDEX.tar.gz
	tar -x -C kernel --to-stdout -f $< APKINDEX > $@.tmp.$$$$ && mv $@.tmp.$$$$ $@
	touch $@

kernel/%/chosen: kernel/%/APKINDEX
	# Extract lines with 'P:linux-qemu-melange' and the following line that contains the version
	# This approach is compatible with both GNU and BSD sed
	awk '/^P:linux-qemu-melange$$/ {print; getline; print}' $< > kernel/$*/available
	grep '^V:' kernel/$*/available | sed 's/V://' | \
		sort -V | tail -n1 > $@.tmp
	# Sanity check that this looks like an apk version
	grep -E '^([0-9]+\.)+[0-9]+-r[0-9]+$$' $@.tmp
	mv $@.tmp $@

kernel/%/linux.apk: kernel/%/chosen
	@$(call authget,apk.cgr.dev,$@,$(QEMU_KERNEL_REPO)/$*/linux-qemu-melange-$(shell cat kernel/$*/chosen).apk)

kernel/%/vmlinuz: kernel/%/linux.apk
	# Guest kernels install to usr/lib/chainguard/guest-kernels/<flavor>/,
	# not /boot -- see pipelines/kernel/install.yaml. vmlinuz there is a
	# symlink to kernel.image, so copy the image to get a real file.
	# cp gives the target a current mtime, so it stays newer than the
	# .apk it came from and make does not re-extract on every run.
	# Do not suppress tar's stderr here. GNU tar warns about apk's own
	# APK-TOOLS.checksum.SHA1 pax headers; they are harmless and do not
	# affect exit status, and hiding them also hid the error naming the
	# missing path -- see a705fd9. --warning=... is GNU-only and BSD tar
	# (macOS /usr/bin/tar) rejects it outright.
	tmpd=kernel/.$$$$; \
	rel=usr/lib/chainguard/guest-kernels/qemu/kernel.image; \
	mkdir -p $$tmpd $(dir $@); \
	tar -x -C $$tmpd -f $< usr/lib/chainguard/guest-kernels/; rc=$$?; \
	if [ $$rc -eq 0 ]; then \
		if [ -f "$$tmpd/$$rel" ]; then \
			cp "$$tmpd/$$rel" $@.tmp && mv $@.tmp $@; rc=$$?; \
		else \
			echo "ERROR: no qemu guest kernel in $< (looked for $$rel)" >&2; \
			rc=1; \
		fi; \
	else \
		echo "ERROR: $< has no usr/lib/chainguard/guest-kernels/ tree" >&2; \
	fi; \
	rm -Rf $$tmpd; \
	exit $$rc

yamls := $(wildcard *.yaml)
pkgs := $(subst .yaml,,$(yamls))
pkg_targets = $(foreach name,$(pkgs),package/$(name))
$(pkg_targets): package/%: cache
	$(eval yamlfile := "$*.yaml")
	$(eval pkgver := $(shell $(MELANGE) package-version "$(yamlfile)"))
	@printf "Building package $* with version $(pkgver) from file $(yamlfile)\n"
	$(MAKE) "yamlfile=$(yamlfile)" "pkgname=$*" "packages/$(ARCH)/$(pkgver).apk"

packages/$(ARCH)/%.apk: $(KEY) $(QEMU_KERNEL_DEP) $(yamlfile)
	@[ -n "$(pkgname)" ] || { echo "$@: pkgname is not set"; exit 1; }
	@[ -n "$(yamlfile)" ] || { echo "$@: yamlfile is not set"; exit 1; }
	mkdir -p "./$(pkgname)/"
	$(MELANGE) build "$(yamlfile)" $(MELANGE_OPTS) "--source-dir=./$(pkgname)/"

docker_pkg_targets = $(foreach name,$(pkgs),docker-package/$(name))
$(docker_pkg_targets): docker-package/%:
	@echo "Building using docker runner"
	MELANGE_RUNNER=docker make package/$*

dbg_targets = $(foreach name,$(pkgs),debug/$(name))
$(dbg_targets): debug/%: cache $(KEY) $(QEMU_KERNEL_DEP)
	$(eval yamlfile := "$*.yaml")
	$(eval pkgver := $(shell $(MELANGE) package-version "$(yamlfile)"))
	@printf "Building package $* with version $(pkgver) from file $(yamlfile)\n"
	mkdir -p "./$*/"
	$(call set_source_date_epoch "$(yamlfile)"")
	$(MELANGE) build "$(yamlfile)" $(MELANGE_DEBUG_OPTS) "--source-dir=./$(*)/"

# A package with an apko.yaml runs an in-test docker/apko/k3s pipeline that builds an
# OCI image from itself. melange doesn't deliver the local apks into the test guest,
# so stage the built apks into ./<pkg>/local-packages/<arch> (a signed index resolved
# via @local). No-op for packages without apko.yaml; in CI the guest's
# /etc/apk/repositories provides the presubmit repo instead.
define stage_local_packages
	@if [ -f ./$(1)/apko.yaml ]; then \
		ls $(REPO)/$(ARCH)/$(1)-*.apk >/dev/null 2>&1 || { echo "ERROR: $(1) has apko.yaml (in-test docker+apko) but no built apks in $(REPO)/$(ARCH)/; run 'make package/$(1)' first" >&2; exit 1; }; \
		printf "Staging local apks into ./%s/local-packages\n" "$(1)"; \
		rm -rf ./$(1)/local-packages; mkdir -p ./$(1)/local-packages/$(ARCH); \
		cp $(REPO)/$(ARCH)/$(1)-*.apk ./$(1)/local-packages/$(ARCH)/; \
		$(MELANGE) index --signing-key $(KEY) -o ./$(1)/local-packages/$(ARCH)/APKINDEX.tar.gz ./$(1)/local-packages/$(ARCH)/*.apk >/dev/null; \
	fi
endef

define cleanup_local_packages
	if [ -f ./$(1)/apko.yaml ]; then rm -rf ./$(1)/local-packages; fi
endef

test_targets = $(foreach name,$(pkgs),test/$(name))
$(test_targets): test/%: cache $(KEY) $(QEMU_KERNEL_DEP)
	mkdir -p ./$(*)/
	$(eval yamlfile := $*.yaml)
	$(eval pkgver := $(shell $(MELANGE) package-version $(yamlfile)))
	@printf "Testing package $* with version $(pkgver) from file $(yamlfile)\n"
	$(call stage_local_packages,$(*))
	@rc=0; \
	$(MELANGE) test $(yamlfile) $(MELANGE_TEST_OPTS) --source-dir=./$(*)/ || rc=$$?; \
	$(call cleanup_local_packages,$(*)); \
	exit $$rc

docker_test_targets = $(foreach name,$(pkgs),docker-test/$(name))
$(docker_test_targets): docker-test/%:
	@echo "Testing using docker runner"
	MELANGE_RUNNER=docker make test/$*

testdbg_targets = $(foreach name,$(pkgs),test-debug/$(name))
$(testdbg_targets): test-debug/%: cache $(KEY) $(QEMU_KERNEL_DEP)
	mkdir -p ./$(*)/
	$(eval yamlfile := $*.yaml)
	$(eval pkgver := $(shell $(MELANGE) package-version $(yamlfile)))
	@printf "Testing package $* with version $(pkgver) from file $(yamlfile)\n"
	$(call stage_local_packages,$(*))
	@rc=0; \
	$(MELANGE) test $(yamlfile) $(MELANGE_TEST_OPTS) $(MELANGE_DEBUG_TEST_OPTS) --source-dir=./$(*)/ || rc=$$?; \
	$(call cleanup_local_packages,$(*)); \
	exit $$rc

.PHONY: dev-container
dev-container:
	docker run $(DOCKER_PLATFORM_ARG) --pull=always --privileged --rm -it \
		--entrypoint="/bin/bash" \
			--volume="$(PWD):$(PWD)"$(VOLUME_RELABEL_OPT) \
			--workdir="$(PWD)" \
			--env=SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) \
			--env=HTTP_AUTH \
			ghcr.io/wolfi-dev/sdk:latest -il

PACKAGES_CONTAINER_FOLDER ?= /work/packages

# This target spins up a docker container that is helpful for testing local
# changes to the packages. It mounts the local packages folder as a read-only,
# and sets up the necessary keys for you to run `apk add` commands, and then
# test the packages however you see fit.
.PHONY: local-wolfi
local-wolfi: $(KEY)
	mkdir -p "$(PWD)/packages"
	$(eval TMP_REPOS_DIR := $(shell mktemp --tmpdir=$(MELANGE_TMPDIR) -d "$@.XXXXXX")) # todo-linter: ignore
	$(eval TMP_REPOS_FILE := $(TMP_REPOS_DIR)/repositories)
	echo "https://apk.cgr.dev/chainguard" > $(TMP_REPOS_FILE)
	echo "$(PACKAGES_CONTAINER_FOLDER)" >> $(TMP_REPOS_FILE)
ifneq ($(LOCAL_WOLFI_EXTRA_REPO),)
	echo "$(LOCAL_WOLFI_EXTRA_REPO)" >> $(TMP_REPOS_FILE)
endif
	docker run $(DOCKER_PLATFORM_ARG) --pull=always --rm -it \
		--entrypoint="/bin/sh" \
		--mount=type=bind,source="$(PWD)/packages",destination="$(PACKAGES_CONTAINER_FOLDER)",readonly$(MOUNT_RELABEL_OPT) \
		--mount=type=bind,source="$(PWD)/$(KEY).pub",destination="/etc/apk/keys/$(KEY).pub",readonly$(MOUNT_RELABEL_OPT) \
		--mount=type=bind,source="$(TMP_REPOS_FILE)",destination="/etc/apk/repositories",readonly$(MOUNT_RELABEL_OPT) \
		--workdir="$(PACKAGES_CONTAINER_FOLDER)" \
		"cgr.dev/chainguard/wolfi-base:latest" -il
	rm "$(TMP_REPOS_FILE)"
	rmdir "$(TMP_REPOS_DIR)"

# This target spins up a docker container that is helpful for building images
# using local packages.
#
# It mounts the:
#
#  - local packages dir (default: pwd) as a read-only, as /work/packages. This
#    is where the local packages are set up to be fetched from.
#  - local os dir (default: pwd) as a read-only, as /work/os. This is where
#    apko config files should live in. Note that this can be the current
#    directory also.
#
# Both of these can be overridden with PACKAGES_CONTAINER_FOLDER and OS_DIR
# respectively.
#
# It sets up the necessary tools, keys, and repositories for you to run
# apko to build images and then test them. Currently, the apko tool requires a
# few flags to get the image built, but we'll work on getting the viper config
# set up to make this easier.
#
# The resulting image will be in the OUT_DIR, and it is best to specify the
# OUT_DIR as a directory in the host system, so that it will persist after the
# container is done, as well as you can test / iterate with the image and run
# tests in the host.
#
# Example invocation for
#
# mkdir /tmp/out && OUT_DIR=/tmp/out make dev-container-wolfi
#
# Then in the container, you could build an image like this:
#
# apko -C /work/out build --keyring-append /etc/apk/keys/wolfi-signing.rsa.pub \
#  --keyring-append /etc/apk/keys/local-melange.rsa.pub --arch host \
# /work/os/conda-IMAGE.yaml conda-test:test /work/out/conda-test.tar
#
# Then from the host you can run:
#
# docker load -i /tmp/out/conda-test.tar
# docker run -it
.PHONY: dev-container-wolfi
dev-container-wolfi: $(KEY)
	$(eval TMP_REPOS_DIR := $(shell mktemp --tmpdir=$(MELANGE_TMPDIR) -d "$@.XXXXXX")) # todo-linter: ignore
	$(eval TMP_REPOS_FILE := $(TMP_REPOS_DIR)/repositories)
	$(eval OUT_LOCAL_DIR ?= /work/out)
	$(eval OUT_DIR ?= $(shell mktemp --tmpdir=$(MELANGE_TMPDIR) -d))
	$(eval OS_LOCAL_DIR ?= /work/os)
	$(eval OS_DIR ?= $(PWD))
	echo "https://apk.cgr.dev/chainguard" > $(TMP_REPOS_FILE)
	echo "$(PACKAGES_CONTAINER_FOLDER)" >> $(TMP_REPOS_FILE)
ifneq ($(LOCAL_WOLFI_EXTRA_REPO),)
	echo "$(LOCAL_WOLFI_EXTRA_REPO)" >> $(TMP_REPOS_FILE)
endif
	docker run $(DOCKER_PLATFORM_ARG) --pull=always --rm -it \
		--entrypoint="/bin/bash" \
		--mount=type=bind,source="$(OUT_DIR)",destination="$(OUT_LOCAL_DIR)"$(MOUNT_RELABEL_OPT) \
		--mount=type=bind,source="$(OS_DIR)",destination="$(OS_LOCAL_DIR)",readonly$(MOUNT_RELABEL_OPT) \
		--mount=type=bind,source="$(PWD)/packages",destination="$(PACKAGES_CONTAINER_FOLDER)",readonly$(MOUNT_RELABEL_OPT) \
		--mount=type=bind,source="$(PWD)/$(KEY).pub",destination="/etc/apk/keys/$(KEY).pub",readonly$(MOUNT_RELABEL_OPT) \
		--mount=type=bind,source="$(TMP_REPOS_FILE)",destination="/etc/apk/repositories",readonly$(MOUNT_RELABEL_OPT) \
		--workdir="$(PACKAGES_CONTAINER_FOLDER)" \
		"ghcr.io/wolfi-dev/sdk:latest" -il
	rm "$(TMP_REPOS_FILE)"
	rmdir "$(TMP_REPOS_DIR)"

# Checks that the repo can be built in order from bootstrap packages.
.PHONY: check-bootstrap
check-bootstrap:
	$(WOLFICTL) text --dir . --type name --pipeline-dir=./pipelines/ \
		--keyring-append $(BOOTSTRAP_KEY) \
		--repository-append $(BOOTSTRAP_REPO)

# Download to a temporary file named after the shell's PID, then rename it into
# place, so parallel makes (rdep-test workers, say) fetching the same file do
# not move each other's download away.
# With STEREO_PROXY_AUTH=1 a proxy outside the build injects the credential,
# but only into a request that carries none, so send none.
ifeq ($(STEREO_PROXY_AUTH),1)
authget = mkdir -p $$(dirname $(2)) && \
	echo "auth-download[$(1)] to $(2) from $(3)" && \
	curl --fail -LS --silent -o "$(2).tmp.$$$$" $(3) && \
	mv "$(2).tmp.$$$$" "$(2)" || { rm -f "$(2).tmp.$$$$"; exit 1; }
else
authget = tok=$$(chainctl auth token --audience=$(1)) || \
	{ echo "failed token from $(1) for target $@"; exit 1; }; \
	mkdir -p $$(dirname $(2)) && \
	echo "auth-download[$(1)] to $(2) from $(3)" && \
	curl --fail -LS --silent -o "$(2).tmp.$$$$" --user "user:$$tok" $(3) && \
	mv "$(2).tmp.$$$$" "$(2)" || { rm -f "$(2).tmp.$$$$"; exit 1; }
endif
