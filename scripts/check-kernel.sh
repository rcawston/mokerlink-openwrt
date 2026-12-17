#!/usr/bin/env bash
# Builds the PSE core fixes as they go to netdev, on the tip of net-next (a
# few minutes): they apply, and pse_core.c and tps23881.c compile without
# warnings with W=1 after each patch.
#
# Needs git, python3 and the kernel's build tools (gcc, make, bc, bison,
# flex, libelf-dev, libssl-dev). The clone is cached in build/check/net-next.

set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
CACHE=${CHECK_CACHE:-$REPO_ROOT/build/check}
NET=$CACHE/net-next
LOG=$CACHE/pse-fix-build.log

mkdir -p "$CACHE"
if [ -d "$NET/.git" ]; then
	git -C "$NET" fetch -q --depth 1 origin main
	git -C "$NET" checkout -q -f -B main FETCH_HEAD
else
	git clone -q --depth 1 --branch main \
		https://git.kernel.org/pub/scm/linux/kernel/git/netdev/net-next.git "$NET"
fi
BASE=$(git -C "$NET" rev-parse HEAD)
echo "net-next at $(git -C "$NET" log -1 --format='%h %s')"

cd "$NET"
make -s defconfig
scripts/config -e I2C -e REGULATOR -e PSE_CONTROLLER -e PSE_TPS23881
make -s olddefconfig
for opt in PSE_CONTROLLER PSE_TPS23881; do
	grep -qx "CONFIG_$opt=y" .config || { echo "$opt not enabled" >&2; exit 1; }
done

git checkout -q -f -B main "$BASE"
python3 "$REPO_ROOT/scripts/make-upstream.py" linux "$NET" pse-fix \
	--author "CI <ci@example.org>" -o "$CACHE/pse-fix"
for commit in $(git rev-list --reverse "$BASE..main"); do
	git checkout -q -f "$commit"
	make -s -j"$(nproc)" W=1 drivers/net/pse-pd/pse_core.o \
		drivers/net/pse-pd/tps23881.o 2>&1 | tee "$LOG"
	# Only the PSE code's own warnings: W=1 also applies to what make
	# prepare builds first
	if grep -q '^drivers/net/pse-pd/.*warning:' "$LOG"; then
		echo "drivers/net/pse-pd has warnings with W=1 ($commit)" >&2
		exit 1
	fi
	echo "builds without warnings (W=1): $(git log -1 --format=%s)"
done
