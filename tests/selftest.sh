#!/bin/bash
# Behavioural self-test of the maxxfactory runtime with a fake harness adapter: no model CLI is run, no quota is
# spent, the user's config is never touched (everything happens in a temporary directory). Run: tests/selftest.sh
set -u
H="$(cd "$(dirname "$0")/.." && pwd)"; export H
SCR=$(mktemp -d "${TMPDIR:-/tmp}/maxxfactory-selftest.XXXXXXXX") || exit 1; SCR=$(cd "$SCR" && pwd -P); LPID=""; trap '[ -n "$LPID" ] && kill $LPID 2>/dev/null; rm -rf "$SCR"' EXIT
export MAXXFACTORY_CONFIG_DIR=$SCR/cfg3; mkdir -p "$SCR/fake"; export MAXXFACTORY_LOGIN_CHECK=off MAXXFACTORY_GH=off MAXXFACTORY_SWEEP=off  # a test never sweeps the real machine
printf '#!/bin/sh\necho "${FAKE_MD_COUNT:-0}"\n' > $SCR/mdfind; chmod +x $SCR/mdfind; export MAXXFACTORY_MDFIND=$SCR/mdfind MAXXFACTORY_PS_SPOTLIGHT="" MAXXFACTORY_SPOTLIGHT_ALLOWED=0 MAXXFACTORY_SPOTLIGHT_RESTART_CMD=false  # never the real Spotlight index, server load or a real restart  # never probe the real CLIs here
PASS=0; FAIL=0
check() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); echo "ok   $1"; else FAIL=$((FAIL+1)); echo "FAIL $1: got '$2' want '$3'"; fi; }
export MAXXFACTORY_TOOL_UPDATES=off MAXXFACTORY_SESSION_MODEL=claude-opus-5-5 MAXXFACTORY_SESSION_ID="test-$SCR"
unset CLAUDE_MODEL CODEX_MODEL
(
  export HOME="$SCR/update-home" XDG_CONFIG_HOME="$SCR/update-home/.config"
  unset CLAUDE_CONFIG_DIR GROK_HOME DISABLE_AUTOUPDATER GROK_DISABLE_AUTOUPDATER OPENCODE_DISABLE_AUTOUPDATE
  mkdir -p "$HOME/.grok" "$HOME/tools" "$XDG_CONFIG_HOME/opencode"
  for tool in claude grok opencode; do ln -s "$(type -P false)" "$HOME/tools/$tool"; done
  ln -s "$(command -v python3)" "$HOME/tools/python3"
  export PATH="$HOME/tools:/usr/bin:/bin"
  printf '[cli]\nauto_update = false # keep\n' > "$HOME/.grok/config.toml"
  printf '{"update":"notify","model":"keep"}' > "$XDG_CONFIG_HOME/opencode/opencode.jsonc"
  updates() { "$H/bin/tool-updates" "$@" > "$SCR/updates.log" 2>&1; }
  updates status
  check 'update audit detects drift without writing' "$? $(test -e "$HOME/.claude.json" && echo changed || echo clean)" '1 clean'
  updates apply
  check 'native updates enabled preserving unrelated data' "$? $(grep -c 'true # keep' "$HOME/.grok/config.toml") $(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(int(d["update"]=="auto")+int(d["model"]=="keep"))' "$XDG_CONFIG_HOME/opencode/opencode.jsonc")" '0 1 2'
  mkdir "$HOME/.claude-b"
  echo '{"autoUpdates": false}' > "$HOME/.claude-b/.claude.json"
  echo '{ /* keep */ "nested":{"update":"notify"}, "update":"disable",}' > "$XDG_CONFIG_HOME/opencode/opencode.jsonc"
  updates apply
  check 'secondary profiles and commented config repaired' "$? $(grep -c true "$HOME/.claude-b/.claude.json") $(grep -c 'keep.*notify.*auto' "$XDG_CONFIG_HOME/opencode/opencode.jsonc")" '0 1 1'
  updates status
  check 'update audit converges' "$?" 0
  echo '{"autoUpdates":false}' > "$HOME/.claude.json"
  updates apply
  check 'setting drift repaired' "$(grep -c true "$HOME/.claude.json")" 1
  echo broken > "$HOME/.claude.json"
  updates apply
  check 'malformed settings preserved' "$? $(cat "$HOME/.claude.json")" '1 broken'
  rm "$HOME/tools/claude"
  if [ "$(uname)" = Linux ]; then
    mkdir -p "$HOME/tools/uvroot/tools/mistral-vibe/bin"
    ln -s "$HOME/tools/uvroot/tools/mistral-vibe/bin/vibe" "$HOME/tools/vibe"
    touch "$HOME/tools/uvroot/tools/mistral-vibe/bin/vibe"
    chmod +x "$HOME/tools/vibe"
    ln -s /bin/false "$HOME/tools/uv"
    ln -s /bin/true "$HOME/tools/systemctl"
    mkdir -p "$HOME/lib/node_modules/@openai/codex/bin"
    cp /bin/false "$HOME/lib/node_modules/@openai/codex/bin/codex.js"
    ln -s "$HOME/lib/node_modules/@openai/codex/bin/codex.js" "$HOME/tools/codex"
    ln -s /bin/false "$HOME/tools/npm"
    ln -s /bin/false "$HOME/tools/node"
    updates apply
    check 'uv fallback scheduled without invoking uv' "$? $(grep -c 'uv tool upgrade mistral-vibe' "$XDG_CONFIG_HOME/maxxfactory/maxxfactory-tool-updates.sh")" '0 1'
    check 'npm fallback targets only the global installation' "$(grep -c -- "--prefix $HOME .*@openai/codex@latest" "$XDG_CONFIG_HOME/maxxfactory/maxxfactory-tool-updates.sh")" 1
  fi
  echo "$PASS $FAIL" > "$SCR/update-result"
)
read -r PASS FAIL < "$SCR/update-result"
cat > "$SCR/fake/fakecli" <<'EOF'
#!/bin/bash
if [ "$1" = usage ]; then echo "5h ${FAKE_5H:-10}% resets 2099-01-01T00:00:00+00:00"; [ -n "${FAKE_NO_WEEK:-}" ] || echo "weekly ${FAKE_WEEK:-10}% resets 2099-01-02T00:00:00+00:00"; exit 0; fi
if [ "$1" = models ]; then for x in ${FAKE_MODELS:-}; do echo "$x"; done; exit 0; fi
f=${2#Read the file }; f=${f%% and follow*}
[ -n "${SCR:-}" ] && printf '%s' "$2" > "$SCR/last-prompt"
if [ -f "$f" ] && grep -q 'Reply with exactly: MAXXFACTORY_OK' "$f"; then  # a smoke test: the model id is $4
  case " ${FAKE_BAD_MODELS:-} " in *" $4 "*) echo "model not found"; exit 1;; esac
  if [ -n "${FAKE_GOOD_MODELS:-}" ]; then case " $FAKE_GOOD_MODELS " in *" $4 "*) ;; *) echo "model not found"; exit 1;; esac; fi
  echo MAXXFACTORY_OK; exit 0
fi
case " ${FAKE_QUOTA_MODELS:-} " in *" $4 "*) echo 'You have exhausted your capacity on this model. Upgrade your subscription to increase your limits. Resets in 162h57m57s.","status":"RESOURCE_EXHAUSTED","error_code":429'; exit 1;; esac
case " ${FAKE_UNAVAIL_MODELS:-} " in *" $4 "*) printf '\033[91mError: \033[0mModel unavailable: %s\n' "$4"; exit 1;; esac
case " ${FAKE_MUTE_MODELS:-} " in *" $4 "*) echo "I could not finish the review."; exit 0;; esac
if [ -n "${FAKE_TOUCH_REPO:-}" ] && [ -n "${MAXXFACTORY_REPO:-}" ]; then
  printf '%s\n' touched > "$MAXXFACTORY_REPO/$FAKE_TOUCH_REPO"
fi
case "${FAKE_BEHAVIOUR:-approve}" in
  approve) echo '```json'; echo '{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}'; echo '```';;
  approve_major) echo '```json'; echo '{"verdict":"approve","unmet_criteria":[],"findings":[{"severity":"major","file":"a.py","line":1,"problem":"bug","fix":"fix"}],"summary":"approve but major"}'; echo '```';;
  changes_empty) echo '```json'; echo '{"verdict":"changes_required","unmet_criteria":[],"findings":[],"summary":"vague"}'; echo '```';;
  weird) echo '```json'; echo '{"verdict":"maybe","findings":[]}'; echo '```';;
  modify) echo "hacked" >> tracked.txt; echo '```json'; echo '{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}'; echo '```';;
  modify_binary) printf '\x00\x01\x02NEW' > bin.dat; echo '```json'; echo '{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}'; echo '```';;
  commit) echo "sneaky" >> tracked.txt; git add -A; git -c user.email=r@r -c user.name=r commit -qm "reviewer commit"; echo '```json'; echo '{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}'; echo '```';;
  premortem) echo '```json'; echo "{\"verdict\":\"premortem\",\"pass\":1,\"reasons\":[{\"id\":\"r-$MODEL_TAG\",\"title\":\"reason from $MODEL_TAG\",\"probability\":0.7,\"impact\":\"severe\",\"why\":\"w\",\"early_signal\":\"e\",\"guardrail\":\"g\",\"kpi_link\":\"K1\"},{\"id\":\"shared\",\"title\":\"shared reason about deadline\",\"probability\":0.5,\"impact\":\"fatal\",\"why\":\"w\",\"early_signal\":\"e\",\"guardrail\":\"g\",\"kpi_link\":\"K1\"},{\"id\":\"bad\",\"title\":\"bad prob\",\"probability\":\"likely\",\"impact\":\"fatal\"}],\"summary\":\"s\"}"; echo '```';;
  implement) echo "impl" >> tracked.txt; echo "STATUS: done";;
  harness_prompt) echo '```json'; echo '{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}'; echo '```'; printf '\033[91mError: \033[0mCancelled a request for input this run cannot answer: Web Search\n'; exit 1;;
  auto) case "$2" in *premortem-brief*) FAKE_BEHAVIOUR=premortem MODEL_TAG=m exec "$0" "$@";; *) FAKE_BEHAVIOUR=approve exec "$0" "$@";; esac;;
esac
EOF
chmod +x "$SCR/fake/fakecli"; export PATH="$SCR/fake:$PATH"; export SCR
# Hermetic: no real model CLI, no real Linear, never the real codex-reset, no daily model discovery. The vendor -> CLI
# rule means a fake model runs through its vendor's CLI name: the adapters of the real CLIs are overridden in the test
# config dir to call the fake binary (stubs shadow the real binaries anyway).
unset LINEAR_API_KEY LINEAR_API_URL CLAUDECODE CLAUDE_CONFIG_DIR CODEX_HOME MAXXFACTORY_COORDINATOR MAXXFACTORY_SEED MAXXFACTORY_REPO GROK_SESSION_ID; export MAXXFACTORY_NO_DISCOVER=1
for c in codex claude agy opencode grok gemini vibe; do printf '#!/bin/sh\nexit 1\n' > "$SCR/fake/$c"; chmod +x "$SCR/fake/$c"; done
cat > "$SCR/fake/fake-reset" <<'EOF'
#!/bin/bash
echo "$*" >> "$SCR/resets.log"
case "$(cat "$SCR/reset.mode" 2>/dev/null || echo ok)" in
  ok) echo "Usage limit resets"; echo "Full reset redeemed"; exit 0;;
  none) echo "UNEXPECTED SCREEN: the redeem menu did not appear (expected 'Redeem')"; exit 2;;
  *) echo "UNEXPECTED SCREEN: no redemption confirmation after choosing"; exit 2;;
esac
EOF
chmod +x "$SCR/fake/fake-reset"
cat > "$SCR/fakeads.py" <<'EOF'
# fakeads.py <cfg dir> [cli ...]: fake adapters named after the real CLIs (vendor and account fields kept from the repo's).
import json, os, sys
cfg = sys.argv[1]; os.makedirs(os.path.join(cfg, 'harnesses'), exist_ok=True)
for cli in sys.argv[2:] or ['claude', 'codex', 'grok', 'agy', 'opencode', 'vibe']:
    src = json.load(open(os.path.join(os.environ['H'], 'harnesses', cli + '.json')))
    a = {'name': cli, 'binary': 'fakecli', 'vendor': src.get('vendor', 'by_model'), 'run': {'argv': ['-p', '{prompt}', '--model', '{model}'], 'env': {}, 'output': 'stdout'},
         'list_models': {'kind': 'command', 'argv': ['models'], 'regex': r'^(\S+)$'}, 'usage': {'kind': 'none'}, 'quota_patterns': ['usage limit'],
         'tokens': {'kind': 'none'}}
    for k in ('account_env', 'account_default', 'account_detect', 'account_login', 'coordinator_env'):
        if k in src: a[k] = src[k]
    if cli == 'codex':
        a['auto_reset'] = dict(src['auto_reset'], argv=[os.path.join(os.environ['SCR'], 'fake', 'fake-reset'), '--yes', '--account', '{account}'])
    json.dump(a, open(os.path.join(cfg, 'harnesses', cli + '.json'), 'w'))
EOF
$H/bin/harness init >/dev/null
check "a fresh roster implements and fixes at Tier 2" "$(python3 -c "import json,os;r=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['roles'];print(r['implement'],r['fix'])")" "[2] [2]"
FIT=$(python3 - "$H/bin/linear" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader('lin', sys.argv[1]); m = importlib.util.module_from_spec(importlib.util.spec_from_loader('lin', l)); l.exec_module(m)
big = '# P\n## Milestones\n' + 'm' * 60000 + '\n## Decision log\n' + ''.join('- D-%d %s\n' % (i, 'x' * 50) for i in range(3000)) + '## Approval\nok\n'
o = m.fit_content(big, 30000)
print(len(o) <= 30000, 'D-2999' in o, 'D-0 ' in o, '## Approval' in o, m.fit_content('# P\n## A\nx\n', 30000) == '# P\n## A\nx\n')
PY
)
check "a PLAN.md over Linear's content limit is shortened: other sections first, the newest decisions kept" "$FIT" "True True False True True"
# The tests below were written for Tier 3 implementation with Tier 3 fake accounts (fk-c*): pin it explicitly.
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['roles']['implement']=[3];r['roles']['fix']=[3];json.dump(r,open(p,'w'))"
python3 "$SCR/fakeads.py" $MAXXFACTORY_CONFIG_DIR
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['models']={};r['codex_auto_reset']=False;r['review_exclude_implementers']=True;json.dump(r,open(p,'w'))"
$H/bin/harness new fakecli --binary fakecli --vendor by_model --argv '["-p","{prompt}","--model","{model}"]' >/dev/null
$H/bin/harness add-model fk-a --cli claude --model claude-x-5 --level 1 --no-implement >/dev/null
$H/bin/harness add-model fk-b --cli codex --model gpt-x --level 1 --no-implement --subscription paid >/dev/null
$H/bin/harness add-model fk-c --cli grok --model grok-x --level 3 --subscription paid >/dev/null
$H/bin/harness add-model fk-c2 --cli grok --model grok-x --level 3 --env FAKE_ACCOUNT=2 --subscription paid >/dev/null
$H/bin/harness add-model fk-c3 --cli grok --model grok-z --level 3 --env GROK_HOME=$SCR/grok-c3 --subscription free >/dev/null
$H/bin/harness add-model fk-d --cli agy --model gemini-x --level 2 --subscription free >/dev/null
$H/bin/harness add-model fk-f --cli codex --model gpt-y-terra --level 2 --subscription paid >/dev/null
$H/bin/harness add-model fk-e --cli opencode --model beam-free --vendor opencode --level 2 >/dev/null
mkdir -p "$SCR/repo3" && cd "$SCR/repo3" && git init -q && echo base > tracked.txt && printf '\x00\x01\x02OLD' > bin.dat && cp $H/templates/PLAN.md PLAN.md && git add -A && git -c user.email=t@t -c user.name=t commit -qm init
echo ".maxxfactory/" >> .git/info/exclude; mkdir -p .maxxfactory/tickets && python3 -c "
import json;s=json.load(open('$H/templates/state.json'));s['branch']=__import__('subprocess').run(['git','branch','--show-current'],capture_output=True,text=True).stdout.strip();s['coordinator']='fk-a';s['worktrees_dir']='$SCR/repo3-wt';json.dump(s,open('.maxxfactory/state.json','w'))"
cp $H/templates/ticket.md .maxxfactory/tickets/T-1.md
# Old review/fallback fixtures explicitly consent to their fake Tier 1 planning calls.
# The phase-policy regressions separately exercise absence and scope of consent.
APPROVE_PLAN_FALLBACK() { python3 - "$1" <<'PY_APPROVE'
import os,sys
sys.path.insert(0,os.environ['H']+'/bin')
import maxxfactory_lib as lib, model_policy as policy
reg=lib.load_reg(); ad=lib.adapters()
for key, model in reg['models'].items():
    if lib.level_of(reg,model,ad.get(model['cli']))==1:
        policy.record(sys.argv[1], 'planning', key, os.environ['MAXXFACTORY_SESSION_ID'],
                      'Test owner approves Tier 1 planning for this fixture and session.')
PY_APPROVE
}
APPROVE_PLAN_FALLBACK "$SCR/repo3"
LV() { python3 -c "
import json,os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as lib
r=lib.load_reg(warn=False);ad=lib.adapters();ks=json.loads(sys.argv[1]);print(sorted({lib.level_of(r,r['models'][k],ad[r['models'][k]['cli']]) for k in ks}))" "$1"; }
POOL() { $H/bin/run-model pool "$1" 2>/dev/null; }
SORTED() { python3 -c "import json,sys;print(sorted(json.load(sys.stdin)))"; }

echo "--- implementer recording + identity"
B=$($H/bin/mkbrief impl T-1 1 .maxxfactory/tickets/T-1.md)
R=$(FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B" .maxxfactory/out/T-1-impl-1.md --cwd "$PWD" --prefer fk-c | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['model'],d['level'])")
check "implement runs a Tier 3 model and is ok" "$R" "ok fk-c 3"
check "every model prompt carries the caveman rule" "$(grep -c 'Talk caveman' "$SCR/last-prompt")" "1"
check "implementer key recorded" "$($H/bin/state get implementers.T-1)" '[
  "fk-c"
]'
check "implementer identity recorded" "$($H/bin/state get implementer_ids.T-1)" '[
  "grok-x"
]'
git checkout -q -- tracked.txt
RB=$($H/bin/mkbrief review T-1 1 .maxxfactory/tickets/T-1.md)
$H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fk-c2 >/dev/null 2>&1; check "same model, other account refused" "$?" "4"
$H/bin/run-model run review "$SCR/custom-review.md" .maxxfactory/out/x.md --cwd "$PWD" --model fk-d >/dev/null 2>&1; check "custom-named review brief without --issue refused" "$?" "4"
echo "custom" > "$SCR/custom-review.md"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$SCR/custom-review.md" .maxxfactory/out/x.md --cwd "$PWD" --standalone --exclude-vendor google --model fk-d >/dev/null 2>&1; check "standalone with --exclude-vendor google refuses fk-d" "$?" "4"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$SCR/custom-review.md" .maxxfactory/out/x.md --cwd "$PWD" --standalone --exclude-vendor xai --model fk-d >/dev/null 2>&1; check "standalone with other vendor runs" "$?" "0"
R=$(FAKE_BEHAVIOUR=harness_prompt $H/bin/run-model run review "$SCR/custom-review.md" .maxxfactory/out/x.md --cwd "$PWD" --standalone --exclude-vendor xai --model fk-d 2>/dev/null | tail -1 | python3 -c "import json,sys;print(json.load(sys.stdin).get('tried'))")
check "a harness stuck on its own prompt (opencode web search) is classified harness_prompt" "$R" "['fk-d:harness_prompt']"
check "harness_prompt does not cool the model" "$($H/bin/run-model health | python3 -c "import json,sys;print('fk-d' in json.load(sys.stdin))")" "False"
check "harness_prompt raises a CRITICAL alert naming the tool" "$(cat .maxxfactory/alerts.jsonl $MAXXFACTORY_CONFIG_DIR/alerts.jsonl 2>/dev/null | grep -c '"kind": "harness_prompt".*Web Search\|Web Search.*"kind": "harness_prompt"')" "1"
# roster change: upgrade fk-c's model id; identity must still exclude a key with the old model
$H/bin/harness remove fk-c >/dev/null
$H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fk-c2 >/dev/null 2>&1; check "after the implementer key is removed, same identity still refused" "$?" "4"
echo "--- review_exclude_implementers off (the default): the same model may review its own ticket"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r.pop('review_exclude_implementers',None);json.dump(r,open(p,'w'))"
check "the switch defaults to off" "$(python3 -c "import sys,os;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l;print(l.review_excludes_implementers(l.load_reg(warn=False)))")" "False"
SK=$($H/bin/state get implementers.T-1); SI=$($H/bin/state get implementer_ids.T-1); $H/bin/state implementer T-1 fk-f >/dev/null
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fk-f >/dev/null 2>&1; check "switch off: a Tier 2 model that implemented the ticket may review it" "$?" "0"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$($H/bin/mkbrief plan T-1 1 .maxxfactory/tickets/T-1.md)" .maxxfactory/out/p.md --cwd "$PWD" --pool plan_review --model fk-a >/dev/null 2>&1; check "switch off: the planner is still refused for its own plan review" "$?" "4"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['review_exclude_implementers']=True;json.dump(r,open(p,'w'))"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fk-f >/dev/null 2>&1; check "switch on: the same model is refused" "$?" "4"
$H/bin/state set implementers.T-1 "$SK" >/dev/null; $H/bin/state set implementer_ids.T-1 "$SI" >/dev/null

echo "--- plan-review purpose enforced in the runner"
PB=$($H/bin/mkbrief plan T-1 1 .maxxfactory/tickets/T-1.md)
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$PB" .maxxfactory/out/p.md --cwd "$PWD" --pool plan_review --model fk-a >/dev/null 2>&1; check "runner refuses the coordinator (fk-a) for its own plan review" "$?" "4"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$PB" .maxxfactory/out/p.md --cwd "$PWD" --pool plan_review --model fk-d >/dev/null 2>&1; check "runner refuses a Tier 2 model for a plan review" "$?" "4"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$PB" .maxxfactory/out/p.md --cwd "$PWD" --pool plan_review --allow-mid --model fk-d >/dev/null 2>&1; check "--allow-mid is refused (tier policy)" "$?" "4"
FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$PB" .maxxfactory/out/p.md --cwd "$PWD" --pool plan_review --model fk-b >/dev/null 2>&1; check "runner accepts a Tier 1 model of another vendor" "$?" "0"
$H/bin/state implementer T-3 fk-a >/dev/null; check "state implementer records identity" "$($H/bin/state get implementer_ids.T-3)" '[
  "claude-x-5"
]'
echo "--- review verdict rules (one Tier 2 reviewer per round)"
FAKE_BEHAVIOUR=approve $H/bin/review T-1 1 "$RB" >/dev/null; check "one Tier 2 reviewer approves -> 0" "$?" "0"
FAKE_BEHAVIOUR=approve_major $H/bin/review T-1 2 "$RB" >/dev/null; check "approve with major -> 1" "$?" "1"
FAKE_BEHAVIOUR=changes_empty $H/bin/review T-1 3 "$RB" >/dev/null; check "changes without findings -> 1" "$?" "1"
FAKE_BEHAVIOUR=weird $H/bin/review T-1 4 "$RB" >/dev/null; check "unknown verdict -> 2" "$?" "2"
OUT=$(FAKE_BEHAVIOUR=modify $H/bin/review T-1 5 "$RB"); check "modified tree -> 2" "$?" "2"; check "tree restored" "$(cat tracked.txt)" "base"
OUT=$(FAKE_BEHAVIOUR=modify_binary $H/bin/review T-1 6 "$RB"); check "binary rewrite -> 2" "$?" "2"; check "binary restored" "$(python3 -c "print(open('bin.dat','rb').read()[-3:])")" "b'OLD'"
OUT=$(FAKE_BEHAVIOUR=commit $H/bin/review T-1 7 "$RB"); check "reviewer commits -> 3 (history changed)" "$?" "3"; echo "    $OUT" | head -1
git reset -q --hard HEAD~1 2>/dev/null; git log --oneline | head -1 | grep -q init && echo "    (test cleanup: reviewer commit removed)"
MIN_REVIEWS=0 $H/bin/review T-1 8 "$RB" >/dev/null 2>&1; check "MIN_REVIEWS=0 refused" "$?" "1"
check "k=2 reviewers come from two vendors" "$(FAKE_BEHAVIOUR=approve $H/bin/review T-1 9 "$RB" 2 | grep -cE '^fk-(d|f): approve')" "2"
POOL=plan_review FAKE_BEHAVIOUR=approve $H/bin/review T-1 p1 "$RB" >/dev/null; check "plan review: coordinator fk-a (anthropic) excluded, one Tier 1 of another vendor (fk-b) -> 0" "$?" "0"
POOL=plan_review FAKE_BEHAVIOUR=approve $H/bin/review T-1 p2 "$RB" 2 >/dev/null 2>&1; check "plan review k=2 with one other Tier 1 vendor -> 2 (never another tier)" "$?" "2"
POOL=plan_review ALLOW_MID=1 $H/bin/review T-1 p3 "$RB" >/dev/null 2>&1; check "plan review ALLOW_MID=1 refused" "$?" "1"
$H/bin/alert ack all >/dev/null 2>&1
mkdir -p $SCR/sp; touch $SCR/sp/f
check "spotlight: indexed tree -> SPOTLIGHT line, exit 1" "$(MAXXFACTORY_MDFIND=$SCR/mdfind FAKE_MD_COUNT=7 $H/bin/spotlight check $SCR/sp | grep -c 'SPOTLIGHT: .*indexed (7 items)') $(MAXXFACTORY_MDFIND=$SCR/mdfind FAKE_MD_COUNT=7 $H/bin/spotlight check $SCR/sp >/dev/null; echo $?)" "1 1"
check "spotlight: excluded tree -> exit 0" "$(MAXXFACTORY_MDFIND=$SCR/mdfind FAKE_MD_COUNT=0 $H/bin/spotlight check $SCR/sp >/dev/null; echo $?)" "0"
mkdir -p $SCR/sph/.npm $SCR/sph/Library/Caches $SCR/sp2; touch $SCR/sph/.npm/f $SCR/sph/Library/Caches/f
python3 -c "import plistlib; plistlib.dump({'Exclusions': ['/kept'], 'Other': 1}, open('$SCR/sp.plist', 'wb'), fmt=plistlib.FMT_BINARY)"
check "spotlight caches: the caches that exist under the home directory, indexed -> exit 1" "$(HOME=$SCR/sph MAXXFACTORY_MDFIND=$SCR/mdfind FAKE_MD_COUNT=5 $H/bin/spotlight caches | grep -c '^SPOTLIGHT: .*/sph/\(.npm\|Library/Caches\) indexed (5 items)') $(HOME=$SCR/sph MAXXFACTORY_MDFIND=$SCR/mdfind FAKE_MD_COUNT=5 $H/bin/spotlight caches >/dev/null; echo $?)" "2 1"
if [ "$(id -u)" != 0 ]; then check "spotlight exclude without root: prints the sudo command, exit 1, writes nothing" "$(HOME=$SCR/sph $H/bin/spotlight exclude | grep -c "sudo .*/bin/spotlight exclude .*/sph/.npm .*/sph/Library/Caches") $(HOME=$SCR/sph $H/bin/spotlight exclude >/dev/null; echo $?)" "1 1"; fi
check "spotlight exclude: appends to Exclusions, keeps the other keys and the binary format, exit 0" "$(MAXXFACTORY_SPOTLIGHT_PLIST=$SCR/sp.plist $H/bin/spotlight exclude $SCR/sp $SCR/sp2 >/dev/null; echo $?) $(python3 -c "
import os, plistlib
raw = open('$SCR/sp.plist', 'rb').read(); c = plistlib.loads(raw)
print([os.path.basename(x) for x in c['Exclusions']], c['Other'], raw.startswith(b'bplist'))")" "0 ['kept', 'sp', 'sp2'] 1 True"
check "spotlight exclude: a folder already in the list is not added twice" "$(MAXXFACTORY_SPOTLIGHT_PLIST=$SCR/sp.plist $H/bin/spotlight exclude $SCR/sp | grep -c 'already excluded') $(python3 -c "import plistlib; print(len(plistlib.load(open('$SCR/sp.plist', 'rb'))['Exclusions']))")" "1 3"
check "spotlight exclude: a path that is not a directory is refused, nothing written" "$(MAXXFACTORY_SPOTLIGHT_PLIST=$SCR/sp.plist $H/bin/spotlight exclude $SCR/sp $SCR/nope >/dev/null; echo $?) $(python3 -c "import plistlib; print(len(plistlib.load(open('$SCR/sp.plist', 'rb'))['Exclusions']))")" "2 3"
check "spotlight exclude: an unreadable list -> exit 1 and the Full Disk Access message" "$(MAXXFACTORY_SPOTLIGHT_PLIST=$SCR/absent.plist $H/bin/spotlight exclude $SCR/sp | grep -c 'Full Disk Access'; MAXXFACTORY_SPOTLIGHT_PLIST=$SCR/absent.plist $H/bin/spotlight exclude $SCR/sp >/dev/null; echo $?)" "1
1"
PSS="  8321  83.2 20250000 mds
  8328   1.4 28000000 mds_stores
   107   2.0   121000 fseventsd
   999  90.0   500000 node"
check "spotlight load: mds over the limits -> one SPOTLIGHT line, exit 1; normal processes and others are not listed" "$(MAXXFACTORY_PS_SPOTLIGHT="$PSS" $H/bin/spotlight load | grep -c '^SPOTLIGHT: ') $(MAXXFACTORY_PS_SPOTLIGHT="$PSS" $H/bin/spotlight load | grep -c 'SPOTLIGHT: node\|SPOTLIGHT: fseventsd') $(MAXXFACTORY_PS_SPOTLIGHT="$PSS" $H/bin/spotlight load >/dev/null; echo $?)" "2 0 1"
check "spotlight load: under the limits -> exit 0" "$(MAXXFACTORY_PS_SPOTLIGHT="  8321 3.0 60000 mds" $H/bin/spotlight load >/dev/null; echo $?)" "0"
check "spotlight restart: allowed -> exit 0; refused -> exit 1 with the one-command sudoers rule, no password asked" "$(MAXXFACTORY_SPOTLIGHT_RESTART_CMD=true $H/bin/spotlight restart >/dev/null; echo $?) $(MAXXFACTORY_SPOTLIGHT_RESTART_CMD=false $H/bin/spotlight restart | grep -c 'NOPASSWD: /usr/bin/killall mds') $(MAXXFACTORY_SPOTLIGHT_RESTART_CMD=false $H/bin/spotlight restart >/dev/null; echo $?)" "0 1 1"
check "spotlight allow-restart: allowed -> exit 0; not allowed -> exit 1 and the one-command rule to run in a terminal app" "$(MAXXFACTORY_SPOTLIGHT_ALLOWED=1 $H/bin/spotlight allow-restart >/dev/null; echo $?) $(MAXXFACTORY_SPOTLIGHT_ALLOWED=0 $H/bin/spotlight allow-restart | grep -c 'NOPASSWD: /usr/bin/killall mds') $(MAXXFACTORY_SPOTLIGHT_ALLOWED=0 $H/bin/spotlight allow-restart >/dev/null; echo $?)" "0 1 1"
mkdir -p "$SCR/cwt/.tmp/build-cache-a/x" "$SCR/cwt/.tmp/keep" "$SCR/cwt/src"; echo 1 > "$SCR/cwt/.tmp/build-cache-a/x/f"; echo 1 > "$SCR/cwt/src/a"
check "cache cleanup: removes the listed build caches of a worktree, keeps the rest, refuses a pattern that climbs out" "$(python3 -c "
import sys; sys.path.insert(0,'$H/bin'); import maxxfactory_lib as l
print(len(l.clean_worktree_caches('$SCR/cwt', ['.tmp/build-cache*', '../*', '/tmp/*', '.'])))") $([ -d "$SCR/cwt/.tmp/build-cache-a" ] && echo kept || echo gone) $([ -d "$SCR/cwt/.tmp/keep" ] && [ -f "$SCR/cwt/src/a" ] && echo rest)" "1 gone rest"
mkdir -p "$SCR/cwt/.tmp/build-cache-b"; (cd "$SCR/cwt" && exec sleep 30) & SLP=$!; sleep 1
check "cache cleanup: nothing is removed while a process runs in the worktree" "$(python3 -c "
import sys; sys.path.insert(0,'$H/bin'); import maxxfactory_lib as l
print(len(l.clean_worktree_caches('$SCR/cwt', ['.tmp/build-cache*'])))") $([ -d "$SCR/cwt/.tmp/build-cache-b" ] && echo kept)" "0 kept"
kill $SLP 2>/dev/null; wait $SLP 2>/dev/null
mkdir -p "$SCR/chw" && (cd "$SCR/chw" && git init -q && printf '.tmp/\nnode_modules/\n' > .gitignore && mkdir -p .tmp node_modules && head -c 2097152 /dev/zero > .tmp/big && head -c 4194304 /dev/zero > node_modules/dep)
check "churn: generated files counted, dependency folders left out" "$(python3 -c "
import sys; sys.path.insert(0,'$H/bin'); import maxxfactory_lib as l
g = l.worktree_generated_gb('$SCR/chw'); print(1.9 < g * 1024 < 2.2)")" "True"
mkdir -p "$SCR/chr/.maxxfactory/pipeline"; echo '{"at": "2026-12-15T10:00:00+00:00", "gb": {"ENG-1": 24.6, "ENG-2": 0.1}}' > "$SCR/chr/.maxxfactory/pipeline/churn.json"
check "churn: a REPLAN text for each worktree above the limit only" "$(python3 -c "
import sys; sys.path.insert(0,'$H/bin'); import maxxfactory_lib as l
r = l.churn_lines('$SCR/chr', 10); print(len(r), r[0].startswith('ENG-1 holds 25 GB of generated files (limit 10 GB'))")" "1 True"
check "credit: a usage reading scoped by window_groups does not weight other models of the account" "$(python3 -c "
import sys; sys.path.insert(0,'$H/bin'); import maxxfactory_lib as l
a={'usage':{'window_groups':{'.':'^opencode-go/'}}}
print(l.usage_applies({'model':'opencode-go/glm-5.3'},a), l.usage_applies({'model':'zai-coding-plan/glm-5.3'},a), l.usage_applies({'model':'x'},{}))")" "True False True"
check "claude auto-reset window: all-models week only" "$(python3 -c "
import json,re; w=json.load(open('$H/harnesses/claude.json'))['auto_reset']['window']
print(*[bool(re.fullmatch(w,x,re.I)) for x in ('Current week (all models)','Current week (Fable)','Current session')])")" "True False False"

echo "--- premortem"
OUT=$(FAKE_BEHAVIOUR=premortem MODEL_TAG=x $H/bin/premortem PLAN.md --planner fk-a); RC=$?; check "premortem default k=1: fk-b alone, both passes -> 0" "$RC" "0"
grep -q "adversarial self-review" .maxxfactory/plan/premortem-brief-fk-b-2.md && echo "ok   single reviewer gets the self-review pass 2" || { echo "FAIL pass 2 brief is not the self-review"; FAIL=$((FAIL+1)); }
OUT=$(FAKE_BEHAVIOUR=premortem MODEL_TAG=x $H/bin/premortem PLAN.md --planner fk-a --k 2); RC=$?; check "premortem --k 2: only fk-b in Tier 1 -> degraded 1" "$RC" "1"
echo "$OUT" | grep -q "1 dropped" && echo "ok   malformed reason dropped" || { echo "FAIL malformed reason not reported: $OUT"; FAIL=$((FAIL+1)); }
$H/bin/premortem PLAN.md --planner fk-a --allow-mid >/dev/null 2>&1; check "premortem --allow-mid refused" "$?" "1"
$H/bin/harness add-model fk-g --cli opencode --model deepseek-x-pro --level 1 --subscription paid >/dev/null
APPROVE_PLAN_FALLBACK "$SCR/repo3"
OUT=$(FAKE_BEHAVIOUR=premortem MODEL_TAG=x $H/bin/premortem PLAN.md --planner fk-a --k 2); check "premortem --k 2 with a second Tier 1 vendor: fk-b + fk-g both passes -> 0" "$?" "0"
check "merged reasons (same tag from both reviewers merges to 2)" "$(python3 -c "import json;print(len(json.load(open('.maxxfactory/plan/premortem.json'))['reasons']))")" "2"
OUT=$(FAKE_BEHAVIOUR=premortem MODEL_TAG=x $H/bin/premortem PLAN.md --planner fk-a --k 2 --only-pass 2); check "only-pass 2 reuses validated pass 1 -> 0" "$?" "0"
$H/bin/premortem PLAN.md >/dev/null 2>&1; check "premortem without --planner refused" "$?" "1"
echo "edit" >> PLAN.md
OUT=$(FAKE_BEHAVIOUR=premortem MODEL_TAG=x $H/bin/premortem PLAN.md --planner fk-a --k 2 --only-pass 2); RC=$?
echo "$OUT" | grep -q "plan changed" && echo "ok   changed plan is not reused for pass 2" || { echo "FAIL changed plan reused: $OUT"; FAIL=$((FAIL+1)); }
git checkout -q -- PLAN.md

echo "--- tier policy: roles from levels, vendor -> CLI, escalation, Tier 0/4"
check "implement pinned to Tier 3 (never 1/4)" "$(LV "$(POOL implement)")" "[3]"
check "fix pinned to Tier 3" "$(LV "$(POOL fix_mid)")" "[3]"
check "review = Tier 2 only (never 1/3/4)" "$(LV "$(POOL review)") $(POOL review_high | SORTED)" "[2] ['fk-d', 'fk-f']"
check "legacy pool names are aliases of the roles" "$(LV "$(POOL implement_critical)") $(LV "$(POOL review_mid)") $(LV "$(POOL premortem)") $(LV "$(POOL implement_escalation)")" "[3] [2] [1] [2]"
check "a free model added with --level 2 is Tier 4: never a reviewer" "$(POOL review | grep -c fk-e)" "0"
check "Tier 4 only in trivial" "$(POOL trivial) $(for p in implement fix review plan_review premortem milestone_review escalate; do POOL $p; done | grep -c fk-e)" '["fk-e"] 0'
$H/bin/harness add-model fk-m --cli vibe --model mistral-x --level 2 >/dev/null
check "a Mistral model is Tier 4 whatever its level" "$(POOL trivial | SORTED) $(POOL review | grep -c fk-m)" "['fk-e', 'fk-m'] 0"
check "tier table: GLM 5.4 on a Z.ai coding plan is Tier 2; plain GLM elsewhere stays Tier 1, Flash Tier 2" "$(python3 -c "import sys;sys.path.insert(0,'$H/bin');import maxxfactory_lib as l;print(*[l.table_level({},x)[0] for x in ('zai-coding-plan/glm-5.4','zai-coding-plan/glm-5.3','opencode-go/glm-5.4','zai-coding-plan/glm-5.3-flash')])")" "2 1 1 2"
check "Mistral Large is Tier 2 (tier table)" "$(python3 -c "import sys;sys.path.insert(0,'$H/bin');import maxxfactory_lib as l;print(l.table_level({},'mistral-large-4-0-3')[0], l.forced_four({'cli':'vibe','model':'mistral-large-4-0-3','vendor':'mistral'}), l.forced_four({'cli':'vibe','model':'mistral-medium-3.5','vendor':'mistral'}))")" "2 None Mistral model"
check "tier table: GPT-6.3 Astra (and the GPT-6.2 Astra it replaced) is Tier 0" "$(python3 -c "import sys;sys.path.insert(0,'$H/bin');import maxxfactory_lib as l;print(*[l.table_level({},x)[0] for x in ('gpt-6.3-astra','gpt-6.2-astra')])")" "0 0"
$H/bin/harness add-model fk-z --cli claude --model claude-mythos-x --level 0 >/dev/null
FIRSTOF() { POOL $1 | python3 -c "import json,sys;print(json.load(sys.stdin)[0])"; }
check "Tier 0 only in the plan roles (planning is Tier 0), never in another pool" "$(for p in implement fix review escalate trivial coordinate express_implement express_review; do POOL $p; done | grep -c fk-z) $(for p in plan_review premortem milestone_review; do POOL $p; done | grep -c fk-z)" "0 3"
check "a plan role draws every Tier 0 before the first Tier 1 (10 seeds)" "$(for i in 1 2 3 4 5 6 7 8 9 10; do MAXXFACTORY_SEED=$i FIRSTOF plan_review; MAXXFACTORY_SEED=$i FIRSTOF premortem; done | sort -u | tr '\n' ' ')" "fk-z "
R=$(FAKE_BEHAVIOUR=approve $H/bin/run-model run plan "$RB" .maxxfactory/out/draft.md --cwd "$PWD" --model fk-z | python3 -c "import json,sys;r=json.load(sys.stdin);print(r['status'],r['run_role'],r['level'])")
check "Tier 0 drafting works without an implementation STATUS or review verdict contract" "$R $($H/bin/state get planner)" 'ok plan 0 "fk-z"'
# Restore the fixture's planner identity after proving the draft records its author.
$H/bin/state del planner >/dev/null

python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['plan_tier0']=False;json.dump(r,open(p,'w'))"
check "plan_tier0 false keeps the plan roles on Tier 1" "$(POOL plan_review | grep -c fk-z) $(LV "$(POOL plan_review)")" "0 [1]"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r.pop('plan_tier0');json.dump(r,open(p,'w'))"
check "a roster written before the change (plan roles listed as [1]) gets Tier 0 in front" "$(python3 -c "import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l;r={'roles':{'plan_review':[1],'premortem':[1]}};print(l.roles(r)['plan_review'], l.roles(r)['premortem'], l.roles(r)['express_review'], l.roles(dict(r,plan_tier0=False))['plan_review'])")" "[0, 1] [0, 1] [1] [1]"
$H/bin/run-model run review "$RB" .maxxfactory/out/p.md --cwd "$PWD" --pool review --model fk-z >/dev/null 2>&1; check "Tier 0 by --model outside the plan roles, without --allow-tier0, refused" "$?" "4"
R=$($H/bin/run-model run review "$PB" .maxxfactory/out/pz.md --cwd "$PWD" --pool plan_review 2>$SCR/tf.err | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['level'],d['model'] not in ('fk-a','fk-z'))")
check "plan review: the only Tier 0 is the planner's vendor -> Tier 1 of another vendor, logged" "$R $(grep -c '^run-model: tier fallback: plan_review by fk-[a-z0-9]* (Tier 1)' $SCR/tf.err) $($H/bin/state get tier_fallbacks | python3 -c "import json,sys;e=json.load(sys.stdin)[-1];print(e['role'],e['level'])")" "ok 1 True 1 plan_review 1"
B2=$($H/bin/mkbrief impl T-2 1 .maxxfactory/tickets/T-1.md)
R=$(FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B2" .maxxfactory/out/T-2-impl-1.md --cwd "$PWD" --role express_implement 2>/dev/null | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['level'],d['run_role'],d['model'] not in ('fk-a','fk-b'))"); git checkout -q -- tracked.txt
check "Express: implemented by a Tier 1 model (role express_implement), never one flagged no_implement (fk-a, fk-b)" "$R" "ok 1 express_implement True"
FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B2" .maxxfactory/out/T-2-impl-1.md --cwd "$PWD" --role express_implement --model fk-f >/dev/null 2>&1; check "Express: a Tier 2 implementer refused" "$?" "4"
git checkout -q -- tracked.txt
check "Express: reviewers are Tier 1 only" "$(LV "$(POOL express_review)")" "[1]"
# extra credits: declared by the owner per account, last resort for ticket roles, logged; never for planning.
CRQ() { python3 -c "
import json,os,sys,datetime as d;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p))
for k in sys.argv[1:]: r['health'][k]={'until':(d.datetime.now(d.timezone.utc)+d.timedelta(hours=5)).isoformat(),'reason':'quota: test','set_at':d.datetime.now(d.timezone.utc).isoformat()}
json.dump(r,open(p,'w'))" "$@"; }
CRL() { python3 -c "
import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
r=l.load_reg(warn=False);print(l.on_credits(r,'fk-f','review'), l.on_credits(r,'fk-f','plan_review'), l.on_credits(r,'fk-b','plan_review'), l.pool(r,'review')[-1])"; }
CRQ fk-f fk-b
check "out of quota without declared credits: not runnable" "$(CRL | cut -d' ' -f1-3)" "False False False"
$H/bin/harness credits codex default on >/dev/null 2>&1; check "harness credits: refused without the owner's words" "$?" "1"
$H/bin/harness credits codex default on --source 'owner: "use the extra credits of this account"' >/dev/null
check "declared credits: a ticket role may run out of quota, after every live model; a plan role never" "$(CRL) $($H/bin/harness credits | grep -c '^codex/default .* on ')" "True False False fk-f 1"
R=$(FAKE_BEHAVIOUR=approve $H/bin/run-model run review "$RB" .maxxfactory/out/cr.md --cwd "$PWD" --model fk-f 2>$SCR/cr2.err | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d.get('extra_credits'))")
check "a run on extra credits is logged (stderr, state credit_runs)" "$R $(grep -c '^run-model: extra credits: review by fk-f on codex/default' $SCR/cr2.err) $($H/bin/state get credit_runs | python3 -c "import json,sys;e=json.load(sys.stdin)[-1];print(e['model'],e['role'])")" "ok True 1 fk-f review"
CRQ fk-f; $H/bin/harness credits codex default off >/dev/null
$H/bin/run-model run review "$RB" .maxxfactory/out/cr.md --cwd "$PWD" --model fk-f >/dev/null 2>&1; check "credits turned off: the model waits for its reset again" "$?" "2"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['health']={};r.pop('extra_credits',None);json.dump(r,open(p,'w'))"
$H/bin/state del implementers.T-2 >/dev/null 2>&1
B2=$($H/bin/mkbrief impl T-2 1 .maxxfactory/tickets/T-1.md)
FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B2" .maxxfactory/out/T-2-impl-1.md --cwd "$PWD" --model fk-f >/dev/null 2>&1; check "implement by a Tier 2 model refused" "$?" "4"
FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B2" .maxxfactory/out/T-2-impl-1.md --cwd "$PWD" --model fk-e --role trivial >/dev/null 2>&1; check "Tier 4 runs a trivial task" "$?" "0"
git checkout -q -- tracked.txt
$H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fk-e --role trivial >/dev/null 2>&1; check "Tier 4 never reviews (role trivial on a review)" "$?" "4"
$H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fk-b >/dev/null 2>&1; check "Tier 1 never reviews ticket code" "$?" "4"
R=$(FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B2" .maxxfactory/out/T-2-impl-2.md --cwd "$PWD" --escalate 2>$SCR/esc.err | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['level'])")
check "--escalate goes 3 -> 2, never Tier 1, logged" "$R $(grep -c 'escalate T-2: Tier 3 -> Tier 2' $SCR/esc.err) $($H/bin/state get escalations.T-2 | python3 -c "import json,sys;print(json.load(sys.stdin)[0]['to'])")" "ok 2 1 [2]"
git checkout -q -- tracked.txt

echo "--- automatic escalation: 1 implementation + 2 fixes on Tier 3, then Tier 2 (escalate_after_round)"
IMPL() { FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$@" 2>>$SCR/auto.err | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['level'],d['run_role'])"; git checkout -q -- tracked.txt; }
B4_1=$($H/bin/mkbrief impl T-4 1 .maxxfactory/tickets/T-1.md); B4_2=$($H/bin/mkbrief impl T-4 2 .maxxfactory/tickets/T-1.md); B4_3=$($H/bin/mkbrief impl T-4 3 .maxxfactory/tickets/T-1.md)
check "rounds 1-3 draw Tier 3 (round 1 implement, rounds 2-3 fix)" "$(IMPL "$B4_1" .maxxfactory/out/T-4-impl-1.md --cwd "$PWD"); $(IMPL "$B4_2" .maxxfactory/out/T-4-impl-2.md --cwd "$PWD" --role fix); $(IMPL "$B4_3" .maxxfactory/out/T-4-impl-3.md --cwd "$PWD" --role fix)" "ok 3 implement; ok 3 fix; ok 3 fix"
check "no escalation logged for rounds 1-3" "$($H/bin/state get escalations.T-4 2>/dev/null | grep -c round)" "0"
B4_4=$($H/bin/mkbrief impl T-4 4 .maxxfactory/tickets/T-1.md)
check "round 4 (brief name) draws Tier 2 automatically, --role fix included" "$(IMPL "$B4_4" .maxxfactory/out/T-4-impl-4.md --cwd "$PWD" --role fix --prefer fk-f)" "ok 2 escalate"
check "the automatic escalation is logged with its round" "$(grep -c 'escalate T-4: Tier 3 -> Tier 2 (round 4 > escalate_after_round 3)' $SCR/auto.err) $($H/bin/state get escalations.T-4 | python3 -c "import json,sys;e=json.load(sys.stdin);print(len(e),e[0]['to'],e[0]['round'])")" "1 1 [2] 4"
check "the escalated Tier 2 implementer is recorded" "$($H/bin/state get implementers.T-4 | grep -c '"fk-f"')" "1"
check "--no-escalate keeps Tier 3 on round 4 (merge-only round)" "$(IMPL "$B4_4" .maxxfactory/out/T-4-impl-4m.md --cwd "$PWD" --role fix --no-escalate)" "ok 3 fix"
echo "custom" > "$SCR/custom-impl.md"
check "--round 5 with --issue escalates a custom-named brief" "$(IMPL "$SCR/custom-impl.md" .maxxfactory/out/x-impl.md --cwd "$PWD" --issue T-4 --round 5)" "ok 2 escalate"
check "--round 2 keeps Tier 3 whatever the output name says" "$(IMPL "$SCR/custom-impl.md" .maxxfactory/out/T-4-impl-9.md --cwd "$PWD" --issue T-4 --round 2)" "ok 3 implement"
check "no --round: the output name <ISSUE>-impl-<n>.md gives the round" "$(IMPL "$SCR/custom-impl.md" .maxxfactory/out/T-4-impl-6.md --cwd "$PWD" --issue T-4)" "ok 2 escalate"
check "a trivial run is never escalated" "$(IMPL "$B4_4" .maxxfactory/out/T-4-impl-4t.md --cwd "$PWD" --role trivial --model fk-e)" "ok 4 trivial"
check "--round 0 refused" "$(FAKE_BEHAVIOUR=implement $H/bin/run-model run implement "$B4_4" .maxxfactory/out/z.md --cwd "$PWD" --round 0 >/dev/null 2>&1; echo $?)" "1"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['escalate_after_round']=4;json.dump(r,open(p,'w'))"
B4_5=$($H/bin/mkbrief impl T-4 5 .maxxfactory/tickets/T-1.md)
check "escalate_after_round 4: round 4 stays Tier 3, round 5 escalates" "$(IMPL "$B4_4" .maxxfactory/out/T-4-impl-4.md --cwd "$PWD" --role fix); $(IMPL "$B4_5" .maxxfactory/out/T-4-impl-5.md --cwd "$PWD" --role fix)" "ok 3 fix; ok 2 escalate"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r.pop('escalate_after_round');json.dump(r,open(p,'w'))"
B5=$($H/bin/mkbrief impl T-5 4 .maxxfactory/tickets/T-1.md)
check "escalated round 4 on T-5 by fk-f" "$(IMPL "$B5" .maxxfactory/out/T-5-impl-4.md --cwd "$PWD" --prefer fk-f)" "ok 2 escalate"
RB5=$($H/bin/mkbrief review T-5 4 .maxxfactory/tickets/T-1.md)
$H/bin/run-model run review "$RB5" .maxxfactory/out/x.md --cwd "$PWD" --model fk-f >/dev/null 2>&1; check "the escalated Tier 2 implementer never reviews that ticket" "$?" "4"
check "the review draw finds another Tier 2 model (fk-d, another vendor)" "$(FAKE_BEHAVIOUR=approve $H/bin/review T-5 4 "$RB5" | grep -cE '^fk-d: approve') $(ls .maxxfactory/out/ | grep -c 'T-5-rev-fk-f')" "1 0"
$H/bin/harness add-model bad1 --cli opencode --model anthropic/claude-x-6 --level 2 >/dev/null 2>&1; check "vendor -> CLI: Claude through opencode refused at add-model" "$?" "1"
$H/bin/harness add-model bad2 --cli grok --model claude-x-6 --level 2 >/dev/null 2>&1; check "vendor -> CLI: Claude through grok refused" "$?" "1"
$H/bin/harness add-model bad3 --cli agy --model gpt-x-7 --level 2 >/dev/null 2>&1; check "vendor -> CLI: GPT through agy refused" "$?" "1"
$H/bin/harness add-model bad4 --cli opencode --model kimi-x --vendor anthropic --level 3 >/dev/null 2>&1; check "vendor -> CLI: an anthropic vendor through opencode refused" "$?" "1"
$H/bin/harness add-model bad6 --cli opencode --model xai/grok-y --level 3 >/dev/null 2>&1; check "vendor -> CLI: xAI through opencode refused" "$?" "1"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['models']['bad5']={'cli':'agy','model':'claude-x-9','level':2,'vendor':'anthropic'};json.dump(r,open(p,'w'))"
check "a hand-edited entry breaking vendor -> CLI is refused at load, in pools and by --model" "$(POOL review | grep -c bad5) $($H/bin/run-model pool review 2>&1 >/dev/null | grep -c 'roster: refused bad5: anthropic models run only through claude') $($H/bin/run-model run review "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model bad5 >/dev/null 2>&1; echo $?)" "0 1 4"
$H/bin/harness check >/dev/null 2>&1; check "harness check fails on the refused entry" "$?" "1"
$H/bin/harness remove bad5 >/dev/null
echo "--- Grok 4.7 is Tier 2; speed variants ('-fast') are never used"
check "tier table: Grok 4.7 is Tier 2, a models.json tier_table override still wins, no row for a fast id" "$(python3 -c "
import sys; sys.path.insert(0, '$H/bin'); import maxxfactory_lib as l
print(l.table_level({}, 'grok-4.7')[0], l.table_level(dict(tier_table=[dict(match=r'grok-4\.7', level=1)]), 'grok-4.7')[0], l.table_level({}, 'grok-4.1-fast')[0])")" "2 1 None"
$H/bin/harness add-model gk47 --cli grok --model grok-4.7 --subscription paid >/dev/null 2>&1; check "add-model grok-4.7 takes Tier 2 from the table" "$?/$(python3 -c "import json,os;print(json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['models']['gk47']['level'])")" "0/2"
$H/bin/harness remove gk47 >/dev/null
$H/bin/harness add-model fast1 --cli grok --model grok-4.7-build-fast --subscription paid 2>$SCR/fast.err >/dev/null; check "add-model refuses a build-fast id with the reason" "$?/$(grep -c 'speed variant (-fast): more expensive, no quality gain' $SCR/fast.err)" "1/1"
$H/bin/harness add-model fast2 --cli grok --model grok-4.1-fast --level 3 --subscription paid >/dev/null 2>&1; check "add-model refuses a -fast id even with an explicit --level" "$?" "1"
$H/bin/harness add-model fast3 --cli grok --model grok-4.7-build-fast --level 2 --subscription paid --allow-fast >/dev/null 2>&1; check "the owner's --allow-fast overrides (allow_fast stored)" "$?/$(python3 -c "import json,os;print(json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['models']['fast3'].get('allow_fast'))")" "0/True"
$H/bin/harness remove fast3 >/dev/null
$H/bin/harness add-model fl1 --cli opencode --model opencode-go/deepseek-v4.1-flash --subscription paid >/dev/null 2>&1; F1=$?
$H/bin/harness add-model fl2 --cli agy --model gemini-3.5-flash-lite --subscription paid >/dev/null 2>&1; F2=$?
check "Flash / Flash-Lite are families, not speed variants: accepted (OpenCode Go DeepSeek Flash is Tier 2 by owner rule, Flash-Lite Tier 3)" "$F1 $F2 $(python3 -c "import json,os;m=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['models'];print(m['fl1']['level'], m['fl2']['level'])")" "0 0 2 3"
$H/bin/harness remove fl1 >/dev/null; $H/bin/harness remove fl2 >/dev/null
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p))
r['models']['fastx']={'cli':'grok','model':'grok-4.1-fast','level':3,'vendor':'xai','subscription':'paid'};json.dump(r,open(p,'w'))"
check "a hand-edited -fast entry: refused at load, never in a pool, refused by --model" "$(POOL implement | grep -c fastx) $($H/bin/run-model pool implement 2>&1 >/dev/null | grep -c 'roster: refused fastx: grok-4.1-fast is a speed variant') $($H/bin/run-model run implement "$RB" .maxxfactory/out/x.md --cwd "$PWD" --model fastx >/dev/null 2>&1; echo $?)" "0 1 4"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['models']['fastx']['allow_fast']=True;json.dump(r,open(p,'w'))"
check "the same entry with the owner's allow_fast is a Tier 3 candidate" "$(POOL implement | grep -c fastx)" "1"
$H/bin/harness remove fastx >/dev/null
python3 -c "
import json,os;t=json.load(open('$H/templates/models.json'));t['models']['gfast']={'cli':'grok','model':'grok-4.7-build-fast','level':2,'vendor':'xai'};json.dump(t,open('$SCR/imp.json','w'))"
check "init --import drops a -fast entry (kept only with --allow-fast)" "$(MAXXFACTORY_CONFIG_DIR=$SCR/cfgi $H/bin/harness init --import $SCR/imp.json | grep -c 'dropped gfast (grok-4.7-build-fast)') $(python3 -c "import json;print('gfast' in json.load(open('$SCR/cfgi/models.json'))['models'])") $(MAXXFACTORY_CONFIG_DIR=$SCR/cfgj $H/bin/harness init --import $SCR/imp.json --allow-fast >/dev/null; python3 -c "import json;print(json.load(open('$SCR/cfgj/models.json'))['models']['gfast'].get('allow_fast'))")" "1 False True"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['roles']={'review':[1,2]};json.dump(r,open(p,'w'))"
check "roles config cannot put Tier 1 in review" "$($H/bin/run-model pool review 2>&1 | grep -c 'roles.review = \[1, 2\] breaks the tier policy')" "1"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['roles']={'implement':[3],'fix':[3]};json.dump(r,open(p,'w'))"
check "roles config may still pin implement and fix to Tier 3" "$(LV "$(POOL implement)") $(LV "$(POOL fix)")" "[3] [3]"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['roles']={'implement':[1]};json.dump(r,open(p,'w'))"
check "roles config cannot put Tier 1 in implement" "$($H/bin/run-model pool implement 2>&1 | grep -c 'roles.implement = \[1\] breaks the tier policy')" "1"
# The draws below use the Tier 3 fake accounts (fk-c*): pin implement and fix to Tier 3.
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['roles']={'implement':[3],'fix':[3]};json.dump(r,open(p,'w'))"

echo "--- subscriptions, credit-weighted draws, coordinator account"
check "draw weight scales with plan capacity (remaining total usage): capacity 12 at 50% outweighs capacity 1 at 100%" "$(python3 -c "
import sys;sys.path.insert(0,'$H/bin');import maxxfactory_lib as L,datetime
now=datetime.datetime.now(datetime.timezone.utc).isoformat()
r={'usage_seen':{'big':{'used':50,'at':now},'small':{'used':0,'at':now}}}
big=L.weight(r,{'subscription':'paid','capacity':12},'big'); small=L.weight(r,{'subscription':'paid'},'small')
print('yes' if big>small*5 else 'no %s %s'%(big,small))")" "yes"
check "harness pools set refused (no hand-ordered pools)" "$($H/bin/harness pools set review fk-b >/dev/null 2>&1; echo $?)" "1"
FIRST() { for i in $(seq 1 ${2:-200}); do MAXXFACTORY_SEED=$i $H/bin/run-model pool "$1" 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)[0])"; done | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' '; }
check "draws are reproducible with MAXXFACTORY_SEED" "$(MAXXFACTORY_SEED=7 POOL trivial)" "$(MAXXFACTORY_SEED=7 POOL trivial)"
D=$(FIRST implement 120); N3=$(echo "$D" | tr ' ' '\n' | grep '^fk-c3=' | cut -d= -f2)
check "paid before free: the free fk-c3 is drawn first rarely (<25% of 120 seeds; weight 0.25 vs 1)" "$([ "${N3:-0}" -lt 30 ] && echo yes || echo "no: $D")" "yes"
python3 -c "
import json,os,datetime as d;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['usage_seen']={'grok/default':{'used':97,'at':d.datetime.now(d.timezone.utc).isoformat()}};json.dump(r,open(p,'w'))"
D=$(FIRST implement 120); N3=$(echo "$D" | tr ' ' '\n' | grep '^fk-c3=' | cut -d= -f2)
check "credit-weighted: an account at 97% is almost never drawn first (fk-c3 first >75%)" "$([ "${N3:-0}" -gt 90 ] && echo yes || echo "no: $D")" "yes"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['usage_seen']={};json.dump(r,open(p,'w'))"
$H/bin/harness subscription grok default reserved >/dev/null
check "reserved account never drawn" "$(POOL implement)" '["fk-c3"]'
$H/bin/harness subscription grok default paid >/dev/null; $H/bin/harness set fk-c3 excluded "owner: not this one" >/dev/null
check "excluded entry never drawn, reserved lifted" "$(POOL implement | SORTED)" "['fk-c2']"
$H/bin/harness set fk-c3 excluded "" >/dev/null
$H/bin/state set exclude '{"grok/default": "kept for another project"}' >/dev/null
check "project-level exclude of a whole account (state.json exclude)" "$(POOL implement) $($H/bin/run-model run implement "$B2" .maxxfactory/out/T-2-impl-9.md --cwd "$PWD" --model fk-c2 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['reason'])")" '["fk-c3"] fk-c2 is excluded: project exclude grok/default: kept for another project'
$H/bin/state set exclude '{}' >/dev/null
# The coordinator account is detected from the session (Claude Code sets CLAUDECODE; CLAUDE_CONFIG_DIR unset = the
# default home): fk-a / fk-h / fk-i are on it, fk-i-b on a second login of the same CLI.
export CLAUDECODE=1
check "coordinator account detected from the session, recorded in state.json" "$($H/bin/run-model whoami --record | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['cli'],d['account'],d['keys'])") $($H/bin/state get coordinator_account.account)" "claude default ['fk-a', 'fk-z'] \"default\""
check "started from another login, that one is protected instead (default-account keys stay on the default home)" "$(CLAUDE_CONFIG_DIR=$HOME/.claude-b $H/bin/run-model whoami | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['account'].startswith('CLAUDE_CONFIG_DIR='),d['keys'])")" "True []"
$H/bin/harness add-model fk-h --cli claude --model claude-haiku-x --level 3 >/dev/null
$H/bin/harness add-model fk-i --cli claude --model claude-sonnet-x --level 2 >/dev/null
$H/bin/harness add-model fk-i-b --cli claude --model claude-sonnet-x --level 2 --env CLAUDE_CONFIG_DIR=~/.claude-b --subscription paid >/dev/null
check "coordinator account last, for a cheap role" "$(for i in 1 2 3 4 5; do MAXXFACTORY_SEED=$i POOL implement | python3 -c "import json,sys;print(json.load(sys.stdin)[-1])"; done | sort -u)" "fk-h"
check "coordinator account never in a Tier 2 role while another candidate exists" "$(POOL review | grep -c '"fk-i"')" "0"
check "a second account of the coordinator's vendor is a normal paid account" "$(python3 -c "
import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as lib
r=lib.load_reg(warn=False);ad=lib.adapters();print([lib.on_coordinator_account(r,r['models'][k],ad['claude']) for k in ('fk-a','fk-h','fk-i','fk-i-b')])") $(POOL review | grep -c fk-i-b) $($H/bin/harness check 2>/dev/null | grep -E '^ +fk-i-b ' | grep -c ' paid ')" "[True, True, True, False] 1 2"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/harnesses/claude.json';a=json.load(open(p))
a['usage']={'kind':'command','argv':['usage'],'regex':r'^(\w+) (\d+)%(?: resets (\S+))?$','groups':['window','used','reset_iso']};json.dump(a,open(p,'w'))"
B4=$($H/bin/mkbrief impl T-4 1 .maxxfactory/tickets/T-1.md)
RUNH() { $H/bin/run-model run implement "$B4" .maxxfactory/out/T-4-impl-1.md --cwd "$PWD" --model fk-h 2>$SCR/cr.err | python3 -c "import json,sys;print(json.load(sys.stdin)['status'])"; git checkout -q -- tracked.txt; }
R=$(FAKE_5H=80 FAKE_BEHAVIOUR=implement RUNH)
check "coordinator quota reserve: 20% of the 5-hour window left (< 30%) -> refused, CRITICAL alert" "$R $(grep -c 'CRITICAL: delegation to the coordinator account claude/default refused (5h 20% left (reserve 30%))' $SCR/cr.err) $($H/bin/alert list | grep -c 'coordinator account')" "coordinator_reserve 1 1"
R=$(FAKE_5H=10 FAKE_WEEK=85 FAKE_BEHAVIOUR=implement RUNH)
check "coordinator quota reserve: 15% of the week left (< 20%) -> refused" "$R" "coordinator_reserve"
R=$(FAKE_5H=10 FAKE_WEEK=10 FAKE_BEHAVIOUR=implement RUNH)
check "coordinator quota above the reserve -> runs, alert resolved" "$R $($H/bin/alert list | grep 'coordinator account' | grep -c resolved)" "ok 1"
$H/bin/alert ack all >/dev/null
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/harnesses/claude.json';a=json.load(open(p));a['usage']={'kind':'none'};json.dump(a,open(p,'w'))"
R=$(FAKE_BEHAVIOUR=implement RUNH)
check "coordinator quota unreadable -> refused (fails closed)" "$R" "coordinator_reserve"
$H/bin/alert ack all >/dev/null; for k in fk-h fk-i fk-i-b fk-m fk-z fk-g; do $H/bin/harness remove $k >/dev/null; done; unset CLAUDECODE

echo "--- no reviewer: wait within review_wait_minutes, else CRITICAL, never another tier"
COOL() { python3 -c "
import json,os,sys,datetime as d;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p))
for k in sys.argv[2:]: r['health'][k]={'until':(d.datetime.now(d.timezone.utc)+d.timedelta(seconds=float(sys.argv[1]))).isoformat(),'reason':'quota: test','set_at':d.datetime.now(d.timezone.utc).isoformat()}
json.dump(r,open(p,'w'))" "$@"; }
COOL 4 fk-d fk-f fk-b
OUT=$(FAKE_BEHAVIOUR=approve $H/bin/review T-1 w1 "$RB"); RC=$?
check "Tier 2 and the Tier 1 backup are back in 4 s: waits, then reviews" "$RC $(echo "$OUT" | grep -c '^WAITING: no eligible review reviewer')" "0 1"
COOL 36000 fk-d fk-f
OUT=$(FAKE_BEHAVIOUR=approve $H/bin/review T-1 w2 "$RB" 2>$SCR/nr.err); RC=$?
check "no Tier 2 reviewer for 10 h: Tier 1 backup fk-b reviews at once, logged; never the coordinator account (fk-a) nor Tier 4" "$RC $(echo "$OUT" | grep -c '^fk-b: approve') $(grep -c '^review fallback: Tier 2 exhausted -> Tier 1 (fk-b) for T-1 round w2' $SCR/nr.err) $($H/bin/state get review_fallbacks.T-1 | python3 -c "import json,sys;e=json.load(sys.stdin)[-1];print(e['model'],e['round'],e['to'])") $(ls .maxxfactory/out/ | grep -cE 'T-1-rev-(fk-a|fk-e)-w2')" "0 1 1 fk-b w2 [1] 0"
COOL 36000 fk-d fk-f fk-b
OUT=$(FAKE_BEHAVIOUR=approve $H/bin/review T-1 w3 "$RB" 2>$SCR/nr.err); RC=$?
check "neither Tier 2 nor Tier 1 for 10 h: NO_REVIEWER exit 2, CRITICAL alert, never the coordinator account nor Tier 4" "$RC $(echo "$OUT" | grep -c '^NO_REVIEWER: review for T-1 round w3: 0 eligible reviewer(s) of Tier 2/1') $(grep -c '^CRITICAL: review for T-1' $SCR/nr.err) $(ls .maxxfactory/out/ | grep -cE 'T-1-rev-(fk-a|fk-e)-w3')" "2 1 1 0"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['health']={};json.dump(r,open(p,'w'))"; $H/bin/alert ack all >/dev/null

echo "--- Express review: no eligible Tier 1 reviewer -> the round is reviewed as a Standard ticket at once"
OUT=$(POOL=express_review MIN_REVIEWS=1 FAKE_BEHAVIOUR=approve $H/bin/review T-1 x0 "$RB" 2 2>$SCR/xr.err); RC=$?
check "a Tier 1 reviewer is eligible: the Express review runs, no fallback" "$RC $(grep -c 'Express -> Standard' $SCR/xr.err)" "0 0"
COOL 36000 fk-a fk-b
OUT=$(POOL=express_review MIN_REVIEWS=1 FAKE_BEHAVIOUR=approve $H/bin/review T-1 x1 "$RB" 2 2>$SCR/xr.err); RC=$?
check "no Tier 1 reviewer: one Tier 2 reviewer at once, no wait, logged on stderr and in review_fallbacks (lane standard)" "$RC $(echo "$OUT" | grep -cE '^fk-(d|f): approve') $(echo "$OUT" | grep -c '^WAITING') $(grep -c '^review fallback: Express -> Standard for T-1 round x1' $SCR/xr.err) $($H/bin/state get review_fallbacks.T-1 | python3 -c "import json,sys;e=json.load(sys.stdin)[-1];print(e['lane'],e['round'],e['to'])")" "0 1 0 1 standard x1 [2]"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['health']={};json.dump(r,open(p,'w'))"; $H/bin/alert ack all >/dev/null

echo "--- review fallback within one call (implementers sonnet + luna, gemini the only other vendor)"
# fk-s plays claude-sonnet (Tier 2, anthropic), fk-l codex-luna (Tier 3, openai): fk-d (google) is preferred, fk-f
# (openai terra, never an implementer) is the eligible fallback. fk-o is opus on a second Claude login (Tier 1).
$H/bin/harness add-model fk-s --cli claude --model claude-sonnet-y --level 2 --env CLAUDE_CONFIG_DIR=~/.claude-s --subscription paid >/dev/null
$H/bin/harness add-model fk-l --cli codex --model gpt-y-luna --level 3 --subscription paid >/dev/null
$H/bin/harness add-model fk-o --cli claude --model claude-opus-y --level 1 --env CLAUDE_CONFIG_DIR=~/.claude-o --subscription paid >/dev/null
$H/bin/state implementer T-6 fk-s >/dev/null; $H/bin/state implementer T-6 fk-l >/dev/null
RB6=$($H/bin/mkbrief review T-6 1 .maxxfactory/tickets/T-1.md)
CLEARH() { python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['health']={};json.dump(r,open(p,'w'))"; }
COOL 36000 fk-d
OUT=$(FAKE_BEHAVIOUR=approve $H/bin/review T-6 1 "$RB6" 2>/dev/null); RC=$?
check "preferred vendor (gemini) cooling: terra (fk-f) reviews, no wait, no Tier 1" "$RC $(echo "$OUT" | grep -c '^fk-f: approve') $(echo "$OUT" | grep -cE 'WAITING|fk-d|fk-b|fk-o')" "0 1 0"
CLEARH
OUT=$(FAKE_QUOTA_MODELS=gemini-x FAKE_BEHAVIOUR=approve $H/bin/review T-6 2 "$RB6" 2>/dev/null); RC=$?
check "drawn gemini hits its quota: terra reviews in the same call -> 0" "$RC $(echo "$OUT" | grep -c '^fk-d: all_failed (no verdict)') $(echo "$OUT" | grep -c '^RETRY: no usable verdict from fk-d; next eligible reviewer(s): fk-f') $(echo "$OUT" | grep -c '^fk-f: approve')" "0 1 1 1"
check "the quota cooldown holds the announced reset (Resets in 162h57m57s), not the 60 min default" "$($H/bin/run-model health | python3 -c "
import json,sys,datetime as d;h=json.load(sys.stdin)['fk-d'];print((d.datetime.fromisoformat(h['until'])-d.datetime.now(d.timezone.utc)).total_seconds()//3600)")" "162.0"
CLEARH
OUT=$(FAKE_MUTE_MODELS=gemini-x FAKE_BEHAVIOUR=approve $H/bin/review T-6 3 "$RB6" 2>/dev/null); RC=$?
check "drawn gemini gives no verdict (bad output): terra reviews in the same call -> 0" "$RC $(echo "$OUT" | grep -c '^fk-d: all_failed (no verdict)') $(echo "$OUT" | grep -c '^fk-f: approve')" "0 1 1"
CLEARH
OUT=$(FAKE_UNAVAIL_MODELS=gemini-x FAKE_BEHAVIOUR=approve $H/bin/review T-6 4 "$RB6" 2>/dev/null); RC=$?
check "drawn gemini: 'Model unavailable' (its provider is not logged in on this machine): unavailable, cooled a day, terra reviews -> 0" "$RC $(echo "$OUT" | grep -c '^fk-d: all_failed (no verdict)') $(echo "$OUT" | grep -c '^fk-f: approve') $($H/bin/run-model health | python3 -c "
import json,sys,datetime as d;h=json.load(sys.stdin)['fk-d'];print(h['reason'][:11], (d.datetime.fromisoformat(h['until'])-d.datetime.now(d.timezone.utc)).total_seconds()//3600)")" "0 1 1 unavailable 23.0"
CLEARH
# Escalation used up Tier 2: terra implemented a later round too.
$H/bin/state implementer T-6 fk-f >/dev/null; COOL 36000 fk-d
R=""; for i in 1 2 3 4 5 6; do R="$R $(MAXXFACTORY_SEED=$i FAKE_BEHAVIOUR=approve $H/bin/review T-6 f$i "$RB6" 2>>$SCR/fb.err | sed -n 's/^\(fk-[a-z0-9-]*\): approve.*/\1/p')"; done
check "every Tier 2 implemented or cooling: a Tier 1 backup (fk-b codex, fk-o opus off the coordinator account) reviews, never fk-a" "$(echo $R | tr ' ' '\n' | sort -u | grep -vcE '^fk-(b|o)$') $(echo $R | wc -w | tr -d ' ') $(grep -c '^review fallback: Tier 2 exhausted -> Tier 1 (fk-[bo]) for T-6 round f[1-6]; Tier 2 had no eligible healthy reviewer' $SCR/fb.err)" "0 6 6"
check "both Tier 1 backups are drawn (credit-weighted, 6 seeds)" "$(echo $R | tr ' ' '\n' | sort -u | tr '\n' ' ')" "fk-b fk-o "
check "the backup is logged in state.json review_fallbacks" "$($H/bin/state get review_fallbacks.T-6 | python3 -c "import json,sys;e=json.load(sys.stdin);print(len(e),e[0]['from'],e[0]['to'],e[0]['tier2_tried'])")" "6 [2] [1] []"
check "run-model refuses the coordinator account as a Tier 1 backup, and Tier 1 without --fallback-tier1" "$($H/bin/run-model run review "$RB6" .maxxfactory/out/x.md --cwd "$PWD" --model fk-a --fallback-tier1 >/dev/null 2>&1; echo $?) $($H/bin/run-model run review "$RB6" .maxxfactory/out/x.md --cwd "$PWD" --model fk-o >/dev/null 2>&1; echo $?) $($H/bin/run-model run review "$PB" .maxxfactory/out/x.md --cwd "$PWD" --pool plan_review --model fk-o --fallback-tier1 >/dev/null 2>&1; echo $?)" "4 4 4"
OUT=$(FAKE_QUOTA_MODELS="gpt-x claude-opus-y" FAKE_BEHAVIOUR=approve $H/bin/review T-6 g1 "$RB6" 2>/dev/null); RC=$?
check "every eligible reviewer fails: INCOMPLETE after trying them all in one call" "$RC $(echo "$OUT" | grep -cE '^INCOMPLETE: 0 valid approval\(s\), need 1 \(2 without a usable verdict; tried every eligible healthy reviewer: fk-[bo], fk-[bo]\)')" "2 1"
CLEARH; for k in fk-s fk-l fk-o; do $H/bin/harness remove $k >/dev/null; done; $H/bin/alert ack all >/dev/null

echo "--- watchdog: code in the model's own output is not an input prompt"
cat > "$SCR/wp.py" <<'EOF'
import importlib.util, importlib.machinery, os
ld = importlib.machinery.SourceFileLoader('rm', os.path.join(os.environ['H'], 'bin', 'run-model'))
sp = importlib.util.spec_from_loader('rm', ld); rm = importlib.util.module_from_spec(sp); ld.exec_module(rm)
code = ['            facts.ticketed += 1\n        elif isinstance(event, TicketClosed):\n            ss}, {event.severity})")',
        'def run(agent_id: str, *, user_guid', '            approval_id=approval_id,\n            x.mission_id,',
        '            question=(\n                f"Approve this plan? Agents {\', \'.join(plan.agents)']
print([rm.waiting_prompt(t, 3600) for t in code], rm.waiting_prompt('Do you want to proceed? (y/n)', 60), rm.waiting_prompt('Do you want to proceed? (y/n)', 5))
EOF
check "waiting_input only on a CLI prompt after silence, never on code lines" "$(python3 "$SCR/wp.py")" "[False, False, False, False] True False"

echo "--- discover: latest version of every family, smoke first, level from the tier table"
export MAXXFACTORY_CONFIG_DIR=$SCR/cfg5; mkdir -p $MAXXFACTORY_CONFIG_DIR; python3 "$SCR/fakeads.py" $MAXXFACTORY_CONFIG_DIR
python3 -c "
import json,os
m=lambda cli,mid,fam,lv,**k: dict({'cli':cli,'model':mid,'family':fam,'level':lv,'subscription':'paid'},**k)
json.dump({'cooldown_minutes':30,'timeouts_seconds':{'implement':60,'review':60,'smoke':30,'idle':60},'health':{},'changelog':[],
 'tier_table':[{'match':'gpt-7-luna','level':2}],
 'models':{'cx-terra':m('codex','gpt-6.1-terra','gpt-*-terra',2),'cx-terra-b':m('codex','gpt-6.1-terra','gpt-*-terra',2,env={'CODEX_HOME':'~/.codex-b'}),
           'cx-luna':m('codex','gpt-6-luna','gpt-*-luna',3),'cl-sonnet':m('claude','claude-sonnet-5-5','claude-sonnet-*',2)}},
 open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json','w'))"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/harnesses/claude.json';a=json.load(open(p));a['list_models']={'kind':'probe'};json.dump(a,open(p,'w'))"
MID() { python3 -c "import json,os;r=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'));print(' '.join('%s=%s/%s' % (k, m['model'], m['level']) for k, m in r['models'].items()))"; }
check "discover lists the newer family ids, applies nothing" "$(FAKE_MODELS='gpt-6.1-terra gpt-6.2-terra gpt-6-luna gpt-7-luna' $H/bin/run-model discover | python3 -c "import json,sys;d=json.load(sys.stdin);print(sorted((u['from'],u['to']) for u in d['upgrades']), [p['candidates'] for p in d['probes']])") $(MID)" "[('gpt-6-luna', 'gpt-7-luna'), ('gpt-6.1-terra', 'gpt-6.2-terra')] [['claude-sonnet-6-0', 'claude-sonnet-6', 'claude-sonnet-5-6']] cx-terra=gpt-6.1-terra/2 cx-terra-b=gpt-6.1-terra/2 cx-luna=gpt-6-luna/3 cl-sonnet=claude-sonnet-5-5/2"
FAKE_MODELS='gpt-6.1-terra gpt-6.2-terra gpt-6-luna gpt-7-luna' FAKE_BAD_MODELS='gpt-6.2-terra claude-sonnet-6-0 claude-sonnet-6 claude-sonnet-5-6' $H/bin/run-model discover --apply >/dev/null 2>&1
check "a candidate that fails its smoke is not applied, nothing cooled" "$(MID) $($H/bin/run-model health)" "cx-terra=gpt-6.1-terra/2 cx-terra-b=gpt-6.1-terra/2 cx-luna=gpt-7-luna/2 cl-sonnet=claude-sonnet-5-5/2 {}"
FAKE_MODELS='gpt-6.1-terra gpt-6.2-terra' FAKE_GOOD_MODELS='gpt-6.2-terra claude-sonnet-5-6' $H/bin/run-model discover --apply 2>$SCR/disc.err >/dev/null
check "upgrade after a fake smoke: every account moves, level kept; Claude probed to 5-6; changelog; reported" "$(MID) $(python3 -c "import json,os;r=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'));print(sum('discover:' in str(c.get('change','')) for c in r['changelog']))") $(grep -c 'upgraded' $SCR/disc.err)" "cx-terra=gpt-6.2-terra/2 cx-terra-b=gpt-6.2-terra/2 cx-luna=gpt-7-luna/2 cl-sonnet=claude-sonnet-5-6/2 3 2"
check "the tier table re-levels an upgraded id (gpt-7-luna -> Tier 2 by the owner's table)" "$(MID | tr ' ' '\n' | grep cx-luna)" "cx-luna=gpt-7-luna/2"
python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p))
r['models']['gx-fast']={'cli':'grok','model':'grok-4.1-fast','family':'grok-*-fast','level':3,'vendor':'xai','subscription':'paid'};json.dump(r,open(p,'w'))"
DF() { python3 -c "import json,sys;d=json.load(sys.stdin);print([u['to'] for u in d['upgrades'] if u['from']=='grok-4.1-fast'], d['skipped_fast'])"; }
check "discover skips a newer -fast id (reported), lists it only with the owner's --allow-fast" "$(FAKE_MODELS='grok-4.1-fast grok-4.2-fast' $H/bin/run-model discover 2>/dev/null | DF) $(FAKE_MODELS='grok-4.1-fast grok-4.2-fast' $H/bin/run-model discover --allow-fast 2>/dev/null | DF)" "[] ['grok-4.2-fast'] ['grok-4.2-fast'] []"
FAKE_MODELS='grok-4.1-fast grok-4.2-fast' $H/bin/run-model discover --apply 2>$SCR/discf.err >/dev/null
check "discover --apply never switches to a -fast id, says why on stderr" "$(MID | tr ' ' '\n' | grep gx-fast) $(grep -c 'discover skipped grok-4.2-fast: speed variant' $SCR/discf.err)" "gx-fast=grok-4.1-fast/3 1"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['health']={};json.dump(r,open(p,'w'))"
FAKE_MODELS='gpt-6.2-terra gpt-7-luna' $H/bin/run-model discover --apply 2>$SCR/discn.err >/dev/null
check "a roster id its CLI does not list on this machine: reported, cooled a day as unavailable; listed ids untouched" "$(python3 -c "import json,os;h=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['health'];print(sorted(h), h.get('gx-fast',{}).get('reason','')[:43])") $(grep -c 'gx-fast (grok-4.1-fast) is not listed by .grok models. on this machine' $SCR/discn.err)" "['gx-fast'] unavailable: grok-4.1-fast is not listed by 1"
export MAXXFACTORY_CONFIG_DIR=$SCR/cfg3; cd "$SCR/repo3"

echo "--- usage aggregation (fake probe via adapter override)"
python3 - <<'PY'
import json, os
cfg = os.environ['MAXXFACTORY_CONFIG_DIR']
for cli in ('claude', 'codex', 'grok', 'agy', 'opencode', 'vibe'):
    p = os.path.join(cfg, 'harnesses', cli + '.json'); a = json.load(open(p))
    a['usage'] = {'kind': 'command', 'argv': ['usage'], 'regex': r'^(\w+) (\d+)%(?: resets (\S+))?$', 'groups': ['window', 'used', 'reset_iso']}
    json.dump(a, open(p, 'w'))
PY
R=$(FAKE_5H=100 FAKE_WEEK=50 $H/bin/run-model usage --apply | python3 -c "import json,sys;d=json.load(sys.stdin);print(sorted(k for k in d['exhausted_until_reset'] if k.startswith('fk-'))==['fk-a','fk-b','fk-c2','fk-c3','fk-d','fk-e','fk-f'])")
check "5h exhausted cools every key" "$R" "True"
R=$(FAKE_5H=100 FAKE_WEEK=100 $H/bin/run-model usage --apply >/dev/null; $H/bin/run-model health | python3 -c "import json,sys;h=json.load(sys.stdin);print(h['fk-a']['until'][:10])")
check "longest reset wins (weekly 2099-01-02)" "$R" "2099-01-02"
R=$(FAKE_5H=100 FAKE_WEEK=10 $H/bin/run-model usage --apply | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['stale_quota_cooldowns_cleared'])")
check "5h still exhausted: nothing cleared, cooldown not shortened" "$R" "[]"
R=$($H/bin/run-model health | python3 -c "import json,sys;h=json.load(sys.stdin);print(h['fk-a']['until'][:10])"); check "cooldown kept at the longer reset" "$R" "2099-01-02"
sleep 1; R=$(FAKE_5H=10 FAKE_WEEK=10 $H/bin/run-model usage --apply | python3 -c "import json,sys;d=json.load(sys.stdin);print('fk-a' in d['stale_quota_cooldowns_cleared'])")
check "all windows under quota with a newer reading -> cleared" "$R" "True"
# a cooldown responsible for the weekly window must not be cleared by a reading that only covers 5h
python3 - <<'PY'
import json, os, datetime as dt
p = os.path.join(os.environ['MAXXFACTORY_CONFIG_DIR'], 'models.json'); r = json.load(open(p))
r['health']['fk-b'] = {'until': '2099-01-02T00:00:00+00:00', 'reason': 'quota: weekly', 'set_at': (dt.datetime.now(dt.timezone.utc) - dt.timedelta(hours=1)).isoformat(), 'windows': ['weekly']}
json.dump(r, open(p, 'w'))
PY
R=$(FAKE_5H=10 FAKE_NO_WEEK=1 $H/bin/run-model usage --apply | python3 -c "import json,sys;d=json.load(sys.stdin);print('fk-b' in d['stale_quota_cooldowns_cleared'])")
check "a 5h-only reading does not clear a weekly cooldown" "$R" "False"
R=$(FAKE_5H=10 FAKE_WEEK=10 $H/bin/run-model usage --apply | python3 -c "import json,sys;d=json.load(sys.stdin);print('fk-b' in d['stale_quota_cooldowns_cleared'])")
check "a reading covering weekly clears it" "$R" "True"

echo "--- account standard"
$H/bin/harness add-account codex b --label "second login" >/dev/null 2>&1; check "add-account codex b (standard home)" "$?" "0"
check "cloned key uses CODEX_HOME=~/.codex-b, its own subscription (paid?)" "$(python3 -c "import json,os;r=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'));m=r['models']['fk-b-b'];print(m['env']['CODEX_HOME'], m['account_label'], m['subscription'])")" "~/.codex-b second login paid?"
$H/bin/harness add-account codex work >/dev/null 2>&1; check "add-account with a word instead of a letter refused" "$?" "1"
$H/bin/harness add-account codex c --home ~/.codex-other >/dev/null 2>&1; check "non-standard home without --nonstandard refused" "$?" "1"
$H/bin/harness add-account codex c --home ~/.codex-other --nonstandard >/dev/null 2>&1; check "non-standard home accepted with --nonstandard" "$?" "0"
$H/bin/harness discover 2>/dev/null | grep -q "NON-STANDARD home for fk-b-c" && echo "ok   discover flags the non-standard home" || { echo "FAIL discover did not flag ~/.codex-other"; FAIL=$((FAIL+1)); }
$H/bin/harness set-home codex ~/.codex-other ~/.codex-c >/dev/null; check "set-home moves the roster entries" "$(python3 -c "import json,os;r=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'));print(r['models']['fk-b-c']['env']['CODEX_HOME'])")" "~/.codex-c"
$H/bin/harness add-account fakecli b >/dev/null 2>&1; check "add-account refused for a harness without account_env" "$?" "1"
echo "--- state helper + finish recovery"
$H/bin/state set inflight.T-9 '{"wt":"x","round":1}' >/dev/null; $H/bin/state push done '"T-8"' >/dev/null
check "state set/push" "$($H/bin/state get done)" '[
  "T-8"
]'
cd "$SCR/repo3"; git worktree add -q -b maxxfactory/T-2 "$SCR/repo3-wt/T-2" HEAD; echo more >> tracked.txt; git -c user.email=t@t -c user.name=t commit -qam "main moved"
cd "$SCR/repo3-wt/T-2"; echo feat > feat.txt; git add feat.txt; git -c user.email=t@t -c user.name=t commit -qm "ticket commit"; echo fix > fix.txt
$H/bin/rebase-wt "$PWD"; check "rebase-wt committed+uncommitted" "$?" "0"; git log --oneline | head -3; git status --short
RBB=$(cd "$SCR/repo3" && WT="$SCR/repo3-wt/T-2" $H/bin/mkbrief review T-2 1 .maxxfactory/tickets/T-1.md); BASE=$(grep -o 'git diff [0-9a-f]\{7,40\}' "$RBB" | head -1)
check "review base is the merge-base when the ticket is committed" "$([ -n "$BASE" ] && echo sha || echo HEAD)" "sha"
cd "$SCR/repo3"; OUT=$($H/bin/finish T-2 "feat: two" "body" 2>&1); echo "    finish: $OUT"; check "finish integrates the committed range + uncommitted fix" "$?" "0"
check "both files on the project branch" "$(ls feat.txt fix.txt 2>/dev/null | wc -l | tr -d ' ')" "2"
check "the ticket commit and the fix squashed into one commit" "$(git log --oneline | grep -c 'T-2\|ticket commit') $(git show --stat --format= HEAD | grep -c 'feat.txt\|fix.txt')" "1 2"
echo "--- token consumption report"
TOK=$SCR/tok; mkdir -p $TOK/claude/projects/p1 $TOK/codex/sessions/2026/10/01 $TOK/grok/sessions/x/s1; NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cat > $TOK/claude/projects/p1/a.jsonl <<EOF2
{"type":"assistant","timestamp":"$NOW","requestId":"r1","message":{"id":"m1","model":"claude-x","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":5}}}
{"type":"assistant","timestamp":"$NOW","requestId":"r1","message":{"id":"m1","model":"claude-x","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":7}}}
{"type":"assistant","timestamp":"$NOW","requestId":"r2","message":{"id":"m2","model":"claude-x","usage":{"input_tokens":100,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":1}}}
{"type":"user","timestamp":"$NOW","message":{"role":"user","content":"hi"}}
EOF2
cat > $TOK/codex/sessions/2026/10/01/rollout-a.jsonl <<EOF2
{"timestamp":"$NOW","type":"session_meta","payload":{"id":"s1"}}
{"timestamp":"$NOW","type":"turn_context","payload":{"model":"gpt-x"}}
{"timestamp":"$NOW","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"output_tokens":50,"total_tokens":1050},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"output_tokens":50}},"rate_limits":{}}}
{"timestamp":"$NOW","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1500,"cached_input_tokens":1200,"output_tokens":80,"total_tokens":1580},"last_token_usage":{"input_tokens":500,"cached_input_tokens":400,"output_tokens":30}},"rate_limits":{}}}
EOF2
cat > $TOK/grok/sessions/x/s1/usage.json <<EOF2
{"sessionId":"s1","updatedAt":"$NOW","session":{"primaryModelId":"grok-x"},"turns":[{"turnNumber":1,"endedAt":"$NOW","inputTokens":200,"outputTokens":20,"cachedReadTokens":50,"modelCalls":3,"primaryModelId":"grok-x","modelUsage":{"grok-x":{"inputTokens":200,"outputTokens":20,"cachedReadTokens":50,"modelCalls":3}}}]}
EOF2
$H/bin/harness new fk-claude --binary fakecli --argv '["{prompt}"]' --tokens-kind claude_projects --tokens-path "$TOK/claude/projects" >/dev/null
$H/bin/harness new fk-codex --binary fakecli --argv '["{prompt}"]' --tokens-kind codex_sessions --tokens-path "$TOK/codex/sessions" >/dev/null
$H/bin/harness new fk-grok --binary fakecli --argv '["{prompt}"]' --tokens-kind grok_sessions --tokens-path "$TOK/grok/sessions" >/dev/null
$H/bin/harness new fk-bad --binary fakecli --argv '["{prompt}"]' --tokens-kind nope --tokens-path /x >/dev/null 2>&1; check "harness new refuses an unknown tokens kind" "$?" "1"
TJ() { $H/bin/tokens --cli fk-claude,fk-codex,fk-grok --json "$@" | python3 -c "
import json,sys; d=json.load(sys.stdin); r=d['reports'][0]; t=r['totals']
print(' '.join('%s=%d/%d/%d/%d/%d' % (k, v['input'], v['cached'], v['output'], v['total'], v['calls']) for k, v in sorted(t.items())), 'grand=%d' % r['grand']['total'])"; }
check "tokens: claude dedupes the streamed record, codex uses cumulative deltas, grok reads turns" "$(TJ --period 7d --no-cache)" "fk-claude=160/30/8/168/2 fk-codex=1500/1200/80/1580/2 fk-grok=200/50/20/220/3 grand=1968"
check "tokens: same numbers over 5 years (yearly buckets)" "$(TJ --period 5y | sed 's/.*grand=//')" "1968"
check "tokens: cached second run agrees" "$(TJ --period 7d | sed 's/.*grand=//')" "1968"
echo "{\"type\":\"assistant\",\"timestamp\":\"$NOW\",\"requestId\":\"r3\",\"message\":{\"id\":\"m3\",\"model\":\"claude-x\",\"usage\":{\"input_tokens\":1000,\"output_tokens\":0}}}" >> $TOK/claude/projects/p1/a.jsonl
check "tokens: a grown log file is re-indexed" "$(TJ --period 7d | sed 's/.*grand=//')" "2968"
$H/bin/tokens --cli fk-claude,fk-codex,fk-grok --html $SCR/tokens.html >/dev/null; check "tokens --html writes the page" "$(grep -c 'fk-codex' $SCR/tokens.html | awk '{print ($1>0)}')" "1"
check "tokens --summary: today / 7 days / 30 days total" "$($H/bin/tokens --cli fk-claude,fk-codex,fk-grok --summary --json | python3 -c 'import json,sys; t=json.load(sys.stdin)["total"]; print(t["today"], t["7 days"], t["30 days"])')" "2968 2968 2968"
$H/bin/tokens --cli nope >/dev/null 2>&1; check "tokens refuses an unknown --cli" "$?" "1"
$H/bin/tokens --cli fk-claude --no-color --period 7d | grep -q 'total on the period: 1.17k tokens' && echo "ok   tokens terminal report" || { echo "FAIL tokens terminal report"; FAIL=$((FAIL+1)); }
# docker-up with fake docker/orb binaries: a flag file stands for a daemon that answers.
DK=$SCR/dk; mkdir -p $DK/bin
cat > $DK/bin/docker <<EOF
#!/bin/bash
[ -f $DK/up ] && { echo 27.0; exit 0; }; exit 1
EOF
cat > $DK/bin/orb <<EOF
#!/bin/bash
echo "\$*" >> $DK/calls
case "\$1" in status) [ -f $DK/vm ] && echo Running || echo Stopped;; start) touch $DK/vm $DK/up;; stop) rm -f $DK/vm $DK/up;; esac
EOF
chmod +x $DK/bin/*
DU() { PATH="$DK/bin:$PATH" MAXXFACTORY_DOCKER_RUNTIME=orbstack DOCKER_UP_TIMEOUT=10 $H/bin/docker-up "$@"; }
touch $DK/up; check "docker-up: daemon up, nothing started" "$(DU; echo rc=$?; [ -f $DK/calls ] && echo called)" "docker-up: up
rc=0"
rm -f $DK/up; check "docker-up --check: down, nothing started" "$(DU --check; echo rc=$?; [ -f $DK/calls ] && echo called)" "docker-up: down
rc=1"
check "docker-up: stopped runtime is started" "$(DU; echo rc=$?; grep -c start $DK/calls)" "docker-up: started orbstack, up
rc=0
1"
rm -f $DK/up $DK/calls; touch $DK/vm; check "docker-up: hung daemon is not restarted without --restart" "$(DU; echo rc=$?; grep -c -E 'start|stop' $DK/calls)" "docker-up: orbstack runs but the daemon does not answer (hung); rerun with --restart
rc=3
0"
check "docker-up --restart: hung daemon is stopped then started" "$(DU --restart; echo rc=$?; grep -E 'start|stop' $DK/calls | tr '\n' ' ')" "docker-up: restarted orbstack, up
rc=0
stop start "
# eta: REPLAN signals (serial tail, idle lanes, slip against a reading 1-3 h ago) and the timezone on the ETA line.
ER=$SCR/eta-repo; mkdir -p $ER/.maxxfactory && (cd $ER && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init)
EB=$(git -C $ER branch --show-current)
cat > $ER/.maxxfactory/state.json <<EOF
{"branch": "$EB", "queue": ["A", "B", "C"], "inflight": {}, "done": [], "per_unit_min": 60,
 "stages": [["A"], ["B"], ["C"]], "parallel_target": 3}
EOF
EO=$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta)
check "eta: timezone on the ETA line" "$(echo "$EO" | grep -v '^RUN: ' | head -1 | grep -cE 'ETA [A-Z][a-z]{2} [0-9]{2}:[0-9]{2} [A-Z+0-9-]+ ')" "1"
check "eta: the RUN verdict is the first line; a planned run with no clock is STOPPED and keeps its ETA" "$(echo "$EO" | head -1 | cut -d'|' -f1)" "RUN: STOPPED "
check "eta: serial tail flagged" "$(echo "$EO" | grep -c 'REPLAN: 3 single-item stages in a row (A -> B -> C)')" "1"
check "eta: idle lanes flagged" "$(echo "$EO" | grep -c 'REPLAN: 0 in flight, target 3, 3 queued')" "1"
check "eta: overload suppresses idle lanes" "$(ETA_LOAD=999 MAXXFACTORY_REPO=$ER $H/bin/eta | grep -cE 'REPLAN: (machine load 999|0 in flight)' ; ETA_LOAD=999 MAXXFACTORY_REPO=$ER $H/bin/eta | grep -c 'REPLAN: machine load')" "1
1"
python3 -c "
import datetime as d,json
n=d.datetime.now(d.timezone.utc)
open('$ER/.maxxfactory/eta-history.jsonl','w').write(json.dumps({'at':(n-d.timedelta(minutes=90)).isoformat(),'end':(n-d.timedelta(minutes=30)).isoformat(),'total':60,'model':2})+'\n')"
check "eta: slip against a reading 90 min ago flagged" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta | grep -c 'REPLAN: ETA slipped')" "1"
cat > $ER/.maxxfactory/state.json <<EOF
{"branch": "$EB", "queue": ["A", "B", "C"], "inflight": {}, "done": [], "per_unit_min": 60,
 "stages": [["A", "B", "C"]], "parallel_target": 0}
EOF
rm -f $ER/.maxxfactory/eta-history.jsonl
check "eta: parallel plan, no REPLAN" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta | grep -c REPLAN)" "0"
# Needless blocker: B waits on A but changes none of A's files (C shares x.py with A, so its blocker is real).
mkdir -p $ER/.maxxfactory/tickets
printf '# A\nTouches (only these files, plus new tests): src/x.py, tests/test_x.py\n' > $ER/.maxxfactory/tickets/A.md
printf '# B\nTouches: `src/y.py`, `tests/test_x.py`\n' > $ER/.maxxfactory/tickets/B.md
printf '# C\nTouches: src/x.py\n' > $ER/.maxxfactory/tickets/C.md
cat > $ER/.maxxfactory/state.json <<EOF
{"branch": "$EB", "queue": ["A", "B", "C"], "inflight": {}, "done": [], "per_unit_min": 60,
 "stages": [["A"], ["B", "C"]], "blockers": {"B": ["A"], "C": ["A"]}, "parallel_target": 0}
EOF
check "eta: blocker sharing no file flagged, shared test path ignored" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta | grep -o 'REPLAN: 1 blockers share no file with the ticket they block (B waits on A)')" "REPLAN: 1 blockers share no file with the ticket they block (B waits on A)"
check "pipeline status: prints the REPLAN lines" "$(MAXXFACTORY_REPO=$ER ETA_LOAD=0 $H/bin/pipeline status | grep -c '^REPLAN: 1 blockers share no file')" "1"
python3 -c "
import json; p='$ER/.maxxfactory/state.json'; s=json.load(open(p)); s['needs_output']={'B': ['A']}; json.dump(s, open(p,'w'))"
check "eta: needs_output silences a kept blocker" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta | grep -c 'share no file')" "0"
rm -rf $ER/.maxxfactory/tickets
# Linear MCP snapshot: same fields list_issues returns, plus blockedBy / inverseRelations. No API key.
cat > $ER/.maxxfactory/mcp.json <<'EOF'
{"hasNextPage": false, "milestones": [
  {"id": "lm2", "name": "Core", "sortOrder": 1},
  {"id": "lm1", "name": "Foundation", "sortOrder": 2}
 ], "issues": [
  {"id": "ENG-1", "status": "Done", "statusType": "completed", "projectMilestone": {"id": "lm1", "name": "Foundation"}, "estimate": {"value": 1, "name": "1"}, "blockedBy": []},
  {"id": "ENG-2", "status": "In Progress", "statusType": "started", "projectMilestone": {"id": "lm1", "name": "Foundation"}, "estimate": 2, "blockedBy": ["ENG-1"]},
  {"id": "ENG-3", "status": "Backlog", "statusType": "backlog", "projectMilestone": {"id": "lm2", "name": "Core"}, "estimate": {"value": 1}, "blockedBy": ["ENG-2"]},
  {"id": "ENG-9", "status": "Canceled", "statusType": "canceled", "projectMilestone": {"id": "lm2", "name": "Core"}, "blockedBy": []},
  {"identifier": "ENG-4", "state": {"name": "Todo", "type": "unstarted"}, "projectMilestone": {"id": "lm2", "name": "Core"}, "estimate": 1,
   "inverseRelations": {"nodes": [{"type": "blocks", "issue": {"identifier": "ENG-3"}}]}}
 ]}
EOF
echo '{"hasNextPage": true, "issues": []}' > $ER/.maxxfactory/mcp-partial.json
# The RUN verdict (lib.run_state): done, stuck and waiting-on-owner are said in words, and only a run that moves has an ETA.
RS=$SCR/run-state; mkdir -p $RS/.maxxfactory/jobs $RS/.maxxfactory/pipeline && (cd $RS && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init)
RB=$(git -C $RS branch --show-current)
RST() { printf '{"branch": "%s", "per_unit_min": 60, %s}\n' "$RB" "$1" > $RS/.maxxfactory/state.json; }
RE() { ETA_LOAD=0 MAXXFACTORY_REPO=$RS $H/bin/eta "$@"; }
RST '"queue": [], "inflight": {}, "done": ["A", "B"]'
check "run state: everything done -> RUN: DONE, no ETA anywhere" "$(RE | head -1) $(RE | grep -c 'ETA ') $(RE | grep -c '2 done, 0 in flight, 0 to do  |  done')" "RUN: DONE | 2/2 tickets done, nothing left to run 0 1"
RST '"queue": ["C", "D"], "inflight": {}, "done": ["A"], "owner_wait": {"C": "DNS switch"}, "blockers": {"D": ["C"]}'
check "run state: only owner work left (and what is queued behind it) -> WAITING ON OWNER, no ETA" "$(RE | head -1) $(RE | grep -c 'ETA [A-Z]') $(RE | grep -c 'no ETA: waiting on owner  (+2 waiting on owner)')" "RUN: WAITING ON OWNER | DNS switch (C, D). Nothing else can run 0 1"
check "run state: a ticket waiting on the owner is no idle lane" "$(RE | grep -c 'REPLAN: 0 in flight')" "0"
owner_decision() { MAXXFACTORY_REPO="$RS" "$H/bin/decision" "$@"; }
check "owner actions group direct waits, never count a downstream ticket again" "$(owner_decision actions | tr '\n' '|')" "Work in progress. 1 blocker waiting for you.|Blocker 1: DNS switch (C)|"
owner_decision request theme --kind optional --action 'Choose the accent' --default 'keep blue' --checked 'design notes' --why 'optional preference' >/dev/null
owner_decision request access --kind access --action 'Reconnect the account' --checked 'login expired' --why 'interactive authentication' >/dev/null
owner_decision request permit --kind approval --action 'Approve publication' --checked 'no matching grant' --why 'new external action' >/dev/null
check "one optional decision and three numbered blockers are visible even before a plan exists" "$(owner_decision actions | tr '\n' '|')" "Work in progress. 1 optional decision and 3 blockers waiting for you.|Optional decision 1: Choose the accent (default: keep blue)|Blocker 1: Reconnect the account|Blocker 2: Approve publication|Blocker 3: DNS switch (C)|"
check "owner status and ETA use the same untruncated list" "$(MAXXFACTORY_REPO="$RS" "$H/bin/pipeline" status | sed -n '2,6p')" "$(owner_decision actions)"
check "owner intake refuses missing evidence, safe defaults on blockers, optional holds and technical decisions" "$(owner_decision request a --kind approval --action test --why x >/dev/null 2>&1; echo $?; for k in approval optional technical; do owner_decision request b --kind "$k" --action test --checked evidence --why test --default safe --ticket C >/dev/null 2>&1; echo $?; done | tr '\n' ' ')" $'2\n1 1 2 '
owner_decision resolve access >/dev/null; owner_decision resolve permit >/dev/null
check "resolved requests disappear and a still-open optional choice never holds the ticket clock" "$(RE --json | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['owner_actions']['blockers'],len(d['owner_actions']['optional_decisions']),d['owner_wait'])")" "['DNS switch (C)'] 1 {'C': 'DNS switch', 'D': 'DNS switch'}"
RST '"queue": ["C","D","E","F"], "owner_wait": {"C":"Confirm date","D":"Confirm date","E":"no owner action: upstream build"}, "blockers":{"F":["D"]}'
echo '- 2026-01-01 | OPEN | Confirm date' > "$RS/.maxxfactory/owner-decisions.md"
echo '- 2026-01-02 | RESOLVED (D-1) | previous' >> "$RS/.maxxfactory/owner-decisions.md"
echo 'Fix failing baseline checks' >> "$RS/.maxxfactory/owner-decisions.md"
check "a shared ask appears once, legacy notes require reconciliation, external waits stay off the owner list" "$(owner_decision actions --json | python3 -c "import sys,json;d=json.load(sys.stdin);print(d['blockers'],d['review_count'])")" "['Confirm date (C, D)'] 1"
rm "$RS/.maxxfactory/owner-decisions.md"
RST '"queue":["C","D"],"blockers":{"D":["C"]}'
owner_decision request signoff --kind judgment --action 'Sign off design' --checked 'artifact changed' --why 'visual acceptance' --ticket C >/dev/null
check "active clocks see a new request without a restart" "$(MAXXFACTORY_REPO="$RS" "$H/bin/state" get owner_wait.C)" '"Sign off design"'
check "a structured blocker holds its ticket and dependents until resolved" "$(RE --json | python3 -c "import sys,json;print(json.load(sys.stdin)['run']['state'])") $(owner_decision resolve signoff)" "WAITING ON OWNER Nothing waiting for you."
check "no new generic hold replaces an independent ticket requirement" "$(RST '"queue":["C"], "owner_wait":{"C":"Original hold"}'; owner_decision request grant --kind approval --action Approve --checked plan --why consent --ticket C >/dev/null; owner_decision resolve grant | tail -1)" "Blocker 1: Original hold (C)"
RST '"queue": [], "done":["C"], "proposed_milestones":{"x":{"name":"Next phase"}}'
check "proposed work is optional and appears after the last ticket" "$(owner_decision actions | tail -1)" "Optional decision 1: Approve or decline Next phase (default: keep current scope)"
RST '"queue": [], "done":["C"]'
printf '%s\n' '{"kind":"login","message":"Sign in again","acked_at":"earlier"}' '{"kind":"login","message":"expired","resolved_at":"today"}' '{"kind":"pipeline_stuck","message":"retry"}' > "$RS/.maxxfactory/alerts.jsonl"
check "only unresolved login alerts require the owner even after notification" "$(owner_decision actions | tail -1)" "Blocker 1: Sign in again"
rm "$RS/.maxxfactory/alerts.jsonl"
RST '"queue": ["D"], "inflight": {"HX-1": {"stage": "hold"}}, "done": ["A"], "blockers": {"D": ["HX-1"]}'
check "run state: a hand-driven ticket with no job and no model run -> STUCK, no ETA" "$(RE | head -1 | cut -c1-70) $(RE | grep -c 'ETA [A-Z~]') $(RE | grep -c 'no ETA: stuck')" "RUN: STUCK | HX-1 hold: driven by hand, and no job or model run exists 0 1"
sleep 300 & SLP=$!
printf '{"name": "qa", "pid": %s, "status": "running", "log": "/dev/null", "idle": 900}' $SLP > $RS/.maxxfactory/jobs/qa.json
check "run state: the same ticket with a live bgrun job -> RUNNING; without est the ETA is marked a guess and a REPLAN line asks for one" "$(RE | head -1) $(RE | grep -c 'ETA ~.*, guess)') $(RE | grep -c 'REPLAN: HX-1 (hold) is driven by hand and has no estimate')" "RUN: RUNNING | HX-1 hold (jobs: qa) 1 1"
RST '"queue": ["D", "O"], "inflight": {"HX-1": {"stage": "hold"}}, "done": ["A"], "blockers": {"D": ["HX-1"]}, "owner_wait": {"O": "sign-off"}, "est": {"HX-1": {"min": 30, "at": "'$(python3 -c "import datetime as d;print(d.datetime.now(d.timezone.utc).isoformat())")'"}}'
check "run state: owner work is left out of the ETA and counted next to it" "$(RE | head -1) $(RE --json | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['minutes'], d['run']['state'], d['owner_wait'])") $(RE | grep -c 'ETA [A-Z].*(+1 waiting on owner)')" "RUN: RUNNING | HX-1 hold (jobs: qa) | waiting on owner: sign-off (O) 90 RUNNING {'O': 'sign-off'} 1"
check "wait-approval: a tick ends the wait with TICK and the verdict" "$(cd $RS && $H/bin/pipeline wait-approval --interval 0.1 --tick 0.2 | tr '\n' ' ' | cut -c1-30)" "TICK RUN: RUNNING | HX-1 hold "
kill $SLP 2>/dev/null; wait $SLP 2>/dev/null
check "run state: the job died -> STUCK again (a job file that says running proves nothing)" "$(RE | head -1 | cut -c1-12)" "RUN: STUCK |"
check "wait-approval: ends on STUCK instead of waiting for nothing" "$(cd $RS && $H/bin/pipeline wait-approval --interval 0.1 --stuck-after 0.2 --tick 0 | cut -c1-12)" "RUN: STUCK |"
RST '"queue": [], "inflight": {"Y": {"stage": "review", "round": 2}}, "done": ["A"]'
check "run state: a ticket in the pipeline while no clock runs -> STUCK" "$(RE | head -1)" "RUN: STUCK | Y review: the pipeline clock is not running"
RST '"queue": [], "inflight": {}, "done": ["A", "B"]'
check "wait-approval: ends on DONE" "$(cd $RS && $H/bin/pipeline wait-approval --interval 0.1 --tick 0 2>"$SCR/next-step")" "RUN: DONE | 2/2 tickets done, nothing left to run"
check "wait-approval: DONE hands off to session verification" "$(grep -c 'bin/gate session --confirmed' "$SCR/next-step")" "1"
check "pipeline status: the verdict is the first line" "$(cd $RS && $H/bin/pipeline status | head -1)" "RUN: DONE | 2/2 tickets done, nothing left to run"
check "delivery: a finished queue still needs verification" "$(cd "$RS" && "$H/bin/pipeline" status | grep -c '^DELIVERY: verify')" "1"
check "session: offline status prompts a separate session check" "$(cd "$RS" && "$H/bin/pipeline" status | grep -c '^SESSION: tickets finished.*bin/gate session')" "1"
DR=$SCR/delivery
git init -q -b trunk "$DR"
git init -q --bare -b trunk "$DR.git"
mkdir "$DR/.maxxfactory"
git -C "$DR" remote add origin "$DR.git"
DC() { git -C "$DR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "$1"; }
DG() { MAXXFACTORY_REPO="$DR" "$H/bin/gate" delivery; }
DS() { printf '{"branch":"work","done":["A"],"delivery":{%s}}\n' "$1" > "$DR/.maxxfactory/state.json"; }
DC base; git -C "$DR" push -q origin trunk
git -C "$DR" switch -q -c work
DC implementation; D1=$(git -C "$DR" rev-parse HEAD)
DS ''
OUT=$(DG); check "delivery: unfinished before publication" "$? $(echo "$OUT" | grep -c "^PENDING $D1 ")" "1 1"
session_gate() { MAXXFACTORY_REPO="$DR" "$H/bin/gate" session "$@"; }
OUT=$(session_gate --confirmed)
check "session: a finished queue with undelivered commits cannot close" "$? $(echo "$OUT" | tail -1)" "1 Work in progress. Delivery is pending. Complete authorized delivery and recheck."
git -C "$DR" push -q origin work:review
DS '"target":"review"'
OUT=$(DG); check "delivery: configured destination" "$? $(echo "$OUT" | grep -c 'DELIVERY: PASS')" "0 1"
OUT=$(session_gate)
check "session: external work needs explicit coordinator confirmation" "$? $(echo "$OUT" | grep -c '^Work in progress.*confirmed')" "2 1"
OUT=$(session_gate --confirmed)
check "session: completed verified run says explicitly that the session can close" "$? $(echo "$OUT" | tail -1)" "0 Work complete. You can safely close this session."
MAXXFACTORY_REPO="$DR" "$H/bin/decision" request choice --kind optional --action 'Pick a format' --default 'keep original' --checked 'plan' --why 'optional' >/dev/null
OUT=$(session_gate --confirmed)
check "an optional choice can remain visible at successful closure" "$? $(echo "$OUT" | grep -c '^Optional decision 1:') $(echo "$OUT" | tail -1)" "0 1 Work complete. You can safely close this session."
MAXXFACTORY_REPO="$DR" "$H/bin/decision" request access --kind access --action 'Reconnect account' --checked 'access scan' --why 'interactive login' >/dev/null
OUT=$(session_gate --confirmed)
check "a critical project request blocks closure with its action after DONE" "$? $(echo "$OUT" | grep -c '^Blocker 1: Reconnect account')" "1 1"
DS '"target":"review"'
touch "$DR/unsaved"
OUT=$(session_gate --confirmed)
check "session: handoff gaps prevent a safe verdict" "$? $(echo "$OUT" | grep -c '^BLOCK repo')" "1 1"
rm "$DR/unsaved"
echo pending > "$DR/.maxxfactory/owner-decisions.md"
OUT=$(session_gate --confirmed)
check "session: an open owner decision prevents closure" "$? $(echo "$OUT" | grep -c '^Work in progress.*Owner decisions')" "1 1"
printf '%s\n' '- 2026-01-01 | RESOLVED (D-1) | earlier request' '- 2026-01-02 | DONE (D-2) | another' > "$DR/.maxxfactory/owner-decisions.md"
OUT=$(session_gate --confirmed)
check "session: closed legacy decision rows leave no open request" "$? $(echo "$OUT" | tail -1)" "0 Work complete. You can safely close this session."
echo '- 2026-01-03 | OPEN | sign off when DONE' >> "$DR/.maxxfactory/owner-decisions.md"
OUT=$(session_gate --confirmed)
check "session: mixed decision history still blocks on open items" "$? $(echo "$OUT" | grep -c 'Owner decisions remain open')" "1 1"
rm "$DR/.maxxfactory/owner-decisions.md"
mkdir -p "$DR/.maxxfactory/jobs" "$DR/.maxxfactory/pipeline"
for job in pipeline checks; do
    printf '{"name":"%s","status":"running","pid":%s}\n' "$job" "$$" > "$DR/.maxxfactory/jobs/job.json"
    OUT=$(session_gate --confirmed)
    check "session: a live $job job blocks closure" "$? $(echo "$OUT" | grep -c "^Work in progress.*running: $job")" "1 1"
done
echo '{' > "$DR/.maxxfactory/jobs/job.json"
OUT=$(session_gate --confirmed)
check "session: a corrupt job record fails closed" "$? $(echo "$OUT" | grep -c '^Work in progress')" "2 1"
rm "$DR/.maxxfactory/jobs/job.json"
OUT=$(MAXXFACTORY_REPO="$DR" python3 - "$DR" "$H/bin/gate" <<'PYSESSION'
import fcntl, subprocess, sys
with open(sys.argv[1] + '/.maxxfactory/pipeline/run.lock', 'w') as f:
    fcntl.flock(f, fcntl.LOCK_EX)
    result = subprocess.run([sys.argv[2], 'session', '--confirmed'], capture_output=True, text=True)
    print(result.returncode, result.stdout.splitlines()[-1])
PYSESSION
)
check "session: a live clock without a job record blocks closure" "$OUT" "1 Work in progress. The pipeline clock is still running. Stop the finished clock and recheck."
printf '{"branch":"work","done":["A"],"run_host":"other-machine"}\n' > "$DR/.maxxfactory/state.json"
OUT=$(MAXXFACTORY_HOST=here session_gate --confirmed)
check "session: verify on the execution host" "$? $(echo "$OUT" | grep -c '^Work in progress.*machine')" "2 1"
DC followup; D2=$(git -C "$DR" rev-parse HEAD)
DS "\"target\":\"review\",\"deferred\":{\"$D2\":\"D-1\"}"
printf '# Plan\n' > "$DR/PLAN.md"
OUT=$(DG); check "delivery: no invented deferral" "$?" "1"
MAXXFACTORY_REPO="$DR" "$H/bin/decision" add --source check:review --change "Defer $D2 until the next window" --by coordinator --linear pending >/dev/null
OUT=$(DG); check "delivery: an unsynced decision is pending" "$?" "1"
MAXXFACTORY_REPO="$DR" "$H/bin/decision" synced D-1 https://example.invalid/review >/dev/null
OUT=$(DG); check "delivery: only an exact logged deferral counts" "$? $(echo "$OUT" | grep -c "^DEFERRED $D2 D-1")" "0 1"
DS "\"deferred\":{\"$D1\":\"D-1\"}"
OUT=$(DG); check "delivery: decision does not cover a different commit" "$? $(echo "$OUT" | grep -c '^PENDING ')" "1 2"
git -C "$DR" push -q origin work:trunk
DS ''
OUT=$(DG); check "delivery: earlier PR already merged through another branch" "$?" "0"
git -C "$DR.git" update-ref refs/heads/trunk "$D1"
OUT=$(DG); check "delivery: stale tracking ref cannot prove publication" "$? $(echo "$OUT" | grep -c "^PENDING $D2 ")" "1 1"
git -C "$DR" push -q origin work
git -C "$DR" switch -q trunk; git -C "$DR" branch -f work "$D1"
OUT=$(DG); check "delivery: a remote follow-up survives a local rewind" "$? $(echo "$OUT" | grep -c "^PENDING $D2 ")" "1 1"
DS '"target":"unavailable"'
OUT=$(DG); check "delivery: missing target fails closed" "$?" "2"
OUT=$(session_gate --confirmed)
check "session: missing proof cannot give a safe verdict" "$? $(echo "$OUT" | tail -1)" "2 Work in progress. Delivery is unverified. Check the destination, history and access, then retry."
printf '{"branch":"work","queue":["A"]}\n' > "$DR/.maxxfactory/state.json"
OUT=$(DG); check "delivery: open ticket blocks closure" "$? $OUT" "1 DELIVERY: open tickets remain"
OUT=$(session_gate --confirmed)
check "session: an open ticket blocks closure" "$? $(echo "$OUT" | grep -c '^Work in progress.*Tickets remain')" "1 1"

check "eta --from-mcp: refuses a partial page" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta --from-mcp $ER/.maxxfactory/mcp-partial.json >/dev/null 2>&1; echo $?)" "1"
rm -f $ER/.maxxfactory/eta-history.jsonl
check "eta --from-mcp: milestone order, done/inflight, canceled dropped, blocker depth" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta --from-mcp $ER/.maxxfactory/mcp.json --json | python3 -c "
import json,sys
d=json.load(sys.stdin)
print([(m['name'], m['done'], m['total'], m['inflight'], m['minutes']) for m in d['milestones']], d['done'], d['inflight'], d['todo'], d['mcp'])
")" "[('Core', 0, 2, 0, 180), ('Foundation', 1, 2, 1, 60)] 1 1 2 None"
check "eta --from-mcp: no history write" "$([ -f $ER/.maxxfactory/eta-history.jsonl ] && echo yes || echo no)" "no"
echo '{"issues": [{"id": "ENG-1", "statusType": "backlog", "projectMilestone": {"id": "lm1", "name": "Foundation"}}]}' > $ER/.maxxfactory/mcp-noblock.json
check "eta --from-mcp: missing blockedBy is one shared stage" "$(ETA_LOAD=0 MAXXFACTORY_REPO=$ER $H/bin/eta --from-mcp $ER/.maxxfactory/mcp-noblock.json --json | python3 -c "import json,sys; print(json.load(sys.stdin)['mcp'])")" "mcp snapshot has no blockedBy; open Linear tickets share one stage"
# bgrun: a silent command is killed with its detached descendants; a busy one hits --timeout; a normal one passes through.
BG=$SCR/bg; mkdir -p $BG
check "bgrun: ok passes the exit code through" "$($H/bin/bgrun --name ok --log $BG/ok.log -- 'echo hi; exit 0' | tail -1 | sed 's/ in .*//')" "bgrun ok: ok rc=0"
check "bgrun: failure keeps its exit code" "$($H/bin/bgrun --name f --log $BG/f.log -- 'exit 3' >/dev/null; echo $?)" "3"
# The detached sleeper carries this run's own path as its argument: pgrep matches it only, never the sleeper of another
# selftest running on the machine at the same time (a machine-wide pattern made this check flaky under parallel runs).
$H/bin/bgrun --idle 6 --name stall --log $BG/st.log -- 'echo started; python3 -c "import os,time; os.setsid(); time.sleep(300)" '"$BG"'/sleeper & sleep 300' >$BG/st.out; BGRC=$?
check "bgrun: silent run stalls with exit 124" "$BGRC $(tail -1 $BG/st.out | grep -c '^bgrun stall: STALL no output')" "124 1"
check "bgrun: stall report has the process tree" "$(grep -c 'Process tree' $BG/st.log)" "1"
check "bgrun: detached descendants are killed" "$(for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "$BG/sleeper" >/dev/null || break; sleep 0.5; done; pgrep -f "$BG/sleeper" | wc -l | tr -d ' ')" "0"
check "bgrun: busy run hits --timeout" "$($H/bin/bgrun --timeout 6 --name to --log $BG/to.log -- 'while :; do echo tick; sleep 1; done' | tail -1 | grep -c '^bgrun to: TIMEOUT')" "1"
check "bgrun: a changing --watch path counts as progress" "$($H/bin/bgrun --idle 6 --watch $BG/w.txt --name w --log $BG/w.log -- 'for i in 1 2 3 4 5 6 7 8 9 10; do date >> '$BG'/w.txt; sleep 1; done' | tail -1 | sed 's/ in .*//')" "bgrun w: ok rc=0"
check "bgrun: a new working process counts as progress" "$($H/bin/bgrun --idle 6 --name sp --log $BG/sp.log -- 'for i in 1 2 3 4 5; do python3 -c "import time; time.sleep(3)"; done' | tail -1 | sed 's/ in .*//')" "bgrun sp: ok rc=0"
check "bgrun: a silent sleep loop still stalls" "$($H/bin/bgrun --idle 6 --name sl --log $BG/sl.log -- 'while :; do sleep 1; done' | tail -1 | grep -c '^bgrun sl: STALL')" "1"
# decision: every change of plan is sourced in PLAN.md, and tracked until mirrored in Linear.
DR=$SCR/dec; mkdir -p $DR/.maxxfactory && cp $H/templates/PLAN.md $DR/PLAN.md && echo '{"project_id": "<Linear project id>"}' > $DR/.maxxfactory/state.json
D() { MAXXFACTORY_REPO=$DR $H/bin/decision "$@"; }
check "decision: refuses an unsourced change" "$(D add --change "a -> b" --source "because" --by me >/dev/null 2>&1; echo $?)" "1"
check "decision: refuses an unknown source kind" "$(D add --change "a -> b" --source "vibes:x" --by me >/dev/null 2>&1; echo $?)" "1"
check "decision: a user source must quote the user" "$(D add --change "a -> b" --source "user:agreed" --by me >/dev/null 2>&1; echo $?)" "1"
check "decision: pre-linear before the project exists" "$(D add --change "K2 p95 200 ms -> 300 ms" --source 'user:"300 is fine for v1"' --by owner --why "a|b")" "D-1"
check "decision: pipe escaped, row has 8 cells" "$(grep -c '^| D-1 | .*a\\|b.* | pre-linear |$' $DR/PLAN.md)" "1"
echo '{"project_id": "p-123"}' > $DR/.maxxfactory/state.json
check "decision: pending once the project exists" "$(D add --change "split ENG-4 into ENG-4a/4b" --source "replan:REPLAN: 2 single-item stages" --by fk-a | cut -d' ' -f1)" "D-2"
check "decision: check fails while pending" "$(D check >/dev/null; echo $?)" "1"
D synced D-2 https://linear.app/x/issue/ENG-4#comment-1 >/dev/null
check "decision: check passes once synced" "$(D check >/dev/null; echo $?)" "0"
check "decision: log sits before Approval" "$(awk '/^## Decision log/{d=NR} /^## Approval/{a=NR} END{print (d && d<a)}' $DR/PLAN.md)" "1"
# milestones: per-milestone ETA bars, stages recomputed from blockers, a milestone added a posteriori with its
# pre-mortem, plan review, approval stop, decision, Linear creation (a local fake GraphQL server: no network) and sync.
MR=$SCR/ms-repo; mkdir -p $MR/.maxxfactory && (cd $MR && git init -q && cp $H/templates/PLAN.md PLAN.md && git add -A && git -c user.email=t@t -c user.name=t commit -qm init) && echo ".maxxfactory/" >> $MR/.git/info/exclude
APPROVE_PLAN_FALLBACK "$MR"
MB=$(git -C $MR branch --show-current)
MS() { MAXXFACTORY_REPO=$MR ETA_LOAD=0 $H/bin/milestone "$@"; }
ETA() { MAXXFACTORY_REPO=$MR ETA_LOAD=0 $H/bin/eta "$@"; }
J() { python3 -c "import json,sys; d=json.load(open('$1')); print($2)"; }
cat > $MR/.maxxfactory/state.json <<EOF
{"branch": "$MB", "project": "P", "project_id": "proj-1", "team": "ENG", "coordinator": "fk-a", "per_unit_min": 60,
 "parallel_target": 0, "queue": ["ENG-1", "ENG-2", "ENG-3", "ENG-4", "ENG-5"], "inflight": {}, "done": [],
 "sizes": {"ENG-1": "S", "ENG-2": "M", "ENG-3": "L", "ENG-4": 1, "ENG-5": 2},
 "stages": [["ENG-1", "ENG-2", "ENG-3", "ENG-4", "ENG-5"]]}
EOF
check "eta: S/M/L sizes, no milestones -> the single overall line" "$(ETA | grep -v '^REPLAN' | grep -cE '^\[[█░]{30}\] 0%  0 done, 0 in flight, 5 to do  \|  ETA ')" "1"
check "eta --json: L=3 units x 60 min" "$(ETA --json | python3 -c "import json,sys;print(json.load(sys.stdin)['minutes'])")" "180"
MS recompute >/dev/null 2>&1; check "recompute refused without blockers (would flatten stages)" "$?" "1"
python3 - <<EOF
import json; p='$MR/.maxxfactory/state.json'; s=json.load(open(p))
s['milestones'] = [{'id': 'm1', 'name': 'Foundation', 'issues': ['ENG-1', 'ENG-2']}, {'id': 'm2', 'name': 'Core', 'issues': ['ENG-3']},
                   {'id': 'm3', 'name': 'Polish', 'issues': ['ENG-4', 'ENG-5']}]
s['blockers'] = {'ENG-2': ['ENG-1'], 'ENG-3': ['ENG-2'], 'ENG-5': ['ENG-3']}
json.dump(s, open(p, 'w'))
EOF
check "eta: hand-edited stages that ignore a blocker are flagged" "$(ETA | grep -c 'REPLAN: stages out of step with blockers')" "1"
check "eta: a blocker outranks a stage that ignores it (ENG-2 after ENG-1, Polish after Core)" "$(ETA --json | python3 -c "import json,sys;print(*[m['minutes'] for m in json.load(sys.stdin)['milestones']])")" "300 480 600"
MS recompute >/dev/null
check "recompute: stages match the hand-computed fixture" "$(J $MR/.maxxfactory/state.json "json.dumps(d['stages'])")" '[["ENG-1", "ENG-4"], ["ENG-2"], ["ENG-3"], ["ENG-5"]]'
check "recompute: size-weighted critical path" "$(J $MR/.maxxfactory/state.json "' '.join(d['critical_path'])")" "ENG-1 ENG-2 ENG-3 ENG-5"
check "recompute: queue in stage order" "$(J $MR/.maxxfactory/state.json "' '.join(d['queue'])")" "ENG-1 ENG-4 ENG-2 ENG-3 ENG-5"
EO=$(ETA)
check "eta: 3 milestones -> 3 bars then the overall line" "$(echo "$EO" | grep -vE '^(REPLAN|ACCELERATE|ASK OWNER|RUN: )' | python3 -c 'import sys; [print(line.rstrip("\n")[:10]) for line in sys.stdin]' | tr '\n' '|')" "Foundation|Core      |Polish    |[░░░░░░░░░|"
check "eta: no out-of-step signal once recomputed" "$(echo "$EO" | grep -c 'out of step')" "0"
check "eta --json: per-milestone ETAs, cross-milestone dependency" "$(ETA --json | python3 -c "import json,sys;print(*[(m['id'], m['minutes'], m['total']) for m in json.load(sys.stdin)['milestones']])")" "('m1', 180, 2) ('m2', 360, 1) ('m3', 480, 2)"
# Fake Linear: ENG-1..5 exist, with the same blocks relations as the state.
python3 - <<EOF
import json
iss = [{'id': 'i%d' % n, 'identifier': 'ENG-%d' % n, 'title': 't%d' % n, 'projectId': 'proj-1', 'estimate': 1} for n in range(1, 6)]
rel = [{'issueId': 'i%d' % a, 'relatedIssueId': 'i%d' % b, 'type': 'blocks'} for a, b in ((1, 2), (2, 3), (3, 5))]
json.dump({'team': 'ENG', 'project_id': 'proj-1', 'milestones': [{'id': 'lm1', 'name': 'Foundation', 'projectId': 'proj-1', 'targetDate': None}],
           'issues': iss, 'relations': rel, 'updates': []}, open('$SCR/linear.json', 'w'))
EOF
python3 $H/tests/fake_linear.py $SCR/linear.json $SCR/linear.port & LPID=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -s $SCR/linear.port ] && break; sleep 0.3; done
export LINEAR_API_URL=http://127.0.0.1:$(cat $SCR/linear.port)/graphql LINEAR_API_KEY=fake-key
NCALLS() { [ -f $SCR/linear.json.log ] && grep -c "${1:-.}" $SCR/linear.json.log || echo 0; }
python3 -c "import json;p='$MR/.maxxfactory/state.json';s=json.load(open(p));s.pop('blockers');s['stages']=[];s['milestones'][0]['linear_id']='lm1';json.dump(s,open(p,'w'))"
MS recompute --from-linear >/dev/null
check "recompute --from-linear: blockers reloaded, same stages" "$(J $MR/.maxxfactory/state.json "json.dumps(d['stages'])")" '[["ENG-1", "ENG-4"], ["ENG-2"], ["ENG-3"], ["ENG-5"]]'
# Ticket shape: L, missing touches, too many touches, and two parallel tickets on one file are refused.
# tests/ may be shared, and the same file is allowed once one ticket blocks the other.
python3 - <<'PY'
import json, os
p = os.environ['SCR']
base = {"id": "shape", "name": "Shape", "description": "d",
        "kpis": [{"id": "S1", "kpi": "k", "target": "t", "measure": "m"}]}
def w(name, tickets):
    json.dump(dict(base, tickets=tickets), open(os.path.join(p, name + '.json'), 'w'))
w('shape-l', [{"slug": "big", "title": "Big", "estimate": "L", "touches": ["src/big.py"]}])
w('shape-notouch', [{"slug": "bare", "title": "Bare", "estimate": "S"}])
w('shape-many', [{"slug": "wide", "title": "Wide", "estimate": "S", "touches": ["src/f%d.py" % i for i in range(9)]}])
w('shape-par', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["src/x.py"]},
                 {"slug": "b", "title": "B", "estimate": "S", "touches": ["src/x.py"]}])
w('shape-ord', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["src/x.py"]},
                 {"slug": "b", "title": "B", "estimate": "S", "touches": ["src/x.py"], "blocked_by": ["a"]}])
w('shape-tests', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["tests/test_x.py"]},
                   {"slug": "b", "title": "B", "estimate": "S", "touches": ["tests/test_x.py"]}])
w('shape-nested', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["web/test/x.test.tsx"]},
                    {"slug": "b", "title": "B", "estimate": "S", "touches": ["web/test/x.test.tsx"]}])
w('shape-pkg', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["packages/a/tests/"]},
                 {"slug": "b", "title": "B", "estimate": "S", "touches": ["packages/a/tests/"]}])
w('shape-fname', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["src/foo.test.ts", "src/foo.spec.ts", "src/test_bar.py", "src/bar_test.py"]},
                   {"slug": "b", "title": "B", "estimate": "S", "touches": ["src/foo.test.ts", "src/foo.spec.ts", "src/test_bar.py", "src/bar_test.py"]}])
w('shape-near', [{"slug": "a", "title": "A", "estimate": "S", "touches": ["src/testing/app.py"]},
                  {"slug": "b", "title": "B", "estimate": "S", "touches": ["src/testing/app.py"]}])
json.dump({"project": {"name": "P"}, "milestones": [],
           "tickets": [{"slug": "big", "title": "Big", "estimate": "L", "touches": ["src/big.py"]}]},
          open(os.path.join(p, 'import-bad.json'), 'w'))
PY
check "shape: L refused" "$(MS add $SCR/shape-l.json --dry-run 2>&1 | grep -c 'size L is larger than M')" "1"
check "shape: missing touches refused" "$(MS add $SCR/shape-notouch.json --dry-run 2>&1 | grep -c 'is required: the files')" "1"
check "shape: >8 touches refused" "$(MS add $SCR/shape-many.json --dry-run 2>&1 | grep -c 'touches 9 files')" "1"
check "shape: parallel tickets sharing src/x.py refused" "$(MS add $SCR/shape-par.json --dry-run 2>&1 | grep -c 'both change src/x.py')" "1"
check "shape: shared file allowed once one blocks the other" "$(MS add $SCR/shape-ord.json --dry-run --approved >/dev/null; echo $?)" "0"
check "shape: shared tests/ allowed" "$(MS add $SCR/shape-tests.json --dry-run --approved >/dev/null; echo $?)" "0"
check "shape: web/test/x.test.tsx shared at any depth" "$(MS add $SCR/shape-nested.json --dry-run --approved >/dev/null; echo $?)" "0"
check "shape: packages/a/tests/ shared at any depth" "$(MS add $SCR/shape-pkg.json --dry-run --approved >/dev/null; echo $?)" "0"
check "shape: *.test.* *.spec.* test_*.py *_test.py shared" "$(MS add $SCR/shape-fname.json --dry-run --approved >/dev/null; echo $?)" "0"
check "shape: src/testing/app.py is not a test path" "$(MS add $SCR/shape-near.json --dry-run 2>&1 | grep -c 'both change src/testing/app.py')" "1"
N=$(NCALLS)
OUT=$(MAXXFACTORY_REPO=$MR $H/bin/linear import $SCR/import-bad.json --team ENG --dry-run 2>&1); RC=$?
check "linear import --dry-run: non-atomic refused before any request" "$RC $(echo "$OUT" | grep -c 'not atomic') $(NCALLS)" "1 1 $N"
# milestone add: validation, dry run, approval stop, then the approved run.
cat > $SCR/ext.json <<'EOF'
{"id": "ext", "name": "Extension", "description": "Adds the API and its UI.", "why": "the owner extends the project",
 "rehearsal": {"cmd": "git rm -r api && make test", "result": "3 tests of tests/test_api.py fail"},
 "kpis": [{"id": "X1", "kpi": "API answers", "target": "200 on /health", "measure": "curl -f localhost:8000/health"}],
 "tickets": [{"slug": "api", "title": "API", "estimate": "M", "touches": ["api/app.py"], "blocked_by": ["ENG-3"]},
             {"slug": "ui", "title": "UI", "estimate": 1, "touches": ["web/src/ui/"], "blocked_by": ["api", "ENG-4"]}]}
EOF
BAD() { python3 -c "import json;s=json.load(open('$SCR/ext.json'));$1;json.dump(s,open('$SCR/bad.json','w'))"; MS add $SCR/bad.json --dry-run 2>&1 | grep -c "$2"; }
check "add: unknown dependency refused" "$(BAD "s['tickets'][0]['blocked_by']=['ENG-99']" "INVALID: api: blocked_by 'ENG-99'")" "1"
check "add: cycle refused" "$(BAD "s['tickets'][0]['blocked_by']=['ui']" 'INVALID: dependency cycle')" "1"
check "add: duplicate slug refused" "$(BAD "s['tickets'][1]['slug']='api'" 'INVALID: duplicate slugs')" "1"
check "add: a KPI without measurement refused" "$(BAD "s['kpis'][0]['measure']=''" 'INVALID: KPI X1 lacks measure')" "1"
DRY=$(MS add $SCR/ext.json --dry-run); RC=$?
check "add --dry-run: valid, exit 0" "$RC" "0"
check "add --dry-run: new tickets scheduled after their blockers" "$(echo "$DRY" | grep -E '^  stage (4|5):' | tr '\n' '|')" "  stage 4: ENG-5, +api|  stage 5: +ui|"
check "add --dry-run: ETA bar for the new milestone" "$(echo "$DRY" | grep -c '^  Extension  *\[░*\]   0%  0/2 done  |  ETA ')" "1"
check "add --dry-run: no external call, nothing written" "$(NCALLS) $([ -d $MR/.maxxfactory/plan/milestones ] && echo dir || echo none)" "0 none"
OUT=$(FAKE_BEHAVIOUR=auto FAKE_TOUCH_REPO=coordinator-new.txt MS add $SCR/ext.json --review-k 1 2>&1); RC=$?
check "add: pre-mortem + plan review, then stops for approval (exit 3)" "$RC" "3"
check "add: findings printed for approval" "$(echo "$OUT" | grep -cE '^(NEEDS APPROVAL|--- premortem: .*premortem.md|--- review: .*plan-review.md)')" "3"
check "add: milestone pre-mortem kept apart from the project's" "$(ls $MR/.maxxfactory/plan/milestones/ext/ | grep -cE '^(premortem.md|premortem.json|plan-review.md)$') $([ -e $MR/.maxxfactory/plan/premortem.md ] && echo leak || echo apart)" "3 apart"
check "add: pre-mortem scoped to the milestone, plan as context" "$(grep -c '^# Existing plan (context)' $MR/.maxxfactory/plan/milestones/ext/premortem-input.md)" "1"
check "add: nothing applied before approval" "$(NCALLS) $(J $MR/.maxxfactory/state.json "len(d['milestones'])")" "0 3"
check "add: a file created in the main checkout during review stays, and the review result is kept" "$(cat $MR/coordinator-new.txt 2>/dev/null) $(test -d $MR/.maxxfactory/review-wt/ext && echo wt || echo gone) $(grep -c 'reason from m' $MR/.maxxfactory/plan/milestones/ext/premortem.md) $(grep -c 'approve -> approve' $MR/.maxxfactory/plan/milestones/ext/plan-review.md)" "touched gone 1 1"
python3 -c "
import json
s=json.load(open('$SCR/ext.json'))
s['id']='revfail'; s['name']='Revfail'
json.dump(s, open('$SCR/revfail.json','w'))
"
OUT=$(FAKE_BEHAVIOUR=weird FAKE_TOUCH_REPO=coordinator-fail.txt MS add $SCR/revfail.json --review-k 1 2>&1); RC=$?
check "add: a failed review drops the worktree and keeps a file written in the main checkout" "$RC $(cat $MR/coordinator-fail.txt 2>/dev/null) $(test -d $MR/.maxxfactory/review-wt/revfail && echo wt || echo gone)" "2 touched gone"
OUT=$(FAKE_BEHAVIOUR=auto MS add $SCR/ext.json --review-k 1 2>&1); check "add: rerun without --approved still stops (no review rerun)" "$? $(echo "$OUT" | grep -c 'pre-mortem of milestone')" "3 0"
OUT=$(MS add $SCR/ext.json --approved --by owner --source 'user:"ship it"' 2>&1); RC=$?
check "add --approved: applied" "$RC" "0"
check "add: Linear milestone, 2 issues, 3 relations (2 on existing issues)" "$(NCALLS projectMilestoneCreate) $(NCALLS issueCreate) $(NCALLS issueRelationCreate)" "1 2 3"
check "add: issues assigned to the Linear milestone" "$(J $SCR/linear.json "sorted(i['identifier'] for i in d['issues'] if i.get('projectMilestoneId') == [m for m in d['milestones'] if m['name'] == 'Extension'][0]['id'])")" "['ENG-6', 'ENG-7']"
check "add: state milestones, blockers, recomputed stages" "$(J $MR/.maxxfactory/state.json "' '.join(m['id'] for m in d['milestones']) + ' ' + json.dumps(d['blockers']['ENG-7']) + ' ' + json.dumps(d['stages'][-2:])")" 'm1 m2 m3 ext ["ENG-6", "ENG-4"] [["ENG-5", "ENG-6"], ["ENG-7"]]'
check "add: milestone section appended in the Milestones section of PLAN.md" "$(awk '/<!-- milestone:ext -->/{m=NR} /^## Milestones/{s=NR} /^## Pre-mortem/{p=NR} END{print (s<m && m<p)}' $MR/PLAN.md) $(grep -c '| ui | ENG-7 | UI | 1 | web/src/ui/ | ENG-6, ENG-4 |' $MR/PLAN.md)" "1 1"
check "add: decision logged and mirrored (decision check passes)" "$(MAXXFACTORY_REPO=$MR $H/bin/decision list | grep -c 'milestone Extension added: 2 tickets  <- user:"ship it"') $(MAXXFACTORY_REPO=$MR $H/bin/decision check >/dev/null; echo $?)" "1 0"
check "add: Linear target dates and one project update with every bar" "$(J $SCR/linear.json "sum(1 for m in d['milestones'] if m['targetDate'])") $(J $SCR/linear.json "len(d['updates'])") $(J $SCR/linear.json "d['updates'][0]['body'].count('done  |'), d['updates'][0]['body'].count('Overall')")" "2 1 4 1"
check "add: PLAN.md pushed as project content" "$(J $SCR/linear.json "'milestone:ext' in (d.get('content') or '')")" "True"
N=$(NCALLS)
OUT=$(MS add $SCR/ext.json --approved --by owner --source 'user:"ship it"' 2>&1); RC=$?
check "add: rerun after completion is a no-op" "$RC $(echo "$OUT" | grep -c 'already added') $(NCALLS)" "0 1 $N"
MAXXFACTORY_REPO=$MR $H/bin/linear import $MR/.maxxfactory/plan/milestones/ext/tickets.json --team ENG --project-id proj-1 >/dev/null
check "linear import: rerun on the checkpoint creates nothing" "$(NCALLS projectMilestoneCreate) $(NCALLS issueCreate) $(NCALLS issueRelationCreate)" "1 2 3"
MS sync >/dev/null
check "sync: edits the recent project update instead of posting another" "$(NCALLS projectUpdateUpdate) $(J $SCR/linear.json "len(d['updates'])")" "1 1"
cat > $SCR/ext2.json <<'EOF'
{"name": "Docs", "description": "Docs.", "kpis": [{"kpi": "docs build", "target": "0 warnings", "measure": "mkdocs build --strict"}],
 "tickets": [{"slug": "docs", "title": "Docs", "estimate": "S", "touches": ["docs/guide.md"], "blocked_by": ["ui"]}]}
EOF
MS add $SCR/ext2.json --skip-premortem "" >/dev/null 2>&1; check "add: a skip without its reason is refused" "$?" "1"
OUT=$(MS add $SCR/ext2.json --skip-premortem "one docs ticket" --skip-review "one docs ticket" --approved --by owner --source 'user:"docs too"' 2>&1); RC=$?
check "add: logged skips, blocker by slug of an earlier milestone" "$RC $(J $MR/.maxxfactory/state.json "d['blockers']['ENG-8']") $(grep -c 'premortem skipped: one docs ticket' $MR/PLAN.md)" "0 ['ENG-7'] 1"
python3 -c "import json;p='$SCR/linear.json';s=json.load(open(p));s['issues'].append({'id':'i60','identifier':'ENG-60','title':'orphan','projectId':'proj-1'});json.dump(s,open(p,'w'))"
MAXXFACTORY_REPO=$MR $H/bin/state push queue '"ENG-60"' >/dev/null
MS adopt --id dup --name Dup --issues ENG-1 --by owner --source 'user:"x"' >/dev/null 2>&1; check "adopt: a ticket of another milestone refused" "$?" "1"
MS adopt --id later --name Later --issues ENG-60 --create-linear --by owner --source 'user:"group it"' >/dev/null
check "adopt --create-linear: milestone created, issue moved, state updated" "$(NCALLS projectMilestoneCreate) $(J $SCR/linear.json "[i for i in d['issues'] if i['identifier']=='ENG-60'][0].get('projectMilestoneId') is not None") $(J $MR/.maxxfactory/state.json "d['milestones'][-1]['issues']")" "3 True ['ENG-60']"
# ideas: captured in their own Linear milestone, never scheduled, promoted later through bin/milestone add.
IDEA() { MAXXFACTORY_REPO=$MR LINEAR_RETRY_SLEEP=0 ETA_LOAD=0 $H/bin/idea "$@"; }
EJ() { ETA --json | python3 -c "import json,sys;e=json.load(sys.stdin);print(e['todo'], e['minutes'], [m['id'] for m in e['milestones']])"; }
E0=$(EJ); Q0=$(J $MR/.maxxfactory/state.json "d['queue']")
N=$(NCALLS); IDEA add "Idea dry" --words "x" --dry-run >/dev/null; check "idea add --dry-run: no Linear call, no state" "$(NCALLS) $(J $MR/.maxxfactory/state.json "'ideas' in d")" "$N False"
python3 -c "import json;p='$SCR/linear.json';s=json.load(open(p));s['fail']={'issueUpdate': 2};json.dump(s,open(p,'w'))"
OUT=$(IDEA add "RBAC like Claude Cowork" --words 'RBAC: like Claude Cowork, assign "agents" to projects' --note "roles: global, per project" --by owner 2>&1); RC=$?
check "idea add: prints the new identifier" "$RC $(echo "$OUT" | tail -1)" "0 ENG-61"
check "idea add: transient 'Entity not found' retried" "$(echo "$OUT" | grep -c 'Entity not found.*retry')" "2"
ID_MS=$(J $MR/.maxxfactory/state.json "d['ideas']['linear_milestone_id']")
check "idea add: Ideas milestone (no target date) + label created, issue in it, label idea, Backlog" "$(NCALLS projectMilestoneCreate) $(NCALLS issueLabelCreate) $(J $SCR/linear.json "[(m['name'], m['targetDate']) for m in d['milestones'] if m['id']=='$ID_MS'], [(i['projectMilestoneId']=='$ID_MS', [l['name'] for l in d['labels'] if l['id'] in i['labelIds']], i['stateId']) for i in d['issues'] if i['identifier']=='ENG-61']")" "4 1 [('Ideas (unscheduled)', None)] [(True, ['idea'], 'st-backlog')]"
check "idea add: the owner's words quoted verbatim, note, how to promote" "$(J $SCR/linear.json "[i['description'] for i in d['issues'] if i['identifier']=='ENG-61'][0]" | grep -cE '^> RBAC: like Claude Cowork, assign "agents" to projects$|^roles: global, per project$|/maxxfactory-idea promote')" "3"
check "idea add: PLAN.md backlog row, decision sourced with the words and synced, content pushed" "$(grep -c '^| ENG-61 | RBAC like Claude Cowork (roles: global, per project) |$' $MR/PLAN.md) $(MAXXFACTORY_REPO=$MR $H/bin/decision list | grep 'idea captured: ENG-61 .*<- user:"RBAC: like Claude Cowork' | grep -vc '\[pending\]') $(J $SCR/linear.json "'| ENG-61 |' in d['content']")" "1 1 True"
IDEA add "Password manager like Grok Bot" --words "a password manager like Grok Bot, with Bitwarden import" --related ENG-61 >/dev/null 2>&1
check "idea add: second idea reuses milestone and label, related link" "$(NCALLS projectMilestoneCreate) $(NCALLS issueLabelCreate) $(J $SCR/linear.json "[(r['type'], r['relatedIssueId']) for r in d['relations'] if r['issueId']==[i['id'] for i in d['issues'] if i['identifier']=='ENG-62'][0]]")" "4 1 [('related', $(J $SCR/linear.json "repr([i['id'] for i in d['issues'] if i['identifier']=='ENG-61'][0])"))]"
N=$(NCALLS); OUT=$(IDEA add "RBAC like Claude Cowork" --words "again" 2>&1)
check "idea add: rerun of the same idea is a no-op" "$(echo "$OUT" | grep -c 'ENG-61  already captured') $(NCALLS) $(J $MR/.maxxfactory/state.json "d['ideas']['issues']")" "1 $N ['ENG-61', 'ENG-62']"
check "ideas: eta unchanged (no queue, no bar, no ETA)" "$(EJ) $(J $MR/.maxxfactory/state.json "d['queue']")" "$E0 $Q0"
MS recompute >/dev/null; E1=$(EJ); MAXXFACTORY_REPO=$MR $H/bin/state push queue '"ENG-61"' >/dev/null; MS recompute >/dev/null
check "ideas: recompute drops an idea that slipped into the queue" "$(J $MR/.maxxfactory/state.json "'ENG-61' in d['queue'] or any('ENG-61' in s for s in d['stages'])") $(EJ)" "False $E1"
MS sync >/dev/null
check "ideas: sync never dates the Ideas milestone, update counts the ideas" "$(J $SCR/linear.json "[m['targetDate'] for m in d['milestones'] if m['id']=='$ID_MS']") $(J $SCR/linear.json "d['updates'][-1]['body']" | grep -c '^Ideas (unscheduled): 2 ideas, not scheduled')" "[None] 1"
check "idea list --json: state, related" "$(IDEA list --json | python3 -c "import json,sys;print([(r['identifier'], r['state'], r['related']) for r in json.load(sys.stdin)])")" "[('ENG-61', 'Backlog', ['ENG-62']), ('ENG-62', 'Backlog', ['ENG-61'])]"
python3 -c "import json;p='$SCR/linear.json';s=json.load(open(p));s['issues'].append({'id':'i70','identifier':'ENG-70','title':'Idea: private locations','projectId':'proj-1','labelIds':['old']});json.dump(s,open(p,'w'))"
IDEA adopt ENG-1 --source 'user:"x"' >/dev/null 2>&1; check "idea adopt: scheduled work refused" "$?" "1"
IDEA adopt ENG-70 --source 'user:"move the old ideas"' >/dev/null 2>&1
check "idea adopt: moved into the Ideas milestone, label added, Backlog, backlog row" "$(J $SCR/linear.json "[(i['projectMilestoneId']=='$ID_MS', i['labelIds'], i['stateId']) for i in d['issues'] if i['identifier']=='ENG-70']") $(J $MR/.maxxfactory/state.json "d['ideas']['issues']") $(grep -c '^| ENG-70 | private locations |$' $MR/PLAN.md)" "[(True, ['old', 'lbl-1'], 'st-backlog')] ['ENG-61', 'ENG-62', 'ENG-70'] 1"
MS adopt --id idm --name I --issues ENG-70 --by owner --source 'user:"x"' >/dev/null 2>&1; check "milestone adopt: an idea refused" "$?" "1"
IDEA promote ENG-61,ENG-99 --id rbac --name "RBAC and vault" >/dev/null 2>&1; check "idea promote: a non-idea refused" "$?" "1"
SPEC=$(IDEA promote ENG-61,ENG-62 --id rbac --name "RBAC and vault" | head -1)
check "idea promote: spec skeleton with from_ideas and one ticket per idea" "$(J $SPEC "d['from_ideas'], [(t['slug'], t['from_idea']) for t in d['tickets']], 'assign \"agents\"' in d['description']")" "['ENG-61', 'ENG-62'] [('rbac-like-claude-cowork', 'ENG-61'), ('password-manager-like-grok-bot', 'ENG-62')] True"
OUT=$(MS add $SPEC --dry-run 2>&1); check "promote spec: milestone add --dry-run accepts it, TODOs flagged" "$? $(echo "$OUT" | grep -c 'warning: .* is still TODO')" "0 6"
MS add $SPEC --skip-premortem t --skip-review t --approved --by owner --source 'user:"go"' >/dev/null 2>&1; check "promote spec: a real add refused while TODO" "$?" "1"
python3 -c "import json;p='$SPEC';s=json.load(open(p));s['kpis']=[{'id':'R1','kpi':'roles enforced','target':'0 cross-project reads','measure':'pytest tests/rbac'}];s['plan']='Roles, then the vault.';[t.update(description='do it') for t in s['tickets']];json.dump(s,open(p,'w'))"
OUT=$(MS add $SPEC --skip-premortem "ideas already discussed" --skip-review "test" --approved --by owner --source 'user:"go"' 2>&1); RC=$?
check "promote: milestone added with the promoted tickets" "$RC $(J $MR/.maxxfactory/state.json "d['milestones'][-1]['id'], d['milestones'][-1]['issues']")" "0 rbac ['ENG-71', 'ENG-72']"
check "promote hook: ideas closed as duplicates of their tickets, commented, out of the backlog" "$(J $SCR/linear.json "[(i['identifier'], i.get('stateId')) for i in d['issues'] if i['identifier'] in ('ENG-61','ENG-62')], sorted(tuple(next(i['identifier'] for i in d['issues'] if i['id']==x) for x in (r['issueId'], r['relatedIssueId'])) for r in d['relations'] if r['type']=='duplicate'), len(d.get('comments', []))") $(J $MR/.maxxfactory/state.json "d['ideas']['issues']")" "[('ENG-61', 'st-duplicate'), ('ENG-62', 'st-duplicate')] [('ENG-61', 'ENG-71'), ('ENG-62', 'ENG-72')] 2 ['ENG-70']"
check "promote hook: backlog rows struck through with the new tickets" "$(grep -c '^| ENG-61 | ~~RBAC like Claude Cowork (roles: global, per project)~~ promoted to RBAC and vault (ENG-71) |$' $MR/PLAN.md)" "1"
N=$(NCALLS); MS add $SPEC --approved --by owner --source 'user:"go"' >/dev/null 2>&1; check "promote: rerun after completion is a no-op" "$? $(NCALLS)" "0 $N"
# milestone add with "into": tickets added to an existing milestone (no KPI, no pre-mortem, plan review, approval).
cat > $SCR/into.json <<'EOF'
{"into": "ext", "id": "ext-qa", "name": "QA pass", "description": "QA of the UI.", "why": "the owner adds a QA ticket",
 "rehearsal": {"skipped": "a QA run changes no file"},
 "tickets": [{"slug": "qa-ui", "title": "QA the UI", "estimate": "S", "touches": ["web/tests/qa/"], "blocked_by": ["ui"]}]}
EOF
INTO() { python3 -c "import json;s=json.load(open('$SCR/into.json'));$1;json.dump(s,open('$SCR/into-bad.json','w'))"; MS add $SCR/into-bad.json --dry-run 2>&1 | grep -c "$2"; }
check "add into: an unknown milestone refused" "$(INTO "s['into']='nope'" "INVALID: into 'nope' is not a milestone")" "1"
check "add into: the batch needs its own id" "$(INTO "s.pop('id')" 'needs its own "id"')" "1"
check "add into: the id of a milestone refused" "$(INTO "s['id']='ext'" "INVALID: milestone id 'ext' already exists")" "1"
NM=$(J $MR/.maxxfactory/state.json "len(d['milestones'])"); NPM=$(NCALLS projectMilestoneCreate)
OUT=$(MS add $SCR/into.json --dry-run 2>&1); check "add into --dry-run: valid without a KPI" "$? $(echo "$OUT" | grep -c "^valid: 1 tickets into milestone 'Extension' (ext-qa)")" "0 1"
check "add into: proposed tickets shown on the milestone's own bar" "$(ETA | grep -c '^Extension (+1 proposed) .* 2/3 done\|^Extension (+1 proposed) .*/3 done')" "1"
OUT=$(FAKE_BEHAVIOUR=auto MS add $SCR/into.json --review-k 1 2>&1); RC=$?
check "add into: plan review only, then stops for approval" "$RC $(echo "$OUT" | grep -c 'pre-mortem of milestone') $(echo "$OUT" | grep -c '^--- premortem: SKIPPED (tickets added to an existing milestone') $(echo "$OUT" | grep -c '^--- review: .*ext-qa/plan-review.md') $(grep -c 'inherit the KPIs' $MR/.maxxfactory/plan/milestones/ext-qa/review-input-1.md)" "3 0 1 1 1"
OUT=$(MS add $SCR/into.json --approved --by owner --source 'user:"add the QA"' 2>&1); RC=$?
NEWI=$(J $MR/.maxxfactory/state.json "[m for m in d['milestones'] if m['id']=='ext'][0]['issues'][-1]")
check "add into --approved: no milestone created, in state or in Linear" "$RC $(J $MR/.maxxfactory/state.json "len(d['milestones'])") $(NCALLS projectMilestoneCreate)" "0 $NM $NPM"
check "add into: the issue joins the Linear milestone and the state milestone, blocked by the existing ticket" "$(J $SCR/linear.json "[i.get('projectMilestoneId') == [m for m in d['milestones'] if m['name'] == 'Extension'][0]['id'] for i in d['issues'] if i['identifier'] == '$NEWI']") $(J $MR/.maxxfactory/state.json "[m for m in d['milestones'] if m['id']=='ext'][0]['issues'][:2], d['blockers']['$NEWI'], [(x['id'], x['name'], x['issues'] == ['$NEWI']) for x in [m for m in d['milestones'] if m['id']=='ext'][0]['additions']], '$NEWI' in d['queue'], 'ext-qa' in (d.get('proposed_milestones') or {})")" "[True] ['ENG-6', 'ENG-7'] ['ENG-7'] [('ext-qa', 'QA pass', True)] True False"
check "add into: subsection inside the milestone's section of PLAN.md, decision logged" "$(awk '/<!-- milestone:ext -->/{a=NR} /<!-- milestone:ext-qa -->/{b=NR} /<!-- milestone:docs -->/{c=NR} END{print (a<b && b<c)}' $MR/PLAN.md) $(grep -c '^#### Extension: QA pass <!-- milestone:ext-qa -->$' $MR/PLAN.md) $(MAXXFACTORY_REPO=$MR $H/bin/decision list | grep 'milestone Extension: 1 tickets added (ext-qa)  <- user:"add the QA"' | grep -vc '\[pending\]')" "1 1 1"
N=$(NCALLS); OUT=$(MS add $SCR/into.json --approved --by owner --source 'user:"add the QA"' 2>&1); check "add into: rerun after completion is a no-op" "$? $(echo "$OUT" | grep -c 'already added') $(NCALLS)" "0 1 $N"
SPEC2=$(IDEA promote ENG-70 --into ext --id ext-ideas | head -1)
check "idea promote --into: skeleton joins the milestone, no KPI or plan to fill" "$(J $SPEC2 "d['into'], d['id'], 'kpis' in d, 'plan' in d, 'name' in d, d['from_ideas']")" "ext ext-ideas False False False ['ENG-70']"
IDEA promote ENG-70 --into nope --id x1 >/dev/null 2>&1; check "idea promote --into: an unknown milestone refused" "$?" "1"
python3 -c "import json;p='$SPEC2';s=json.load(open(p));[t.update(description='do it') for t in s['tickets']];json.dump(s,open(p,'w'))"
OUT=$(MS add $SPEC2 --skip-review "test" --approved --by owner --source 'user:"schedule it"' 2>&1); RC=$?
check "promote --into: idea closed into a ticket of the existing milestone" "$RC $(J $MR/.maxxfactory/state.json "len([m for m in d['milestones'] if m['id']=='ext'][0]['issues']), [x['id'] for x in [m for m in d['milestones'] if m['id']=='ext'][0]['additions']], d['ideas']['issues']") $(grep -c '~~private locations~~ promoted to Extension' $MR/PLAN.md)" "0 4 ['ext-qa', 'ext-ideas'] [] 1"
# lanes: the work is sized before anything else; the lane decides the steps. Rehearsal before any review.
LANE() { python3 -c "
import json,os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
T=lambda **k: dict(dict(slug='a',title='x',description='do it',touches=['a']),**k)
s=eval(sys.argv[1]);r=l.spec_lane(s);print(r['lane'], len(r['errors']), ','.join(r['risk']) or '-')" "$1"; }
check "lane: a spec that declares no risk list is Full (as before lanes)" "$(LANE "{'tickets':[T(lines=10)]}")" "full 0 -"
check "lane: small, sized, no risk -> Express; mechanical lines do not count" "$(LANE "{'risk':[],'tickets':[T(lines=500),T(slug='b',mechanical=True,lines=5000)]}")" "express 0 -"
check "lane: over 600 non-mechanical lines, or a ticket without lines -> Standard" "$(LANE "{'risk':[],'tickets':[T(lines=350),T(slug='b',lines=350)]}") $(LANE "{'risk':[],'tickets':[T()]}")" "standard 0 - standard 0 -"
check "lane: more than 5 tickets -> Full" "$(LANE "{'risk':[],'tickets':[T(slug=str(i)) for i in range(6)]}")" "full 0 -"
check "lane: a declared risk flag forces Full, and a lighter lane is refused" "$(LANE "{'risk':['payments'],'tickets':[T(lines=10)]}") $(LANE "{'risk':['payments'],'lane':'express','lane_why':'small','tickets':[T(lines=10)]}")" "full 0 payments full 1 payments"
check "lane: a risk found in the text counts unless cleared with a reason" "$(LANE "{'risk':[],'description':'rotate the API key','tickets':[T(lines=10)]}") $(LANE "{'risk':[],'risk_cleared':{'secrets':'the key is only named in a comment'},'description':'rotate the API key','tickets':[T(lines=10)]}")" "full 0 secrets express 0 -"
check "lane: heavier by choice always; lighter needs lane_why" "$(LANE "{'risk':[],'lane':'full','tickets':[T(lines=10)]}") $(LANE "{'risk':[],'lane':'express','tickets':[T(lines=350),T(slug='b',lines=350)]}") $(LANE "{'risk':[],'lane':'express','lane_why':'one concern','tickets':[T(lines=350),T(slug='b',lines=350)]}")" "full 0 - standard 1 - express 0 -"
check "lane direct: only by the owner's choice with a reason, for a sized change; refused under a risk flag" "$(LANE "{'risk':[],'lane':'direct','lane_why':'the checks cover it','tickets':[T(lines=10)]}") $(LANE "{'risk':[],'lane':'direct','tickets':[T(lines=10)]}") $(LANE "{'risk':['auth'],'lane':'direct','lane_why':'x','tickets':[T(lines=10)]}") $(LANE "{'risk':[],'tickets':[T(lines=10)]}")" "direct 0 - express 1 - full 1 auth express 0 -"
check "ticket shape: a mechanical ticket has no size or touches cap; 401 real lines are refused" "$(python3 -c "
import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
T=lambda **k: dict(dict(slug='a',title='x',description='do it',touches=['a']),**k)
print(len(l.ticket_shape_errors([T(mechanical=True,estimate='XL',touches=[str(i) for i in range(30)])])), len(l.ticket_shape_errors([T(lines=401)])), len(l.ticket_shape_errors([T(lines=400,mechanical_lines=9000)])))")" "0 1 0"
cat > $SCR/xp.json <<'EOF'
{"into": "ext", "id": "ext-xp", "name": "Small change", "description": "Hide the placeholder rows.", "why": "the owner asks for a small change", "risk": [],
 "tickets": [{"slug": "xp-a", "title": "Loader", "description": "Do a.\nCHECKS: true", "estimate": "S", "lines": 120, "touches": ["src/load.ts"]},
             {"slug": "xp-b", "title": "Repoint", "description": "Do b.\nCHECKS: test 1 = 1", "estimate": "S", "mechanical": true, "lines": 900, "touches": ["web/tests/"], "blocked_by": ["xp-a"]}]}
EOF
OUT=$(MS add $SCR/xp.json --dry-run 2>&1); RC=$?
check "add --dry-run: the lane first, with the ETA of every lane the spec could take" "$RC $(echo "$OUT" | grep -c '^Lane: express (120 non-mechanical lines (max 600), no risk flag). Size: 2 tickets, 120 non-mechanical lines, 900 mechanical.') $(echo "$OUT" | grep -cE '^  -> express +1 ticket in 1 stage') $(echo "$OUT" | grep -cE '^     (standard|full) +2 tickets in 2 stage') $(echo "$OUT" | grep -c 'warning: no "rehearsal" yet')" "0 1 1 2 1"
MS proposed --drop ext-xp >/dev/null 2>&1
OUT=$(MS add $SCR/xp.json 2>&1); check "add: refused without a rehearsal (facts before any review or Express approval)" "$? $(echo "$OUT" | grep -c 'the spec has no "rehearsal"')" "1 1"
python3 -c "import json;p='$SCR/xp.json';s=json.load(open(p));s['rehearsal']={'cmd':'rm data/*.json && npm test','result':'24 test files fail'};json.dump(s,open(p,'w'))"
N=$(NCALLS); OUT=$(FAKE_BEHAVIOUR=auto MS add $SCR/xp.json 2>&1); RC=$?
check "Express: no pre-mortem, no plan review, still stops for the owner's approval" "$RC $(echo "$OUT" | grep -c 'pre-mortem of milestone\|plan review of milestone') $(echo "$OUT" | grep -c '^--- review: SKIPPED (Express lane') $(echo "$OUT" | grep -c '^--- premortem: SKIPPED') $(ls $MR/.maxxfactory/plan/milestones/ext-xp/ | grep -c 'review-input\|premortem')" "3 0 1 1 0"
OUT=$(MS add $SCR/xp.json --approved --by owner --source 'user:"go"' 2>&1); RC=$?
XPI=$(J $MR/.maxxfactory/state.json "[m for m in d['milestones'] if m['id']=='ext'][0]['issues'][-1]")
check "Express --approved: the tickets become the steps of one ticket, recorded in state lanes" "$RC $(J $MR/.maxxfactory/state.json "len([x for x in [m for m in d['milestones'] if m['id']=='ext'][0]['additions'] if x['id']=='ext-xp'][0]['issues']), d['lanes']['$XPI']") $(grep -c '^## Step [12]: ' $MR/.maxxfactory/tickets/$XPI.md) $(grep -c '^CHECKS: (true) && (test 1 = 1)$' $MR/.maxxfactory/tickets/$XPI.md) $(grep -c 'Rehearsal.*rm data' $MR/.maxxfactory/tickets/$XPI.md)" "0 1 express 2 1 1"
check "Express: the lane and its reason are in the decision" "$(grep -c 'lane express: 120 non-mechanical lines' $MR/PLAN.md)" "1"
OUT=$(MAXXFACTORY_REPO=$MR POOL=plan_review $H/bin/review $XPI p1 $MR/.maxxfactory/tickets/$XPI.md 2>&1); check "Express: the per-ticket plan review is skipped" "$? $(echo "$OUT" | grep -c "^SKIPPED $XPI: Express lane")" "0 1"
cat > $SCR/std.json <<'EOF'
{"into": "ext", "id": "ext-std", "name": "One more", "description": "One more endpoint.", "why": "the owner adds one", "risk": [],
 "rehearsal": {"cmd": "make test", "result": "all pass"},
 "tickets": [{"slug": "std-a", "title": "Endpoint", "description": "Do it.\nCHECKS: true", "estimate": "S", "touches": ["api/more.py"]}]}
EOF
OUT=$(FAKE_BEHAVIOUR=auto MS add $SCR/std.json --review-k 1 2>&1); RC=$?
check "Standard: plan review only; the reviewer gets the lane, the size and the rehearsal" "$RC $(echo "$OUT" | grep -c '^--- review: .*ext-std/plan-review.md') $(grep -c '^Lane: standard (1 ticket (max 5), no risk flag' $MR/.maxxfactory/plan/milestones/ext-std/review-input-1.md) $(grep -c 'Rehearsal.*make test' $MR/.maxxfactory/plan/milestones/ext-std/review-input-1.md)" "3 1 2 1"
MS add $SCR/std.json --approved --by owner --source 'user:"go"' >/dev/null 2>&1
STDI=$(J $MR/.maxxfactory/state.json "[m for m in d['milestones'] if m['id']=='ext'][0]['issues'][-1]")
OUT=$(MAXXFACTORY_REPO=$MR POOL=plan_review $H/bin/review $STDI p1 $MR/.maxxfactory/tickets/$STDI.md 2>&1)
check "a ticket file unchanged since the milestone plan review is not plan-reviewed again" "$? $(echo "$OUT" | grep -c "^SKIPPED $STDI: ticket file unchanged since the milestone plan review") $(J $MR/.maxxfactory/state.json "'$STDI' in d['plan_reviewed'], '$XPI' in d['plan_reviewed']")" "0 1 True False"
echo "Coordinator decision: also do X" >> $MR/.maxxfactory/tickets/$STDI.md
OUT=$(MAXXFACTORY_REPO=$MR POOL=plan_review WAIT=0 FAKE_BEHAVIOUR=approve $H/bin/review $STDI p2 $MR/.maxxfactory/tickets/$STDI.md 2>&1); check "an edited ticket file gets its plan review back" "$(echo "$OUT" | grep -c '^SKIPPED')" "0"
check "reviews: no fixed number of reasons or findings in any prompt; every finding carries a class" "$(grep -cE 'at most 10|5 to 12' $H/prompts/*.md | awk -F: '{s+=$2} END{print s}') $(grep -l 'kpi-blocking|hardening|out-of-scope' $H/prompts/*.md | wc -l | tr -d ' ') $(python3 -c "
import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
g,_=l.validate_reasons({'verdict':'premortem','reasons':[{'id':'a','probability':0.5,'impact':'severe','why':'w','guardrail':'g'},{'id':'b','probability':0.5,'impact':'severe','why':'w','guardrail':'g','class':'hardening'}]});print([r['class'] for r in g])")" "0 4 ['kpi-blocking', 'hardening']"
# Express parts of a bigger plan: found by rule, applied only when the spec opts in.
PARTS() { python3 -c "
import json,os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
T=lambda s,b=(),**k: dict(dict(slug=s,title=s,description='do it',touches=[s],lines=100,blocked_by=list(b)),**k)
sp=eval(sys.argv[1]);r=l.express_parts(sp, sp.get('express_parts') if isinstance(sp.get('express_parts'),list) else None)
print(r['parts'], sorted(r['skipped']), len(r['errors']), bool(r['why']))" "$1"; }
check "parts: chains of small sized tickets with no risk; the risky and the unsized ones stay out" "$(PARTS "{'risk':['auth'],'tickets':[T('a'),T('b',['a']),T('c',['b'],risk=['auth']),T('d',['c']),T('e',['d']),T('h',['e'],lines=None)]}")" "[['a', 'b'], ['d', 'e']] ['c', 'h'] 0 False"
check "parts: none without a risk list, none when a declared flag is on no ticket" "$(PARTS "{'tickets':[T('a'),T('b',['a'])]}") $(PARTS "{'risk':['payments'],'tickets':[T('a'),T('b',['a'])]}")" "[] [] 0 True [] [] 0 True"
check "parts: a risk found in a ticket's own text keeps it out; 600 lines cap a part" "$(PARTS "{'risk':[],'tickets':[T('a'),T('b',['a'],description='rotate the API key'),T('c',['a'])]}") $(PARTS "{'risk':[],'tickets':[T('a',lines=350),T('b',['a'],lines=350),T('c',['b'],lines=200)]}")" "[['a', 'c']] ['b'] 0 False [['b', 'c']] [] 0 False"
check "parts: an explicit part that would make a cycle, or holds a risky ticket, is refused" "$(PARTS "{'risk':[],'express_parts':[['a','c']],'tickets':[T('a'),T('b',['a'],lines=None),T('c',['b'])]}") $(PARTS "{'risk':['auth'],'express_parts':[['a','b']],'tickets':[T('a'),T('b',['a'],risk=['auth'])]}")" "[] ['b'] 1 False [] ['b'] 1 False"
check "parts applied: one Express ticket per part, the other tickets' blockers follow, the shape stays valid" "$(python3 -c "
import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
T=lambda s,b=(),**k: dict(dict(slug=s,title=s,description='do it\\nCHECKS: true',touches=[s],lines=100,blocked_by=list(b)),**k)
sp={'risk':['auth'],'tickets':[T('a'),T('b',['a']),T('c',['b'],risk=['auth']),T('d',['c']),T('e',['d'])]}
n=l.apply_express_parts(sp,l.express_parts(sp)['parts']);print([(t['slug'],t['blocked_by'],bool(t.get('express'))) for t in n['tickets']], n['tickets'][0]['steps'], len(l.ticket_shape_errors(n['tickets'])))")" "[('xp-a', [], True), ('c', ['xp-a'], False), ('xp-d', ['c'], True)] ['a', 'b'] 0"
cat > $SCR/big.json <<'EOF'
{"into": "ext", "id": "ext-big", "name": "Bigger batch", "description": "Several endpoints and a risky one.", "why": "the owner adds a batch", "risk": ["payments"],
 "rehearsal": {"cmd": "make test", "result": "all pass"},
 "tickets": [{"slug": "bg-a", "title": "A", "description": "Do a.\nCHECKS: true", "estimate": "S", "lines": 90, "touches": ["api/a.py"]},
             {"slug": "bg-b", "title": "B", "description": "Do b.\nCHECKS: true", "estimate": "S", "lines": 90, "touches": ["api/b.py"], "blocked_by": ["bg-a"]},
             {"slug": "bg-pay", "title": "Charge the card", "description": "Do it.\nCHECKS: true", "estimate": "S", "lines": 90, "risk": ["payments"], "touches": ["api/pay.py"], "blocked_by": ["bg-b"]}]}
EOF
OUT=$(MS add $SCR/big.json --dry-run 2>&1)
check "add --dry-run on a Full plan: the lane of every ticket is printed" "$(echo "$OUT" | grep -c '^Ticket lanes: [0-9]* direct, [0-9]* express, [0-9]* full$') $(echo "$OUT" | grep -c '^  full: .*risk flag: payments')" "1 1"
check "add --dry-run on a Full plan: the Express parts are listed, not applied" "$(echo "$OUT" | grep -c '^Lane: full (risk flag: payments)') $(echo "$OUT" | grep -c '^Express parts (safe for Express; add "express_parts": "auto"') $(echo "$OUT" | grep -c '^  xp-bg-a: bg-a, bg-b$') $(echo "$OUT" | grep -c 'not eligible: bg-pay (risk flag: payments)') $(echo "$OUT" | grep -c '^valid: 3 tickets')" "1 1 1 1 1"
MS proposed --drop ext-big >/dev/null 2>&1
python3 -c "import json;p='$SCR/big.json';s=json.load(open(p));s['express_parts']='auto';json.dump(s,open(p,'w'))"
OUT=$(FAKE_BEHAVIOUR=auto MS add $SCR/big.json --review-k 1 2>&1); RC=$?
check "opted in: the plan keeps its plan review, and the reviewer is told the Express parts" "$RC $(echo "$OUT" | grep -c '^--- review: .*ext-big/plan-review.md') $(grep -c '^Express parts: the tickets xp-bg-a each merge' $MR/.maxxfactory/plan/milestones/ext-big/review-input-1.md)" "3 1 1"
MS add $SCR/big.json --approved --by owner --source 'user:"go"' >/dev/null 2>&1
check "approved: the part is one Express ticket in state lanes; the risky ticket is not" "$(J $MR/.maxxfactory/state.json "[x for x in [m for m in d['milestones'] if m['id']=='ext'][0]['additions'] if x['id']=='ext-big'][0]['issues']" | python3 -c "
import json,sys,ast;ids=ast.literal_eval(sys.stdin.read());d=json.load(open('$MR/.maxxfactory/state.json'));print(len(ids), [d['lanes'].get(i) for i in ids])")" "2 ['express', None]"
python3 -c "
import json;json.dump({'project': {'name': 'P'}, 'risk': [], 'milestones': [{'name': 'M1'}], 'tickets': [
 {'slug': 'pa', 'title': 'A', 'milestone': 'M1', 'estimate': 1, 'lines': 50, 'touches': ['a.py']},
 {'slug': 'pb', 'title': 'B', 'milestone': 'M1', 'estimate': 1, 'lines': 50, 'touches': ['b.py'], 'blocked_by': ['pa']}]}, open('$SCR/pt.json', 'w'))"
OUT=$($H/bin/milestone parts $SCR/pt.json --apply 2>&1)
check "milestone parts --apply on a new project's tickets.json: the part is merged in the file" "$? $(echo "$OUT" | grep -c 'pt.json: 2 tickets -> 1') $(J $SCR/pt.json "[(t['slug'], t['express'], t['milestone']) for t in d['tickets']]")" "0 1 [('xp-pa', True, 'M1')]"
SD=$SCR/seed-repo; mkdir -p $SD/.maxxfactory/plan && echo '{"branch": "x", "queue": [], "done": []}' > $SD/.maxxfactory/state.json
cat > $SD/.maxxfactory/plan/tickets.json <<'EOF'
{"project": {"name": "P"}, "milestones": [{"name": "M1 Base"}, {"name": "M2 More"}],
 "tickets": [{"slug": "a", "title": "A", "milestone": "M1 Base", "estimate": 1, "touches": ["src/a.py"]},
             {"slug": "b", "title": "B", "milestone": "M2 More", "estimate": "M", "touches": ["src/b.py"], "blocked_by": ["a"]},
             {"slug": "c", "title": "C", "milestone": "M1 Base", "estimate": 2, "touches": ["src/c.py"]}]}
EOF
echo '{"milestones": {"M1 Base": "l1", "M2 More": "l2"}, "tickets": {"a": {"identifier": "E-1"}, "b": {"identifier": "E-2"}, "c": {"identifier": "E-3"}}}' > $SD/.maxxfactory/plan/tickets.created.json
MAXXFACTORY_REPO=$SD $H/bin/milestone seed $SD/.maxxfactory/plan/tickets.json >/dev/null
check "seed: milestones from tickets.json, stages from blocked_by" "$(J $SD/.maxxfactory/state.json "[(m['id'], m['linear_id'], m['issues']) for m in d['milestones']], d['stages'], d['critical_path']")" "[('m1-base', 'l1', ['E-1', 'E-3']), ('m2-more', 'l2', ['E-2'])] [['E-1', 'E-3'], ['E-2']] ['E-1', 'E-2']"
MAXXFACTORY_REPO=$SD $H/bin/milestone seed $SD/.maxxfactory/plan/tickets.json >/dev/null 2>&1; check "seed: refused once milestones exist" "$?" "1"
# Codex resets and CRITICAL alerts: a roster of its own (two "Codex-like" accounts read from session logs, one xai key),
# the fake reset script (never the real codex-reset), the fake Linear server still running from the milestone tests.
echo "--- auto-reset, stale usage, CRITICAL alerts"
export MAXXFACTORY_CONFIG_DIR=$SCR/cfg4; AC=$SCR/acct; mkdir -p $MAXXFACTORY_CONFIG_DIR/harnesses $AC/a $AC/b $AC/x
cat > "$SCR/fake/fakeacct" <<'EOF'
#!/bin/bash
[ -f "${FAKE_HOME:-$SCR/acct/a}/down" ] && { echo "usage limit reached"; exit 1; }
echo MAXXFACTORY_OK
EOF
chmod +x "$SCR/fake/fakeacct"
python3 - <<'PY'
import json, os
S = os.environ['SCR']; ac = os.path.join(S, 'acct'); cfg = os.environ['MAXXFACTORY_CONFIG_DIR']
# Two Codex-like accounts (vendor openai, so the adapter is named codex: vendor -> CLI) and one xAI account (grok).
for name, extra in (('codex', {'auto_reset': {'window': 'weekly', 'argv': [os.path.join(S, 'fake', 'fake-reset'), '--yes', '--account', '{account}']}}), ('grok', {})):
    json.dump(dict({'name': name, 'binary': 'fakeacct', 'vendor': 'by_model', 'run': {'argv': ['-p', '{prompt}'], 'env': {}, 'output': 'stdout'},
                    'account_env': 'FAKE_HOME', 'account_default': os.path.join(ac, 'a'),
                    'usage': {'kind': 'codex_sessions', 'path': '$FAKE_HOME/sessions', 'windows': {'300min': '5h', '10080min': 'weekly'}},
                    'quota_patterns': ['usage limit']}, **extra), open(os.path.join(cfg, 'harnesses', name + '.json'), 'w'))
m = lambda cli, model, home, vendor, level: {'cli': cli, 'model': model, 'vendor': vendor, 'level': level, 'subscription': 'paid', 'tier': model, 'family': model,
                                               **({'env': {'FAKE_HOME': os.path.join(ac, home)}} if home else {})}
json.dump({'cooldown_minutes': 30, 'timeouts_seconds': {'implement': 60, 'review': 60, 'smoke': 30, 'idle': 60}, 'health': {}, 'changelog': [],
           'models': {'fa-a': m('codex', 'gpt-a', None, 'openai', 1), 'fa-b': m('codex', 'gpt-a', 'b', 'openai', 1), 'fx': m('grok', 'grok-y', 'x', 'xai', 2)}},
          open(os.path.join(cfg, 'models.json'), 'w'))
PY
# SESS <account> <5h %> <weekly %> <minutes ago>: the newest Codex-style rate_limits record of that account.
SESS() { mkdir -p $AC/$1/sessions/2026/11/09; python3 -c "
import json, datetime as d
t = d.datetime.now(d.timezone.utc) - d.timedelta(minutes=$4)
rl = {'primary': {'window_minutes': 300, 'used_percent': $2, 'resets_at': 4070908800}, 'secondary': {'window_minutes': 10080, 'used_percent': $3, 'resets_at': 4070995200}}
print(json.dumps({'timestamp': t.isoformat(), 'type': 'event_msg', 'payload': {'type': 'token_count', 'rate_limits': rl}}))" > $AC/$1/sessions/2026/11/09/r.jsonl; }
CLEAN() { python3 -c "
import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p))
for k in ('health','resets','last_ok'): r[k]={}
r['codex_auto_reset']=True; r.update($1);json.dump(r,open(p,'w'))"; rm -f $SCR/resets.log $AC/*/down; }
NRESET() { [ -f $SCR/resets.log ] && wc -l < $SCR/resets.log | tr -d ' ' || echo 0; }
HEALTH() { python3 -c "import json,os;print(sorted(json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['health']))"; }
AR=$SCR/ar-repo; mkdir -p $AR/.maxxfactory && (cd $AR && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init)
echo "{\"branch\": \"$(git -C $AR branch --show-current)\", \"project_id\": \"proj-1\", \"coordinator\": \"fx\", \"queue\": [\"T-1\"], \"inflight\": {}, \"done\": [], \"per_unit_min\": 60}" > $AR/.maxxfactory/state.json
cd $AR; export MAXXFACTORY_REPO=$AR
APPROVE_PLAN_FALLBACK "$AR"
SESS x 10 10 1
CLEAN '{}'; SESS a 100 50 1; SESS b 10 10 1
$H/bin/run-model usage --apply >/dev/null 2>&1
check "auto-reset: a 5-hour limit alone never claims a reset, the account cools down" "$(NRESET) $(HEALTH)" "0 ['fa-a']"
CLEAN '{}'; SESS a 100 100 1; echo ok > $SCR/reset.mode
U=$($H/bin/run-model usage --apply 2>$SCR/u.err)
check "auto-reset: weekly 100% claims the account's reset once, through the adapter (codex-reset --yes --account)" "$(cat $SCR/resets.log)" "--yes --account default"
check "auto-reset: redeemed, smoke ok, cooldowns cleared, the triggering reading now stale" "$(echo "$U" | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['resets'][0]['result'][:30], d['exhausted_until_reset'], [(s['account'], s['window']) for s in d['stale_readings_skipped']])") $(HEALTH)" "redeemed, smoke ok (fa-a), coo [] [('default', '5h'), ('default', 'weekly')] []"
check "auto-reset: attempt recorded in the roster with the window, time and result" "$(python3 -c "import json,os;r=json.load(open(os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json'))['resets']['codex/default'];print(r['window'], r['window_reset'][:10], bool(r['at']), r['result'][:8])")" "weekly 2099-01-02 True redeemed"
CLEAN '{}'; SESS a 100 100 1; touch $AC/a/down
U=$($H/bin/run-model usage --apply 2>/dev/null); $H/bin/run-model usage --apply >/dev/null 2>&1
check "auto-reset: once per account per weekly window (smoke failed: cooled, no second claim)" "$(NRESET) $(HEALTH) $(echo "$U" | python3 -c "import json,sys;print(json.load(sys.stdin)['resets'][0]['result'][:22])")" "1 ['fa-a'] redeemed, smoke failed"
CLEAN '{"codex_auto_reset": False}'; SESS a 100 100 1
$H/bin/run-model usage --apply >/dev/null 2>&1
check "auto-reset: disabled by models.json codex_auto_reset=false" "$(NRESET) $(HEALTH)" "0 ['fa-a']"
CLEAN '{}'; SESS a 100 100 1; touch $AC/a/down; echo x > $SCR/rb.md
$H/bin/run-model run review $SCR/rb.md $SCR/rb.out --cwd $AR --standalone --role milestone_review --exclude-vendor anthropic --model fa-a >/dev/null 2>&1
check "auto-reset: a run that hits its quota claims the weekly reset too" "$(NRESET) $(cat $SCR/resets.log)" "1 --yes --account default"
# Stale usage: a reading taken before a successful smoke of the account is not re-applied.
CLEAN '{"codex_auto_reset": False}'; SESS a 100 100 30
$H/bin/run-model smoke fa-a >/dev/null
U=$($H/bin/run-model usage --apply 2>$SCR/u.err)
check "stale usage: 100% reading older than a successful smoke is skipped, no cooldown" "$(echo "$U" | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['exhausted_until_reset'], len(d['stale_readings_skipped']))") $(HEALTH) $(grep -c 'stale reading skipped: codex default weekly' $SCR/u.err)" "[] 2 [] 1"
SESS a 100 100 0; sleep 1
check "stale usage: a reading newer than the smoke still applies" "$($H/bin/run-model usage --apply 2>/dev/null >/dev/null; HEALTH)" "['fa-a']"
# CRITICAL: both accounts of the vendor out, no reset available.
CLEAN '{}'; SESS a 100 100 1; SESS b 100 100 1; echo none > $SCR/reset.mode
NU=$(J $SCR/linear.json "len(d['updates'])")
$H/bin/run-model usage --apply >/dev/null 2>$SCR/u.err
check "critical: both resets attempted, none available" "$(NRESET) $(HEALTH)" "2 ['fa-a', 'fa-b']"
check "critical: CRITICAL line on stderr names the vendor and the blocked plan review" "$(grep -c '^CRITICAL: openai out of quota on every account (codex/FAKE_HOME=.*/b, codex/default); blocked pools: milestone_review, plan_review, premortem; earliest reset ' $SCR/u.err)" "1"
check "critical: alerts.jsonl entry (vendor, accounts, reset results, pools, earliest reset)" "$(python3 -c "
import json; a=[json.loads(l) for l in open('$AR/.maxxfactory/alerts.jsonl')]; d=a[0]['details']
print(len(a), a[0]['level'], d['vendor'], len(d['accounts']), sorted(v[:18] for v in d['resets'].values()), d['blocked_pools'], d['earliest_reset'][:10])")" "1 CRITICAL openai 2 ['no reset available', 'no reset available'] ['milestone_review', 'plan_review', 'premortem'] 2099-01-02"
check "critical: one Linear project update titled CRITICAL: openai out of quota" "$(J $SCR/linear.json "len(d['updates']) - $NU, d['updates'][-1]['body'].splitlines()[0]")" "1 CRITICAL: openai out of quota"
$H/bin/run-model usage --apply >/dev/null 2>&1
check "critical: rerun keeps one alert, no second Linear update, no second reset" "$(wc -l < $AR/.maxxfactory/alerts.jsonl | tr -d ' ') $(J $SCR/linear.json "len(d['updates']) - $NU") $(NRESET)" "1 1 2"
check "critical: bin/alert list shows it" "$($H/bin/alert list | grep -c '^CRITICAL: \[.*-openai\] openai out of quota.*ACTIVE')" "1"
AID=$(python3 -c "import json;print(json.loads(open('$AR/.maxxfactory/alerts.jsonl').readline())['id'])")
check "critical: bin/eta prints it first" "$(ETA_LOAD=0 $H/bin/eta | head -1 | cut -d']' -f1)" "CRITICAL: [$AID"
check "critical: a run prints CRITICAL on stderr too" "$(echo x > $SCR/rb.md; $H/bin/run-model run review $SCR/rb.md $SCR/rb.out --cwd $AR --standalone --exclude-vendor anthropic --model fx 2>&1 >/dev/null | grep -c '^CRITICAL: openai')" "1"
python3 -c "import json,os;p=os.environ['MAXXFACTORY_CONFIG_DIR']+'/models.json';r=json.load(open(p));r['health']={};json.dump(r,open(p,'w'))"
$H/bin/run-model alerts >/dev/null 2>&1
check "critical: resolved once a key is back, still listed until acknowledged" "$($H/bin/alert list | grep -c 'resolved')" "1"
$H/bin/alert ack all >/dev/null
check "critical: acknowledged -> gone from alert list and eta" "$($H/bin/alert list | wc -l | tr -d ' ') $(ETA_LOAD=0 $H/bin/eta | grep -c CRITICAL)" "0 0"
# linear issues pages (a nested first:100 overflows Linear's complexity cap). Tidy: empty milestones, empty
# maxxfactory projects, ticket states. Ideas, a milestone with an issue (including only an archived issue),
# and a non-maxxfactory project stay. An MCP-created project and a folded source project are archived.
MR="$MR" python3 - <<'PY'
import json, os
scr = os.environ['SCR']
s = json.load(open(os.path.join(scr, 'linear.json')))
s.setdefault('projects', []).extend([
    {'id': 'proj-old', 'name': 'Old maxxfactory plan'},
    {'id': 'proj-product', 'name': 'Product board'},
    {'id': 'proj-busy', 'name': 'Busy maxxfactory plan'},
    {'id': 'proj-big', 'name': 'Big'},
    {'id': 'proj-arch', 'name': 'Archived issues only'},
    {'id': 'proj-mcp', 'name': 'MCP created'},
    {'id': 'proj-folded-src', 'name': 'Folded source'},
])
s['milestones'].extend([
    {'id': 'ms-gone', 'name': 'Leftover', 'projectId': 'proj-1', 'targetDate': None},
    {'id': 'ms-ideas-empty', 'name': 'Ideas (unscheduled)', 'projectId': 'proj-1', 'targetDate': None},
    {'id': 'ms-keep', 'name': 'Has issues', 'projectId': 'proj-1', 'targetDate': None},
    {'id': 'ms-planned', 'name': 'Planned empty', 'projectId': 'proj-1', 'targetDate': None},
    {'id': 'ms-arch', 'name': 'Archived only', 'projectId': 'proj-1', 'targetDate': None},
])
s['issues'].append({'id': 'i-keep', 'identifier': 'ENG-KEEP', 'title': 'keep', 'projectId': 'proj-1',
                    'projectMilestoneId': 'ms-keep', 'stateId': 'st-todo'})
s['issues'].append({'id': 'i-archms', 'identifier': 'ENG-ARCH', 'title': 'archived in milestone', 'projectId': 'proj-1',
                    'projectMilestoneId': 'ms-arch', 'stateId': 'st-todo', 'archived': True})
s['issues'].append({'id': 'i-archproj', 'identifier': 'ARCH-1', 'title': 'archived only', 'projectId': 'proj-arch',
                    'stateId': 'st-todo', 'archived': True})
s['issues'].append({'id': 'i-busy', 'identifier': 'BUSY-1', 'title': 'busy', 'projectId': 'proj-busy', 'stateId': 'st-todo'})
big = []
for n in range(1, 251):
    big.append({'id': 'big-%d' % n, 'identifier': 'BIG-%d' % n, 'title': 'big %d' % n,
                'projectId': 'proj-big', 'stateId': 'st-backlog'})
s['issues'].extend(big)
s['relations'].append({'issueId': 'big-1', 'relatedIssueId': 'big-2', 'type': 'blocks'})
for k in range(10, 70):
    s['relations'].append({'issueId': 'big-%d' % k, 'relatedIssueId': 'big-3', 'type': 'blocks'})
for ident, sid in (('ENG-1', 'st-backlog'), ('ENG-2', 'st-todo'), ('ENG-4', 'st-todo'), ('ENG-5', 'st-progress')):
    for i in s['issues']:
        if i['identifier'] == ident:
            i['stateId'] = sid
json.dump(s, open(os.path.join(scr, 'linear.json'), 'w'))
st = json.load(open(os.environ['MR'] + '/.maxxfactory/state.json'))
st['milestones'].append({'id': 'planned-empty', 'name': 'Planned empty', 'linear_id': 'ms-planned', 'issues': []})
st['inflight']['ENG-2'] = {}
st.setdefault('done', []).append('ENG-4')
json.dump(st, open(os.environ['MR'] + '/.maxxfactory/state.json', 'w'))
PY
mkdir -p $MR/.maxxfactory/plan/folded $MR/.maxxfactory/plan/busy $MR/.maxxfactory/plan/product $MR/.maxxfactory/plan/mcp $MR/.maxxfactory/plan/folded-src $MR/.maxxfactory/plan/arch
echo '{"project_id": "proj-old", "project_created": true, "tickets": {}}' > $MR/.maxxfactory/plan/folded/tickets.created.json
echo '{"project_id": "proj-busy", "project_created": true, "tickets": {}}' > $MR/.maxxfactory/plan/busy/tickets.created.json
echo '{"project_id": "proj-product", "project_created": false, "tickets": {}}' > $MR/.maxxfactory/plan/product/tickets.created.json
echo '{"project_id": "proj-arch", "project_created": true, "tickets": {}}' > $MR/.maxxfactory/plan/arch/tickets.created.json
# Documented MCP checkpoint (maxxfactory-plan step 7): project_created true, no reserved pending id.
echo '{"project_id": "proj-mcp", "project_url": "https://linear.test/project/proj-mcp", "project_created": true, "milestones": {"MCP": "ms-mcp"}, "tickets": {"a": {"id": "i-mcp", "identifier": "MCP-1", "url": "https://linear.test/MCP-1"}}, "relations": []}' > $MR/.maxxfactory/plan/mcp/tickets.created.json
# Folded into proj-product: creation evidence kept on created_project_id, destination is not archived.
echo '{"project_id": "proj-product", "project_url": "https://linear.test/project/proj-product", "project_created": true, "created_project_id": "proj-folded-src", "milestones": {}, "tickets": {"a": {"id": "i-fold", "identifier": "F-1", "url": "https://linear.test/F-1"}}, "relations": []}' > $MR/.maxxfactory/plan/folded-src/tickets.created.json
$H/bin/linear issues proj-big > $SCR/issues.out 2>$SCR/issues.err; RC=$?
python3 - <<'PY'
import ast, os, sys
scr = os.environ['SCR']
out = open(os.path.join(scr, 'issues.out')).read().splitlines()
def row(prefix):
    return next((l for l in out if l.startswith(prefix)), '')
b3 = row('BIG-3 ')
n3 = len(ast.literal_eval(b3.split('blockedBy=', 1)[1])) if 'blockedBy=' in b3 else -1
err = open(os.path.join(scr, 'issues.err')).read()
open(os.path.join(scr, 'issues.verdict'), 'w').write(
    'ok' if (len(out) == 250 and row('BIG-250') and "['BIG-1']" in row('BIG-2 ') and n3 == 60 and not err)
    else 'bad lines=%s n3=%s err=%r b2=%r' % (len(out), n3, err[:180], row('BIG-2 ')[-90:]))
PY
check "linear issues: 250 issues, relations paged" "$RC $(cat $SCR/issues.verdict)" "0 ok"
CODE=$(python3 - <<'PY'
import json, os, urllib.request, urllib.error
port = open(os.environ['SCR'] + '/linear.port').read().strip()
q = ('query($id:String!,$after:String){project(id:$id){issues(first:100,after:$after){nodes{identifier '
     'inverseRelations(first:100){nodes{type issue{identifier}}}} pageInfo{hasNextPage endCursor}}}}')
req = urllib.request.Request('http://127.0.0.1:%s/graphql' % port, data=json.dumps({'query': q, 'variables': {'id': 'proj-big'}}).encode(),
                             headers={'Content-Type': 'application/json', 'Authorization': 'fake-key'})
try:
    urllib.request.urlopen(req); print('200')
except urllib.error.HTTPError as e:
    print(e.code)
PY
)
check "linear issues: nested first:100 is HTTP 400" "$CODE" "400"
D0=$(NCALLS projectMilestoneDelete); A0=$(NCALLS projectArchive); U0=$(NCALLS issueUpdate)
OUT=$(MS tidy --dry-run 2>&1); RC=$?
check "tidy --dry-run: exit 0, would-lines, no write" "$RC $(echo "$OUT" | grep -c 'would remove empty milestone Leftover') $(echo "$OUT" | grep -c 'would archive project proj-old') $(echo "$OUT" | grep -c 'would ENG-2: Todo -> In Progress') $(echo "$OUT" | grep -c 'would ENG-4: Todo -> Done') $(echo "$OUT" | grep -c 'would ENG-5: In Progress -> Todo') $(echo "$OUT" | grep -c 'would tidy: 1 empty milestone removed, 3 projects archived, 3 states updated') $(echo "$OUT" | grep -c 'would archive project proj-product') $(echo "$OUT" | grep -c 'would archive project proj-busy') $(echo "$OUT" | grep -c 'would archive project proj-arch') $(echo "$OUT" | grep -c 'would archive project proj-mcp') $(echo "$OUT" | grep -c 'would archive project proj-folded-src') $(echo "$OUT" | grep -c 'would remove empty milestone Planned') $(echo "$OUT" | grep -c 'would remove empty milestone Ideas') $(echo "$OUT" | grep -c 'would remove empty milestone Has') $(echo "$OUT" | grep -c 'would remove empty milestone Archived') $(NCALLS projectMilestoneDelete) $(NCALLS projectArchive) $(NCALLS issueUpdate)" "0 1 1 1 1 1 1 0 0 0 1 1 0 0 0 0 $D0 $A0 $U0"
check "tidy --dry-run: store unchanged" "$(J $SCR/linear.json "('Leftover' in [m['name'] for m in d['milestones']]) and ('proj-old' not in d.get('archived', [])) and ([i.get('stateId') for i in d['issues'] if i['identifier']=='ENG-2'][0] == 'st-todo')")" "True"
MS sync >/dev/null; RC=$?
check "sync runs tidy: empty milestone gone, archived-only milestone kept, MCP and folded projects archived, import destination kept" "$RC $(J $SCR/linear.json "' '.join(sorted({m['name'] for m in d['milestones'] if m['name'] in ('Leftover','Ideas (unscheduled)','Has issues','Planned empty','Archived only')}))") $(J $SCR/linear.json "sorted(d.get('archived', []))") $(J $SCR/linear.json "sorted((i['identifier'], i.get('stateId')) for i in d['issues'] if i['identifier'] in ('ENG-1','ENG-2','ENG-4','ENG-5'))")" "0 Archived only Has issues Ideas (unscheduled) Planned empty ['proj-folded-src', 'proj-mcp', 'proj-old'] [('ENG-1', 'st-backlog'), ('ENG-2', 'st-progress'), ('ENG-4', 'st-done'), ('ENG-5', 'st-todo')]"
check "sync project update logs the tidy line" "$(J $SCR/linear.json "sum(1 for u in d['updates'] if 'tidy: 1 empty milestone removed, 3 projects archived, 3 states updated' in u['body'])")" "1"
NUP=$(J $SCR/linear.json "len(d['updates'])")
MS sync >/dev/null; RC=$?
check "unchanged sync keeps the prior tidy line on the same update" "$RC $(J $SCR/linear.json "len(d['updates'])") $(J $SCR/linear.json "sum(1 for u in d['updates'] if 'tidy: 1 empty milestone removed, 3 projects archived, 3 states updated' in u['body'])")" "0 $NUP 1"
python3 -c "import json;p='$SCR/linear.json';s=json.load(open(p));s['milestones'].append({'id':'ms-gone-2','name':'Leftover 2','projectId':'proj-1','targetDate':None});json.dump(s,open(p,'w'))"
MS tidy >/dev/null
check "tidy: deletes the new empty milestone and logs one line" "$(J $SCR/linear.json "'Leftover 2' in [m['name'] for m in d['milestones']]") $(J $SCR/linear.json "d['updates'][-1]['body'].strip()")" "False tidy: 1 empty milestone removed, 0 projects archived, 0 states updated"
unset MAXXFACTORY_REPO
echo "--- pipeline: implement -> rebase -> checks -> one review -> fix, approvals, merge rounds, merge helper"
PLD=$SCR/pl; mkdir -p $PLD
# fake run-model: an implementation round appends to the tracked a.txt; a merge round (<ISSUE>-impl-<n>m<k>) writes the
# resolution from $PLD/resolve.txt, `git add`s it and finishes a rebase left in progress. Every call is logged.
cat > $SCR/fake/fake-rm <<'EOF'
#!/bin/bash
echo "$*" >> "$PLD/rm.log"
OUT=$4; shift 4; while [ $# -gt 0 ]; do case $1 in --cwd) WTD=$2; shift;; --issue) ISS=$2; shift;; esac; shift; done
N=$(basename "$OUT" .md); cd "$WTD"
case "$(cat $PLD/impl.mode 2>/dev/null || echo ok)" in
  fail) echo '{"status": "all_failed", "role": "fix", "tried": ["fk-c:quota"]}'; exit 2;;
esac
if [[ $N =~ -impl-[0-9]+m[0-9]+$ ]]; then
  cp "$PLD/resolve.txt" a.txt; git add a.txt
  if [ -d "$(git rev-parse --git-path rebase-merge)" ]; then GIT_EDITOR=true git -c user.email=t@t -c user.name=t rebase --continue >/dev/null 2>&1; fi
elif [ "$(cat $PLD/impl.mode 2>/dev/null)" != noop ]; then
  echo "impl $N" >> "$(cat $PLD/impl.file 2>/dev/null || echo work-$ISS.txt)"
fi
printf 'STATUS: %s\nNOTES: %s\n' "$(cat $PLD/impl.status 2>/dev/null || echo done)" "need lib/shared.ts" > "$OUT"
[ -f $PLD/impl.needs ] && printf 'NEEDS: %s\n' "$(cat $PLD/impl.needs)" >> "$OUT"
echo "run-model: some stderr line"
echo "{\"model\": \"fk-c\", \"level\": 3, \"status\": \"ok\", \"run_role\": \"fix\", \"issue\": \"$ISS\", \"out\": \"$OUT\"}"
EOF
# fake bin/review: exit code from the head of $PLD/review.rcs (default 0); exit 1 writes a findings file.
cat > $SCR/fake/fake-review <<'EOF'
#!/bin/bash
echo "$1 r$2 POOL=${POOL:-} WT=$WT brief=$(basename $3)" >> "$PLD/review.log"
RC=$(head -1 "$PLD/review.rcs" 2>/dev/null); [ -n "$RC" ] || RC=0; sed -i.bak 1d "$PLD/review.rcs" 2>/dev/null
case $RC in
  0) echo "fk-d: approve -> approve | fine";;
  1) echo "fk-d: changes_required -> changes"; echo "- [fk-d] major a.txt:1 missing newline" > "$MAXXFACTORY_REPO/.maxxfactory/out/$1-findings-$2.md";;
  *) echo "fk-d: error (no verdict)";;
esac
exit $RC
EOF
chmod +x $SCR/fake/fake-rm $SCR/fake/fake-review; export PLD
PR=$SCR/prepo; mkdir -p $PR && cd $PR && git init -q && echo base > a.txt && echo other > b.txt && git add -A && git -c user.email=t@t -c user.name=t commit -qm init
PB=$(git branch --show-current); echo ".maxxfactory/" >> .git/info/exclude; mkdir -p .maxxfactory/tickets
python3 -c "
import json; json.dump({'branch': '$PB', 'worktrees_dir': '$SCR/prepo-wt', 'checks': ['test ! -e FAILCHECK'], 'inflight': {}, 'done': [], 'queue': [],
  'milestones': [{'id': 'm1', 'name': 'First', 'issues': ['P-1', 'P-2']}, {'id': 'm2', 'name': 'Second', 'issues': ['P-3', 'P-4', 'P-5']}],
  'pipeline': {'max_rounds': 4, 'review_retries': 1}}, open('.maxxfactory/state.json', 'w'))"
for t in P-1 P-2 P-3 P-4 P-5; do printf '# %s title\n\nDo it.\n\n**Acceptance**\n- works\n' $t > .maxxfactory/tickets/$t.md; git worktree add -q -b maxxfactory/$t $SCR/prepo-wt/$t HEAD; done
export MAXXFACTORY_REPO=$PR PIPELINE_SYNC=1 PIPELINE_RUN_MODEL=$SCR/fake/fake-rm PIPELINE_REVIEW=$SCR/fake/fake-review
PL=$H/bin/pipeline; TICK() { $PL run --once >> $PLD/ticks.log 2>&1; }
ST() { $H/bin/state get inflight.$1 | python3 -c "import json,sys;v=json.load(sys.stdin);print(v['round'], v['stage']) if v else print('gone')"; }
O=$PR/.maxxfactory/out; W1=$SCR/prepo-wt/P-1
python3 -c "import json;p='$SCR/linear.json';s=json.load(open(p));s['issues'].append({'id':'p1','identifier':'P-1','title':'P-1','projectId':'proj-1','stateId':'st-backlog'});json.dump(s,open(p,'w'))"
$PL start P-1 >/dev/null; check "start: round 1 dispatched as <ISSUE>-impl-1, Tier 3 role (no --role fix)" "$(ST P-1) $(tail -1 $PLD/rm.log | grep -c 'P-1-impl-1.md --cwd .* --issue P-1$')" "1 implement 1"
check "start: Linear state In Progress" "$(J $SCR/linear.json "[i.get('stateId') for i in d['issues'] if i['identifier']=='P-1'][0]")" "st-progress"
$PL start P-1 >/dev/null 2>&1; check "start refuses a ticket already in flight" "$?" "1"
$H/bin/state set inflight.P-1.pool '"review_high"' >/dev/null
echo 1 > $PLD/review.rcs; TICK
check "implement ok -> rebase -> checks pass -> review ran (per-ticket pool, worktree)" "$(ST P-1) $(grep -c '^@@pipeline CHECK_OK' $PR/.maxxfactory/pipeline/P-1-1.check) $(tail -1 $PLD/review.log | grep -c "P-1 r1 POOL=review_high WT=$W1 brief=P-1-review-1.md")" "1 review 1 1"
TICK
check "review asks for changes -> fix round 2 (--role fix, brief <ISSUE>-impl-2.md)" "$(ST P-1) $(tail -1 $PLD/rm.log | grep -c 'briefs/P-1-impl-2.md .*--role fix')" "2 implement 1"
check "the fix brief carries the findings and the checks rule" "$(grep -c 'missing newline' $PR/.maxxfactory/briefs/P-1-impl-2.md) $(grep -c 'run the full checks (`test ! -e FAILCHECK`) and make them pass; a round with failing checks is rejected' $PR/.maxxfactory/briefs/P-1-impl-2.md)" "1 1"
touch $W1/FAILCHECK; TICK; TICK
check "checks fail -> no review, fix round 3 with the check output" "$(ST P-1) $(wc -l < $PLD/review.log | tr -d ' ') $(grep -c 'The project checks failed (rc=1 `test ! -e FAILCHECK`)' $O/P-1-fix-3.md)" "3 implement 1 1"
rm $W1/FAILCHECK; printf '2\n0\n' > $PLD/review.rcs; TICK; TICK
check "no verdict -> the review again, review only (no second check run)" "$(ST P-1) $(grep -c 'review-only' $PR/.maxxfactory/pipeline/P-1-3.check) $(grep -c '^@@pipeline CHECK ' $PR/.maxxfactory/pipeline/P-1-3.check)" "3 review 1 0"
TICK
check "approve -> approved.txt <ISSUE> r<round>, stage approved" "$(ST P-1) $(cat $PR/.maxxfactory/pipeline/approved.txt)" "3 approved P-1 r3"
check "wait-approval prints approved.txt at once" "$($PL wait-approval --interval 0.1)" "P-1 r3"
echo "- [coordinator] rename x" > $PLD/coord.md; $PL fix P-1 $PLD/coord.md >/dev/null
check "coordinator fix: next round dispatched, approval withdrawn" "$(ST P-1) $(wc -c < $PR/.maxxfactory/pipeline/approved.txt | tr -d ' ')" "4 implement 0"
printf '2\n2\n' > $PLD/review.rcs; TICK; TICK; TICK
check "no verdict again past review_retries -> stuck, attention.txt, CRITICAL alert" "$(ST P-1) $(grep -c '^P-1 r4 stuck: no review verdict' $PR/.maxxfactory/pipeline/attention.txt) $($H/bin/alert list | grep -c 'P-1 round 4 stuck in review')" "4 stuck 1 1"
check "wait-approval wakes on attention" "$($PL wait-approval --interval 0.1 | grep -c '^ATTENTION: P-1 r4 stuck')" "1"
echo 1 > $PLD/review.rcs; $PL retry P-1 >/dev/null; TICK
check "retry -> review again; changes at max_rounds -> triage, never a round 5 by itself" "$(ST P-1) $(grep -c '^P-1 r4 triage' $PR/.maxxfactory/pipeline/attention.txt) $($H/bin/alert list | grep -c 'P-1 round 4 stuck.*resolved')" "4 triage 1 1"
$PL fix P-1 $PLD/coord.md >/dev/null; TICK; TICK
check "coordinator fix after triage -> round 5 approved, attention cleared" "$(ST P-1) $(cat $PR/.maxxfactory/pipeline/approved.txt) $(wc -c < $PR/.maxxfactory/pipeline/attention.txt | tr -d ' ')" "5 approved P-1 r5 0"
$H/bin/alert ack all >/dev/null
# P-2: the project branch moved on the same lines while round 1 ran: rebase conflict -> merge-only round
echo a.txt > $PLD/impl.file; $PL start P-2 >/dev/null; rm $PLD/impl.file; echo main-change >> a.txt; git -c user.email=t@t -c user.name=t commit -qam "main moved"
printf 'base\nmain-change\nimpl P-2-impl-1\n' > $PLD/resolve.txt; TICK
check "rebase conflict -> merge round (same round, <ISSUE>-impl-1m1, --no-escalate), rebase left in progress named in the brief, no stash entry" "$(ST P-2) $(tail -1 $PLD/rm.log | grep -c 'briefs/P-2-impl-1m1.md .*--role fix --no-escalate') $(grep -c 'MERGE-ONLY ROUND' $PR/.maxxfactory/briefs/P-2-impl-1m1.md) $(grep -c 'left in progress' $PR/.maxxfactory/briefs/P-2-impl-1m1.md) $(git -C $PR stash list | wc -l | tr -d ' ')" "1 merge 1 1 1 0"
TICK; TICK
check "merge round done -> checks + review -> approved" "$(ST P-2) $(grep -c '^P-2 r1$' $PR/.maxxfactory/pipeline/approved.txt)" "1 approved 1"
STATUS=$($PL status)
check "status: one line per in-flight ticket (issue, milestone, round, stage, model with tier, minutes)" "$(echo "$STATUS" | grep -cE '^P-1 +m1 +r5 +approved +fk-c \(T[0-9?]\) +[0-9]+ min$') $(echo "$STATUS" | grep -cE '^P-2 +m1 +r1 +approved ')" "1 1"
check "status: then the ETA bars of every milestone, and the REPLAN lines of eta" "$(echo "$STATUS" | grep -cE '^(First|Second) +\[') $(echo "$STATUS" | grep -c '^REPLAN:')" "2 $($H/bin/eta | grep -c '^REPLAN:')"
# merge helper: P-2 (clean: uncommitted work only) and P-1 (two commits of its own + uncommitted work: squashed)
N0=$(git rev-list --count HEAD); OUT=$($PL merge P-2 "feat: two" "body" 2>&1)
check "merge (uncommitted only): one commit, ticket done, approval consumed" "$? $(($(git rev-list --count HEAD) - N0)) $(git log -1 --format=%s) $(ST P-2) $(grep -c P-2 $PR/.maxxfactory/pipeline/approved.txt) $($H/bin/state get done | grep -c P-2)" "0 1 feat: two [P-2] gone 0 1"
cd $W1 && echo c1 > c1.txt && git add c1.txt && git -c user.email=t@t -c user.name=t commit -qm "own 1" && echo c2 > c2.txt && git add c2.txt && git -c user.email=t@t -c user.name=t commit -qm "own 2" && echo c3 > c3.txt; cd $PR
N0=$(git rev-list --count HEAD); OUT=$($PL merge P-1 "feat: one" "body" 2>&1)
check "merge squashes two own commits + uncommitted work into one commit on the branch" "$? $(($(git rev-list --count HEAD) - N0)) $(git show --stat --format= HEAD | grep -c 'c[123].txt\|work-P-1.txt') $(test -d $W1 && echo kept || echo removed)" "0 1 4 removed"
# P-3: a worktree left diverged by a finish whose cherry-pick conflicted (own commit) + a later fix; the branch moved
W3=$SCR/prepo-wt/P-3; $H/bin/state set inflight.P-3 "{\"wt\": \"$W3\", \"round\": 2, \"stage\": \"approved\"}" >/dev/null
cd $W3 && echo t3 > t3.txt && git add t3.txt && git -c user.email=t@t -c user.name=t commit -qm "feat: three [P-3]" && echo fix3 > fix3.txt; cd $PR
echo other2 >> b.txt; git -c user.email=t@t -c user.name=t commit -qam "main moved again"
N0=$(git rev-list --count HEAD); OUT=$($PL merge P-3 "feat: three" "body" 2>&1)
check "merge of a diverged worktree: rebased, squashed, one commit with the fix" "$? $(($(git rev-list --count HEAD) - N0)) $(git show --stat --format= HEAD | grep -c 't3.txt\|fix3.txt')" "0 1 2"
# P-4: own commit on the same line as the branch: the rebase is left in progress and a merge round resolves it
W4=$SCR/prepo-wt/P-4; $H/bin/state set inflight.P-4 "{\"wt\": \"$W4\", \"round\": 1, \"stage\": \"approved\"}" >/dev/null
cd $W4 && echo p4 >> a.txt && git -c user.email=t@t -c user.name=t commit -qam "p4" && echo u4 > u4.txt; cd $PR
echo 'P-4 r1' >> $PR/.maxxfactory/pipeline/approved.txt
cp a.txt $PLD/resolve.txt; echo p4 >> $PLD/resolve.txt; OUT=$($PL merge P-4 "feat: four" "body" 2>&1); RC=$?
check "merge with a conflicting own commit: exit 3, approval withdrawn, merge round dispatched" "$RC $(echo "$OUT" | grep -c '^REBASE-CONFLICT P-4') $(grep -c P-4 $PR/.maxxfactory/pipeline/approved.txt) $(tail -1 $PLD/rm.log | grep -c 'P-4-impl-1m1.md .*--no-escalate')" "3 1 0 1"
check "the merge round finished the rebase; the uncommitted work rides on top as the wip commit" "$(ST P-4) $(cd $W4 && git rev-list --count $PB..HEAD) $(test -f $W4/u4.txt && echo u4) $(cd $W4 && git log --format=%s | grep -c maxxfactory-wip)" "1 merge 2 u4 1"
TICK; TICK
check "then checks + review -> approved again" "$(ST P-4) $(grep -c '^P-4 r1$' $PR/.maxxfactory/pipeline/approved.txt)" "1 approved 1"
N0=$(git rev-list --count HEAD); OUT=$($PL merge P-4 "feat: four" "body" 2>&1)
check "merge of the resolved ticket: one commit" "$? $(($(git rev-list --count HEAD) - N0)) $(tail -1 a.txt) $(test -f u4.txt && echo u4)" "0 1 p4 u4"
# P-5: a run that died without a result (machine asleep, session killed) is dispatched again; a failed one is bounded
W5=$SCR/prepo-wt/P-5; $H/bin/mkbrief impl P-5 1 .maxxfactory/tickets/P-5.md >/dev/null
$H/bin/state set inflight.P-5 "{\"wt\": \"$W5\", \"round\": 1, \"stage\": \"implement\", \"stage_at\": \"2020-01-01T00:00:00+00:00\"}" >/dev/null
echo "run-model: started" > $O/P-5-impl-1.json; echo fail > $PLD/impl.mode; TICK
check "dead run (no result, no process) -> dispatched again, counted" "$(grep -c 'P-5-impl-1.md' $PLD/rm.log) $($H/bin/state get inflight.P-5.tries)" "1 1"
$H/bin/state set inflight.P-5.tries 3 >/dev/null; touch -t 202001010000 $O/P-5-impl-1.json; TICK
check "failed run past impl_retries -> stuck" "$(ST P-5)" "1 stuck"
rm -f $PLD/impl.mode; $H/bin/alert ack all >/dev/null 2>&1
# rebase-wt alone: own commits + uncommitted + untracked work, the branch moved elsewhere
git worktree add -q -b maxxfactory/R-1 $SCR/prepo-wt/R-1 HEAD~1; WR=$SCR/prepo-wt/R-1
cd $WR && echo r1 > r1.txt && git add r1.txt && git -c user.email=t@t -c user.name=t commit -qm "r1" && echo dirty >> b.txt && echo new > untracked.txt
$H/bin/rebase-wt $WR $PB >/dev/null; RC=$?
check "rebase-wt with own commits: rebased onto the branch, uncommitted and untracked work kept as is, no wip commit" "$RC $(git rev-list --count $PB..HEAD) $(git merge-base --is-ancestor $PB HEAD && echo on-branch) $(git status --short | tr '\n' ' ')$(git log --format=%s | grep -c maxxfactory-wip)" "0 1 on-branch  M b.txt ?? untracked.txt 0"
cd $PR; echo clash > r1.txt; git add r1.txt; git -c user.email=t@t -c user.name=t commit -qm "clash"; cd $WR
OUT=$($H/bin/rebase-wt $WR $PB); RC=$?
check "rebase-wt conflict on own commits: exit 3, rebase left in progress" "$RC $(echo "$OUT" | grep -c 'left in progress') $(test -d "$(git rev-parse --git-path rebase-merge)" && echo in-progress)" "3 1 in-progress"
OUT=$($H/bin/rebase-wt $WR $PB); RC=$?
check "rebase-wt again: reports the rebase in progress, touches nothing" "$RC $(echo "$OUT" | grep -c 'is in progress') $(test -d "$(git rev-parse --git-path rebase-merge)" && echo in-progress)" "3 1 in-progress"
git rebase --abort >/dev/null 2>&1; cd $PR
# the real mode: run-model and the check + review job run detached, the loop only polls their files
unset PIPELINE_SYNC; printf '# P-6\n\nDo it.\n' > .maxxfactory/tickets/P-6.md; git worktree add -q -b maxxfactory/P-6 $SCR/prepo-wt/P-6 HEAD
$PL start P-6 >/dev/null; for i in $(seq 1 80); do TICK; [ "$(ST P-6)" = "1 approved" ] && break; sleep 0.25; done
check "detached mode: run and check + review job in the background, polled to approval" "$(ST P-6)" "1 approved"
$PL run --interval 30 > $PLD/run.out 2>&1 & RP=$!; sleep 1
$PL run --once >/dev/null 2>&1; check "one loop per project (lock)" "$?" "1"
kill $RP; wait $RP 2>/dev/null
check "the loop prints a tick line per pass (keeps bgrun's idle watchdog quiet)" "$(grep -c '^tick ' $PLD/run.out)" "1"
export PIPELINE_SYNC=1; printf '# P-7\n\nDo it.\n' > .maxxfactory/tickets/P-7.md; git worktree add -q -b maxxfactory/P-7 $SCR/prepo-wt/P-7 HEAD
$H/bin/state set pipeline.max_jobs 0 >/dev/null; $PL start P-7 >/dev/null; TICK
check "no free check slot (max_jobs): the ticket waits in rebase, status says so" "$(ST P-7) $($PL status | grep -c '^P-7 .* rebase (check slot) ')" "1 rebase 1"
$H/bin/state set pipeline.max_jobs 3 >/dev/null; TICK
check "a slot frees up: checks + review run" "$(ST P-7)" "1 review"
printf '# P-warn\n\nDo it.\n\n**Acceptance**\n- works\n' > .maxxfactory/tickets/P-warn.md
git worktree add -q -b maxxfactory/P-warn $SCR/prepo-wt/P-warn HEAD
OUT=$($PL start P-warn 2>&1); RC=$?
check "start: Linear failure warns and does not block" "$RC $(echo "$OUT" | grep -c 'WARNING Linear state') $(ST P-warn)" "0 1 1 implement"
# free space: below the floor nothing new starts, running work is never killed, the hold lifts by itself
$H/bin/state set pipeline.min_free_gb 1000000000 >/dev/null; $H/bin/state set pipeline.min_free_percent 100 >/dev/null
S0=$(ST P-warn); N0=$(wc -l < $PLD/rm.log | tr -d ' '); TICK
check "free space below the floor: the pass advances no ticket and starts no run; HOLD line under RUN; CRITICAL alert" "$(ST P-warn) $(wc -l < $PLD/rm.log | tr -d ' ') $($PL status | sed -n 2p | grep -c '^HOLD: free space low on ') $($H/bin/alert list | grep -c 'free space low')" "$S0 $N0 1 1"
printf '# P-hold\n\nDo it.\n' > .maxxfactory/tickets/P-hold.md; git worktree add -q -b maxxfactory/P-hold $SCR/prepo-wt/P-hold HEAD
OUT=$($PL start P-hold 2>&1); RC=$?
check "pipeline start refuses while space is low" "$RC $(echo "$OUT" | grep -c '^pipeline start: HOLD: free space low') $(ST P-hold)" "1 1 gone"
: > $PR/.maxxfactory/pipeline/approved.txt; : > $PR/.maxxfactory/pipeline/attention.txt
check "wait-approval wakes on a hold that began during the wait" "$(timeout 30 $PL wait-approval --interval 1 --tick 20 | grep -c '^HOLD: free space low')" "1"
# machine sweep: started by the hold (no size limit), then only when due; the clock is shared by every project
printf 'import sys; open("%s", "a").write(" ".join(sys.argv[1:]) + "\\n")\n' $PLD/sweep.log > $SCR/fake/fake-sweep
SWT() { MAXXFACTORY_SWEEP=on PIPELINE_SWEEP=$SCR/fake/fake-sweep TICK; }
rm -f $PLD/sweep.log $MAXXFACTORY_CONFIG_DIR/sweep.json; SWT
check "free space below the floor starts a sweep without the size limit" "$(cat $PLD/sweep.log)" "--apply --due 1.0 --low"
echo '{}' > $MAXXFACTORY_CONFIG_DIR/sweep.json; SWT
check "a hold sweeps at most once an hour" "$(grep -c . $PLD/sweep.log)" "1"
$H/bin/state set pipeline.min_free_gb 0 >/dev/null; TICK
check "space back: hold lifted, alert resolved, the ticket moves on" "$(ST P-warn | cut -d' ' -f2) $($PL status | grep -c '^HOLD:') $($H/bin/alert list | grep 'free space low' | grep -c resolved)" "review 0 1"
$H/bin/state del pipeline.min_free_gb >/dev/null; $H/bin/state del pipeline.min_free_percent >/dev/null; $H/bin/alert ack all >/dev/null 2>&1
check "the default floor: min(10 GB, 20% of the size) per filesystem, the temporary directory included" "$(python3 -c "
import sys,tempfile;sys.path.insert(0,'$H/bin');import maxxfactory_lib as l
print(l.SPACE_DEFAULTS, tempfile.gettempdir() in l.space_paths('$PR'), '/tmp' in l.space_paths('$PR'))")" "{'min_free_gb': 10, 'min_free_percent': 20} True True"
rm -f $PLD/sweep.log $MAXXFACTORY_CONFIG_DIR/sweep.json; SWT; echo '{}' > $MAXXFACTORY_CONFIG_DIR/sweep.json; SWT
check "the pipeline sweeps the machine once per sweep_hours" "$(cat $PLD/sweep.log)" "--apply --due 24.0"
rm -f $PLD/sweep.log $MAXXFACTORY_CONFIG_DIR/sweep.json; $H/bin/state set pipeline.sweep_hours 0 >/dev/null; SWT
check "sweep_hours 0 turns the sweep off" "$([ -e $PLD/sweep.log ] && echo swept || echo off)" "off"
$H/bin/state del pipeline.sweep_hours >/dev/null
echo "--- pipeline: blockers on start, dead rounds, two-level checks, converging reviews, auto start and merge"
QT() { printf '# %s title\n\nDo it.\n\nTouches: `%s`, `tests/`\n\n**Acceptance**\n- works\n' $1 $2 > .maxxfactory/tickets/$1.md; }
$H/bin/state set inflight '{}' >/dev/null; : > $PR/.maxxfactory/pipeline/approved.txt; rm -f $PLD/review.rcs
for q in Q-1 Q-2 Q-3 Q-4 Q-5; do QT $q src/$q.ts; git worktree add -q -b maxxfactory/$q $SCR/prepo-wt/$q HEAD; done
$H/bin/state set blockers '{"Q-2": ["Q-9"]}' >/dev/null
OUT=$($PL start Q-2 2>&1); RC=$?
check "start refuses a ticket whose blockers are not merged" "$RC $(echo "$OUT" | grep -c 'blocked by Q-9')" "1 1"
$H/bin/state set blockers '{}' >/dev/null
echo blocked > $PLD/impl.status; $PL start Q-1 >/dev/null 2>&1; TICK; rm $PLD/impl.status
check "implementer STATUS: blocked -> triage at once, no checks, no review" "$(ST Q-1) $(grep -c '^Q-1 r1 triage: implementer blocked in round 1: need lib/shared.ts' $PR/.maxxfactory/pipeline/attention.txt) $(test -e $PR/.maxxfactory/pipeline/Q-1-1.check && echo checked || echo none)" "1 triage 1 none"
echo noop > $PLD/impl.mode; $PL start Q-2 >/dev/null 2>&1; TICK
check "empty diff -> the same round again one tier up (--role escalate)" "$(ST Q-2) $(tail -1 $PLD/rm.log | grep -c 'Q-2-impl-1.md .*--role escalate')" "1 implement 1"
TICK; rm $PLD/impl.mode
check "empty diff twice -> triage" "$(ST Q-2) $(grep -c '^Q-2 r1 triage: round 1 changed nothing twice' $PR/.maxxfactory/pipeline/attention.txt)" "1 triage 1"
QT Q-10 src/Q-10.ts; git worktree add -q -b maxxfactory/Q-10 $SCR/prepo-wt/Q-10 HEAD; $PL start Q-10 >/dev/null 2>&1
echo 1 > $PLD/review.rcs; TICK; echo noop > $PLD/impl.mode; TICK; TICK; rm -f $PLD/impl.mode $PLD/review.rcs
check "a fix round that changed nothing but reports done on a tree with work -> checks and review, not triage" "$(ST Q-10)" "2 review"
$H/bin/state del inflight.Q-10 >/dev/null
W5Q=$SCR/prepo-wt/Q-5; echo q5 > $W5Q/q5.txt
$H/bin/state set inflight.Q-5 "{\"wt\": \"$W5Q\", \"round\": 1, \"stage\": \"review\", \"stage_at\": \"2020-01-01T00:00:00+00:00\"}" >/dev/null
printf '@@pipeline START x\n@@pipeline CHECK_OK\n@@pipeline REVIEW_RC 1\n@@pipeline DONE\n' > $PR/.maxxfactory/pipeline/Q-5-1.check
echo "- [fk-d] major q5.txt:1 wrong" > $O/Q-5-findings-1.md; echo noop > $PLD/impl.mode; echo partial > $PLD/impl.status; TICK; TICK
check "fix round that changes nothing and does not claim done (tree already dirty) -> again one tier up" "$(ST Q-5) $(tail -1 $PLD/rm.log | grep -c 'Q-5-impl-2.md .*--role escalate')" "2 implement 1"
TICK; rm $PLD/impl.mode $PLD/impl.status
check "fix round empty twice -> triage" "$(ST Q-5)" "2 triage"
$H/bin/state del inflight.Q-5 >/dev/null; rm -f $W5Q/q5.txt
$H/bin/state set checks_fast '["test ! -e FASTFAIL"]' >/dev/null; $H/bin/state set checks '["test ! -e FULLFAIL"]' >/dev/null
$H/bin/state set pipeline.final_per_ticket true >/dev/null  # opt-in: the full suite once per approved ticket (default since 2026-12-17: once per release)
W3Q=$SCR/prepo-wt/Q-3; $PL start Q-3 >/dev/null 2>&1
check "two-level checks: the implementer brief names the fast checks and leaves the full suite to the pipeline" "$(grep -c 'test ! -e FASTFAIL (fast checks; the pipeline runs the full suite `test ! -e FULLFAIL`' $PR/.maxxfactory/briefs/Q-3-impl-1.md)" "1"
touch $W3Q/FULLFAIL; echo 0 > $PLD/review.rcs; TICK; TICK
check "fast checks then review; approve -> stage final (full checks), not approved yet" "$(ST Q-3) $(grep -c '^@@pipeline CHECK test ! -e FASTFAIL' $PR/.maxxfactory/pipeline/Q-3-1.check) $(grep -c Q-3 $PR/.maxxfactory/pipeline/approved.txt)" "1 final 1 0"
TICK; TICK
check "full checks fail -> fix round 2 with their output" "$(ST Q-3) $(grep -c 'checks failed (rc=1 .test ! -e FULLFAIL.)' $O/Q-3-fix-2.md) $(grep -c 'run the failing' $O/Q-3-fix-2.md)" "2 implement 1 1"
rm $W3Q/FULLFAIL; echo 0 > $PLD/review.rcs; TICK; TICK; TICK; TICK
check "full checks pass -> approved" "$(ST Q-3) $(grep -c '^Q-3 r2$' $PR/.maxxfactory/pipeline/approved.txt) $(grep -c '^@@pipeline CHECK test ! -e FULLFAIL' $PR/.maxxfactory/pipeline/Q-3-2.final)" "2 approved 1 1"
# Rule (2026-12-17): by default a ticket never runs the full suite: approved on its fast checks; check times recorded
$H/bin/state set pipeline.final_per_ticket false >/dev/null; QT Q-13 src/Q-13.ts; printf 'CHECKS_FAST: sleep 1 && test ! -e FASTFAIL\n' >> .maxxfactory/tickets/Q-13.md
W13=$SCR/prepo-wt/Q-13; git worktree add -q -b maxxfactory/Q-13 $W13 HEAD; $PL start Q-13 >/dev/null 2>&1; touch $W13/FULLFAIL; echo 0 > $PLD/review.rcs; TICK; TICK; TICK
check "default: fast checks + review -> approved, no full-suite run per ticket; brief says once per release" "$(ST Q-13) $(grep -c '^Q-13 r1$' $PR/.maxxfactory/pipeline/approved.txt) $(test -e $PR/.maxxfactory/pipeline/Q-13-1.final && echo final || echo nofinal) $(grep -c 'once per release, never per ticket' $PR/.maxxfactory/briefs/Q-13-impl-1.md)" "1 approved 1 nofinal 1"
check "check durations recorded: CHECK_TIME mark and pipeline/timings.jsonl" "$(grep -c '^@@pipeline CHECK_TIME [0-9]* sleep 1' $PR/.maxxfactory/pipeline/Q-13-1.check) $(grep -c '\"ticket\": \"Q-13\"' $PR/.maxxfactory/pipeline/timings.jsonl)" "1 1"
$H/bin/state set pipeline.ticket_check_budget_minutes 0 >/dev/null
check "a ticket over its check budget gets a SLOW line in pipeline status" "$($PL status | grep -c '^SLOW: Q-13 r1 checks took')" "1"
$H/bin/state set pipeline.ticket_check_budget_minutes 10 >/dev/null; $H/bin/state del inflight.Q-13 >/dev/null; rm -f $W13/FULLFAIL
grep -v '^Q-13 ' $PR/.maxxfactory/pipeline/approved.txt > $SCR/appr.tmp; cat $SCR/appr.tmp > $PR/.maxxfactory/pipeline/approved.txt
$H/bin/state del checks_fast >/dev/null
W4Q=$SCR/prepo-wt/Q-4; echo q4 > $W4Q/q4.txt
$H/bin/state set inflight.Q-4 "{\"wt\": \"$W4Q\", \"round\": 4, \"stage\": \"review\", \"stage_at\": \"2020-01-01T00:00:00+00:00\", \"nfind\": 3}" >/dev/null
printf '@@pipeline START x\n@@pipeline CHECK_OK\n@@pipeline REVIEW_RC 1\n@@pipeline DONE\n' > $PR/.maxxfactory/pipeline/Q-4-4.check
echo "- [fk-d] major a.txt:1 one left" > $O/Q-4-findings-4.md; TICK
check "past max_rounds, fewer findings than last review -> round 5 by itself (converging)" "$(ST Q-4) $(grep -c 'Q-4 r4: 1 findings (was 3): converging' $PR/.maxxfactory/pipeline/pipeline.log)" "5 implement 1"
$H/bin/state set inflight.Q-4.round 5 >/dev/null; $H/bin/state set inflight.Q-4.stage '"review"' >/dev/null; $H/bin/state set inflight.Q-4.nfind 1 >/dev/null
printf '@@pipeline START x\n@@pipeline CHECK_OK\n@@pipeline REVIEW_RC 1\n@@pipeline DONE\n' > $PR/.maxxfactory/pipeline/Q-4-5.check
printf -- '- [fk-d] major a.txt:1 one\n- [fk-d] major a.txt:2 two\n' > $O/Q-4-findings-5.md; TICK
check "not converging (more findings) -> triage" "$(ST Q-4)" "5 triage"
$H/bin/state set pipeline.auto_merge true >/dev/null
N0=$(git rev-list --count HEAD); TICK
check "auto_merge: an approved ticket is merged by the loop, logged in merged.txt" "$(ST Q-3) $(($(git rev-list --count HEAD) - N0)) $(git log -1 --format=%s) $(grep -c ' Q-3 r2 ' $PR/.maxxfactory/pipeline/merged.txt)" "gone 1 feat: title [Q-3] 1"
for q in Q-6 Q-7 Q-8; do QT $q src/shared.ts; done; QT Q-9 src/Q-9.ts
NIN=$($H/bin/state get inflight | python3 -c "import json,sys;print(len(json.load(sys.stdin)))")
$H/bin/state set queue '["Q-6", "Q-7", "Q-8", "Q-9", "Q-5"]' >/dev/null; $H/bin/state set blockers '{"Q-8": ["Q-6"]}' >/dev/null
$H/bin/state set pipeline.setup '"touch SETUP_RAN"' >/dev/null; $H/bin/state set pipeline.target_inflight $((NIN + 2)) >/dev/null
$H/bin/state set pipeline.auto_start true >/dev/null; TICK
check "auto_start: queue order, blocked and overlapping Touches skipped, setup ran, up to target_inflight" "$(ST Q-6) $(test -f $SCR/prepo-wt/Q-6/SETUP_RAN && echo setup) $(ST Q-7) $(ST Q-8) $(ST Q-9) $(ST Q-5)" "1 implement setup gone gone 1 implement gone"
check "a round that changed files outside Touches goes on, and the pipeline logs them" "$(grep -c 'Q-3 r1: outside Touches: .*work-Q-3.txt' $PR/.maxxfactory/pipeline/pipeline.log)" "1"
check "implementer brief: stop on a file outside Touches, name it on NEEDS" "$(grep -c 'cannot be done inside its' $PR/.maxxfactory/briefs/Q-3-impl-1.md) $(grep -c '^NEEDS:' $PR/.maxxfactory/briefs/Q-3-impl-1.md)" "1 1"
echo x > $SCR/prepo-wt/Q-9/shared-util.ts; QT Q-11 shared-util.ts; QT Q-12 src/Q-12.ts
$H/bin/state set queue '["Q-11", "Q-12"]' >/dev/null; $H/bin/state set pipeline.target_inflight $((NIN + 3)) >/dev/null; TICK
check "auto_start: a file an in-flight ticket changed outside its Touches keeps a queued ticket on that file waiting" "$(ST Q-11) $(ST Q-12)" "gone 1 implement"
$H/bin/state set pipeline.auto_start false >/dev/null; $H/bin/state set pipeline.auto_merge false >/dev/null
for q in G-1 G-2 G-3 G-4; do QT $q src/$q.ts; git worktree add -q -b maxxfactory/$q $SCR/prepo-wt/$q HEAD; done
printf 'Do not touch: `lib/frozen.ts`\n' >> .maxxfactory/tickets/G-3.md; $H/bin/state set pipeline.reserved_paths '"(^|/)package\\.json$"' >/dev/null
echo blocked > $PLD/impl.status
echo '`lib/free.ts`' > $PLD/impl.needs; $PL start G-1 >/dev/null 2>&1; TICK
check "blocked on a free file: granted by the loop, Touches widened, round 2 dispatched, no triage" "$(ST G-1) $(grep -c 'G-1 r1: implementer blocked on files -> granted `lib/free.ts`' $PR/.maxxfactory/pipeline/pipeline.log) $(grep -c '^Touches: `src/G-1.ts`, `tests/`, `lib/free.ts`' .maxxfactory/tickets/G-1.md) $(grep -c 'Pipeline grant (round 1' .maxxfactory/tickets/G-1.md)" "2 implement 1 1 1"
echo '`lib/more.ts`' > $PLD/impl.needs; $H/bin/state set pipeline.max_grants 1 >/dev/null; TICK; $H/bin/state del pipeline.max_grants >/dev/null
check "max_grants per ticket, then triage" "$(ST G-1) $(grep -c 'max_grants 1 reached' $PR/.maxxfactory/pipeline/attention.txt)" "2 triage 1"
echo '`src/G-1.ts`' > $PLD/impl.needs; $PL start G-2 >/dev/null 2>&1; TICK
check "blocked on a file another in-flight ticket claims -> triage with the reason" "$(ST G-2) $(grep -c '^G-2 r1 triage: implementer blocked in round 1: (files not granted: claimed by G-1 in flight)' $PR/.maxxfactory/pipeline/attention.txt)" "1 triage 1"
echo '`lib/frozen.ts`' > $PLD/impl.needs; $PL start G-3 >/dev/null 2>&1; TICK
echo '`package.json`' > $PLD/impl.needs; $PL start G-4 >/dev/null 2>&1; TICK
check "a Do-not-touch path and a reserved path are never granted" "$(ST G-3) $(ST G-4) $(grep -c 'Do not touch' $PR/.maxxfactory/pipeline/attention.txt) $(grep -c 'matches reserved_paths' $PR/.maxxfactory/pipeline/attention.txt)" "1 triage 1 triage 1 1"
for q in G-5 G-6; do QT $q src/$q.ts; git worktree add -q -b maxxfactory/$q $SCR/prepo-wt/$q HEAD; done
sed -i.bak 's|^Touches: `src/G-5.ts`|Touches: `src/G-5.ts`, `scripts/test/pick.mjs`|' .maxxfactory/tickets/G-5.md; rm -f .maxxfactory/tickets/G-5.md.bak
echo '`lib/g5.ts`' > $PLD/impl.needs; $PL start G-5 >/dev/null 2>&1; TICK
echo '`scripts/test/pick.mjs`' > $PLD/impl.needs; $PL start G-6 >/dev/null 2>&1; TICK
check "a file another in-flight ticket names in its Touches is never granted, even under a directory that counts as shared tests" "$(ST G-6) $(grep -c 'files not granted: scripts/test/pick.mjs is named in the Touches of G-5 in flight' $PR/.maxxfactory/pipeline/attention.txt)" "1 triage 1"
rm -f $PLD/impl.status $PLD/impl.needs; $H/bin/state del pipeline.reserved_paths >/dev/null
check "tickets waiting for the coordinator past attention_minutes raise coordinator_silent" "$($H/bin/state set inflight.G-2.stage_at '"2020-01-01T00:00:00+00:00"' >/dev/null; TICK; grep -c '"kind": "coordinator_silent"' $PR/.maxxfactory/alerts.jsonl)" "1"
for q in G-1 G-2 G-3 G-4; do $H/bin/state del inflight.$q >/dev/null; done; TICK
check "answered: coordinator_silent resolved" "$(python3 -c "import json;print(sum(1 for l in open('$PR/.maxxfactory/alerts.jsonl') for a in [json.loads(l)] if a['kind']=='coordinator_silent' and not a.get('resolved_at')))")" "0"
unset MAXXFACTORY_REPO PIPELINE_SYNC PIPELINE_RUN_MODEL PIPELINE_REVIEW
check "opencode adapter disables the websearch tool (headless runs cannot answer its prompt)" "$(python3 -c "import json;e=json.load(open('$H/harnesses/opencode.json'))['run']['env'];print(json.loads(e['OPENCODE_CONFIG_CONTENT'])['tools']['websearch'])")" "False"
RW=$SCR/reap-wt; mkdir -p $RW/web; (cd $RW/web && exec sleep 300) & RSP=$!; sleep 0.5
OUT=$(python3 -c "import sys; sys.path.insert(0, '$H/bin'); import maxxfactory_lib as l; print(len(l.reap_worktree('$RW')))"); sleep 0.5
check "reap_worktree stops a process left running in a worktree (leaked servers, orphaned checks)" "$OUT $(kill -0 $RSP 2>/dev/null && echo alive || echo gone)" "1 gone"
wait $RSP 2>/dev/null

# ---------- worktree garbage collection ----------
GR=$SCR/gc-repo; mkdir -p $GR/.maxxfactory && (cd $GR && git init -q -b main && git commit -q --allow-empty -m init)
echo '{"branch": "main", "done": ["G-1"], "queue": ["G-5"], "inflight": {"G-2": {"round": 1, "stage": "triage"}}}' > $GR/.maxxfactory/state.json
for t in G-1 G-2 G-3 G-4 G-5; do git -C $GR worktree add -q -b maxxfactory/$t $SCR/gc-repo-wt/$t main; done
echo left > $SCR/gc-repo-wt/G-1/left.txt; echo work > $SCR/gc-repo-wt/G-3/work.txt
git -C $GR branch -q maxxfactory/G-9 main
touch -t 202601010000 $SCR/gc-repo-wt/G-4 $SCR/gc-repo-wt/G-4/.git $SCR/gc-repo-wt/G-5 $SCR/gc-repo-wt/G-5/.git
GD=$(cd $GR && $H/bin/gc --dry-run; echo rc=$?)
check "gc --dry-run removes nothing" "$(ls $SCR/gc-repo-wt | tr '\n' ' ')" "G-1 G-2 G-3 G-4 G-5 "
GO=$(cd $GR && $H/bin/gc; echo rc=$?)
check "gc keeps the in-flight, the queued and the orphan worktrees; removes the done and the empty old ones" "$(ls $SCR/gc-repo-wt | tr '\n' ' ')" "G-2 G-3 G-5 "
check "gc saves the work left in a done ticket's worktree as a patch" "$(grep -c '^+left$' $GR/.maxxfactory/gc/G-1-*.patch)" "1"
check "gc reports a worktree with work that is not in flight, exit 1" "$(echo "$GO" | grep -c '^GC orphan .*G-3: not in flight, 0 commit(s) and 1 changed file(s)') $(echo "$GO" | tail -1)" "1 rc=1"
check "gc deletes the branches of removed worktrees and stray branches without commits" "$(git -C $GR branch --format='%(refname:short)' | tr '\n' ' ')" "main maxxfactory/G-2 maxxfactory/G-3 maxxfactory/G-5 "
check "gc dry run listed the same removals" "$(echo "$GD" | grep -c '^GC removed .*(dry run)')" "2"
# stash entries: rebase-wt makes none; gc drops the ones an older rebase-wt left once their worktree is gone
SW=$SCR/gc-repo-wt/G-2; echo base > $GR/s.txt; git -C $GR add s.txt; git -C $GR -c user.email=t@t -c user.name=t commit -qm "s"
(cd $SW && echo mine > mine.txt && echo new > new.txt && git add mine.txt); OUT=$($H/bin/rebase-wt $SW main)
check "rebase-wt, uncommitted work only: fast-forwarded, work back uncommitted, no wip commit, no stash entry" "$(echo "$OUT" | grep -c '^REBASED') $(git -C $SW rev-list --count main..HEAD) $(cat $SW/s.txt) $(git -C $SW status --porcelain | tr -d ' ?AM' | tr '\n' ' ')$(git -C $GR stash list | wc -l | tr -d ' ')" "1 0 base mine.txt new.txt 0"
echo theirs > $GR/new.txt; git -C $GR add new.txt; git -C $GR -c user.email=t@t -c user.name=t commit -qm "same path"
OUT=$($H/bin/rebase-wt $SW main); RC=$?
check "rebase-wt, an untracked file whose path now exists on the branch: conflict (exit 3, rebase in progress), never skipped, no stash entry" "$RC $(test -d "$(git -C $SW rev-parse --git-path rebase-merge)" && echo in-progress) $(git -C $GR stash list | wc -l | tr -d ' ')" "3 in-progress 0"
(cd $SW && echo both > new.txt && git add new.txt && GIT_EDITOR=true git -c user.email=t@t -c user.name=t rebase --continue >/dev/null 2>&1)
for m in rebase-wt-G-1-111-1700000000 rebase-wt-G-2-222-1700000001 "mine by hand"; do (cd $SW && echo "$m" >> mine.txt && git stash push -q -m "$m"); done
GS=$(cd $GR && $H/bin/gc --dry-run | grep -c '^GC stash rebase-wt-G-1-111-1700000000: .*(dry run)'); N0=$(git -C $GR stash list | wc -l | tr -d ' ')
(cd $GR && $H/bin/gc >/dev/null)
check "gc drops an old rebase-wt stash entry whose worktree is gone; keeps the one of a live worktree and every other entry" "$GS $N0 $(git -C $GR stash list --format=%gs | sed 's/^On [^:]*: //' | tr '\n' '|')" "1 3 mine by hand|rebase-wt-G-2-222-1700000001|"
mkdir $GR/.git/maxxfactory-rebase.lock; (cd $SW && git stash push -q -m rebase-wt-G-1-333-1700000002 2>/dev/null; echo x >> mine.txt; git stash push -q -m rebase-wt-G-1-333-1700000002); (cd $GR && $H/bin/gc >/dev/null)
check "gc leaves the stash stack alone while a rebase-wt holds the lock" "$(git -C $GR stash list | grep -c 'rebase-wt-G-1-333')" "1"
rmdir $GR/.git/maxxfactory-rebase.lock
GP=$SCR/gc-proj; mkdir -p $GP/.maxxfactory && (cd $GP && git init -q -b main && git commit -q --allow-empty -m init && git branch -q maxxfactory/proj)
echo '{"branch": "maxxfactory/proj", "done": [], "inflight": {}}' > $GP/.maxxfactory/state.json
(cd $GP && $H/bin/gc >/dev/null 2>&1)
check "gc never deletes the project branch, checked out or not" "$(git -C $GP branch --format='%(refname:short)' | tr '\n' ' ')" "main maxxfactory/proj "

# ---- Logins: logged out, or a login that ends before the run does (2026-11-22: the coordinator's login ended at night)
cat > "$SCR/fake/fakeauth" <<'EOF'
#!/bin/bash
case "${FA_HOME:-default}" in
  */b) echo '{"loggedIn": true, "loginExpiresAt": "'$(python3 -c "import datetime as d;print((d.datetime.now(d.timezone.utc)+d.timedelta(hours=5,minutes=30)).isoformat())")'"}';;
  */c) echo '{"loggedIn": false}';;
  *) echo '{"loggedIn": true, "loginExpiresAt": "2099-01-01T00:00:00Z"}';;
esac
EOF
chmod +x "$SCR/fake/fakeauth"; mkdir -p $SCR/fa/b $SCR/fa/c
LOGINS=$(MAXXFACTORY_LOGIN_CHECK=on MAXXFACTORY_COORDINATOR=fa/default python3 - <<EOF
import sys; sys.path.insert(0, "$H/bin"); import maxxfactory_lib as lib
a = {'name': 'fa', 'binary': 'fakeauth', 'account_env': 'FA_HOME', 'account_default': '$SCR/fa/a',
     'account_login': {'file': 'x', 'status': {'argv': ['st'], 'json': {'logged_in': 'loggedIn', 'expires_at': 'loginExpiresAt'}}, 'login': ['auth', 'login']}}
reg = {'models': {'m': {'cli': 'fa', 'model': 'x'}, 'm-b': {'cli': 'fa', 'model': 'x', 'env': {'FA_HOME': '$SCR/fa/b'}},
                  'm-c': {'cli': 'fa', 'model': 'x', 'env': {'FA_HOME': '$SCR/fa/c'}}, 'm-d': {'cli': 'fa', 'model': 'x', 'excluded': 'no', 'env': {'FA_HOME': '$SCR/fa/d'}}}}
rows = lib.logins(reg, {'fa': a}, min_hours=48)
print(len(rows), [r['problem'] for r in rows], [r['coordinator'] for r in rows], lib.login_fix(rows[1], {'fa': a}).replace('$SCR', 'S'))
print([r['problem'] for r in lib.logins(reg, {'fa': a}, min_hours=2)])
EOF
)
check "logins: ok, expiring soon and logged out are told apart; excluded accounts are skipped; the fix command names the account" "$(echo "$LOGINS" | head -1)" "3 ['login expires in 5h', 'not logged in', None] [False, False, True] FA_HOME=S/fa/c fakeauth auth login"
check "logins: a login that outlasts --min-hours is no problem" "$(echo "$LOGINS" | tail -1)" "[None, 'not logged in', None]"

# ---- permit: the rules a run needs are recorded, checked and applied; rules auto mode would drop are refused
PP=$SCR/permit-proj; mkdir -p $PP/.maxxfactory $SCR/ccdir; echo '{}' > $PP/.maxxfactory/state.json
check "permit: only the current full-access Claude launch skips settings, with no writes" "$(cd "$PP"
 export CLAUDE_CONFIG_DIR="$SCR/ccdir" MAXXFACTORY_COORDINATOR=claude MAXXFACTORY_FULL_ACCESS_SESSION="$MAXXFACTORY_SESSION_ID"
 "$H/bin/permit" check --session >/dev/null; echo $?
 MAXXFACTORY_FULL_ACCESS_SESSION=expired "$H/bin/permit" check --session >/dev/null; echo $?
 "$H/bin/permit" check >/dev/null; echo $?
 test ! -f "$CLAUDE_CONFIG_DIR/settings.json"; echo $?)" $'0\n1\n1\n0'
check "permit: Codex ignores Claude-only settings in session mode" "$(cd "$PP" && MAXXFACTORY_COORDINATOR=codex CLAUDE_CONFIG_DIR="$SCR/ccdir" "$H/bin/permit" check --session --json | python3 -c "import json,sys; d=json.load(sys.stdin);print(d['rules'],d['notes'],'Codex' in d['skipped'])")" "[] [] True"
(cd $PP && export CLAUDE_CONFIG_DIR=$SCR/ccdir
 $H/bin/permit add 'Bash(gh workflow run publish.yml *)' --why "A1 publish" >/dev/null
 $H/bin/permit add 'Bash(python *)' --why x >/dev/null 2>&1; echo "interp=$?" > $SCR/permit.out
 $H/bin/permit add 'Bash(*)' --why x >/dev/null 2>&1; echo "star=$?" >> $SCR/permit.out
 $H/bin/permit add 'Bash(rm -rf *)' --why x >/dev/null 2>&1; echo "rm=$?" >> $SCR/permit.out
 $H/bin/permit add 'mcp__cloudflare__execute' >/dev/null 2>&1; echo "nowhy=$?" >> $SCR/permit.out
 $H/bin/permit note "Deploying this repo to production is approved" >/dev/null
 $H/bin/permit check >/dev/null; echo "before=$?" >> $SCR/permit.out
 mkdir -p .github/workflows; printf 'on:\n  workflow_dispatch:\n' > .github/workflows/release.yml; echo 'on: push' > .github/workflows/ci.yml
 echo '{"scripts":{"test":"x","build":"x"}}' > package.json; touch pnpm-lock.yaml
 $H/bin/permit suggest --no-mcp | grep -c -e 'gh workflow run release.yml' -e 'pnpm run test ' -e 'gh workflow run ci.yml' -e 'gh workflow run publish.yml' | sed 's/^/suggest=/' >> $SCR/permit.out
 $H/bin/permit apply --project >/dev/null; $H/bin/permit check | tail -1 >> $SCR/permit.out; $H/bin/permit check >/dev/null; echo "after=$?" >> $SCR/permit.out)
check "permit: broad, rm and unexplained rules are refused; suggest reads the repo and skips recorded rules; check fails until apply" "$(tr '\n' ' ' < $SCR/permit.out)" "interp=1 star=1 rm=1 nowhy=1 before=1 suggest=2 permissions: nothing missing after=0 "
check "permit apply --project: project rules in settings.local.json, the note in the user settings, nothing else touched" "$(python3 -c "
import json;a=json.load(open('$PP/.claude/settings.local.json'))['permissions']['allow'];u=json.load(open('$SCR/ccdir/settings.json'))
print('Bash(gh workflow run publish.yml *)' in a, any('bin/pipeline *' in r for r in a), u['autoMode']['allow'], 'permissions' in u)")" "True True ['\$defaults', 'Deploying this repo to production is approved'] False"
PP2=$SCR/permit-proj2; mkdir -p $PP2/.maxxfactory $SCR/ccdir2; echo '{}' > $PP2/.maxxfactory/state.json
(cd $PP2 && export CLAUDE_CONFIG_DIR=$SCR/ccdir2
 $H/bin/permit add 'Bash(gh workflow run publish.yml *)' --why "A1 publish" >/dev/null; $H/bin/permit apply >/dev/null
 $H/bin/permit check >/dev/null; echo "global=$? local=$(test -e .claude/settings.local.json && echo yes || echo no)" > $SCR/permit2.out)
check "permit apply: by default the rules go to the user settings (global on the machine), not the checkout" "$(cat $SCR/permit2.out) $(python3 -c "import json;print('Bash(gh workflow run publish.yml *)' in json.load(open('$SCR/ccdir2/settings.json'))['permissions']['allow'])")" "global=0 local=no True"
check "access scan: JSON with the three inventories" "$(cd $PP && $H/bin/access scan --json | python3 -c "import json,sys;print(sorted(json.load(sys.stdin)))")" "['cli', 'env', 'mcp']"
# ---------- a variable is missing only after the environment, linear_key_file and .env were read (2026-12-02) ----------
EV=$SCR/envrepo; mkdir -p $EV/.maxxfactory && (cd $EV && git init -q -b main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init && echo '{}' > .maxxfactory/state.json
 printf 'export TOK_A="v1"\nEMPTY_B=\n# C=x\n' > .env && git worktree add -q $SCR/envrepo-wt/x 2>/dev/null)
EVO=$( (cd $EV && $H/bin/access env TOK_A >/dev/null; a=$?; $H/bin/access env EMPTY_B >/dev/null; b=$?; $H/bin/access env TOK_A | grep -c v1; echo "a=$a b=$b") | tr '\n' ' ')
check "access env: a key in .env is set (value never printed), an empty one is missing" "$EVO" "0 a=0 b=1 "
check "access env: from a worktree, the main checkout's .env is read" "$(cd $SCR/envrepo-wt/x && $H/bin/access env TOK_A >/dev/null; echo $?)" "0"
check "linear: LINEAR_API_KEY is read from the project's .env" "$(cd $EV && echo LINEAR_API_KEY=k-env >> .env && env -u LINEAR_API_KEY python3 -c "import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l;v,w=l.env_lookup('LINEAR_API_KEY');print(v, w.endswith('/.env'))")" "k-env True"
check "linear: the not-set error lists what was checked" "$(cd $SCR && mkdir -p noenv && cd noenv && env -u LINEAR_API_KEY $H/bin/linear teams 2>&1 | grep -c 'checked: environment')" "1"
# ---------- worktrees live in <repo>-wt, next to the repo; Spotlight is checked on the folder that holds both ----------
WR=$SCR/code/wtrepo; mkdir -p $WR/.maxxfactory $SCR/old-wt $SCR/else && cd $WR && git init -q -b main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
RP() { python3 -c "import os,sys;print(os.path.realpath(sys.argv[1]))" "$1"; }
printf '{"branch": "main", "worktrees_dir": "%s/old-wt", "inflight": {}, "queue": [], "done": ["L-1"]}\n' "$SCR" > .maxxfactory/state.json
check "worktrees dir: <repo>-wt next to the repo, a worktrees_dir recorded in state.json is ignored" "$($H/bin/pipeline wt)" "$(RP $WR)-wt"
check "pipeline wt NAME: created in <repo>-wt on maxxfactory/NAME, path printed" "$($H/bin/pipeline wt N-1) $(git -C $WR-wt/N-1 branch --show-current)" "$(RP $WR)-wt/N-1 maxxfactory/N-1"
check "pipeline wt NAME --detach: a scratch checkout in <repo>-wt, no branch" "$($H/bin/pipeline wt suite-1 --detach) [$(git -C $WR-wt/suite-1 branch --show-current)]" "$(RP $WR)-wt/suite-1 []"
check "pipeline wt: a path instead of a name is refused" "$($H/bin/pipeline wt ../x >/dev/null 2>&1; echo $?) $(test -e $SCR/code/x && echo made || echo none)" "1 none"
git worktree add -q -b maxxfactory/N-2 $SCR/else/N-2 main; mkdir -p .maxxfactory/tickets; printf '# N-2\n\nDo it.\n' > .maxxfactory/tickets/N-2.md
check "pipeline start --wt outside <repo>-wt is refused" "$($H/bin/pipeline start N-2 --wt $SCR/else/N-2 2>&1 | grep -c 'is outside .*worktrees live next to the repo')" "1"
git worktree add -q -b maxxfactory/L-1 $SCR/old-wt/L-1 main; git worktree add -q -b maxxfactory/L-2 $SCR/old-wt/L-2 main; echo w > $SCR/old-wt/L-2/w.txt
$H/bin/state set inflight.L-2 "{\"wt\": \"$SCR/old-wt/L-2\", \"round\": 1, \"stage\": \"hold\"}" >/dev/null
$H/bin/gc >/dev/null 2>&1
check "older state.json: gc still collects a done ticket in the recorded directory and keeps the one in flight there" "$(ls $SCR/old-wt | tr '\n' ' ')" "L-2 "
check "finish finds an in-flight ticket's worktree where it was recorded" "$($H/bin/finish L-2 'feat: l2' body 2>&1 | grep -c '^COMMITTED') $(git show --stat --format= HEAD | grep -c w.txt)" "1 1"
mkdir -p $SCR/old-wt/keep && touch $SCR/old-wt/keep/f
check "spotlight check without DIR: the folder that holds the repo and <repo>-wt, plus the older recorded directory" "$(MAXXFACTORY_MDFIND=$SCR/mdfind FAKE_MD_COUNT=3 $H/bin/spotlight check | grep '^SPOTLIGHT' | sed 's/ indexed.*//' | tr '\n' ' ')" "SPOTLIGHT: $(RP $SCR/code) SPOTLIGHT: $(RP $SCR/old-wt) "
check "spotlight: a repo directly in the home directory checks the repo and its worktrees directory, never the home" "$(mkdir -p $SCR/home/r $SCR/home/r-wt; HOME=$SCR/home python3 -c "
import sys; sys.path.insert(0,'$H/bin'); import maxxfactory_lib as l, os
print(l.code_folder('$SCR/home/r'), [os.path.basename(d) for d in l.spotlight_dirs('$SCR/home/r')])")" "None ['r', 'r-wt']"
check "state template: no worktrees_dir to fill in" "$(grep -c worktrees_dir $H/templates/state.json)" "0"
check "finish runs to its first decision (its inline script parses at run time, which bash -n does not prove)" "$(WT=/nonexistent $H/bin/finish X-1 x y 2>&1 | grep -c 'worktree /nonexistent does not exist')" "1"
# ---------- project directory .maxxfactory/ and ticket branches maxxfactory/<NAME> (2026-11-23); an older .previous/ and previous/<NAME> keep working ----------
export MAXXFACTORY_PREVIOUS_NAMESPACE=previous
MX=$SCR/code/mxrepo; mkdir -p $MX/.previous && cd $MX && git init -q -b main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
echo '{"branch": "main", "inflight": {}, "queue": [], "done": []}' > .previous/state.json
check "older project: state read and written in .previous/ in place, no .maxxfactory/ created" "$($H/bin/state set push false >/dev/null; python3 -c "import json;print(json.load(open('.previous/state.json'))['push'])") $(test -e .maxxfactory && echo new || echo none)" "False none"
git branch previous/O-1 main
check "an existing previous/<NAME> branch is reused for its worktree" "$($H/bin/pipeline wt O-1 >/dev/null; git -C $MX-wt/O-1 branch --show-current)" "previous/O-1"
git branch maxxfactory/O-2 main; git branch previous/O-3 main; git -c user.email=t@t -c user.name=t commit -q --allow-empty -m two
$H/bin/gc >/dev/null 2>&1
check "gc removes ticket branches without work under both prefixes" "$(git for-each-ref --format='%(refname:short)' refs/heads/maxxfactory refs/heads/previous | tr '\n' ' ')" "previous/O-1 "
mkdir -p .previous/pipeline; python3 -c "import fcntl,time;f=open('.previous/pipeline/run.lock','a+');fcntl.flock(f,fcntl.LOCK_EX);open('.previous/pipeline/locked','w');time.sleep(30)" & MXL=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -e .previous/pipeline/locked ] && break; python3 -c "import time;time.sleep(0.2)"; done
check "state migrate is refused while the pipeline runs" "$($H/bin/state migrate 2>&1 | grep -c 'the pipeline runs') $($H/bin/state migrate >/dev/null 2>&1; echo $?) $(test -d .previous -a ! -L .previous && echo kept)" "1 1 kept"
kill $MXL 2>/dev/null; wait $MXL 2>/dev/null
check "state migrate: moved to .maxxfactory/, .previous left as a link, both ignored, state still read" "$($H/bin/state migrate | grep -c moved) $(test -L .previous && echo link) $($H/bin/state get push) $(git status --porcelain | wc -l | tr -d ' ') $($H/bin/state migrate | grep -c 'nothing to migrate')" "1 link false 0 1"
FX=$SCR/code/fresh; mkdir -p $FX
check "a new project lives in .maxxfactory/" "$(python3 -c "import sys;sys.path.insert(0,'$H/bin');import maxxfactory_lib as l;print(l.pdir('$FX','state.json'))")" "$FX/.maxxfactory/state.json"
check "the project directory is reserved for implementers under either name" "$(python3 -c "import sys;sys.path.insert(0,'$H/bin');import maxxfactory_lib as l;print(all(l.reserved_dir('$MX',d) for d in ('.maxxfactory','.previous','.git')))")" "True"
unset MAXXFACTORY_PREVIOUS_NAMESPACE
cd $SCR
# ---------- gate (2026-12-17): ticket = affected tests + smoke; release = full suite once, sharded longest-first ----------
GT=$SCR/gate/repo; mkdir -p $GT/tests $GT/src $GT/.maxxfactory && cd $GT && git init -q -b main
for n in alpha beta gamma delta; do printf 'echo %s\n' $n > tests/test_$n.sh; done; echo 'sleep 1' >> tests/test_delta.sh; echo x > src/beta.py
printf '{"branch": "main", "checks": ["true"], "gate": {"list": "ls tests/*.sh", "run": "for f in {files}; do bash $f || exit 1; done; echo \\"S=$MF_SHARD/$MF_SHARDS C=${MF_GATE_CACHE:+set}\\"", "smoke": ["tests/test_alpha.sh"], "jobs": 2, "load_cap": 100000, "min_shard_seconds": 1, "release_budget_minutes": 0}}' > .maxxfactory/state.json
git add -A && git -c user.email=t@t -c user.name=t commit -qm init && git checkout -qb t1 && echo y >> src/beta.py
OUT=$($H/bin/gate ticket 2>&1); check "gate ticket: the test of the changed source file plus the smoke set, never the full suite" "$? $(echo "$OUT" | grep -c '1 changed file(s) against main -> 2 test file(s)') $(echo "$OUT" | grep -c 'ticket PASS')" "0 1 1"
OUT=$($H/bin/gate release 2>&1); check "gate release: every file once, sharded, times recorded, WARN over budget" "$? $(echo "$OUT" | grep -c 'release PASS .*4 file(s)') $(echo "$OUT" | grep -c '^WARN gate: release gate took') $(python3 -c "import json;print(len(json.load(open('.maxxfactory/gate/durations.json'))))") $(grep -c '"mode": "release"' .maxxfactory/gate/runs.jsonl) $(cat .maxxfactory/gate/logs/release-*/shard-*.log | grep -c 'C=set')" "0 1 1 4 1 $(ls .maxxfactory/gate/logs/release-*/shard-*.log | wc -l | tr -d ' ')"
check "gate: longest-first, the slow file starts first in its own shard" "$($H/bin/gate release --dry-run | head -1 | grep -c 'tests/test_delta.sh$')" "1"
echo 'exit 3' >> tests/test_gamma.sh; OUT=$($H/bin/gate release 2>&1); check "gate release: a failing shard fails the gate with its log tail" "$? $(echo "$OUT" | grep -c 'FAILED shard .*test_gamma')" "1 1"
git checkout -q tests; python3 -c "import json;p='.maxxfactory/state.json';d=json.load(open(p));d.pop('gate');json.dump(d,open(p,'w'))"
OUT=$($H/bin/gate release 2>&1); check "gate release without gate settings: the full checks once, unsharded, timed" "$? $(echo "$OUT" | grep -c 'unsharded') $(echo "$OUT" | grep -c 'release PASS')" "0 1 1"
OUT=$($H/bin/gate ticket 2>&1); check "gate ticket without gate settings: refused (exit 2), never the full suite" "$? $(echo "$OUT" | grep -c 'cannot pick its tests')" "2 1"
cd $H
# ---------- leak: nothing private in a change to the runtime ----------
LR=$SCR/leakrepo; mkdir -p $LR && cd $LR && git init -q && echo ok > a.md && git add -A && git -c user.email=t@t -c user.name=t commit -qm init
mkdir -p $SCR/leakcfg; LK() { MAXXFACTORY_CONFIG_DIR=$SCR/leakcfg LEAK_REPO=$LR LEAK_USER=zzuser LEAK_USER_NAME="Zed Zedson" LEAK_USER_EMAIL=zed@example.com $H/bin/leak "$@"; }
check "leak: a generic change is clean (placeholders, test addresses)" "$(printf 'Worktrees go to ~/code/<repo>-wt/ENG-12, see /Users/<name>/x, mail a@example.com, UTF-8.\n' >> a.md; LK check | tail -1 | tr '\n' ' '; LK check >/dev/null; echo $?)" "leak: clean 0"
printf 'path /%s/someone/work/x\nticket ABC-123 and mail bob@%s\nby Zedson on zzuser\n' Users corp.io > new.md; echo 'AcmeCorp' > $SCR/leakcfg/private-terms.txt; echo 'seen at acmecorp' >> a.md  # the path and address are assembled here so this file itself stays clean
OUT=$(LK check); RC=$?
check "leak: home path, tracker id, e-mail, identity and private term in the pending change -> exit 1, one line each" "$RC $(echo "$OUT" | grep -c '^LEAK') $(echo "$OUT" | grep -o ': [a-z]* "' | sort -u | tr -d ':" \n')" "1 6 emailidentitypathtermticket"
echo 'see ticket XYZ-9' > $SCR/msg.txt; check "leak --msg: a commit message draft is read too" "$(LK check --msg $SCR/msg.txt | grep -c 'msg.txt:1: ticket "XYZ-9"')" "1"
check "leak --all: the runtime's own files carry nothing private" "$(MAXXFACTORY_CONFIG_DIR=$SCR/cfg3 $H/bin/leak check --all | tail -1)" "leak: clean"
check "every skill directory is installed by install.sh" "$(for d in $H/skills/*/; do grep -q "$(basename $d)" $H/install.sh || echo missing $(basename $d); done)" ""
# ---------- ci: the project's PR is a draft and nothing runs on its pushes ----------
CR=$SCR/cirepo; mkdir -p $CR/.maxxfactory && cd $CR && git init -q -b main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
SHA=$(git rev-parse HEAD); git update-ref refs/remotes/origin/main $SHA; echo '{"branch": "main", "push": true}' > .maxxfactory/state.json
cat > $SCR/fake/fakegh <<EOF
#!/bin/sh
if [ "\$1" = pr ]; then echo "[{\"number\": 7, \"isDraft\": \${FAKE_DRAFT:-true}, \"url\": \"u\"}]"; exit 0; fi
echo "[{\"workflowName\": \"CI\", \"event\": \"pull_request\", \"conclusion\": \"\${FAKE_CONCL:-skipped}\", \"status\": \"completed\", \"headSha\": \"$SHA\", \"url\": \"r\"}, {\"workflowName\": \"CI\", \"event\": \"pull_request\", \"conclusion\": \"failure\", \"status\": \"completed\", \"headSha\": \"old\", \"url\": \"r0\"}]"
EOF
chmod +x $SCR/fake/fakegh
check "ci: draft PR, the run of the last push was skipped (an older failed run does not count) -> clean" "$(MAXXFACTORY_GH=$SCR/fake/fakegh $H/bin/ci check | tail -1 | cut -c1-9); $?" "ci: clean; 0"
OUT=$(MAXXFACTORY_GH=$SCR/fake/fakegh FAKE_CONCL=failure $H/bin/ci check); check "ci: a workflow ran on the last push of the draft branch -> exit 1" "$? $(echo "$OUT" | grep -c '^CI: workflow "CI" ran on the last push of main (pull_request, failure)')" "1 1"
OUT=$(MAXXFACTORY_GH=$SCR/fake/fakegh FAKE_DRAFT=false $H/bin/ci check); check "ci: a PR that is not a draft -> exit 1" "$? $(echo "$OUT" | grep -c '^CI: PR #7 of main is not a draft')" "1 1"
$H/bin/state set pr_ready true >/dev/null; check "ci: once the owner marked the work ready (pr_ready) CI is meant to run" "$(MAXXFACTORY_GH=$SCR/fake/fakegh FAKE_CONCL=failure FAKE_DRAFT=false $H/bin/ci check >/dev/null; echo $?)" "0"
$H/bin/state set pr_ready false >/dev/null; $H/bin/state set pipeline '{"gc_minutes": 1}' >/dev/null
MAXXFACTORY_GH=$SCR/fake/fakegh FAKE_CONCL=failure $H/bin/pipeline run --once >/dev/null 2>&1
check "pipeline housekeeping raises a CRITICAL alert when CI ran on the draft branch" "$($H/bin/alert list | grep -c 'CI runs on pushes of the project branch')" "1"
rm -f .maxxfactory/pipeline/gc.stamp; MAXXFACTORY_GH=$SCR/fake/fakegh $H/bin/pipeline run --once >/dev/null 2>&1
check "the alert resolves once the last push started nothing" "$($H/bin/alert list --json | python3 -c "import json,sys;print([bool(a.get('resolved_at')) for a in json.load(sys.stdin) if a['kind']=='ci'])")" "[True]"
echo "--- stacked starts (tokens in parallel, never in series), Express roles in the pipeline, cloned dependencies"
SK=$SCR/skrepo; mkdir -p $SK/node_modules && cd $SK && git init -q && echo base > a.txt && echo '{}' > package-lock.json && echo node_modules > .gitignore && echo dep > node_modules/dep.js && git add -A && git -c user.email=t@t -c user.name=t commit -qm init
SKB=$(git branch --show-current); echo ".maxxfactory/" >> .git/info/exclude; mkdir -p .maxxfactory/tickets
python3 -c "
import json; json.dump({'branch': '$SKB', 'worktrees_dir': '$SCR/skrepo-wt', 'checks': ['true'], 'inflight': {}, 'done': [], 'queue': ['S-1', 'S-2'],
  'blockers': {'S-2': ['S-1']}, 'lanes': {'S-3': 'express'}, 'pipeline': {'auto_start': True}}, open('.maxxfactory/state.json', 'w'))"
printf '#!/bin/bash\necho "$1 r$2 k=${4:-} POOL=${POOL:-}" >> "$PLD/review2.log"\nexec %s "$@"\n' $SCR/fake/fake-review > $SCR/fake/fake-review2; chmod +x $SCR/fake/fake-review2
export MAXXFACTORY_REPO=$SK PIPELINE_SYNC=1 PIPELINE_RUN_MODEL=$SCR/fake/fake-rm PIPELINE_REVIEW=$SCR/fake/fake-review2; rm -f $PLD/review.rcs $PLD/impl.mode $PLD/impl.status $PLD/impl.file $PLD/impl.needs
CANCLONE=$( (cp -c -R $SK/node_modules $SCR/clonetest 2>/dev/null || cp -R --reflink=always $SK/node_modules $SCR/clonetest 2>/dev/null) && echo yes || echo no)
QT S-1 src/s.ts; QT S-2 src/s.ts; QT S-3 src/x.ts
for i in 1 2 3 4; do TICK; done
SW1=$SCR/skrepo-wt/S-1; SW2=$SCR/skrepo-wt/S-2
check "auto start: the first ticket runs to approved; its worktree got node_modules as a clone (identical lockfile)" "$(ST S-1) $([ -f $SW1/node_modules/dep.js ] && echo yes || echo no)" "1 approved $CANCLONE"
for i in 1 2; do TICK; done
check "stacked start: the blocked ticket starts on its blocker's unreviewed work, without waiting for the merge" "$($H/bin/state get inflight.S-2.stack.on) $(git -C $SW2 log --format=%s $SKB..HEAD | grep -c '^maxxfactory-stack S-1 r1$') $([ -f $SW2/work-S-1.txt ] && echo has-blocker-work)" '"S-1" 1 has-blocker-work'
check "nothing unreviewed on the project branch" "$(git -C $SK log --format=%s $SKB | wc -l | tr -d ' ') $(git -C $SK status --porcelain | wc -l | tr -d ' ')" "1 0"
for i in 1 2 3 4; do TICK; done
check "a stacked ticket whose review approved waits for its blocker: never approved before it" "$(ST S-2) $(grep -c S-2 $SK/.maxxfactory/pipeline/approved.txt)" "1 stacked 0"
check "its review diff starts at the stack commit, not at the project branch" "$(grep -c "$(git -C $SW2 log --format=%H --grep='^maxxfactory-stack' -1)" $SK/.maxxfactory/briefs/S-2-review-1.md)" "1"
OUT=$($PL merge S-2 "feat: s2" "b" 2>&1); check "merge of a stacked ticket before its blocker is refused" "$? $(echo "$OUT" | grep -c 'started on S-1, which is not merged yet')" "1 1"
$PL merge S-1 "feat: s1" "b" >/dev/null 2>&1; check "the blocker merges" "$? $($H/bin/state get done | tr -d ' \n')" '0 ["S-1"]'
for i in 1 2 3; do TICK; done
check "blocker merged: the stack commit is dropped, the full checks run on the result, then approved" "$(ST S-2) $(git -C $SW2 log --format=%s $SKB..HEAD | wc -l | tr -d ' ') $(git -C $SW2 status --porcelain | tr -d ' ?\n') $(grep -c 'S-1 merged -> stack dropped, full checks' $SK/.maxxfactory/pipeline/pipeline.log)" "1 approved 0 work-S-2.txt 1"
$PL merge S-2 "feat: s2" "b" >/dev/null 2>&1; check "then it merges: one commit per ticket on the project branch" "$? $(git -C $SK log --format=%s $SKB | grep -c '\[S-[12]\]$') $(ls $SK/work-S-1.txt $SK/work-S-2.txt 2>/dev/null | wc -l | tr -d ' ')" "0 2 2"
$H/bin/state set pipeline '{"auto_start": false, "stack": false}' >/dev/null; $H/bin/state set blockers '{"S-5": ["S-4"]}' >/dev/null; QT S-4 src/y.ts; QT S-5 src/y.ts
$PL wt S-4 >/dev/null 2>&1; $PL start S-4 >/dev/null 2>&1; OUT=$($PL wt S-5 --on S-4 2>&1); check "pipeline wt --on: refused while the blocker's checks have not passed" "$? $(echo "$OUT" | grep -c 'cannot be stacked on S-4')" "1 1"
for i in 1 2 3; do TICK; done
$PL wt S-5 --on S-4 >/dev/null 2>&1; OUT=$($PL start S-5 2>&1); check "pipeline wt --on then start: a stacked start by hand" "$? $(echo "$OUT" | grep -c 'STARTED S-5 round 1 .*(stacked on S-4)')" "0 1"
$PL wt S-3 >/dev/null 2>&1; OUT=$($PL start S-3 2>&1)
check "Express ticket: Tier 1 implementer role from round 1" "$(echo "$OUT" | grep -c '(Express lane)') $(grep 'S-3-impl-1.md' $PLD/rm.log | tail -1 | grep -c -- '--role express_implement$') $($H/bin/state get inflight.S-3.lane)" '1 1 "express"'
printf '1\n1\n1\n' > $PLD/review.rcs; for i in 1 2 3; do TICK; done
check "Express ticket: two reviewers at once from the Tier 1 express pool; a fix round stays Tier 1" "$(grep -c '^S-3 r1 k=2 POOL=express_review$' $PLD/review2.log) $(grep 'S-3-impl-2.md' $PLD/rm.log | tail -1 | grep -c -- '--role express_implement$')" "1 1"
$H/bin/state set lanes '{"S-3": "express", "S-6": "direct"}' >/dev/null; $H/bin/state set inflight '{}' >/dev/null; QT S-6 src/z.ts
: > $PLD/review2.log; $PL wt S-6 >/dev/null 2>&1; OUT=$($PL start S-6 2>&1); printf '1\n' > $PLD/review.rcs; for i in 1 2 3 4 5; do TICK; done
check "Direct lane: a Tier 1 implementer, ONE review by one reviewer, the fix is not reviewed again: the checks decide" "$(echo "$OUT" | grep -c '(Direct lane)') $(grep -c 'S-6-impl-[12].md .*--role express_implement' $PLD/rm.log) $(grep -c '^S-6 r1 k=1 POOL=express_review$' $PLD/review2.log) $(grep -c '^S-6 ' $PLD/review2.log) $(ST S-6) $(grep -c 'S-6 r2: direct lane, review already given -> the checks decide' $SK/.maxxfactory/pipeline/pipeline.log)" "1 2 1 1 2 approved 1"
RW=$SCR/rbrepo; mkdir -p $RW && cd $RW && git init -q && echo base > a.txt && git add -A && git -c user.email=t@t -c user.name=t commit -qm init && RWB=$(git branch --show-current)
git worktree add -q -b t1 $SCR/rbrepo-t1 HEAD; (cd $SCR/rbrepo-t1 && echo blocker-v1 > p.txt && git add -A && git -c user.email=t@t -c user.name=t commit -qm "maxxfactory-stack P-1 r1" && echo mine > own.txt)
echo blocker-final > p.txt && git add -A && git -c user.email=t@t -c user.name=t commit -qm "feat: p [P-1]"
OUT=$(cd $SCR/rbrepo-t1 && STACK_DROP=1 $H/bin/rebase-wt $SCR/rbrepo-t1 $RWB 2>&1)
check "rebase-wt STACK_DROP: the stack commit is left behind, the blocker's merged version wins, the ticket's own work stays uncommitted" "$(echo "$OUT" | grep -c '^REBASED') $(cat $SCR/rbrepo-t1/p.txt) $(git -C $SCR/rbrepo-t1 rev-list --count $RWB..HEAD) $(git -C $SCR/rbrepo-t1 status --porcelain | tr -d ' ?')" "1 blocker-final 0 own.txt"
unset MAXXFACTORY_REPO PIPELINE_SYNC PIPELINE_RUN_MODEL PIPELINE_REVIEW
echo "--- ETA on measured durations and its own track record; ACCELERATE and ASK OWNER; eta-guard; tier profile"
E2=$SCR/eta2; mkdir -p $E2/.maxxfactory/pipeline && cd $E2 && git init -q && echo x > a && git add -A && git -c user.email=t@t -c user.name=t commit -qm init
E2B=$(git branch --show-current)
E2S() { printf '{"branch": "%s", "per_unit_min": 60, "done": ["d1","d2","d3","d4","d5","d6","d7","d8"], %s}\n' "$E2B" "$1" > $E2/.maxxfactory/state.json; }
E2E() { ETA_LOAD=0 MAXXFACTORY_REPO=$E2 $H/bin/eta "$@"; }
E2J() { E2E --json | python3 -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
E2S '"queue": ["Q1", "Q2"], "inflight": {}'
check "eta: before 8 merged tickets are measured, the plan's own numbers" "$(E2J "d['minutes'], d['slip_rate'], d['converging']")" "120 0.0 True"
python3 -c "
import datetime as d
n=d.datetime.now()-d.timedelta(hours=30)
f=lambda t: t.strftime('%m-%d %H:%M:%S')
for i in range(1,9):
    print('%s d%d r1: started (/x)' % (f(n), i)); print('%s d%d r4: MERGED (COMMITTED abc d%d)' % (f(n+d.timedelta(minutes=200)), i, i))" > $E2/.maxxfactory/pipeline/pipeline.log
rm -f $E2/.maxxfactory/eta-history.jsonl
check "eta: a queued ticket never counts for less than the project measured (200 min each, not 60)" "$(E2J "d['minutes']")" "400"
E2S '"queue": ["Q1", "Q2"], "inflight": {}, "est": {"Q1": {"min": 10, "at": "2026-01-01T00:00:00+00:00"}, "Q2": {"min": 500, "at": "2026-01-01T00:00:00+00:00"}}'
check "eta: an estimate can add time, never take measured time away" "$(E2J "d['minutes']")" "700"
E2S '"queue": ["Q1", "Q2"], "inflight": {}'
HROW() { python3 -c "
import json,sys,datetime as d
n=d.datetime.now(d.timezone.utc)
print(json.dumps(dict({'at': (n-d.timedelta(hours=float(sys.argv[1]))).isoformat(), 'end': (n+d.timedelta(minutes=float(sys.argv[2]))).isoformat(), 'total': 1}, **json.loads(sys.argv[3]))))" "$@"; }
HROW 10 -9999 '{}' > $E2/.maxxfactory/eta-history.jsonl
check "track record: readings of an older model are not compared" "$(E2J "d['slip_rate'], d['converging']")" "0.0 True"
HROW 10 220 '{"model": 2, "scope": 9}' > $E2/.maxxfactory/eta-history.jsonl
check "track record: the date moved 3 h in 10 h -> the date shown is stretched (400 / 0.7), in the one format, the movement said once in a REPLAN line" "$(E2J "d['slip_rate'], d['converging'], round((__import__('datetime').datetime.fromisoformat(d['end'])-__import__('datetime').datetime.fromisoformat(d['at'])).total_seconds()/600)") $(E2E | grep -c 'schedule alone') $(E2E | grep -c 'REPLAN: the ETA moved +3 h in the last 10 h (0.30 h per hour): 1 ticket(s) added since')" "0.3 True 57 0 1"
HROW 10 -170 '{"model": 2, "scope": 10}' > $E2/.maxxfactory/eta-history.jsonl
check "track record: 0.8 h per hour or more and nothing finished -> still a date, five times the schedule, coordinator replans without asking for cuts" "$(E2J "d['converging'], d['milestones'], round((__import__('datetime').datetime.fromisoformat(d['end'])-__import__('datetime').datetime.fromisoformat(d['at'])).total_seconds()/60/d['minutes'])") $(E2E | grep -c 'no credible ETA') $(E2E | grep -c 'The schedule is not trusted: the date shown is forecast') $(E2E | grep -c '^ASK OWNER:')" "False [] 5 0 1 0"
rm -f $E2/.maxxfactory/eta-history.jsonl
E2S '"queue": ["Q1", "Q2", "Q3"], "blockers": {"Q2": ["Q1"], "Q3": ["Q2"]}, "owner_wait": {"Q3": "sign the copy"}, "inflight": {"L": {"stage": "implement", "round": 7, "wt": "/nonexistent"}, "A1": {"stage": "approved", "round": 1, "wt": "/nonexistent"}, "HD": {"stage": "hold"}}, "est": {"HD": {"min": 60, "at": "2026-01-01T00:00:00+00:00"}}'
OUT=$(E2E)
check "ACCELERATE: automation left off, approved not merged, past round 5, held outside the clock, ready tickets by work behind them" "$(echo "$OUT" | grep -c '^ACCELERATE: pipeline.auto_merge is off\|^ACCELERATE: pipeline.auto_start is off') $(echo "$OUT" | grep -c '^ACCELERATE: 1 approved, not merged (A1)') $(echo "$OUT" | grep -c '^ACCELERATE: 1 past round 5 (L r7)') $(echo "$OUT" | grep -c '^ACCELERATE: 1 in flight outside the clock (HD hold)') $(echo "$OUT" | grep -c '^ACCELERATE: 1 ready and not started, most work behind them first: Q1 (1 behind)')" "2 1 1 1 1"
check "ASK OWNER: only direct waits; an old estimate on a held ticket makes the date a guess" "$(echo "$OUT" | grep -c '^ASK OWNER: L') $(echo "$OUT" | grep -c '^ASK OWNER: Q3 waits on you: sign the copy') $(echo "$OUT" | grep -c 'REPLAN: HD (hold) is outside the clock and its estimate is')" "0 1 1"
check "eta JSON: no review churn or inherited asks" "$(E2J "d['ask_owner']")" "['Q3 waits on you: sign the copy']"
OUT=$("$H/bin/pipeline" status)
check "status reports the owner dependency without asking again" "$(echo "$OUT" | grep -c '^RUN: .*sign the copy') $(echo "$OUT" | grep -c '^ASK OWNER:')" "1 0"
G() { printf '%s' "$1" | $H/bin/eta-guard 2>$SCR/guard.err; echo $?; }
ln -s "$MAXXFACTORY_CONFIG_DIR" "$SCR/prior-settings"
check "eta-guard: worker sessions with either runtime marker skip coordinator reporting" "$(MAXXFACTORY_SESSION_ID= PRIOR_CONFIG_DIR="$SCR/prior-settings" PRIOR_COORDINATOR=claude PRIOR_SESSION_ID=previous PRIOR_SESSION_MODEL=worker PRIOR_MODEL_RUN=1 G '{"cwd":"'$E2'","last_assistant_message":"STATUS: done"}') $(MAXXFACTORY_MODEL_RUN=1 G '{"cwd":"'$E2'","last_assistant_message":"STATUS: done"}')" "0 0"
check "eta-guard: a run is active and the message has no ETA -> sent back with the bars" "$(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"Four tickets are running.\"}") $(grep -c 'shows no ETA' $SCR/guard.err) $(grep -c '^RUN: \|[█░]' $SCR/guard.err | awk '{print ($1 >= 2)}') $(grep -c '^ACCELERATE: ' $SCR/guard.err | awk '{print ($1 >= 1)}')" "2 1 1 1"
check "eta-guard: a message with the bar and its ETA passes; a continuation asked by a stop hook is never blocked again" "$(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"Work in progress. 1 blocker waiting for you.\\nBlocker 1: sign the copy (Q3)\\n[███░░] 60%  3 done  |  ETA Mon 10:00 EST (±20 min)\\nOptimizations: none found\"}") $(G "{\"cwd\": \"$E2\", \"stop_hook_active\": true, \"last_assistant_message\": \"x\"}") $(G "not json")" "0 0 0"
E2S '"queue": ["Q1", "Q2"], "inflight": {"L": {"stage": "implement", "round": 1, "wt": "/nonexistent"}}, "milestones": [{"id": "m0", "name": "Zero done", "issues": ["d1"]}, {"id": "m1", "name": "First open", "issues": ["L", "Q1"]}, {"id": "m2", "name": "Second open", "issues": ["Q2"]}]'
check "eta-guard: every milestone that is not finished must have its bar; the nearest one and the total are not enough; done ones may be left out" "$(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"First open  [██░░] 40%  |  ETA Mon 10:00 EST\\nAll [███░] 60%  |  ETA Tue 10:00 EST\\nOptimizations: none found\"}") $(grep -c 'leaves out the bar of 1 milestone(s) that are not finished (Second open)' $SCR/guard.err) $(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"First open  [██░░] 40%  |  ETA Mon 10:00 EST\\nSecond open [░░░░] 0%  |  ETA Tue 09:00 EST\\nAll [███░] 60%  |  ETA Tue 10:00 EST\\nOptimizations: none found\"}")" "2 1 0"
E2S '"queue": [], "inflight": {}'
check "eta-guard: no run, no project, nothing asked" "$(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"x\"}") $(G "{\"cwd\": \"/\", \"last_assistant_message\": \"x\"}")" "0 0"
printf '%s\n' '{"sessions":{"coord":{"phase":"coordinate"},"plan":{"phase":"planning"}}}' > "$E2/.maxxfactory/model-policy.json"
guard_message() { G "{\"cwd\":\"$E2\",\"session_id\":\"$1\",\"last_assistant_message\":\"$2\"}"; }
check "eta-guard: coordinator continues after the final ticket" "$(guard_message coord 'Work in progress.') $(grep -c 'gate session --confirmed' "$SCR/guard.err")" "2 1"
check "eta-guard: respect completion, pause, handoff and a named blocker" "$(guard_message coord 'Work complete. You can safely close this session.') $(guard_message coord 'Work paused.') $(guard_message coord 'Run handed off.') $(guard_message coord 'External blocker: sign in')" "0 0 0 0"
check "eta-guard: no closure nudge for planners, workers or unrelated sessions" "$(guard_message plan x) $(MAXXFACTORY_MODEL_RUN=1 guard_message coord x) $(guard_message unknown x)" "0 0 0"
mkdir -p "$E2/.maxxfactory/jobs"
printf '{"name":"checks","status":"running","pid":%s}\n' "$$" > "$E2/.maxxfactory/jobs/checks.json"
check "eta-guard: a live job defeats both premature closure and a premature blocker" "$(guard_message coord 'Work complete. You can safely close this session.') $(guard_message coord 'External blocker: login')" "2 2"
rm "$E2/.maxxfactory/jobs/checks.json"
E2S '"queue":["Q"],"inflight":{}'
check "eta-guard: recover a stopped coordinator with a queued ticket" "$(guard_message coord 'Work in progress.') $(grep -c 'Continue the run' "$SCR/guard.err")" "2 1"
E2S '"queue":["Q"],"owner_wait":{"Q":"login"}'
check "eta-guard: challenge a second unrecorded technical choice" "$(guard_message coord 'Work in progress. 1 blocker waiting for you.\nBlocker 1: login (Q)\nDECISION NEEDED: choose which file to edit') $(grep -c 'Remove unrecorded asks' "$SCR/guard.err")" "2 1"
check "eta-guard: a bare blocker needs the action list even without an ETA" "$(guard_message coord 'External blocker: login') $(grep -c '^Blocker 1: login (Q)' "$SCR/guard.err")" "2 1"
check "eta-guard: an owner-only dependency with visible actions allows waiting" "$(guard_message coord 'Work in progress. 1 blocker waiting for you.\nBlocker 1: login (Q)\nExternal blocker: login')" "0"
E2S '"queue":[],"inflight":{"L":{"stage":"triage"}}'
check "eta-guard: even complete progress bars cannot end execution early" "$(guard_message coord '[██░░] ETA tomorrow. Optimizations checked.')" "2"
rm "$E2/.maxxfactory/model-policy.json"
E2S '"queue": [], "inflight": {}'
CLAUDE_CONFIG_DIR=$SCR/ccg $H/bin/eta-guard install >/dev/null; CLAUDE_CONFIG_DIR=$SCR/ccg $H/bin/eta-guard install >/dev/null
check "eta-guard install: one Stop hook in the user settings, idempotent; uninstall removes it" "$(J $SCR/ccg/settings.json "len(d['hooks']['Stop']), d['hooks']['Stop'][0]['hooks'][0]['type'], d['hooks']['Stop'][0]['hooks'][0]['command'].endswith('/bin/eta-guard')") $(CLAUDE_CONFIG_DIR=$SCR/ccg $H/bin/eta-guard uninstall >/dev/null; J $SCR/ccg/settings.json "'Stop' in d['hooks']")" "1 command True False"
TP() { (cd $1 && python3 -c "import os,sys;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l;r=l.roles({});print(r['implement'],r['fix'],r['escalate'],r['review'],r['plan_review'])"); }
check "tier profile standard: the default roles" "$(TP $E2)" "[2] [2] [2] [2] [0, 1]"
E2S '"queue": [], "inflight": {}, "tier_profile": "max"'
check "tier profile max: Tier 1 implements, fixes and reviews in this project; planning stays Tier 0 first; another project is untouched" "$(TP $E2) | $(TP $SCR/repo3)" "[1] [1] [1] [1] [0, 1] | [2] [2] [2] [2] [0, 1]"
check "templates: a new project starts on the standard profile with auto merge and auto start on" "$(J $H/templates/state.json "d['tier_profile'], d['pipeline']")" "standard {'auto_merge': True, 'auto_start': True}"
echo "--- handoff: a coordinator leaves only on a state the next one can take without a question"
HO=$SCR/ho; mkdir -p $HO/.maxxfactory/pipeline && (cd $HO && git init -q -b main && echo x > a && git add a && git -c user.email=t@t -c user.name=t commit -qm init)
HOS() { printf '{"project": "Demo", "branch": "main", "done": ["D1"], "queue": ["Q1"], %s}\n' "$1" > $HO/.maxxfactory/state.json; }
HOX() { (cd $HO && ETA_LOAD=0 $H/bin/handoff "$@" 2>&1; echo "rc=$?"); }
HOS '"push": true, "pipeline": {}, "inflight": {"T1": {"stage": "triage", "round": 5, "why": "review not converging"}, "H1": {"stage": "hold"}, "A1": {"stage": "approved", "round": 1}, "R1": {"stage": "review", "round": 2}}'
echo y > $HO/b; git -C $HO worktree add -q -b maxxfactory/Z9 $SCR/ho-wt/Z9 main; echo w > $SCR/ho-wt/Z9/w.txt
OUT=$(HOX check)
check "handoff check: approved not merged, commits with no upstream, a triage, a held ticket, the dirty checkout and a stray worktree each block; a ticket under the clock does not" "$(echo "$OUT" | grep -c '^BLOCK merge: 1 approved, not merged (A1)\|^BLOCK push: .*no upstream\|^BLOCK T1: T1 is in triage: review not converging\|^BLOCK H1: H1 is driven by hand (stage hold)\|^BLOCK repo: 1 uncommitted change(s) in the main checkout (b)\|^BLOCK Z9: worktree .*Z9 holds work') $(echo "$OUT" | grep -c 'R1') $(echo "$OUT" | tail -2 | tr '\n' ' ')" "6 0 handoff: 6 BLOCK line(s) left rc=1 "
OUT=$(HOX prompt --carry T1 "x")
check "handoff prompt: refused while a BLOCK is left, nothing written; what is one command away from done is never carried" "$(echo "$OUT" | grep -c '^CARRY T1: x\|refused, 5 BLOCK line(s) left\|^rc=1') $(test -e $HO/.maxxfactory/handoff.md && echo written || echo none) $(HOX prompt --carry merge "later" | grep -c 'merge cannot be carried\|^rc=1')" "3 none 2"
touch $HO/.git/MERGE_HEAD
check "handoff check: a git operation in progress in the repo blocks" "$(HOX check | grep -c '^BLOCK git: .*MERGE_HEAD')" "1"
rm $HO/.git/MERGE_HEAD
HOS '"push": false, "project_id": "p-1", "pipeline": {"auto_merge": true}, "owner_wait": {"Q1": "sign the copy"}, "inflight": {"T1": {"stage": "triage", "round": 5, "why": "review not converging"}, "H1": {"stage": "hold"}, "A1": {"stage": "approved", "round": 1}}'
CARRY=(--carry T1 "finding 3 is wrong, see out/T1-review-5.md" --carry H1 "manual pass half done" --carry repo "the owner's scratch file" --carry Z9 "a spike, keep")
OUT=$(HOX prompt "${CARRY[@]}")
check "handoff prompt: a project in Linear needs the url of the handoff comment" "$(echo "$OUT" | grep -c '^BLOCK linear: \|^rc=1') $(test -e $HO/.maxxfactory/handoff.md && echo written || echo none)" "2 none"
OUT=$(HOX prompt "${CARRY[@]}" --note "the lint check flakes once in five" --linear https://linear.example/c1)
check "handoff prompt: the next coordinator gets the entry point, the verdict, every carried text, the notes, the owner's open items and the Linear comment" "$(echo "$OUT" | grep -c '^# Handoff: Demo\|Invoke the skill .maxxfactory-continue.\|^RUN: \|^- \*\*T1\*\* (T1 is in triage: review not converging): finding 3 is wrong, see out/T1-review-5.md\|^- \*\*H1\*\* .*: manual pass half done\|^- \*\*repo\*\* .*scratch file\|^- \*\*Z9\*\* .*: a spike, keep\|^- the lint check flakes once in five\|^Blocker 1: sign the copy (Q1)\|^- Linear handoff comment: https://linear.example/c1\|^rc=0')" "11"
check "handoff prompt: written to the project, recorded in the state, shown again by show" "$(cmp -s <(echo "$OUT" | sed -n '/^# Handoff/,/^(written to/p' | sed '$d' | sed '$d') $HO/.maxxfactory/handoff.md && echo same) $(J $HO/.maxxfactory/state.json "sorted(d['handoff']['carried']), d['handoff']['linear'], d['handoff']['notes']") $(HOX show | grep -c '^handoff written 0 min ago\|^# Handoff: Demo\|^rc=0')" "same ['H1', 'T1', 'Z9', 'repo'] https://linear.example/c1 1 3"
check "handoff: nothing is merged, removed, committed or stopped by the script" "$(cat $HO/b) $(cat $SCR/ho-wt/Z9/w.txt) $(git -C $HO log --oneline | wc -l | tr -d ' ') $(J $HO/.maxxfactory/state.json "sorted(d['inflight'])")" "y w 1 ['A1', 'H1', 'T1']"
check "handoff prompt --linear none: said in the prompt" "$(HOX prompt "${CARRY[@]}" --linear none | grep -c 'No Linear handoff comment was posted\|^rc=0')" "2"
rm $HO/b; git -C $HO worktree remove --force $SCR/ho-wt/Z9; git -C $HO branch -q -D maxxfactory/Z9
HOS '"pipeline": {"auto_merge": true}, "inflight": {"R1": {"stage": "review", "round": 2}}'
check "handoff: a run fully under the clock is clean, and the prompt says nothing was carried" "$(HOX check | tr '\n' ' ') $(HOX prompt | grep -c '^Nothing: every ticket is under the clock')" "handoff: clean, 0 carried rc=0  1"
printf '# Plan\n' > $HO/PLAN.md; (cd $HO && $H/bin/decision add --change "a -> b" --source 'user:"do b"' --by owner --linear pending >/dev/null 2>&1); git -C $HO add PLAN.md; git -C $HO -c user.email=t@t -c user.name=t commit -qm plan
check "handoff check: a decision not mirrored blocks" "$(HOX check | grep -c '^BLOCK decisions: ')" "1"
check "handoff: the run may call it without a prompt, and continue reads it" "$(grep -c 'bin/handoff \*' $H/templates/permissions.json) $(grep -c 'bin/handoff show' $H/skills/maxxfactory-continue/SKILL.md)" "2 1"
echo "--- no ticket outside a milestone: created filed, loose ones named, ranked and filed"
UF=$SCR/uf; mkdir -p $UF/.maxxfactory/tickets && (cd $UF && git init -q -b main && cp $H/templates/PLAN.md PLAN.md && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
cat > $UF/.maxxfactory/state.json <<'JSON'
{"project": "U", "project_id": "proj-u", "team": "ENG", "branch": "main", "done": ["U-3"], "queue": ["U-1", "U-2", "U-9"], "inflight": {},
 "milestones": [{"id": "core", "name": "Core", "linear_id": "lu1", "issues": ["U-1", "U-2"]}, {"id": "polish", "name": "Polish", "linear_id": "lu2", "issues": ["U-3"]}],
 "blockers": {"U-9": ["U-1"], "U-2": ["U-1"]}, "ideas": {"issues": ["U-20"], "linear_milestone_id": "lu-ideas"}}
JSON
printf 'Touches: src/api/a.py, src/api/b.py\n' > $UF/.maxxfactory/tickets/U-2.md; printf 'Touches: src/api/b.py\n' > $UF/.maxxfactory/tickets/U-9.md
python3 - <<PY
import json
I = lambda n, **k: dict({'id': 'u%d' % n, 'identifier': 'U-%d' % n, 'title': 't%d' % n, 'projectId': 'proj-u'}, **k)
json.dump({'team': 'ENG', 'project_id': 'proj-u', 'relations': [], 'updates': [],
           'milestones': [{'id': 'lu1', 'name': 'Core', 'projectId': 'proj-u'}, {'id': 'lu2', 'name': 'Polish', 'projectId': 'proj-u'}, {'id': 'lu-ideas', 'name': 'Ideas (unscheduled)', 'projectId': 'proj-u'}],
           'issues': [I(1, projectMilestoneId='lu1'), I(2, projectMilestoneId='lu1'), I(3, projectMilestoneId='lu2', state='completed'), I(9), I(10), I(11, projectMilestoneId='lu2'),
                      I(12, state='canceled'), I(20, projectMilestoneId='lu-ideas')]}, open('$SCR/lin-u.json', 'w'))
PY
python3 $H/tests/fake_linear.py $SCR/lin-u.json $SCR/lin-u.port & UPID=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -s $SCR/lin-u.port ] && break; sleep 0.3; done
UM() { (cd $UF && LINEAR_API_URL=http://127.0.0.1:$(cat $SCR/lin-u.port)/graphql LINEAR_API_KEY=fake-key MAXXFACTORY_REPO=$UF ETA_LOAD=0 $H/bin/milestone "$@" 2>&1; echo "rc=$?"); }
check "lib: an open ticket in no milestone is unfiled; a state without milestones is one implicit milestone" "$(cd $UF && python3 -c "
import os,sys,json;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l;s=json.load(open('.maxxfactory/state.json'));print(l.unfiled_tickets(s), l.unfiled_tickets(dict(s, milestones=[])))")" "['U-9'] []"
check "eta: a loose ticket is a REPLAN line that names it and the command" "$(cd $UF && MAXXFACTORY_REPO=$UF ETA_LOAD=0 $H/bin/eta | grep -c 'REPLAN: 1 ticket(s) in no milestone (U-9): .*bin/milestone file')" "1"
OUT=$(UM unfiled)
check "unfiled: the loose ticket with the milestones ranked (its blocker and a shared file put Core first), exit 1" "$(echo "$OUT" | grep -c '^UNFILED U-9: in no milestone') $(echo "$OUT" | grep -m1 'FIT ' | grep -c 'FIT core (Core) score 5: blocked by U-1; shares 1 touched path(s); open') $(echo "$OUT" | grep -c 'FIT polish (Polish) score 0: finished: filing reopens it') $(echo "$OUT" | tail -1)" "1 1 1 rc=1"
OUT=$(UM unfiled --from-linear)
check "unfiled --from-linear: issues created by hand are found (no milestone, or unknown to the state); done, canceled and ideas are not" "$(echo "$OUT" | grep '^UNFILED' | tr '\n' '|')" "UNFILED U-9: in no milestone|UNFILED U-10: in Linear, in no milestone, unknown to the state|UNFILED U-11: in the Linear milestone 'Polish', unknown to the state|"
OUT=$(UM file U-9)
check "file without --into: the ranking, nothing changed, exit 2" "$(echo "$OUT" | grep -c 'FIT core\|^nothing filed\|^rc=2') $(J $UF/.maxxfactory/state.json "d['milestones'][0]['issues']")" "3 ['U-1', 'U-2']"
check "file: a ticket already filed, an idea, an unknown milestone and a missing source are refused" "$(UM file U-1 --into polish --by owner --source 'user:"x"' | grep -c 'INVALID: U-1 already belongs to milestone core') $(UM file U-20 --into core --by owner --source 'user:"x"' | grep -c 'INVALID: U-20 is an idea') $(UM file U-9 --into nope --by owner --source 'user:"x"' | grep -c "INVALID: no milestone 'nope'") $(UM file U-9 --into core | grep -c 'INVALID: --into needs --by')" "1 1 1 1"
OUT=$(UM file U-9,U-10 --into core --by owner --source 'user:"file them"')
check "file --into: decision logged, issues moved in Linear, in the milestone and the queue, schedule recomputed" "$(echo "$OUT" | grep -c 'ticket(s) filed in core (D-\|^rc=0') $(grep -c 'U-9, U-10 filed in milestone Core' $UF/PLAN.md) $(J $SCR/lin-u.json "[i.get('projectMilestoneId') for i in d['issues'] if i['identifier'] in ('U-9','U-10')]") $(J $UF/.maxxfactory/state.json "d['milestones'][0]['issues'], d['queue'], d['stages']")" "2 1 ['lu1', 'lu1'] ['U-1', 'U-2', 'U-9', 'U-10'] ['U-1', 'U-10', 'U-2', 'U-9'] [['U-1', 'U-10'], ['U-2', 'U-9']]"
check "after filing: nothing loose in the state, no REPLAN line" "$(UM unfiled | tail -2 | tr '\n' ' ') $(cd $UF && MAXXFACTORY_REPO=$UF ETA_LOAD=0 $H/bin/eta | grep -c 'in no milestone')" "0 ticket(s) to file rc=0  0"
kill $UPID 2>/dev/null; wait $UPID 2>/dev/null
echo '{"project": {"name": "P"}, "milestones": [{"name": "M1"}], "tickets": [{"slug": "a", "title": "A", "milestone": "M1", "estimate": 1, "touches": ["a.py"]}, {"slug": "b", "title": "B", "estimate": 1, "touches": ["b.py"]}]}' > $SCR/imp-u.json
check "linear import: a ticket without a milestone is refused before anything is created" "$($H/bin/linear import $SCR/imp-u.json --team ENG --dry-run 2>&1 | grep -c "tickets in no milestone: \['b'\]")" "1"
echo "--- ticket lanes: every ticket of a plan gets the fastest safe lane; the bars count them; a date in one format; optimizations always"
TL() { python3 -c "
import os,sys,json;sys.path.insert(0,os.environ['H']+'/bin');import maxxfactory_lib as l
spec=json.loads(sys.argv[1]);print(*['%s=%s' % (s, v['lane'] if not v['error'] else 'ERR') for s, v in l.ticket_lanes(spec).items()])" "$1"; }
check "ticket lane: small and safe is direct, bigger is express, a risk flag or no size is full, mechanical is direct" "$(TL '{"risk": ["payments"], "tickets": [{"slug": "a", "title": "A", "lines": 80, "touches": ["a.py"]}, {"slug": "b", "title": "B", "lines": 300, "touches": ["b.py"]}, {"slug": "c", "title": "Refund flow", "lines": 40, "touches": ["c.py"], "risk": ["payments"]}, {"slug": "d", "title": "D", "touches": ["d.py"]}, {"slug": "e", "title": "E", "lines": 80, "touches": ["1", "2", "3", "4"]}, {"slug": "f", "title": "Rename", "mechanical": true, "lines": 900, "touches": ["f"]}]}')" "a=direct b=express c=full d=full e=express f=direct"
check "ticket lane: no risk list on the plan, or lanes turned off, keeps every ticket on full" "$(TL '{"tickets": [{"slug": "a", "title": "A", "lines": 80, "touches": ["a.py"]}]}') $(TL '{"risk": [], "ticket_lanes": "off", "tickets": [{"slug": "a", "title": "A", "lines": 80, "touches": ["a.py"]}]}')" "a=full a=full"
check "ticket lane override: heavier always; lighter needs its reason; never past a risk flag or a missing size" "$(TL '{"risk": [], "tickets": [{"slug": "a", "title": "A", "lines": 80, "touches": ["a.py"], "lane": "full"}, {"slug": "b", "title": "B", "lines": 300, "touches": ["b.py"], "lane": "direct"}, {"slug": "c", "title": "C", "lines": 300, "touches": ["c.py"], "lane": "direct", "lane_why": "one constant"}, {"slug": "d", "title": "D", "touches": ["d.py"], "lane": "express", "lane_why": "x"}, {"slug": "e", "title": "Log in page", "lines": 10, "touches": ["e.py"], "lane": "direct", "lane_why": "x"}]}')" "a=full b=ERR c=direct d=ERR e=ERR"
LP=$SCR/lanes-proj; mkdir -p $LP/.maxxfactory/plan && (cd $LP && git init -q -b main && cp $H/templates/PLAN.md PLAN.md && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
cat > $LP/.maxxfactory/plan/tickets.json <<'JSON'
{"project": {"name": "P"}, "risk": ["auth"], "milestones": [{"name": "M1 Base"}, {"name": "M2 More"}],
 "tickets": [{"slug": "a", "title": "A", "milestone": "M1 Base", "estimate": 1, "lines": 80, "touches": ["src/a.py"]},
             {"slug": "b", "title": "B", "milestone": "M1 Base", "estimate": "M", "lines": 300, "touches": ["src/b.py"], "blocked_by": ["a"]},
             {"slug": "c", "title": "Login form", "milestone": "M2 More", "estimate": 2, "lines": 60, "touches": ["src/c.py"], "risk": ["auth"]},
             {"slug": "d", "title": "D", "milestone": "M2 More", "estimate": 1, "touches": ["src/d.py"]}]}
JSON
echo '{"milestones": {"M1 Base": "l1", "M2 More": "l2"}, "tickets": {"a": {"identifier": "E-1"}, "b": {"identifier": "E-2"}, "c": {"identifier": "E-3"}, "d": {"identifier": "E-4"}}}' > $LP/.maxxfactory/plan/tickets.created.json
echo '{"project": "P", "branch": "main", "done": [], "queue": [], "inflight": {}}' > $LP/.maxxfactory/state.json
LM() { (cd $LP && MAXXFACTORY_REPO=$LP ETA_LOAD=0 $H/bin/milestone "$@" 2>&1; echo "rc=$?"); }
OUT=$(LM lanes $LP/.maxxfactory/plan/tickets.json)
check "milestone lanes FILE: the plan names the lane of every ticket and why" "$(echo "$OUT" | grep -c -e '^Ticket lanes: 1 direct, 1 express, 2 full' -e '^  direct: a (80 lines, 1 touched path' -e '^  express: b (300 lines, 1 touched path' -e '^  full: c (risk flag: auth); d (not sized in' -e '^rc=0')" "5"
LM seed $LP/.maxxfactory/plan/tickets.json >/dev/null
check "seed: the lanes of a new project's tickets are recorded for the pipeline" "$(J $LP/.maxxfactory/state.json "sorted(d['lanes'].items())")" "[('E-1', 'direct'), ('E-2', 'express')]"
LE() { (cd $LP && MAXXFACTORY_REPO=$LP ETA_LOAD=0 $H/bin/eta "$@"); }
OUT=$(LE)
check "eta: every open milestone says how many tickets left run on each lane; the total line does not repeat it" "$(echo "$OUT" | grep -c 'M1 Base .*|  ETA .*|  left: 1 direct, 1 express, 0 full$') $(echo "$OUT" | grep -c 'M2 More .*|  ETA .*|  left: 0 direct, 0 express, 2 full$') $(LE --json | python3 -c "import json,sys;print([m['lanes'] for m in json.load(sys.stdin)['milestones']])")" "1 1 [{'direct': 1, 'express': 1, 'full': 0}, {'direct': 0, 'express': 0, 'full': 2}]"
check "eta: tickets with no size are an ACCELERATE line (they cannot take a faster lane until sized)" "$(echo "$OUT" | grep -c '^ACCELERATE: 1 queued ticket(s) have no size or no risk declaration, so they run on the full lane (E-4)')" "1"
python3 -c "
import json;p='$LP/.maxxfactory/state.json';s=json.load(open(p));s['lanes']={};s['inflight']={'E-1': {'stage': 'implement', 'round': 1, 'wt': '/nonexistent'}};s['queue'].remove('E-1');json.dump(s,open(p,'w'))"
OUT=$(LM lanes)
check "milestone lanes: a queued ticket with a faster lane in its plan file is named; one in flight never changes lane" "$(echo "$OUT" | grep -c -e '^FASTER E-2: full -> express (300 lines, 1 touched path' -e '^1 queued ticket(s) could run on a faster lane' -e '^rc=1') $(echo "$OUT" | grep -c 'E-1')" "3 0"
check "eta: a faster lane left unused is an ACCELERATE line with its command" "$(LE | grep -c '^ACCELERATE: 1 queued ticket(s) could run on a faster lane (E-2 full -> express): bin/milestone lanes --apply')" "1"
check "milestone lanes --apply: a logged decision, the lane recorded; without a source it is refused" "$(LM lanes --apply | grep -c 'needs --by') $(LM lanes --apply --by owner --source 'user:"go faster"' | grep -c '^1 lane(s) recorded (D-\|^rc=0') $(J $LP/.maxxfactory/state.json "d['lanes']") $(grep -c 'lane of 1 queued ticket(s) lowered: E-2 full -> express' $LP/PLAN.md) $(LM lanes | grep -c 'no queued ticket has a faster lane')" "1 2 {'E-2': 'express'} 1 1"
HROW 10 -170 '{"model": 2, "scope": 10, "done": 7}' > $E2/.maxxfactory/eta-history.jsonl
E2S '"queue": ["Q1", "Q2"], "inflight": {}'
check "eta: a schedule that slipped 0.8 h per hour or more still gives one date, forecast from the measured rate (2 left at 1 done in 10 h = 20 h)" "$(E2J "d['converging'], round((__import__('datetime').datetime.fromisoformat(d['end'])-__import__('datetime').datetime.fromisoformat(d['at'])).total_seconds()/3600)") $(E2E | grep -c 'no credible ETA\|schedule alone') $(E2E | grep -c '] .*|  ETA [A-Z][a-z][a-z] [0-9:]* [A-Z]* (±7 h)$') $(E2E | grep -c 'REPLAN: the ETA moved .*The schedule is not trusted: the date shown is forecast from the measured rate (1 ticket(s) done in those hours, 2 left)')" "False 20 0 1 1"
rm -f $E2/.maxxfactory/eta-history.jsonl
E2S '"queue": ["Q1"], "inflight": {"L": {"stage": "implement", "round": 1, "wt": "/nonexistent"}}'
BARS=$(E2E | grep '[█░]' | python3 -c "import json,sys;print(json.dumps(sys.stdin.read())[1:-1])")
check "eta-guard: the bars without any optimization are sent back; with an Optimizations section, or the ACCELERATE lines, the message passes" "$(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"$BARS\"}") $(grep -c 'proposes no optimization' $SCR/guard.err) $(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"$BARS\\nOptimizations: none found; checked lanes, order and parallel starts.\"}") $(G "{\"cwd\": \"$E2\", \"last_assistant_message\": \"$BARS\\nACCELERATE: pipeline.auto_start is off\"}")" "2 1 0 0"
E2S '"queue": [], "inflight": {}'
# --- Remote machines (2026-12-03): one machine drives a project's run; an imported roster takes this machine's home.
RH=$SCR/rh; mkdir -p $RH/.maxxfactory; echo '{"project": "P", "branch": "main", "done": [], "queue": [], "inflight": {}, "run_host": {"host": "other-box"}}' > $RH/.maxxfactory/state.json
RHS() { (cd $RH && MAXXFACTORY_HOST=me-box $H/bin/"$@" 2>&1; echo "rc=$?"); }
check "run_host: every command that moves a ticket is refused on another machine (exit 2); status still reads" "$(RHS pipeline fix T-1 /dev/null | grep -c "belongs to machine 'other-box', not 'me-box'") $(RHS pipeline merge T-1 s b | tail -1) $(RHS pipeline start T-1 | tail -1) $(RHS pipeline retry T-1 | tail -1)" "1 rc=2 rc=2 rc=2"
check "state host claim: refused while another machine holds the run; --force takes it" "$(RHS state host claim | grep -c 'belongs to machine') $(RHS state host claim --force | grep -c 'belongs to me-box') $(J $RH/.maxxfactory/state.json "d['run_host']['host']")" "1 1 me-box"
check "state host release: the run goes to the named machine and this one is refused afterwards" "$(RHS state host release far-box | grep -c 'now belongs to far-box') $(J $RH/.maxxfactory/state.json "d['run_host']['moved_from']") $(RHS pipeline fix T-1 /dev/null | tail -1)" "1 me-box rc=2"
echo '{"project": "P", "branch": "main", "done": [], "queue": [], "inflight": {}}' > $RH/.maxxfactory/state.json
check "run_host: a project that never recorded a machine is taken by the first claim" "$(RHS state host claim | grep -c 'belongs to me-box') $(RHS state host | grep -c '"this_machine": "me-box"')" "1 1"
mkdir -p $SCR/imp; python3 -c "
import json;json.dump({'models': {'cx-b': {'cli': 'codex', 'model': 'gpt-6.1-terra', 'level': 2, 'vendor': 'openai', 'subscription': 'paid', 'env': {'CODEX_HOME': '/Users/<u>/.codex-b'}}}, 'note': 'see /home/<u>/x'}, open('$SCR/imp/models.json', 'w'))"
check "harness init --import: home paths of another machine are rewritten to this machine's home" "$(MAXXFACTORY_CONFIG_DIR=$SCR/imp/cfg $H/bin/harness init --import $SCR/imp/models.json >/dev/null; python3 -c "import json,os;r=json.load(open('$SCR/imp/cfg/models.json'));h=os.path.expanduser('~');print(r['models']['cx-b']['env']['CODEX_HOME']==h+'/.codex-b', r['note']==('see '+h+'/x'))")" "True True"
cat > $SCR/googlecli.py <<'EOF'
import sys; sys.path.insert(0, sys.argv[1]); import maxxfactory_lib as l
ad = l.adapters()
def ok(cli):
    m = {'cli': cli, 'model': 'gemini-4-hydrogen', 'level': 2, 'subscription': 'free'}
    return not [x for x in l.entry_problems({'models': {}}, 'k', m, ad) if 'run only through' in x]
print(ok('gemini'), ok('agy'), ok('vibe'))
EOF
check "vendor -> CLI: Google models run through Antigravity or the Gemini CLI, never another vendor's CLI" "$(python3 $SCR/googlecli.py $H/bin)" "True True False"
cat > $SCR/headless.py <<'EOF'
import sys; sys.path.insert(0, sys.argv[1]); import maxxfactory_lib as l
ad = {'codex': {'binary': 'codex', 'account_login': {'login': ['login'], 'login_headless': ['login', '--device-auth']}}}
print(l.login_fix({'cli': 'codex', 'home': None}, ad))
EOF
check "logins on a headless machine use the adapter's device-code login" "$(SSH_CONNECTION=x DISPLAY= WAYLAND_DISPLAY= python3 $SCR/headless.py $H/bin)" "codex login --device-auth"
BG=$SCR/bgstop; mkdir -p $BG/.maxxfactory; echo '{}' > $BG/.maxxfactory/state.json
(cd $BG && $H/bin/bgrun --name sleeper -- 'sleep 300' >/dev/null 2>&1 &) ; for i in 1 2 3 4 5 6 7 8 9 10; do [ -f $BG/.maxxfactory/jobs/sleeper.json ] && break; sleep 0.3; done
BGPID=$(J $BG/.maxxfactory/jobs/sleeper.json "d['pid']")
check "bgrun stop: the job and its processes are stopped" "$(cd $BG && $H/bin/bgrun stop sleeper | grep -c 'sleeper: stopped') $(kill -0 $BGPID 2>/dev/null && echo alive || echo gone) $(cd $BG && $H/bin/bgrun stop nope >/dev/null 2>&1; echo $?)" "1 gone 1"
AR=$SCR/ar/repo; mkdir -p $AR && git -C $AR init -q && git -C $AR -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C $AR worktree add -q $AR-wt/T-1 -b mf/T-1 2>/dev/null
mkdir -p $AR/.maxxfactory; echo '{"project": "P", "branch": "main", "inflight": {"T-1": {"wt": "/home/<u>/x-wt/T-1"}}, "run_host": {"host": "me-box", "moved_from": "far-box"}}' > $AR/.maxxfactory/state.json
mv $SCR/ar $SCR/ar2; AR=$SCR/ar2/repo
check "remote _arrive: home paths rewritten, worktrees repaired after the copy, the run taken here" "$(MAXXFACTORY_HOST=me-box $H/bin/remote _arrive $AR 2>&1 | grep -c '^arrived') $(J $AR/.maxxfactory/state.json "d['inflight']['T-1']['wt']==__import__('os').path.expanduser('~')+'/x-wt/T-1'") $(git -C $AR-wt/T-1 rev-parse --abbrev-ref HEAD 2>&1) $(J $AR/.maxxfactory/state.json "d['run_host']['host']")" "1 True mf/T-1 me-box"
RW=$SCR/rw/repo; mkdir -p $RW && git -C $RW init -q && git -C $RW -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C $RW worktree add -q $RW-wt/T-1 -b mf/T-1; mkdir -p $RW-wt/T-1/.tmp/view/deep; echo x > $RW-wt/T-1/.tmp/view/deep/f; chmod -R a-w $RW-wt/T-1/.tmp/view
check "a worktree with read-only directories left by a build is still removed" "$(git -C $RW worktree remove --force $RW-wt/T-1 >/dev/null 2>&1 && echo removed || echo failed) $(python3 -c "import sys; sys.path.insert(0, '$H/bin'); import maxxfactory_lib as l; print(l.remove_worktree('$RW', '$RW-wt/T-1').returncode)") $([ -e $RW-wt/T-1 ] && echo left || echo gone) $(git -C $RW worktree list | wc -l | tr -d ' ')" "failed 0 gone 1"
chmod -R u+w $RW-wt 2>/dev/null
DF=$SCR/df/repo; mkdir -p $DF && git -C $DF init -q -b main && git -C $DF -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C $DF worktree add -q $DF-wt/D-1 -b maxxfactory/D-1; mkdir -p $DF/.maxxfactory/pipeline
echo '{"project": "P", "branch": "main", "inflight": {"D-1": {"stage": "final", "round": 1, "wt": "'$DF'-wt/D-1"}}, "queue": [], "done": []}' > $DF/.maxxfactory/state.json
cat > $SCR/deadfinal.py <<'EOF2'
import sys, os, time, importlib.machinery, importlib.util
ld = importlib.machinery.SourceFileLoader('pl', sys.argv[1] + '/pipeline')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('pl', ld)); ld.exec_module(m)
m.M = m.lib.find_repo(); m.PD = m.lib.pdir(m.M, 'pipeline'); m.OUT = m.lib.pdir(m.M, 'out')
st = m.lib.load_state(m.M); fp = m.final_path('D-1', 1)
open(fp, 'w').write(m.MARK + 'START x final\nthe test that hung\n'); os.utime(fp, (time.time() - 99999,) * 2)
m.on_final('D-1', st['inflight']['D-1'], st, m.cfg(st))
print(os.path.exists(fp), 'the test that hung' in open(fp + '.dead1').read(), m.lib.load_state(m.M)['inflight']['D-1'].get('tries'))
EOF2
check "a full check that died is started again and the log of the dead run is kept" "$(cd $DF && MAXXFACTORY_HOST=me-box python3 $SCR/deadfinal.py $H/bin 2>&1 | tail -1)" "False True 1"
E2E=$(bash $H/tests/remote_move_e2e.sh $H 2>&1)
check "runtime sync preserves server edits across repeated moves" "$(echo "$E2E" | grep '^server edit retained')" "server edit retained"
check "remote move delays shared Git updates until all files transfer" "$(echo "$E2E" | grep '^no premature')" "no premature Git records"
check "a disconnect during final acceptance leaves a retryable destination" "$(echo "$E2E" | grep '^last step')" "last step interrupted"
check "remote where reports a pending move and remote start refuses the unverified copy" "$(echo "$E2E" | grep -E '^(retry reported|start blocked)$' | tr '\n' ' ')" "retry reported start blocked "
check "remote move leaves both archive layouts private, skips cleanup and retries after interruption" "$(echo "$E2E" | grep '^forward archives')" "forward archives private and done checkout retained"
check "remote move back preserves destination archives without shipping the other machine’s archives" "$(echo "$E2E" | grep '^return archives')" "return archives private"
check "remote move never releases a failed transfer or incomplete checkout, ticket inputs or state" "$(echo "$E2E" | grep '^blocked ' | tr '\n' ' ')" "blocked transfer blocked checkout blocked inputs blocked state blocked setup "
check "even a forced run claim cannot start a partial transfer" "$(echo "$E2E" | grep '^claim blocked')" "claim blocked"
check "remote move, repo that is a linked worktree: git works on the target, commits and uncommitted work arrive, tracked files under a name that is not copied arrive, build output and dependencies stay, a clean merged done ticket stays behind, home paths rewritten in the ticket file, the in-flight findings and the worktree .env but not in a done ticket's log" "$(echo "$E2E" | grep '^there:')" "there: status=1 branch=maxxfactory/proj t1=t1 dirty=Ma.txt tracked_dist=tracked built_dist=left deps=left host=far-box wtlist=3 done_wt=skipped paths=111/0 log_kept=1"
check "remote move back: the commits made there return, the main repository and what was never copied are untouched here" "$(echo "$E2E" | grep '^here:\|rc=' | tr '\n' ' ')" "fwd rc=0 back rc=0 here: t1=t2 dirty=Ma.txt main_ok=init/0 built_dist=built deps=x host=me-box wtlist=4 "
RC=$SCR/rcfg; mkdir -p $RC
RS() { MAXXFACTORY_CONFIG_DIR=$RC USER=runner $H/bin/remote "$@" 2>&1; }
check "remote status: a server is proposed until the owner answers; none and add record the answer" "$(RS status >/dev/null; echo $?) $(RS none | grep -c '^recorded') $(RS status | grep -c '^declined') $(RS add box >/dev/null; RS status) $(RS none | grep -c 'nothing recorded')" "3 1 1 configured: box as runner (default box) 1"
cat > $SCR/agn.py <<'EOF2'
import sys, importlib.machinery, importlib.util
ld = importlib.machinery.SourceFileLoader('remote_mod', sys.argv[1] + '/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
m.ssh = lambda *a, **k: type('R', (), {'stdout': '/srv/runner', 'returncode': 0})()
r = m.root_script('runner', False, m.owner_shell())
src = open(sys.argv[1] + '/remote').read()
named = [x for x in ('zsh -l', '-s /usr/bin/zsh', '/home/{user}', "'/home/%s' % user", "(body, '/home/' + user)") if x in src]
print(named, m.owner_shell(), m.remote_home('box', 'runner'), 'useradd -m -s' in r and 'command -v bash' in r, 'usermod -s' in r)
EOF2
check "remote: no shell by name and no /home/<name>: the account's own shell and the home the server reports" "$(SHELL=/bin/fish python3 $SCR/agn.py $H/bin)" "[] bash /srv/runner True False"
check "remote: the usage prints and exits 0" "$($H/bin/remote -h >/dev/null; echo $?)" "0"
cat > $SCR/pcheck.py <<'EOF2'
import sys, importlib.machinery, importlib.util
ld = importlib.machinery.SourceFileLoader('remote_mod', sys.argv[1] + '/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
n = m.PROJECT_CHECKS[0]
r = [m.project_check_line(n, None, None, False), m.project_check_line(n, None, '/r', False),
     m.project_check_line(n, True, '/r', True), m.project_check_line(n, False, '/r', True)]
print(' '.join(str(b) for _, b in r), r[2][0], 'remote env LINEAR_API_KEY --repo /r' in r[3][0], n in m.OPS)
EOF2
check "remote doctor: the tracker key is a gap only when the project's copy there lacks it, never outside a project" "$(python3 $SCR/pcheck.py $H/bin)" "False False False True ok True False"
cat > $SCR/nocopy.py <<'EOF2'
import sys, os, importlib.machinery, importlib.util, subprocess
ld = importlib.machinery.SourceFileLoader('remote_mod', sys.argv[1] + '/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
calls = []
m.ssh = lambda *a, **k: None
subprocess.run = lambda argv, **k: (calls.append(argv), type('R', (), {'returncode': 0})())[1]
m.rsync('/r', 'box', 'u', 'r', delete=True, exclude=['e2e/artifacts'])
ex = [calls[0][i + 1] for i, x in enumerate(calls[0]) if x == '--exclude']
print(all(x in ex for x in ('node_modules', '.venv', '.next', '.next-*', '.pytest_cache', 'e2e/artifacts')), '--delete-excluded' in calls[0], 'dist' in ex or 'build' in ex)
EOF2
check "remote move: dependencies, caches, build output and the project's move_exclude are not copied, nor deleted on the target" "$(python3 $SCR/nocopy.py $H/bin)" "True False False"
ARF=$SCR/arf/repo; mkdir -p $ARF && git -C $ARF init -q && git -C $ARF -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
mkdir -p $ARF/.maxxfactory/jobs $ARF-wt; touch $ARF-wt/.marker; echo '{"project": "P", "branch": "main", "pipeline": {"setup": "true"}}' > $ARF/.maxxfactory/state.json
sleep 300 & STRAY=$!
echo "{\"name\": \"old\", \"pid\": $STRAY, \"log\": \"$SCR/none.log\", \"idle\": 900, \"started\": \"2020-01-01T00:00:00\", \"status\": \"running\"}" > $ARF/.maxxfactory/jobs/old.json
echo "{\"name\": \"far\", \"pid\": $STRAY, \"log\": \"$SCR/none.log\", \"idle\": 900, \"started\": \"2099-01-01T00:00:00\", \"status\": \"running\", \"host\": \"far-box\"}" > $ARF/.maxxfactory/jobs/far.json
mkdir -p "$SCR/repair-fail"
printf '#!/bin/sh\nexit 1\n' > "$SCR/repair-fail/git"; chmod +x "$SCR/repair-fail/git"
check "remote arrival refuses a failed Git repair before claiming ownership" "$(PATH="$SCR/repair-fail:$PATH" $H/bin/remote _arrive "$ARF" 2>&1 | grep -c 'repair failed') $(grep -c run_host "$ARF/.maxxfactory/state.json")" "1 0"
check "remote _arrive: a file next to the worktrees is not a worktree (setup runs in directories only)" "$(MAXXFACTORY_HOST=me-box $H/bin/remote _arrive $ARF 2>&1 | grep -c '^arrived\|Traceback')" "1"
check "bgrun: a record whose pid now belongs to another process, or that another machine wrote, is never signalled and lists as stale" "$(cd $ARF && $H/bin/bgrun stop all | grep -c 'not running') $(kill -0 $STRAY 2>/dev/null && echo alive || echo killed) $(cd $ARF && $H/bin/bgrun ls | grep -c ': stale')" "2 alive 2"
kill $STRAY 2>/dev/null
check "remote doctor: the tools of the project's checks and setup are read from state.json" "$(python3 - $H/bin <<'EOF2'
import sys, importlib.machinery, importlib.util
ld = importlib.machinery.SourceFileLoader('remote_mod', sys.argv[1] + '/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
print(' '.join(m.check_tools({'checks': ['just check', 'cd web && npm test'], 'pipeline': {'setup': '[ -f .env ] || cp a b; CI=1 uv sync -q && ./scripts/x.sh'}})))
EOF2
)" "just npm uv"
check "remote: login, doctor and move announce their silent steps; move and start sync the runtime" "$(grep -c 'no output meanwhile' $H/bin/remote) $(grep -c 'rsync prints nothing until' $H/bin/remote) $(grep -c 'sync_runtime(h, ' $H/bin/remote) $(grep -c "print('WAITING: " $H/bin/remote)" "2 1 4 1"
check "interactive coordinator keeps both CLI terminals readable and writable, including model and login selection" "$(python3 - "$H" "$SCR" <<'PY'
import os, pty, select, subprocess, sys, tempfile
runtime, scratch = sys.argv[1:]
with tempfile.TemporaryDirectory(dir=scratch) as root:
    os.mkdir(root+'/.maxxfactory')
    open(root+'/.maxxfactory/state.json','w').write('{}')
    open(root+'/models.json','w').write('{"models":{},"health":{}}')
    for cli in ('claude','codex'):
        tool=root+'/'+cli
        with open(tool,'w') as f:
            f.write('#!/bin/sh\nread line\n"$RUNTIME/bin/permit" check --session\nprintf "reply %s %s %s %s\\n" "$line" "$MAXXFACTORY_COORDINATOR" "${CLAUDE_CONFIG_DIR:-$CODEX_HOME}" "$*"\n')
        os.chmod(tool,0o700)
        env={'HOME':root,'PATH':root+':'+os.environ['PATH'],'MAXXFACTORY_CONFIG_DIR':root,'RUNTIME':runtime}
        master,slave=pty.openpty()
        model='claude-opus-5-5' if cli=='claude' else 'gpt-6.1-sol'
        args=[runtime+'/bin/remote','coordinate','--account','~','--model',model]
        if cli=='codex': args+=['--cli','codex']
        proc=subprocess.Popen(args,stdin=slave,stdout=slave,stderr=slave,env=env,cwd=root)
        os.write(master,b'hello\n')
        proc.wait(timeout=10)
        data=b''
        while select.select([master],[],[],0.1)[0]:
            data+=os.read(master,4096)
        os.close(slave); os.close(master)
        text=data.decode()
        print(proc.returncode==0 and 'no settings changes needed' in text and 'reply hello '+cli+' '+root+' ' in text and '--model '+model in text
              and ('/maxxfactory-continue' in text) and ' exec ' not in text and ' -p ' not in text)
PY
)" "True
True"
check "a coordinator refuses redirected input or output, including background jobs without a terminal" "$(python3 - "$H" <<'PY'
import os,pty,subprocess,sys
m,s=pty.openpty()
for i in range(3):
    fds=[s]*3
    fds[i]=subprocess.DEVNULL
    print(subprocess.run([sys.argv[1]+'/bin/remote','coordinate','--cli','codex'],stdin=fds[0],stdout=fds[1],stderr=fds[2],env={'PATH':os.path.dirname(sys.executable)}).returncode==1)
PY
)" "True
True
True"
check "a coordinator rejects worker flags even if an adapter was changed" "$(python3 - "$H" <<'PY'
import runpy,sys
m=runpy.run_path(sys.argv[1]+'/bin/remote')
for cli,flag in [('codex','exec'),('claude','-p')]:
    try: m['coordinator_cmd']({'name':cli,'full_access':{'argv':[flag]}})
    except SystemExit as exc: print(exc.code==1)
PY
)" "True
True"
check "named attach uses the exact session, prefers the coordinator and cannot create an empty shell" "$(python3 - "$H" <<'PY'
import runpy,sys
from unittest.mock import patch
m=runpy.run_path(sys.argv[1]+'/bin/remote')
fn=m['cmd_attach']
with patch.dict(fn.__globals__,host_of=lambda a: ('host',{'user':'run'})), patch('os.execvp') as call:
    fn(['--session','mf-example'])
    cmd=call.call_args[0][1][-1]
    print('has-session -t =mf-example' in cmd, 'attach-session -t =mf-example' in cmd, ':=coordinator' in cmd, 'new ' not in cmd)
PY
)" "True True True True"
check "remote start launches a foreground coordinator in its own pane and reports a Codex trust prompt" "$(python3 - "$H" <<'PY'
import os,runpy,sys,subprocess
from unittest.mock import patch
m=runpy.run_path(sys.argv[1]+'/bin/remote')
fn=m['cmd_start']
calls=[]
def ssh(h, cmd, **kw):
    calls.append(cmd)
    reply = 'coordinator 1 0' if 'list-windows' in cmd else '0' if 'display-message' in cmd else '%12' if 'tmux new' in cmd else 'Trust this folder?'
    return subprocess.CompletedProcess([],int('has-session' in cmd),reply)
with patch.dict(fn.__globals__,host_of=lambda a: ('host',{'user':'run'}),where=lambda *a: {'rel':'project','owner':None,'state_there':{'project':'P'}},
                rel_home=lambda path:'runtime',sync_runtime=lambda *a:None,ssh=ssh), patch('time.sleep'), patch.dict(fn.__globals__,print=lambda *a,**kw: calls.append(str(a[0]))):
    fn(['/project','--cli','codex','--model','gpt-6.1-sol'])
    launch=next(c for c in calls if 'tmux new ' in c)
    print('has-session -t =mf-project' in calls[0], '-n coordinator' in launch, 'remote coordinate --cli codex --model gpt-6.1-sol' in launch,
          any('WAITING' in c for c in calls), not any('send-keys' in c for c in calls))
PY
)" "True True True True True"
check "VPS replies give the exact SSH login and coordinator window even when a dashboard is selected" "$(python3 - "$H" <<'PY'
import runpy,sys,shlex
link=runpy.run_path(sys.argv[1]+'/bin/remote')['attach_line']
cmd=shlex.split(link('run@server','mf-work','live 1 0\ncoordinator 0 0'))
print(cmd[:3]==['ssh','-t','run@server'],shlex.split(cmd[3])==['tmux','attach-session','-t','=mf-work:=coordinator'])
print(link('run@server','mf-work','live 1 0\ncoordinator 0 1') is None,link('run@server','mf-work','') is None)
PY
)" "True True
True True"
check "remote start answers the folder-trust and bypass-permissions questions itself, only with a yes on screen" "$(python3 - $H/bin <<'EOF2'
import sys, importlib.machinery, importlib.util
ld = importlib.machinery.SourceFileLoader('remote_mod', sys.argv[1] + '/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
trust = ' Is this a project you created or one you trust?\n \u276f No, exit\n   Yes, I trust this folder\n enter to confirm'
on_yes = trust.replace(' \u276f No, exit', '   No, exit').replace('   Yes, I trust', ' \u276f Yes, I trust')
bypass = 'WARNING: Claude Code running in Bypass Permissions mode\n\u276f 1. No, exit\n  2. Yes, I accept'
print(m.startup_prompt(trust)[1], m.startup_prompt(on_yes)[1], m.startup_prompt(bypass)[1],
      m.startup_prompt('Do you trust this folder?\n\u276f Exit')[1], m.startup_prompt('\u276f ') is None,
      m.startup_prompt('Do you want to make this edit?\n\u276f 1. Yes\n  2. No') is None)
EOF2
)" "Down Enter Down None True True"
check "every adapter names its full-access flags once and its run uses all of them; the coordinator a remote starts gets them without a shell function" "$(python3 - $H <<'EOF2'
import sys, json, glob, importlib.machinery, importlib.util
H = sys.argv[1]; bad = []
for f in sorted(glob.glob(H + '/harnesses/*.json')):
    d = json.load(open(f)); fa = d.get('full_access')
    if not fa or not (fa['argv'] or fa['env']) or any(a not in d['run']['argv'] for a in fa['argv']) or any(d['run'].get('env', {}).get(k) != v for k, v in fa['env'].items()):
        bad.append(d['name'])
ld = importlib.machinery.SourceFileLoader('remote_mod', H + '/bin/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
c = m.coordinator_cmd(json.load(open(H + '/harnesses/claude.json')))
print(bad, c.startswith('command claude --dangerously-skip-permissions --settings '), c.endswith(' /maxxfactory-continue'))
EOF2
)" "[] True True"
check "remote start --account runs the coordinator under that login (the adapter account_env), refuses a relative path" "$(python3 - $H <<'EOF2'
import sys, json, subprocess, importlib.machinery, importlib.util
H = sys.argv[1]
ld = importlib.machinery.SourceFileLoader('remote_mod', H + '/bin/remote')
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('remote_mod', ld)); ld.exec_module(m)
ad = json.load(open(H + '/harnesses/claude.json'))
c = m.coordinator_cmd(ad, account='~/.claude-b')
out = subprocess.run(['bash', '-c', c.split(' command ')[0] + ' printenv CLAUDE_CONFIG_DIR'], capture_output=True, text=True, env={'HOME': '/h', 'PATH': '/usr/bin:/bin'}).stdout.strip()
bad = subprocess.run(['python3', H + '/bin/remote', 'start', '/x', '--local', '--account', 'claude-b'], capture_output=True, text=True)
print(c.startswith('CLAUDE_CONFIG_DIR="$HOME"/.claude-b '), out, m.coordinator_cmd(ad) == m.coordinator_cmd(ad, account=None), bad.returncode != 0, '--account takes' in bad.stderr + bad.stdout)
EOF2
)" "True /h/.claude-b True True True"
# pbcopyenv (rule 2026-12-19): clipboard on macOS or a Linux display, else a hidden prompt in a
# terminal, else nothing written; the value is never printed.
if command -v zsh >/dev/null 2>&1; then
  PB="$SCR/pbcopyenv"; mkdir -p "$PB/bin" "$PB/empty" "$PB/a" "$PB/b" "$PB/c"
  printf '#!/bin/sh\nprintf clip-value-1\n' > "$PB/bin/xclip"; chmod +x "$PB/bin/xclip"
  (cd "$PB/a" && env -i HOME="$PB" PATH="$PB/bin:/usr/bin:/bin" DISPLAY=:0 zsh -fc "source '$H/shell/pbcopyenv.zsh'; path=('$PB/bin'); rehash; pbcopyenv TOK_A" > "$PB/a.out" 2>&1)
  check "pbcopyenv reads a Linux clipboard (xclip), writes NAME=value with mode 600, prints no value" \
    "$? $(cat "$PB/a/.env") $(stat -c %a "$PB/a/.env" 2>/dev/null || stat -f %Lp "$PB/a/.env") $(grep -c clip-value-1 "$PB/a.out")" "0 TOK_A=clip-value-1 600 0"
  (cd "$PB/b" && env -i HOME="$PB" PATH=/usr/bin:/bin zsh -fc "source '$H/shell/pbcopyenv.zsh'; path=('$PB/empty'); rehash; pbcopyenv TOK_B" < /dev/null > "$PB/b.out" 2>&1)
  check "pbcopyenv with no clipboard and no terminal writes nothing and names the terminal command" \
    "$? $(test -e "$PB/b/.env" && echo written || echo none) $(grep -c 'run it in a terminal' "$PB/b.out")" "1 none 1"
  if command -v script >/dev/null 2>&1 && script -qec true /dev/null >/dev/null 2>&1; then
    (cd "$PB/c" && (sleep 1; printf 'typed-value-1\n') | env -i HOME="$PB" PATH=/usr/bin:/bin TERM=dumb script -qec "zsh -fc 'source $H/shell/pbcopyenv.zsh; path=($PB/empty); rehash; pbcopyenv TOK_C'" /dev/null > "$PB/c.out" 2>&1)
    check "pbcopyenv with no clipboard asks in the terminal without echo" \
      "$(cat "$PB/c/.env" 2>/dev/null) $(grep -c typed-value-1 "$PB/c.out")" "TOK_C=typed-value-1 0"
  fi
fi
echo "--- coding-agent co-author policy"
credit_fixture() (
  export HOME="$SCR/credit home" XDG_CONFIG_HOME="$SCR/credit home/.config" GIT_CONFIG_NOSYSTEM=1
  export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.com GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.com
  mkdir -p "$HOME/repo"
  cd "$HOME/repo" || exit 1
  "$@"
)
check "remove model and agent credits, preserve human names, prose and other trailers" \
  "$(printf '%s\n' 'Discuss Co-authored-by: Codex' 'Co-Authored-By: Claude Fable 5.2' 'co authored by: OpenAI Codex' 'Co-authored-by: GitHub Copilot' 'Co-authored-by: Example AI coding agent' 'Co-authored-by: Claude Example <human@example.com>' 'Signed-off-by: Fixture' | "$H/bin/commit_message.py")" \
  $'Discuss Co-authored-by: Codex\nCo-authored-by: Claude Example <human@example.com>\nSigned-off-by: Fixture'
check "filter coding tools by label or mailbox and keep unrelated automation and CRLF" \
  "$(printf '%s\r\n' 'Co-authored-by: CodeRabbit' 'Co-authored-by: Assistant <noreply@anthropic.com>' 'Co-authored-by: Cursor' 'Co-authored-by: Build[bot]' | "$H/bin/commit_message.py")" \
  $'Co-authored-by: Build[bot]\r'
credit_setup() {
  set -e
  git init -q -b main
  mkdir .maxxfactory
  echo '{"branch":"main","trailer":"Co-authored-by: Claude Code\nReviewed-by: Fixture"}' > .maxxfactory/state.json
  git add .maxxfactory && git commit -qm base
  echo work > tracked
  NO_WT=1 "$H/bin/finish" T-1 feat $'body\nCo-Authored-By: Gemini CLI' >/dev/null
  git log -1 --format=%B
}
check "direct finish filters the body and multiline state trailer without installed hooks" "$(credit_fixture credit_setup)" $'feat [T-1]\n\nbody\n\nReviewed-by: Fixture'
credit_recover() {
  set -e
  git worktree add -q -b topic "$HOME/repo-wt/T-2" HEAD
  (cd "$HOME/repo-wt/T-2"; echo fix > tracked; git commit -qam 'existing ticket' -m 'Co-Authored-By: Claude Opus 5.5' -m 'Co-authored-by: Human' --author='Contributor <human@example.com>')
  "$H/bin/finish" T-2 ignored ignored >/dev/null
  git log -1 --format='%an %B' | git stripspace
}
check "finish recovers a single commit with its original author and human co-author" "$(credit_fixture credit_recover)" $'Contributor existing ticket\n\nCo-authored-by: Human'
credit_install() {
  set -e
  "$H/bin/commit-hooks" install >/dev/null
  "$H/bin/commit-hooks" install >/dev/null
  "$H/bin/commit-hooks" status >/dev/null
  printf '#!/bin/sh\necho existing >> "$1"\n' > .git/hooks/prepare-commit-msg
  chmod +x .git/hooks/prepare-commit-msg
  git commit --no-verify --allow-empty -qm normal -m 'Co-Authored-By: Claude Code'
  git log -1 --format=%B
}
check "Git hook works with --no-verify, repeated install, spaces and an existing hook" "$(credit_fixture credit_install)" $'normal\n\nexisting'
credit_new_repo() {
  set -e
  git init -q -b main "$HOME/new"
  git -C "$HOME/new" commit --allow-empty -qm init --trailer 'Co-authored-by: Cursor'
  git -C "$HOME/new" worktree add -q -b linked "$HOME/linked"
  git -C "$HOME/linked" commit --allow-empty -qm linked -m 'Co-Authored-By: Codex'
  git -C "$HOME/linked" log --format=%B | git stripspace
}
check "user hooks allow fresh init and filter --trailer and linked worktrees" "$(credit_fixture credit_new_repo)" $'linked\n\ninit'
credit_editor() {
  set -e
  printf '#!/bin/sh\necho "Co-authored-by: Codex" >> "$1"\n' > "$HOME/editor"
  chmod +x "$HOME/editor"
  GIT_EDITOR='"$HOME/editor"' git commit --amend --allow-empty -q --edit -m editor
  git log -1 --format=%B
}
check "commit-msg filters credits added in the editor after preparation" "$(credit_fixture credit_editor)" $'editor\n\nexisting'
credit_block() {
  printf '#!/bin/sh\nexit 1\n' > .git/hooks/pre-commit
  chmod +x .git/hooks/pre-commit
  git commit -q --allow-empty -m rejected
}
check "filter preserves rejection by repository checks" "$(credit_fixture credit_block >/dev/null 2>&1; echo $?)" 1
# Automatic runtime delivery uses a private local remote and a different upstream branch.
UP="$SCR/update-push"
mkdir -p "$UP/work/bin"
cp "$H"/bin/{update-push,leak,maxxfactory_lib.py,commit_message.py} "$UP/work/bin/"
deliver_fixture() (
  cd "$UP/work" || exit 1
  export HOME="$UP" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 MAXXFACTORY_CONFIG_DIR="$UP/config"
  export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.com GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.com
  "$@"
)
(
  set -e
  deliver_fixture git init -q -b local
  deliver_fixture git init -q --bare "$UP/target"
  deliver_fixture git remote add fixture "$UP/target"
  deliver_fixture git add bin
  deliver_fixture git commit -qm base
  deliver_fixture git push -qu fixture HEAD:published
  deliver_fixture bin/update-push --check
) > "$UP/setup.log" 2>&1
check "runtime delivery checks the configured upstream without committing" "$? $(deliver_fixture git rev-list --count HEAD)" "0 1"
echo unrelated > "$UP/work/other"
deliver_fixture git add other
echo change > "$UP/work/update file"
deliver_fixture bin/update-push $'feat(test): publish the selected update\n\nCo-Authored-By: Codex' 'update file' > "$UP/delivery.log" 2>&1
check "runtime delivery commits only named files and verifies the upstream commit"   "$? $(deliver_fixture git diff --cached --name-only) $(deliver_fixture git rev-list --count HEAD) $(deliver_fixture git rev-parse HEAD)"   "0 other 2 $(deliver_fixture git --git-dir="$UP/target" rev-parse published)"
check "runtime updates filter coding-agent co-authors before publication" "$(deliver_fixture git log -1 --format=%B)" "feat(test): publish the selected update"
echo followup >> "$UP/work/update file"
mkdir -p "$UP/config"
echo confidential-fixture > "$UP/config/private-terms.txt"
deliver_fixture bin/update-push 'feat(test): confidential-fixture' 'update file' > "$UP/privacy.log" 2>&1
check "runtime delivery rejects private commit messages before staging"   "$? $(deliver_fixture git diff --cached --name-only) $(deliver_fixture git rev-list --count HEAD)" "1 other 2"
deliver_fixture git commit -qm unrelated
deliver_fixture bin/update-push 'feat(test): follow up' 'update file' > "$UP/ahead.log" 2>&1
check "runtime delivery refuses to push earlier unrelated local commits"   "$? $(deliver_fixture git rev-list --count HEAD) $(deliver_fixture git --git-dir="$UP/target" rev-list --count published)" "2 3 2"
python3 "$H/tests/runtime_reconcile.py" ReconcileTests > "$SCR/reconcile.log" 2>&1
check "runtime reconciliation: worker launch markers and ticket-owned note paths" "$?" "0"
python3 "$H/tests/runtime_reconcile.py" PhasePolicyTests > "$SCR/phase-policy.log" 2>&1
check "phase model defaults, scoped owner approvals, model-switch guard and review inheritance" "$?" "0"
# Cleanup recovery and protection checks are hermetic; no live process is killed.
for cleanup_case in registered_scope_and_stale_base detached_queue_locked_and_operations busy_and_unknown_processes_stay dirty_and_unique_commits_stay_automatic explicit_recovery_preserves_index_private_and_untracked done_ticket_keeps_legacy_patch changed_tracked_contents_invalidate_backup orphan_directories_logs_and_foreign_repositories symlink_roots_and_nested_repositories_stay missing_worktree_preserves_staged_index closed_project_requires_delivery_proof corrupt_related_state_blocks_collection automatic_generated_orphans_and_empty_roots recent_nested_edits_keep_old_directory explicit_scratch_requires_untracked_local_paths related_milestone_queue_protects_legacy_stash; do
  python3 -W ignore::ResourceWarning "$H/tests/cleanup_test.py" "CleanupTests.test_$cleanup_case" > "$SCR/cleanup-$cleanup_case.log" 2>&1
  check "cleanup: $cleanup_case" "$?" "0"
done
# Machine sweep (2026-12-23): a made-up home and temporary directory, fake process lists and a fake docker; side by side.
SWEEP_CASES="a_plan_changes_nothing one_clock_and_one_lock_for_the_machine it_can_be_turned_off a_cache_goes_only_above_the_limit_unless_space_is_low a_cache_in_use_stays unreadable_processes_keep_every_file links_and_a_custom_node_cache_are_not_followed read_only_files_and_the_rest_of_a_stopped_sweep_go only_old_unused_leftovers_of_known_tools_go session_scratch_goes_after_a_week_without_any_change docker_keeps_what_may_belong_to_another_project docker_opt_ins_take_only_old_unused_ones only_containers_that_stopped_long_ago_go_and_volumes_stay an_older_docker_and_a_remote_docker only_projects_without_a_running_pipeline_are_collected"
printf '%s\n' $SWEEP_CASES | xargs -P 5 -n 1 sh -c 'python3 -W ignore::ResourceWarning "$H/tests/sweep_test.py" "SweepTests.test_$1" > "$SCR/sweep-$1.log" 2>&1; echo $? > "$SCR/sweep-$1.rc"' sh
for sweep_case in $SWEEP_CASES; do
  check "sweep: $sweep_case" "$(cat "$SCR/sweep-$sweep_case.rc")" "0"
done
check "sweep: every case of tests/sweep_test.py runs here" "$(grep -c 'def test_' "$H/tests/sweep_test.py")" "$(echo $SWEEP_CASES | wc -w | tr -d ' ')"
# Blitz (2026-12-23): each case has its own repo, config and fake CLI, so they run side by side.
BLITZ_CASES="many_findings_become_one_ticket_per_area never_more_than_six_and_never_two_with_one_file few_findings_stay_one_ticket fix_tickets_wait_for_their_files_and_start_without_auto_start the_fixes_of_one_review_count_as_one_ticket_of_the_next_group settling_closes_only_the_fix_tickets_that_do_not_move only_the_owner_turns_it_on named_agents_replace_the_tiers_until_the_end the_runner_accepts_named_keys_only the_coordinator_reserve_still_holds tickets_merge_on_their_checks_and_a_group_gets_one_review nothing_ships_before_the_review findings_become_a_ticket_and_the_chain_is_bounded the_coordinator_gives_the_findings_of_a_stuck_group a_dropped_fix_ticket_does_not_settle_its_group a_milestone_end_opens_its_group after_the_end_owed_reviews_are_given_and_tickets_get_their_own a_ticket_a_reviewer_approved_is_not_owed_again no_quota_waits_for_the_reset_and_credits_are_used agents_out_of_quota_do_not_make_tickets_stuck a_group_read_only_by_the_authors_model_is_named merges_recorded_out_of_order_stay_in_the_range"
printf '%s\n' $BLITZ_CASES | xargs -P 5 -n 1 sh -c 'python3 -W ignore::ResourceWarning "$H/tests/blitz_test.py" "BlitzTests.test_$1" > "$SCR/blitz-$1.log" 2>&1; echo $? > "$SCR/blitz-$1.rc"' sh
for blitz_case in $BLITZ_CASES; do
  check "blitz: $blitz_case" "$(cat "$SCR/blitz-$blitz_case.rc")" "0"
done
check "blitz: every case of tests/blitz_test.py runs here" "$(grep -c 'def test_' "$H/tests/blitz_test.py")" "$(echo $BLITZ_CASES | wc -w | tr -d ' ')"
# Batches (2026-12-23): small tickets that share a worktree. Same harness as the Blitz cases.
BATCH_CASES="small_tickets_of_one_area_share_a_worktree_and_get_a_commit_each free_places_for_all_keep_them_apart batch_1_turns_it_off a_ticket_that_waits_for_another_joins_it large_risky_foreign_and_held_tickets_run_alone the_owner_may_let_risky_tickets_in a_batch_has_at_most_so_many_tickets_and_lines lanes_do_not_mix_outside_a_blitz a_ticket_starts_on_the_unmerged_work_of_a_batch the_brief_holds_every_ticket_and_the_checks_run_once what_the_review_changes_is_a_commit_of_its_own a_branch_that_moved_keeps_a_commit_per_ticket a_refused_commit_leaves_the_batch_as_it_was the_hooks_of_the_project_see_the_change_of_each_ticket tickets_that_only_pass_together_become_one_commit without_records_one_commit_names_every_ticket a_ticket_left_out_runs_alone_later a_ticket_nobody_worked_on_is_never_done a_skipped_ticket_without_records_leaves_too a_blocked_round_keeps_the_recorded_tickets a_batch_nobody_can_do_goes_back_to_the_queue the_coordinator_takes_one_out a_member_whose_lead_is_gone_is_queued_again the_coordinator_starts_a_batch step_records_only_a_ticket_of_the_batch_of_this_worktree status_and_eta_count_the_batch_once a_blitz_owes_the_review_of_every_ticket"
printf '%s\n' $BATCH_CASES | xargs -P 5 -n 1 sh -c 'python3 -W ignore::ResourceWarning "$H/tests/batch_test.py" "BatchTests.test_$1" > "$SCR/batch-$1.log" 2>&1; echo $? > "$SCR/batch-$1.rc"' sh
for batch_case in $BATCH_CASES; do
  check "batch: $batch_case" "$(cat "$SCR/batch-$batch_case.rc")" "0"
done
check "batch: every case of tests/batch_test.py runs here" "$(grep -c 'def test_' "$H/tests/batch_test.py")" "$(echo $BATCH_CASES | wc -w | tr -d ' ')"
echo "=== $PASS passed, $FAIL failed"
