#!/bin/sh
# Bundle the example pack for both engines, compile the bundles and run the mock tests.
#   SQ=<path to a Quirrel interpreter> sh tools/test.sh        PY=<python 3> if it isn't "python3"
# Paths go to SQ as arguments; it has to support require("string") and requiring a file next to the script.
cd "$(dirname "$0")/.." || exit 1
PY=${PY:-python3}
[ -n "$SQ" ] || { echo "set SQ to a Quirrel interpreter"; exit 2; }
rc=0
for eng in m2ex rex; do
  $PY tools/bundle.py --pack packs/base_game/pack.json --engine $eng --out build/test/ai2_base_game_$eng.nut --no-start || exit 1
  "$SQ" build/test/ai2_base_game_$eng.nut || { echo "COMPILE FAILED $eng"; rc=1; }
done
"$SQ" tests/test_all.nut || { echo "TESTS FAILED"; rc=1; }
"$SQ" tests/test_dist.nut || { echo "TESTS FAILED (dist)"; rc=1; }
"$SQ" tests/test_watch.nut || { echo "TESTS FAILED (watch)"; rc=1; }
$PY tests/test_lab.py || { echo "TESTS FAILED (lab)"; rc=1; }
exit $rc
