"""Cleanup ownership and recovery (2026-12-20).

Inspect every checkout of this repository, protect every related project's live
work, and archive before evicting dormant orphan work on an explicit clean.
Generated dependencies are reproducible; unmerged changes and private runtime
evidence are not. Never follow links, remove another repository, or kill jobs.
"""
import fnmatch
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import uuid

import maxxfactory_lib as lib

GENERATED = {'node_modules', '.venv', '__pycache__', '.pytest_cache', '.mypy_cache', '.ruff_cache',
             '.next', '.nuxt', '.turbo', '.astro', '.vite', '.svelte-kit', '.parcel-cache'}
RAW_DIFF = ('diff', '--no-ext-diff', '--no-textconv', '--no-color', '--src-prefix=a/', '--dst-prefix=b/')


def entries(repo):
    p = lib.git(repo, 'worktree', 'list', '--porcelain', '-z')
    if p.returncode:
        raise ValueError('cannot inspect repository worktrees')
    out, row = [], {}
    for item in p.stdout.split('\0') + ['']:
        if not item:
            if row:
                row['branch'] = row.get('branch', '').removeprefix('refs/heads/')
                out.append(row)
            row = {}
        else:
            k, _, value = item.partition(' ')
            row[k] = value
    return out


def state_context(rows, caller):
    paths, ids, branches, states = set(), set(), set(), {}
    for row in rows:
        path = row['worktree']
        if not os.path.exists(lib.state_path(path)):
            continue
        try:
            st = lib.load_state(path)
        except (OSError, ValueError):
            raise ValueError('cannot read related project state; nothing removed')
        if (not isinstance(st, dict)
                or (st.get('inflight') is not None and not isinstance(st['inflight'], dict))
                or (st.get('queue') is not None and not isinstance(st['queue'], list))):
            raise ValueError('invalid related project state; nothing removed')
        states[os.path.realpath(path)] = st
        if st.get('branch'):
            branches.add(st['branch'])
        inflight, queue = lib.open_tickets(st)
        live = set(inflight) | set(queue)
        ids.update(live)
        if live:
            paths.add(os.path.realpath(path))
        for ticket in live:
            paths.add(os.path.realpath(os.path.join(lib.worktrees_dir(path), ticket)))
            legacy = lib.legacy_worktrees_dir(path, st)
            if legacy:
                paths.add(os.path.realpath(os.path.join(legacy, ticket)))
        # The scratch checkout of a Blitz group review stays while the group is open (2026-12-23).
        for group in ((st.get('blitz') or {}).get('groups') or []):
            if group.get('stage') in lib.BLITZ_OPEN:
                paths.add(os.path.realpath(os.path.join(lib.worktrees_dir(path), group['id'])))
        for value in (st.get('inflight') or {}).values():
            if isinstance(value, dict) and value.get('wt'):
                paths.add(os.path.realpath(os.path.expanduser(value['wt'])))
    paths.add(os.path.realpath(caller))
    return paths, ids, branches, states


class Processes:
    def __init__(self):
        self.at = 0
        self.paths = None
        self.commands = []

    def refresh(self):
        if time.monotonic() - self.at < 5:
            return
        self.at = time.monotonic()
        found = []
        try:
            if os.path.isdir('/proc/self'):
                for name in os.listdir('/proc'):
                    if name.isdigit() and int(name) != os.getpid():
                        try:
                            found.append(os.path.realpath(os.readlink('/proc/' + name + '/cwd')))
                            for fd in os.listdir('/proc/' + name + '/fd'):
                                try:
                                    value = os.readlink('/proc/' + name + '/fd/' + fd)
                                    if value.startswith('/'):
                                        found.append(os.path.normpath(value))
                                except OSError:
                                    pass
                        except OSError:
                            pass
                self.paths = found
            else:
                p = subprocess.run(['lsof', '-nP', '-Fpn'], capture_output=True,
                                   text=True, timeout=60)
                self.paths = [os.path.normpath(line[1:]) for line in p.stdout.splitlines()
                              if line.startswith('n/')] or None
            p = subprocess.run(['ps', '-ax', '-o', 'pid=,command='], capture_output=True, text=True, timeout=15)
            self.commands = [line.split(None, 1)[1] for line in p.stdout.splitlines()
                             if len(line.split(None, 1)) == 2 and int(line.split(None, 1)[0]) != os.getpid()]
        except (OSError, ValueError, subprocess.TimeoutExpired):
            self.paths = None

    def busy(self, path):
        self.refresh()
        if self.paths is None:
            return 'process inspection unavailable'
        root = os.path.realpath(path).rstrip('/')
        if any(p == root or p.startswith(root + '/') for p in self.paths):
            return 'a process uses this directory'
        if any(root in command for command in self.commands):
            return 'a running command references this path'
        return None


def operation_pending(path):
    conflicts = lib.git(path, 'ls-files', '--unmerged', '-z')
    if conflicts.returncode:return 'cannot inspect saved index stages'
    if conflicts.stdout:return 'unresolved index entries, including conflicts without merge markers'
    flags = lib.git(path, 'ls-files', '-v', '-z')
    if flags.returncode:return 'cannot inspect index visibility flags'
    if any(entry and (entry[0] == 'S' or entry[0].islower()) for entry in flags.stdout.split('\0')):
        return 'index hides files with skip-worktree or assume-unchanged flags'
    for name in ('rebase-merge','rebase-apply','MERGE_HEAD','CHERRY_PICK_HEAD','REVERT_HEAD','sequencer','BISECT_LOG'):
        p=lib.git(path,'rev-parse','--git-path',name)
        if p.returncode:return 'cannot inspect Git operation state'
        value=p.stdout.strip()
        if os.path.exists(value if os.path.isabs(value) else os.path.join(path,value)):
            return 'Git operation in progress: '+name
    return None


def prune_missing(repo,row,dry):
    common=lib.git(repo,'rev-parse','--git-common-dir').stdout.strip()
    common=common if os.path.isabs(common) else os.path.join(repo,common)
    record=None
    for folder in pathlib.Path(common,'worktrees').glob('*'):
        try:link=(folder/'gitdir').read_text().strip()
        except OSError:continue
        if os.path.realpath(link)==os.path.realpath(os.path.join(row['worktree'],'.git')):
            record=folder;break
    if record is None or not (record/'index').is_file():
        return ('orphan',row['worktree'],'missing checkout; index ownership unverified')
    if any((record/name).exists() for name in ('rebase-merge','rebase-apply','MERGE_HEAD','CHERRY_PICK_HEAD','sequencer')):
        return ('orphan',row['worktree'],'missing checkout holds an unfinished Git operation')
    head=row.get('HEAD')
    if not head:return ('orphan',row['worktree'],'missing checkout HEAD unverified')
    p=subprocess.run(['git','-C',repo,'diff','--cached','--quiet',head],capture_output=True,
                     env=dict(os.environ,GIT_INDEX_FILE=str(record/'index')))
    if p.returncode:return ('orphan',row['worktree'],'missing checkout has staged or unverified work; index preserved')
    if dry:return ('pruned',row['worktree'],'missing checkout with clean saved index (dry run)')
    recovery='refs/maxxfactory/gc/missing-'+uuid.uuid4().hex
    if lib.git(repo,'update-ref',recovery,head).returncode:
        return ('orphan',row['worktree'],'could not preserve missing checkout HEAD')
    p=lib.git(repo,'worktree','remove','--force',row['worktree'])
    return ('pruned' if p.returncode==0 else 'orphan',row['worktree'],
            'missing checkout; HEAD preserved as '+recovery if p.returncode==0 else (p.stderr or p.stdout)[-200:])


def age(path, now):
    try:
        values = [os.lstat(path).st_mtime]
        marker = os.path.join(path, '.git')
        if os.path.exists(marker):
            values.append(os.stat(marker).st_mtime)
        # Editing an existing file does not update its parent directory's mtime.
        # Ignore reproducible dependency trees, but protect recent source and logs.
        if os.path.isdir(path):
            for root, dirs, files in os.walk(path, followlinks=False):
                dirs[:] = [d for d in dirs if d != '.git' and d not in GENERATED and not fnmatch.fnmatch(d, '.next-*')
                           and not os.path.islink(os.path.join(root, d))]
                for name in files:
                    values.append(os.lstat(os.path.join(root, name)).st_mtime)
        return max(0, now - max(values)) / 3600
    except OSError:
        return 0


def inspected(path, base):
    status = lib.git(path, 'status', '--porcelain=v1', '-z', '--untracked-files=normal')
    head = lib.git(path, 'rev-parse', 'HEAD')
    ahead = lib.git(path, 'rev-list', '--count', base + '..HEAD')
    if any(p.returncode for p in (status, head, ahead)):
        raise ValueError('Git inspection failed; nothing removed')
    return status.stdout, head.stdout.strip(), int(ahead.stdout.strip())


def merged(repo, base, head):
    p = lib.git(repo, 'merge-base', '--is-ancestor', head, base)
    if p.returncode == 0:
        return True
    p = lib.git(repo, 'cherry', base, head)
    return p.returncode == 0 and not any(line.startswith('+') for line in p.stdout.splitlines())


def signature(path):
    if not os.path.lexists(path):
        return None
    value = os.lstat(path)
    return [value.st_dev, value.st_ino, value.st_size, value.st_mtime_ns, value.st_ctime_ns, value.st_mode,
            os.readlink(path) if os.path.islink(path) else None]


def unchanged(path, meta):
    try:
        return all(signature(path if name == '.' or not meta.get('directory', os.path.isdir(path))
                             else os.path.join(path, name)) == value
                   for name, value in meta['signatures'].items())
    except OSError:
        return False


def verified_backup(path, saved):
    meta = lib.read_json(os.path.join(saved, 'recovery.json'))
    if 'index_entries' in meta:
        current = lib.git(path, 'ls-files', '--stage', '-z')
        if current.returncode or current.stdout != meta['index_entries']:return False
    return unchanged(path, meta)


def referenced_scratch(repo, roots):
    """Scratch can contain pinned inputs: age and Git ignore status are not proof."""
    protected = set()
    for folder in roots:
        if not os.path.isdir(folder) or os.path.islink(folder):continue
        rel = os.path.relpath(folder, repo).replace(os.sep, '/')
        refs = lib.git(repo, 'grep', '-I', '-h', '-F', '--', rel.rstrip('/') + '/')
        if refs.returncode not in (0, 1):
            raise ValueError('cannot verify scratch references; scratch preserved')
        for child in os.scandir(folder):
            literal = re.sub(r'(\W)', r'\\\1', rel + '/' + child.name)
            if re.search(literal + r'(?=$|[^A-Za-z0-9_.-])', refs.stdout):
                protected.add(os.path.realpath(child.path))
    return protected


def nested_repository(path):
    if not os.path.isdir(path):
        return False
    for root, dirs, files in os.walk(path, followlinks=False):
        if root != path and ('.git' in dirs or '.git' in files):
            if lib.git(root, 'rev-parse', '--git-common-dir').returncode == 0:
                return True
        dirs[:] = [d for d in dirs if d != '.git' and d not in GENERATED and not os.path.islink(os.path.join(root,d))]
    return False


def generated_only(path):
    """An unregistered directory with only reproducible caches needs no adoption."""
    for root, dirs, files in os.walk(path, followlinks=False):
        if files or any(os.path.islink(os.path.join(root, name)) for name in dirs):
            return False
        dirs[:] = [name for name in dirs if name not in GENERATED and not fnmatch.fnmatch(name, '.next-*')]
    return True


def delete_branch(repo, branch, expected):
    if any(row.get('branch') == branch for row in entries(repo)):
        return subprocess.CompletedProcess([], 1, '', 'branch became checked out')
    return lib.git(repo, 'update-ref', '-d', 'refs/heads/' + branch, expected)


def backup(repo, path, head=None, base=None, directory=None):
    """Store recoverable changes without modifying the user's index. Fail before removal."""
    root = directory or lib.pdir(repo, 'gc')
    if head:
        pending = operation_pending(path)
        if pending:raise ValueError(pending + '; nothing removed')
    if os.path.realpath(root) == os.path.realpath(path) or os.path.realpath(root).startswith(os.path.realpath(path).rstrip('/') + '/'):
        raise ValueError('recovery storage must be outside the item being removed')
    if nested_repository(path):
        raise ValueError('nested repository found; preserve it for separate cleanup')
    lib.ensure_ignored(repo)
    os.makedirs(root, mode=0o700, exist_ok=True)
    slug = re.sub(r'[^A-Za-z0-9-]+', '-', pathlib.Path(path).name).strip('-') or 'worktree'
    tag = slug + '-' + time.strftime('%Y%m%d-%H%M%S') + '-' + uuid.uuid4().hex[:8]
    dest = os.path.join(root, tag)
    os.mkdir(dest, 0o700)
    meta = {'path': path, 'repository': os.path.realpath(repo), 'head': head, 'base': base, 'regenerable_omitted': [], 'restore':
            'Restore the recorded HEAD as a worktree, apply staged.patch with --index, then unstaged.patch, and extract files.tgz.'}
    tracked = set()
    signatures = {'.': signature(path)}
    if head:
        index = lib.git(path, 'ls-files', '--stage', '-z')
        if index.returncode:raise ValueError('cannot preserve saved index; nothing removed')
        meta['index_entries'] = index.stdout
        ref = 'refs/maxxfactory/gc/' + tag
        if lib.git(repo, 'update-ref', ref, head).returncode:
            raise ValueError('could not preserve the commit; nothing removed')
        meta['recovery_ref'] = ref
        files = lib.git(path, 'ls-files', '-z')
        if files.returncode:
            raise ValueError('cannot inspect tracked files; nothing removed')
        tracked = set(files.stdout.split('\0')) - {''}
        changed = set()
        for args in (RAW_DIFF + ('--name-only', '-z'), RAW_DIFF + ('--cached', '--name-only', '-z')):
            p = lib.git(path, *args)
            if p.returncode:raise ValueError('cannot inspect tracked changes; nothing removed')
            changed.update(p.stdout.split('\0'))
        changed.discard('')
        if changed:
            for mode in ([], ['--cached']):
                attrs = subprocess.run(['git', '-C', path, 'check-attr', '-z', *mode, 'filter', '--stdin'],
                    input='\0'.join(sorted(changed)) + '\0', capture_output=True, text=True)
                if attrs.returncode or any(value not in ('unspecified', 'unset') for value in attrs.stdout.split('\0')[2::3]):
                    raise ValueError('changed files use an unverified Git filter; preserve for dedicated recovery')
        # A dirty filename can remain unchanged while its contents change. Capture
        # tracked files before either diff, including staged deletions and symlinks.
        signatures.update({name: signature(os.path.join(path, name)) for name in tracked})
        for name, args in [('staged.patch', RAW_DIFF + ('--cached', '--binary', 'HEAD')),
                           ('unstaged.patch', RAW_DIFF + ('--binary',))]:
            p = subprocess.run(['git', '-C', path, *args], capture_output=True)
            if p.returncode:
                raise ValueError('could not preserve changes; nothing removed')
            pathlib.Path(dest, name).write_bytes(p.stdout)
        p = lib.git(path, 'ls-files', '--others', '--ignored', '--exclude-standard', '--directory', '-z')
        q = lib.git(path, 'ls-files', '--others', '--exclude-standard', '--directory', '-z')
        if p.returncode or q.returncode:
            raise ValueError('cannot inspect private files; nothing removed')
        untracked = sorted(set((p.stdout + q.stdout).split('\0')) - {''})
        # Preserve the old gc patch interface, including untracked files, using a private index.
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, GIT_INDEX_FILE=os.path.join(tmp, 'index'))
            for args in [('read-tree', 'HEAD'), ('add', '-A')]:
                subprocess.run(['git', '-C', path, *args], env=env, capture_output=True, check=True)
            mb = lib.git(path, 'merge-base', base or 'HEAD', 'HEAD').stdout.strip() or 'HEAD'
            patch = subprocess.check_output(['git', '-C', path, *RAW_DIFF, '--cached', '--binary', mb], env=env)
        fd = os.open(os.path.join(root, tag + '.patch'), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, 'wb') as out:
            out.write(patch)
        archive_paths = untracked
    else:
        archive_paths = os.listdir(path) if os.path.isdir(path) else [os.path.basename(path)]
    def include(info):
        rel = info.name.rstrip('/')
        parts = pathlib.PurePosixPath(rel).parts
        if '.git' in parts and head:
            return None
        for i, part in enumerate(parts):
            if part in GENERATED or fnmatch.fnmatch(part, '.next-*'):
                prefix = '/'.join(parts[:i + 1])
                if not any(t == prefix or t.startswith(prefix + '/') for t in tracked):
                    if prefix not in meta['regenerable_omitted']:
                        meta['regenerable_omitted'].append(prefix)
                    return None
        signatures[info.name.rstrip('/')] = signature(os.path.join(path, info.name)) if os.path.isdir(path) else signature(path)
        return info
    archive = os.path.join(dest, 'files.tgz')
    with tarfile.open(archive, 'w:gz', dereference=False, compresslevel=1) as out:
        if os.path.isdir(path):
            for name in archive_paths:
                name = name.rstrip('/')
                if os.path.lexists(os.path.join(path, name)):
                    out.add(os.path.join(path, name), arcname=name, filter=include)
        else:
            out.add(path, arcname=os.path.basename(path), filter=include)
    # Re-open the archive before trusting it; all read/permission failures abort deletion.
    with tarfile.open(archive) as check:
        check.getmembers()
    meta['signatures'] = signatures
    meta['directory'] = os.path.isdir(path)
    if not unchanged(path, meta):
        raise ValueError('files changed while archiving; nothing removed')
    pathlib.Path(dest, 'recovery.json').write_text(json.dumps(meta, indent=2) + '\n')
    return dest


def collect(repo, dry=False, now=None, explicit=False, archive_orphans=False, archive_dir=None, retire_projects=False,
            within=None, scratch=(), keep=()):
    now = time.time() if now is None else now
    repo = os.path.realpath(repo)
    rows = entries(repo)
    if not rows:
        return []
    caller = lib.load_state(repo)
    roots = {os.path.abspath(lib.worktrees_dir(repo))}
    legacy = lib.legacy_worktrees_dir(repo, caller)
    if legacy:
        roots.add(os.path.abspath(legacy))
    paths, ids, protected_branches, states = state_context(rows, repo)
    kept_paths = {os.path.realpath(os.path.join(repo, os.path.expanduser(path))) for path in keep}
    def kept(path):
        return any(path == p or path.startswith(p + '/') or p.startswith(path + '/') for p in kept_paths)
    base = caller.get('branch') or 'HEAD'
    default = lib.git(repo, 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD').stdout.strip() or base
    if lib.git(repo, 'rev-parse', '--verify', base + '^{commit}').returncode:
        # Old project state can name a deleted branch. Use a verified default,
        # never treat a failed rev-list as evidence that the worktree is empty.
        base = default
    if lib.git(repo, 'rev-parse', '--verify', base + '^{commit}').returncode:
        base = rows[0].get('HEAD', 'HEAD')
    if lib.git(repo, 'rev-parse', '--verify', default + '^{commit}').returncode:
        default = base
    def in_scope(path):
        return within is None or os.path.commonpath([os.path.realpath(path), os.path.realpath(within)]) == os.path.realpath(within)
    roots = {root for root in roots if in_scope(root)}
    scratch_roots = set()
    for folder in scratch:
        path = os.path.abspath(os.path.join(repo, os.path.expanduser(folder)))
        real = os.path.realpath(path)
        if not real.startswith(repo + '/') or lib.reserved_dir(repo, pathlib.Path(os.path.relpath(real, repo)).parts[0]):
            raise ValueError('scratch must be inside the checkout, outside Git and runtime state')
        tracked = lib.git(repo, 'ls-files', '-z', '--', os.path.relpath(path, repo))
        if tracked.returncode or tracked.stdout:
            raise ValueError('scratch contains tracked files or cannot be verified; nothing removed')
        if not explicit:
            raise ValueError('scratch eviction requires an explicit clean')
        if in_scope(path):scratch_roots.add(path)
    protected_branches.add(base)
    protected_branches.add(rows[0].get('branch', ''))
    # Resolve relative refs in the caller, not in each candidate. In particular,
    # comparing a candidate's HEAD to its own HEAD would discard unique commits.
    base = lib.git(repo, 'rev-parse', '--verify', base + '^{commit}').stdout.strip()
    default = lib.git(repo, 'rev-parse', '--verify', default + '^{commit}').stdout.strip()
    if not base or not default:
        raise ValueError('cleanup base cannot be verified; nothing removed')
    processes = Processes()
    out = []
    known = {os.path.realpath(r['worktree']) for r in rows}
    done = set(caller.get('done') or [])
    min_hours = lib.GC_EMPTY_HOURS
    for row in rows[1:]:
        wt = os.path.realpath(row['worktree']); br = row.get('branch', ''); ticket = os.path.basename(wt)
        if not in_scope(wt):continue
        if kept(wt):
            if explicit:out.append(('kept',wt,'explicitly preserved input or worktree'))
            continue
        if os.path.islink(row['worktree']):
            if explicit:out.append(('kept', row['worktree'], 'symlink worktree path'))
            continue
        scoped = lib.in_worktrees_dir(repo, wt, caller)
        if not os.path.isdir(wt):
            if os.path.lexists(wt):
                out.append(('kept',wt,'registration path contains a file; ownership unverified'))
                continue
            if wt not in paths and ticket not in ids and 'locked' not in row and not processes.busy(wt):
                out.append(prune_missing(repo,row,dry))
            continue
        retire = False
        own_state = states.get(wt)
        if wt in paths or ticket in ids or 'locked' in row or br in {base, rows[0].get('branch')}:
            if explicit:out.append(('kept', wt, 'active/queued project, protected branch, or locked worktree'))
            continue
        if br in protected_branches or own_state is not None:
            if not (explicit and retire_projects and own_state is not None and not any(lib.open_tickets(own_state))):
                if explicit:out.append(('kept', wt, 'project anchor; closure must be verified before retirement'))
                continue
            if processes.busy(wt):
                if explicit:out.append(('kept', wt, 'project has a running process'))
                continue
            try:
                proof = subprocess.run([sys.executable, os.path.join(lib.HERE, 'gate'), 'delivery'], cwd=wt,
                    env=dict(os.environ, MAXXFACTORY_REPO=wt, GIT_TERMINAL_PROMPT='0'), capture_output=True, text=True, timeout=120)
            except (OSError,subprocess.TimeoutExpired):
                proof = None
            if proof is None or proof.returncode:
                out.append(('kept', wt, 'project delivery unverified; preserve its branch and state'))
                continue
            retire = True
        busy = processes.busy(wt)
        if busy:
            if explicit: out.append(('kept', wt, busy))
            continue
        pending=operation_pending(wt)
        if pending:
            if explicit:out.append(('kept',wt,pending))
            continue
        ref = default if retire or not scoped else base
        try:
            status, head, ahead = inspected(wt, ref)
        except ValueError as exc:
            out.append(('orphan', wt, str(exc))); continue
        hours = age(wt, now)
        completed = scoped and ticket in done
        safe = not status and merged(wt, ref, head)
        if completed:
            why = 'ticket done'
        elif safe and hours >= min_hours:
            why = 'no change and no commit for %d h' % hours
        elif explicit and archive_orphans and hours >= min_hours:
            why = 'dormant orphan; work preserved before eviction'
        else:
            if status or ahead:
                out.append(('orphan', wt, 'not in flight, %d commit(s) and %d changed file(s) of its own, idle %d h: '
                            'merge it, put it back in flight, or remove it' % (ahead, len([x for x in status.split('\0') if x]), hours)))
            elif explicit:
                out.append(('kept', wt, 'recent worktree; may still be reserved'))
            continue
        if dry:
            out.append(('removed', wt, why + ' (dry run)')); continue
        try:
            saved = backup(repo, wt, head, ref, archive_dir)
            # Recheck project ownership and working files after a potentially long backup.
            fresh_rows = entries(repo)
            fresh = state_context(fresh_rows, repo)
            locked = any(os.path.realpath(r['worktree']) == wt and ('locked' in r or r.get('branch', '') != br)
                         for r in fresh_rows)
            anchor_changed = retire and fresh[3].get(wt) != own_state
            newly_claimed = wt in fresh[0] or ticket in fresh[1] or anchor_changed
            if not retire:
                newly_claimed = newly_claimed or br in fresh[2] or wt in fresh[3]
            if newly_claimed or locked:
                out.append(('kept', wt, 'became active while saving; backup ' + saved)); continue
            processes.at = 0
            if inspected(wt, ref) != (status, head, ahead) or operation_pending(wt) or processes.busy(wt) or not verified_backup(wt, saved):
                out.append(('kept', wt, 'changed or became busy while saving; backup ' + saved)); continue
            p = lib.remove_worktree(repo, wt)
            if p.returncode:
                raise ValueError((p.stderr or p.stdout)[-200:])
            out.append(('removed', wt, why + '; saved in ' + saved))
            if br.startswith(lib.TICKET_BRANCH_PREFIXES) and (completed or safe):
                p = delete_branch(repo, br, head)
                if not p.returncode:out.append(('branch', br, 'worktree removed; recovery ref saved'))
        except (OSError, ValueError, subprocess.CalledProcessError, tarfile.TarError) as exc:
            out.append(('orphan', wt, 'not removed: ' + str(exc)))
    # Preserve all currently checked-out and project branches across the shared repository.
    paths, ids, protected_branches, states = state_context(entries(repo), repo)
    paths |= kept_paths
    used = {r.get('branch', '') for r in entries(repo)} | protected_branches | {base}
    for br in lib.git(repo, 'for-each-ref', '--format=%(refname:short)',
                      *('refs/heads/' + p for p in lib.TICKET_BRANCH_PREFIXES)).stdout.splitlines():
        ticket = br.split('/', 1)[1]
        if br in used or ticket in ids:continue
        p = lib.git(repo, 'rev-list', '--count', base + '..' + br)
        if p.returncode:continue
        if ticket in done or p.stdout.strip() == '0':
            if not dry:
                head = lib.git(repo, 'rev-parse', br).stdout.strip()
                if ticket in done and p.stdout.strip() != '0':
                    recovery = 'refs/maxxfactory/gc/branch-' + uuid.uuid4().hex
                    if lib.git(repo, 'update-ref', recovery, head).returncode:continue
                if delete_branch(repo, br, head).returncode:continue
            out.append(('branch', br, ('ticket done' if ticket in done else 'no commit of its own') + (' (dry run)' if dry else '')))
    out += collect_directories(repo, roots, known, paths, states, processes, dry, now, explicit and archive_orphans, archive_dir,
                               preserved=kept_paths)
    referenced = referenced_scratch(repo, scratch_roots)
    for path in sorted(referenced):out.append(('kept',path,'referenced by tracked source or documentation'))
    paths |= referenced
    out += collect_directories(repo, scratch_roots, known, paths, states, processes, dry, now, True, archive_dir, all_files=True,
                               preserved=kept_paths | referenced)
    out += lib.gc_stashes(repo, state_context(entries(repo), repo)[1], dry)
    return out


def collect_directories(repo, roots, known, protected, states, processes, dry, now, archive_orphans, archive_dir, all_files=False,
                        preserved=()):
    """Nested roots and abandoned runtime files do not appear in git worktree list."""
    out = []
    def protected_path(path):
        return (any(p == path or p.startswith(path.rstrip('/') + '/') for p in protected | set(states))
                or any(path.startswith(p.rstrip('/') + '/') for p in preserved))
    def visit(path, depth=0):
        if os.path.islink(path):return
        path = os.path.realpath(path)
        if any(path == p or path.startswith(p.rstrip('/') + '/') for p in preserved):return
        if not os.path.isdir(path) or depth > 4:return
        try: children = list(os.scandir(path))
        except OSError:return
        for child in children:
            p = child.path; real = os.path.realpath(p)
            if child.is_symlink() or real in known or protected_path(real):continue
            if child.is_dir(follow_symlinks=False):
                if any(k.startswith(real + '/') for k in known):
                    visit(p, depth + 1);continue
                if processes.busy(p) or age(p, now) < lib.GC_EMPTY_HOURS:continue
                if os.path.exists(lib.state_path(p)) and not all_files:
                    out.append(('kept',p,'unregistered project anchor; ownership and delivery unverified'))
                    continue
                if os.path.lexists(os.path.join(p, '.git')):
                    # A valid independent repository is never ours to delete.
                    if lib.git(p, 'rev-parse', '--git-common-dir').returncode == 0:continue
                    if not archive_orphans:continue
                if not os.listdir(p):
                    if not dry:os.rmdir(p)
                    out.append(('directory', p, 'empty leftover' + (' (dry run)' if dry else '')))
                elif archive_orphans or generated_only(p):
                    if dry:out.append(('directory', p, 'archive dormant orphan then remove (dry run)'));continue
                    try:
                        saved=backup(repo,p,directory=archive_dir)
                        fresh_rows=entries(repo)
                        fresh=state_context(fresh_rows,repo)
                        registered=any(os.path.realpath(r['worktree']) == real or os.path.realpath(r['worktree']).startswith(real+'/') for r in fresh_rows)
                        processes.at=0
                        if registered or protected_path(real) or any(x == real or x.startswith(real+'/') for x in fresh[0]) or processes.busy(p) or not verified_backup(p,saved):
                            out.append(('kept',p,'became active; backup '+saved));continue
                        lib.make_removable(p);shutil.rmtree(p)
                        out.append(('directory',p,'orphan saved in '+saved))
                    except (OSError,ValueError,tarfile.TarError) as exc:out.append(('orphan',p,'not removed: '+str(exc)))
            elif child.is_file(follow_symlinks=False) and (all_files or child.name.endswith('.log') or child.name in ('.DS_Store','Thumbs.db') or child.stat().st_size==0):
                if child.name=='.metadata_never_index' or age(p,now)<lib.GC_EMPTY_HOURS or processes.busy(p):continue
                if dry:out.append(('file',p,'old worktree-container scratch file (dry run)'));continue
                try:
                    saved=backup(repo,p,directory=archive_dir)
                    processes.at=0
                    if not processes.busy(p) and verified_backup(p,saved):os.unlink(p);out.append(('file',p,'saved in '+saved))
                except (OSError,ValueError,tarfile.TarError) as exc:out.append(('orphan',p,str(exc)))
        try:
            if not os.listdir(path) and not protected_path(path) and not processes.busy(path):
                if not dry:os.rmdir(path)
                out.append(('directory',path,'empty worktree root'+(' (dry run)' if dry else '')))
        except OSError:pass
    for root in sorted(roots):visit(root)
    return out
