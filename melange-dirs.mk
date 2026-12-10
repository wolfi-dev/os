# The directories that melange reads when it builds the recipes in this
# directory, relative to it. MELANGE_ENV_DIRS lists, in load order, the
# directories of the build-<arch>.env and build-common.env files that a build
# loads. MELANGE_PIPELINE_DIRS lists, in search order, the directories that
# melange searches for a `uses:` pipeline. melange keeps the first value that
# it reads for a variable, and uses the first pipeline that it finds.
#
# The Makefile here includes this file, and other tools parse it without
# make. Keep to NAME=value lines of plain paths: no quotes, `$`, make
# functions or trailing comments. The tools that parse this file refuse
# anything else.

MELANGE_ENV_DIRS=.
MELANGE_PIPELINE_DIRS=pipelines
