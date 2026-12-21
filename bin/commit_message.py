#!/usr/bin/env python3
"""Remove coding-agent co-author lines from Git commit messages (2026-12-21).

Filter stdin by default. Git hooks pass the message file via 'hook'.
Preserve unrelated lines, human names, original encoding and line endings.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

CREDIT = re.compile(rb'^[ \t]*co[- \t]*authored[- \t]*by[ \t]*:[ \t]*(.*)', re.I)
AGENT = re.compile(
    rb'(?:anthropic )?claude(?: code| opus| sonnet| haiku| fable)?|'
    rb'(?:openai )?(?:codex|chatgpt|gpt)|(?:github )?copilot(?: coding agent)?|'
    rb'(?:google )?(?:gemini(?: cli| code assist)?|jules)|(?:xai )?grok(?: build)?|'
    rb'cursor(?: agent)?|devin(?: ai)?|aider|opencode|cline|windsurf|amazon q|'
    rb'code ?rabbit(?:ai)?|replit agent|factory droid|sourcegraph cody|'
    rb'amp(?: code)?|kiro|roo code|junie|openhands|github-copilot|'
    rb'(?:ai |coding |ai coding )(?:agent|assistant)', re.I)
MODEL = re.compile(rb'[ -](?:v?\d|gpt[- ]?\d|o\d|model\b).*', re.I)
MAIL = re.compile(
    rb'(?:noreply|claude)@anthropic\.com|(?:noreply|codex)@openai\.com|'
    rb'(?:noreply|cursor|cursoragent)@cursor\.(?:com|sh)|copilot@github\.com|'
    rb'(?:noreply|devin)@devin\.ai|gemini@google\.com|grok@x\.ai|'
    rb'(?:\d+\+)?(?:github-)?(?:copilot|claude|codex|cursor|devin|gemini-code-assist)'
    rb'(?:\[bot\]|-swe-agent)?@users\.noreply\.github\.com', re.I)


def agent_credit(line):
    match = CREDIT.match(line)
    if not match:
        return False
    name, _, address = match[1].partition(b'<')
    name = b' '.join(name.strip(b' \t\r"').split()).lower()
    address = address.partition(b'>')[0].strip()
    if MAIL.fullmatch(address) or MAIL.fullmatch(name):
        return True
    if re.search(rb'\b(?:ai (?:coding )?|coding )(?:agent|assistant)\b', name):
        return True
    name = name.removesuffix(b'[bot]').strip()
    return bool(AGENT.fullmatch(name) or AGENT.fullmatch(MODEL.sub(b'', name)))


def clean(message):
    return b''.join(line for line in message.splitlines(keepends=True) if not agent_credit(line))


def git(*args, **kwargs):
    return subprocess.check_output(['git', *args], **kwargs)


def pick_source(base):
    """Reuse a single existing commit without amending the source branch."""
    source = git('rev-parse', '--verify', 'HEAD').strip()
    message = git('show', '-s', '--format=%B', source)
    filtered = clean(message)
    if filtered != message:
        # Only the temporary object is new. Cherry-pick preserves the original author.
        env = os.environ.copy()
        for field, fmt in [('NAME', '%an'), ('EMAIL', '%ae'), ('DATE', '%aI')]:
            env['GIT_AUTHOR_' + field] = os.fsdecode(git('show', '-s', '--format=' + fmt, source).rstrip(b'\n'))
        source = git('commit-tree', source + b'^{tree}', '-p', base, input=filtered, env=env).strip()
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest='mode')
    hook = modes.add_parser('hook')
    hook.add_argument('file', type=Path)
    hook.add_argument('extra', nargs='*')
    ticket = modes.add_parser('ticket')
    ticket.add_argument('state', type=Path)
    ticket.add_argument('subject')
    ticket.add_argument('body')
    pick = modes.add_parser('pick')
    pick.add_argument('base')
    modes.add_parser('check')
    args = parser.parse_args()
    if args.mode == 'hook':
        message = args.file.read_bytes()
        filtered = clean(message)
        if filtered != message:
            args.file.write_bytes(filtered)
    elif args.mode == 'ticket':
        trailer = json.loads(args.state.read_text()).get('trailer') or ''
        message = '\n\n'.join(filter(None, (args.subject, args.body, trailer)))
        sys.stdout.buffer.write(clean(os.fsencode(message)))
    elif args.mode == 'pick':
        print(pick_source(args.base).decode())
    elif args.mode == 'check':
        message = git('show', '-s', '--format=%B', 'HEAD')
        if clean(message) != message:
            sys.exit('Coding-agent co-author in HEAD, stopping before publication')
    else:
        sys.stdout.buffer.write(clean(sys.stdin.buffer.read()))


if __name__ == '__main__':
    main()
