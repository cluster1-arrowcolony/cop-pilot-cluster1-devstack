#!/usr/bin/env bash
# Run the tests of the catalogue entries in catalog/ against the running OpenSlice, one after the
# other, and report which passed. They take about half an hour together, so 'make test' leaves
# them out.
#   test-catalogue.sh [<test>...]   scaling-policy, scale-on-queue, burst-capacity; default all
# Needs OPENSLICE=local, or OSL_URL, OSL_USER and OSL_PASSWORD for another OpenSlice. The
# burst-capacity test needs a reconciler for BURST_LOCATION (default cloud): this script starts
# one if none runs and removes it again afterwards. The tests' own settings (KEEP, QUEUE_N, ...)
# pass through.
source "$(dirname "$0")/lib.sh"
need docker

ALL=(scaling-policy scale-on-queue burst-capacity)
tests=("$@")
((${#tests[@]})) || tests=("${ALL[@]}")
for t in "${tests[@]}"; do
	[[ -f "$ROOT/scripts/test-$t.sh" && " ${ALL[*]} " == *" $t "* ]] ||
		die "unknown catalogue test '$t'; choose from: ${ALL[*]}"
done
if [[ "$OPENSLICE" != local && -z "${OSL_URL:-}" ]]; then
	die "the catalogue tests need an OpenSlice: run with OPENSLICE=local, or set OSL_URL, OSL_USER and OSL_PASSWORD"
fi

# A reconciler for the burst location, started here only if none runs.
BURST_LOCATION="${BURST_LOCATION:-cloud}"
export BURST_LOCATION
burst_reconciler="$RECONCILER_CONTAINER-$BURST_LOCATION"
started_reconciler=""
cleanup() {
	if [[ -n "$started_reconciler" ]]; then
		info "removing the reconciler for location $BURST_LOCATION that this run started"
		docker rm -f "$burst_reconciler" >/dev/null 2>&1 || true
	fi
}
trap cleanup EXIT
if [[ " ${tests[*]} " == *" burst-capacity "* && "$BURST_LOCATION" != "$LOCATION_NAME" ]] &&
	[[ "$(docker inspect -f '{{.State.Running}}' "$burst_reconciler" 2>/dev/null)" != true ]]; then
	started_reconciler=1
	LOCATION="$BURST_LOCATION" "$ROOT/scripts/reconciler.sh" up
fi

# Each test runs to the end even when an earlier one failed: they use separate names and clean up
# after themselves.
results=() failed=0
for t in "${tests[@]}"; do
	info "catalogue test $t"
	start=$SECONDS
	if "$ROOT/scripts/test-$t.sh"; then
		results+=("PASS  $t ($(((SECONDS - start) / 60)) min)")
	else
		results+=("FAIL  $t ($(((SECONDS - start) / 60)) min)")
		failed=$((failed + 1))
	fi
done

echo
printf '  %s\n' "${results[@]}"
((failed == 0)) || die "$failed of ${#tests[@]} catalogue tests failed"
ok "all ${#tests[@]} catalogue tests passed"
