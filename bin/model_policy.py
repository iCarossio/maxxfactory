"""Phase costs (2026-12-19): Tier 0 plans, Tier 1 coordinates; exceptions need owner evidence.

Approvals bind a project, session, phase and underlying model. Legacy background
jobs without session metadata keep running; interactive entry points always check.
"""
import json
import os
import shlex

import maxxfactory_lib as lib


def identity(reg, name):
    model = reg.get('models', {}).get(name)
    if model:
        return model['model'], lib.level_of(reg, model, lib.adapters().get(model['cli']))
    matches = [m for m in reg.get('models', {}).values() if m.get('model') == name]
    if matches:
        levels = {lib.level_of(reg, m, lib.adapters().get(m['cli'])) for m in matches}
        return name, next(iter(levels)) if len(levels) == 1 else None
    return name, lib.table_level(reg, name or '')[0]


def tiers(reg, name):
    """Every tier the model holds (2026-12-22): Tier 0 and 1 for a model that both plans and coordinates."""
    ad = lib.adapters()
    entries = [reg['models'][name]] if name in reg.get('models', {}) else [
        m for m in reg.get('models', {}).values() if m.get('model') == name]
    if not entries:  # a model id outside the roster: the tier table alone
        level, row = lib.table_level(reg, name or '')
        return set() if level is None else {level, *row.get('also', [])}
    return set.intersection(*(set(lib.levels_of(reg, m, ad.get(m['cli']))) for m in entries))


def session_id():
    value = (os.getenv('MAXXFACTORY_SESSION_ID') or os.getenv('CLAUDE_SESSION_ID')
             or os.getenv('CODEX_THREAD_ID'))
    if value:
        return value
    # Manual CLI sessions do not always export an ID. Bind to the actual CLI
    # ancestor, rather than a shell invocation or a project-wide constant.
    import subprocess
    pid = os.getppid()
    for _ in range(16):
        result = subprocess.run(['ps', '-p', str(pid), '-o', 'ppid=,command='],
                                capture_output=True, text=True, timeout=3)
        fields = result.stdout.strip().split(None, 1)
        if len(fields) != 2:
            break
        parent, command = fields
        try:
            words = shlex.split(command)
        except ValueError:
            break
        exe = os.path.basename(words[0]) if words else ''
        if exe in ('claude', 'codex') or (exe in ('node', 'bun') and len(words) > 1
                and ('claude-code' in words[1] or words[1].endswith('/codex.js'))):
            return 'cli-' + str(pid)
        if not parent.isdigit() or int(parent) <= 1:
            break
        pid = int(parent)
    return ''


def path(repo):
    return lib.pdir(repo, 'model-policy.json')


def read(repo):
    try:
        return lib.read_json(path(repo))
    except FileNotFoundError:
        return {}


def context(repo, model=None, session=None):
    sid = session or session_id()
    model = (model or os.getenv('CLAUDE_MODEL') or os.getenv('CODEX_MODEL')
             or os.getenv('MAXXFACTORY_SESSION_MODEL'))
    if not model and sid:
        model = read(repo).get('sessions', {}).get(sid, {}).get('model')
    # A previous coordinator's model is not evidence about a new live session.
    if not model and not sid and os.path.exists(lib.state_path(repo)):
        model = lib.load_state(repo).get('coordinator')
    return model, sid


def approved(repo, phase, model, session=None, reg=None):
    reg = reg if reg is not None else lib.load_reg()
    mid, level = identity(reg, model)
    sid = session or session_id()
    return bool(sid and any(a.get('phase') == phase and a.get('model') == mid
                           and a.get('level') == level and a.get('session') == sid
                           and a.get('owner_approval', '').strip()
                           for a in read(repo).get('approvals', [])))


def planning_allowed(repo, key, reg):
    return 0 in tiers(reg, key) or approved(repo, 'planning', key, reg=reg)


def problem(repo, phase, model=None, session=None, reg=None):
    reg = reg if reg is not None else lib.load_reg()
    model, sid = context(repo, model, session)
    mid, level = identity(reg, model)
    if level is None:
        return 'active model unknown; identify the current model with phase-policy check --model <roster-key-or-id>'
    expected = [0] if phase == 'planning' else [1, 2] if phase == 'implementation' else [1]
    if tiers(reg, model) & set(expected) or approved(repo, phase, mid, sid, reg):
        return None
    return ('%s uses Tier %s (%s); default is Tier %s. STOP: switch model%s or ask the owner for explicit '
            'approval for this model, phase and session. A request to implement, a technical sign-off, '
            'a standing auto-approval or an expired session approval is not tier approval.'
            % (phase, level, mid, '/'.join(map(str, expected)),
               ' or delegate planning to Tier 0' if phase == 'planning' else ' before implementation coordination'))


def record(repo, phase, model, session, quote=None):
    if not session:
        raise ValueError('a session ID is required; use the harness session ID, never a project-wide constant')
    reg = lib.load_reg()
    mid, level = identity(reg, model)
    if level is None:
        raise ValueError('unknown model tier; add the model to the roster first')
    if quote is not None and not quote.strip():
        raise ValueError('quote the explicit owner tier approval')
    lib.ensure_ignored(repo)
    with lib.locked(path(repo)):
        data = read(repo)
        if quote is not None:
            data.setdefault('approvals', []).append(dict(phase=phase, model=mid, level=level,
                session=session, owner_approval=quote.strip(), at=lib.now().isoformat()))
        else:
            why = problem(repo, phase, model, session, reg)
            if why:
                raise ValueError(why)
            data.setdefault('sessions', {})[session] = dict(model=mid, phase=phase)
        lib.write_json_atomic(path(repo), data)


def guard_coordinate(repo):
    model, sid = context(repo)
    # Old autonomous jobs did not inherit a model or session. Do not interrupt them
    # on upgrade. run/continue and newly launched sessions must identify themselves.
    if not model and not sid and not os.path.exists(path(repo)) and not lib.detect_coordinator():
        return None
    return problem(repo, 'coordinate', model, sid)


def default_coordinator(cli, reg=None, account=None):
    reg = reg if reg is not None else lib.load_reg()
    ad = lib.adapters()
    # Selecting the coordinator itself must include its login. This local draw
    # does not change worker account protection or quota reserves.
    for key in lib.pool(dict(reg, coordinator_as_peer=True), 'coordinate', ad):
        m = reg['models'][key]
        if (m['cli'] == cli and lib.level_of(reg, m, ad[cli]) == 1 and lib.healthy(reg, key)
                and (not account or lib.account_of(m, ad[cli]) == lib.account_of(
                    dict(m, env={ad[cli].get('account_env', ''): os.path.expanduser(account)}), ad[cli]))):
            return m['model']
    raise ValueError('no eligible Tier 1 coordinator for %s; refresh the roster or choose an approved exception' % cli)


def hook(event):
    command = (event.get('tool_input') or {}).get('command', '')
    if not isinstance(command, str):
        return None
    import re
    # Match absolute paths, installed skill links and bare command names, including
    # a command nested in a bgrun/SSH shell string. Read-only planning tools pass.
    moving = (re.search(r'\bpipeline[\s\"\x27]+(?:run|start|fix|retry|merge|_job)\b', command)
              or re.search(r'\brun-model\s+run\s+implement\b', command)
              or re.search(r'\bfinish\s+', command))
    if not moving:
        return None
    repo = lib.find_repo(required=False, start=event.get('cwd') or os.getcwd())
    if not repo:
        return None
    model = event.get('model')
    transcript = event.get('transcript_path')
    if transcript:
        try:
            with open(transcript, 'rb') as f:
                f.seek(0, 2)
                f.seek(max(0, f.tell() - 2 * 1024 * 1024))
                lines = f.read().decode(errors='replace').splitlines()
            for line in reversed(lines):
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                message = row.get('message') or {}
                if row.get('type') == 'assistant' and message.get('model'):
                    model = message['model']
                    break
        except OSError:
            return 'cannot read the current session transcript; identify the active model before coordinating'
    if not model:
        return 'active session model unavailable; switch to a verified Tier 1 coordinator before implementation'
    return problem(repo, 'coordinate', model, session_id() or event.get('session_id'))


def install_hook():
    settings = os.path.join(os.getenv('CLAUDE_CONFIG_DIR') or os.path.expanduser('~/.claude'), 'settings.json')
    command = shlex.quote(os.path.join(lib.HERE, 'phase-policy')) + ' hook'
    with lib.locked(settings):
        data = lib.read_json(settings) if os.path.exists(settings) else {}
        hooks = data.setdefault('hooks', {}).setdefault('PreToolUse', [])
        for group in hooks:
            group['hooks'] = [h for h in group.get('hooks', []) if 'phase-policy' not in h.get('command', '')]
        hooks[:] = [g for g in hooks if g.get('hooks')]
        hooks.append({'matcher': 'Bash', 'hooks': [{'type': 'command', 'command': command, 'timeout': 15}]})
        lib.write_json_atomic(settings, data)
    return settings
