#!/bin/bash
# usage: remote_move_e2e.sh <maxxfactory checkout>   (called by selftest.sh)
# Moves a project whose repo is a linked worktree to a "server" and back: two temporary homes on this machine, a fake
# ssh that runs the command in the second home and a fake rsync that maps user@host:path to it. Inject transfer failures before the successful round trip.
H=$1; SCR=$(mktemp -d "${TMPDIR:-/tmp}/mf-e2e.XXXXXXXX") || exit 1; trap 'rm -rf "$SCR"' EXIT
MV=$SCR/mv; mkdir -p $MV/a $MV/b $MV/fbin; HA=$(cd $MV/a && pwd -P); HB=$(cd $MV/b && pwd -P); RR=$(command -v rsync)
cat > $MV/fbin/ssh <<EOS
#!/bin/bash
while [ \$# -gt 2 ]; do case "\$1" in -o|-l|-L) shift 2;; -t) shift;; *) break;; esac; done
if [[ "\$FAIL_MOVE" = accept && "\$2" == *" _accept "* ]]; then exit 255; fi
shift; HOME=$HB MAXXFACTORY_HOST=far-box exec bash -c "\$1"
EOS
cat > $MV/fbin/rsync <<EOS
#!/bin/bash
if [[ "\$1" = --server ]]; then exec $RR "\$@"; fi
a=(); for x in "\$@"; do case "\$x" in *@*:*) a+=("$HB/\${x#*:}");; *) a+=("\$x");; esac; done
$RR "\${a[@]}" || exit \$?
if [[ "\${a[*]}" == *" $HB/code/main-wt/proj/" ]]; then
    case "\$FAIL_MOVE" in
        transfer) exit 23 ;;
        checkout) mv "$HB/code/main-wt/proj/a.txt" "$MV/omitted" ;;
        inputs) mv "$HB/code/main-wt/proj/.maxxfactory/tickets/T-1.md" "$MV/omitted" ;;
        state) echo '{}' > "$HB/code/main-wt/proj/.maxxfactory/state.json" ;;
    esac
fi
EOS
printf '#!/bin/sh\nexit 1\n' > $MV/fbin/tmux
chmod +x $MV/fbin/tmux $MV/fbin/ssh $MV/fbin/rsync
mkdir -p $HA/mf $HA/cfg; (cd $H && tar -cf - --exclude .git --exclude __pycache__ bin harnesses templates prompts 2>/dev/null) | tar -xf - -C $HA/mf
echo '{"hosts": {"box": {"user": "runner"}}, "default": "box"}' > $HA/cfg/remote.json
G="git -c user.email=t@t -c user.name=t"
git -C "$HA/mf" init -q -b main
git -C "$HA/mf" add -A && $G -C "$HA/mf" commit -qm runtime
mkdir -p $HA/code/main && cd $HA/code/main && git init -q -b main . && mkdir -p web/dist && echo tracked > web/dist/keep.js && echo src > a.txt && printf 'node_modules\n.env\n.maxxfactory/gc/\n.previous/gc/\n' > .gitignore && $G add -A && $G commit -q -m init
git worktree add -q $HA/code/main-wt/proj -b maxxfactory/proj && git worktree add -q $HA/code/main-wt/proj-wt/T-1 -b maxxfactory/T-1 && git worktree add -q $HA/code/main-wt/proj-wt/T-0 -b maxxfactory/T-0
cd $HA/code/main-wt/proj-wt/T-1 && echo work > t1.txt && $G add -A && $G commit -q -m t1 && echo dirty >> a.txt && mkdir -p node_modules && echo x > node_modules/dep.js
P=$HA/code/main-wt/proj; mkdir -p $P/.maxxfactory $P/dist; echo built > $P/dist/out.js
echo '{"run_host":{"host":"me-box"}, "project": "P", "branch": "maxxfactory/proj", "inflight": {"T-1": {"wt": "'$P'-wt/T-1"}}, "queue": [], "done": ["T-0"], "pipeline": {"setup": "test ! -f ~/setup-failure", "move_exclude": ["dist"]}}' > $P/.maxxfactory/state.json
touch $P-wt/.marker; OU=olduser  # a server home that is not this one
mkdir -p $P/.maxxfactory/tickets $P/.maxxfactory/out; echo "CHECKS_FAST: /home/$OU/code/proj/.maxxfactory/bin/affected-tests py" > $P/.maxxfactory/tickets/T-1.md
echo "see /home/$OU/code/proj-wt/T-1/a.txt" > $P/.maxxfactory/out/T-1-findings-2.md; echo "ran /home/$OU/code/proj/x" > $P/.maxxfactory/out/T-0-impl-1.md.log; echo "KEY_FILE=/home/$OU/.config/k" > $P-wt/T-1/.env
run() { HOME=$HA PATH=$MV/fbin:$PATH MAXXFACTORY_CONFIG_DIR=$HA/cfg MAXXFACTORY_HOST=me-box $HA/mf/bin/remote "$@"; }
BP=$HB/code/main-wt/proj
mkdir -p $P/.maxxfactory/gc $P/.previous/gc $P-wt/T-1/.maxxfactory/gc
touch $P/.maxxfactory/gc/local $P/.previous/gc/old $P-wt/T-1/.maxxfactory/gc/local
for mode in transfer checkout inputs state setup; do
    if [ "$mode" = setup ]; then touch "$HB/setup-failure"; fi
    FAIL_MOVE=$mode run move "$P" --to box > "$MV/$mode.log" 2>&1
    result=$?
    if [ "$result" != 0 ] && [ -f "$BP.maxxfactory-move-pending" ] &&
        grep -q me-box "$P/.maxxfactory/state.json" && ! grep -q '^moved' "$MV/$mode.log"; then
        case "$mode" in
            transfer) grep -q 'rsync failed' "$MV/$mode.log" ;;
            checkout) grep -q 'checkouts differ' "$MV/$mode.log" ;;
            inputs) grep -q 'inputs differ' "$MV/$mode.log" ;;
            state) grep -q 'missing or empty project state' "$MV/$mode.log" ;;
            setup) grep -q 'setup failed in' "$MV/$mode.log" ;;
        esac && echo "blocked $mode"
    fi
    if [ "$mode" = transfer ]; then
        [ ! -e "$HB/code/main/.git" ] && echo 'no premature Git records'
        echo '# server edit' >> "$HB/mf/bin/pipeline"
        mkdir -p "$BP/.maxxfactory/gc"; touch "$BP/.maxxfactory/gc/remote"
        (cd "$BP" && HOME="$HB" MAXXFACTORY_HOST=far-box "$HB/mf/bin/state" host claim --force) > "$MV/claim.log" 2>&1
        grep -q 'incomplete transfer' "$MV/claim.log" && echo 'claim blocked'
    fi
done
mv "$HB/setup-failure" "$MV/setup-tested"
FAIL_MOVE=accept run move "$P" --to box > "$MV/accept.log" 2>&1
if [ "$?" != 0 ] && [ -f "$BP.maxxfactory-move-pending" ] && grep -q moved_from "$P/.maxxfactory/state.json"; then
    echo 'last step interrupted'
    run where "$P" | grep -q '^incomplete transfer: retry remote move' && echo 'retry reported'
    run start "$P" > "$MV/start.log" 2>&1
    grep -q 'incomplete transfer' "$MV/start.log" && echo 'start blocked'
fi
run move $P --to box > $MV/fwd.log 2>&1; echo "fwd rc=$?"
if [ ! -e "$BP.maxxfactory-move-pending" ] && [ -f "$BP/.maxxfactory/gc/remote" ] &&
    [ ! -e "$BP/.maxxfactory/gc/local" ] && [ ! -e "$BP/.previous/gc/old" ] &&
    [ ! -e "$BP-wt/T-1/.maxxfactory/gc/local" ] && [ -f "$P-wt/T-0/.git" ]; then
    echo 'forward archives private and done checkout retained'
fi
echo "there: status=$(git -C $BP status --porcelain 2>&1 | wc -l | tr -d ' ') branch=$(git -C $BP rev-parse --abbrev-ref HEAD 2>&1) t1=$(git -C $BP-wt/T-1 log --format=%s -1 2>&1) dirty=$(git -C $BP-wt/T-1 status --porcelain 2>&1 | tr -d ' \n') tracked_dist=$(cat $BP/web/dist/keep.js 2>&1) built_dist=$([ -e $BP/dist/out.js ] && echo copied || echo left) deps=$([ -e $BP-wt/T-1/node_modules ] && echo copied || echo left) host=$(python3 -c "import json;print(json.load(open('$BP/.maxxfactory/state.json'))['run_host']['host'])" 2>&1) wtlist=$(git -C $BP worktree list 2>/dev/null | grep -c "$HB") done_wt=$([ -e $BP-wt/T-0 ] && echo sent || echo skipped) paths=$(grep -c "$HB/" $BP/.maxxfactory/tickets/T-1.md $BP/.maxxfactory/out/T-1-findings-2.md $BP-wt/T-1/.env | cut -d: -f2 | tr -d "\n")/$(cat $BP/.maxxfactory/tickets/T-1.md $BP/.maxxfactory/out/T-1-findings-2.md $BP-wt/T-1/.env | grep -c "/home/$OU") log_kept=$(grep -c "/home/$OU" $BP/.maxxfactory/out/T-0-impl-1.md.log)"
# work goes on there, then the run comes back
(cd $BP-wt/T-1 && echo more > t2.txt && $G add t2.txt && $G commit -q -m t2)
run move $P --to local > $MV/back.log 2>&1; echo "back rc=$?"
if [ ! -e "$P/.maxxfactory/gc/remote" ] && [ -f "$P/.maxxfactory/gc/local" ] &&
    [ -f "$P/.previous/gc/old" ] && [ -f "$P-wt/T-1/.maxxfactory/gc/local" ]; then
    echo 'return archives private'
fi
grep -qx '# server edit' "$HB/mf/bin/pipeline" && echo 'server edit retained'
echo "here: t1=$(git -C $P-wt/T-1 log --format=%s -1 2>&1) dirty=$(git -C $P-wt/T-1 status --porcelain 2>&1 | tr -d ' \n') main_ok=$(git -C $HA/code/main log --format=%s -1 2>&1)/$(git -C $HA/code/main status --porcelain | wc -l | tr -d ' ') built_dist=$(cat $P/dist/out.js 2>&1) deps=$(cat $P-wt/T-1/node_modules/dep.js 2>&1) host=$(python3 -c "import json;print(json.load(open('$P/.maxxfactory/state.json'))['run_host']['host'])" 2>&1) wtlist=$(git -C $P worktree list | grep -c "$HA")"
[ -n "$VERBOSE" ] && { for f in transfer checkout inputs state setup claim; do tail -4 "$MV/$f.log"; done; echo ---fwd; tail -15 $MV/fwd.log; echo ---back; tail -15 $MV/back.log; }
exit 0
