#!/usr/bin/env python3
"""Strip credential-looking lines from the evidence before it is uploaded.

Logs of a public repo are public, and a phone agent's logcat is exactly where a
provider key or an Authorization header could end up. This runs over every text
file in the artifact folder, drops the offending lines and reports how many.
"""
import pathlib
import re
import sys

PATTERNS = [
    r'authorization\s*[:=]',
    r'bearer\s+[A-Za-z0-9._\-]{8,}',
    r'api[_-]?key\s*[:=]',
    r'["\']?apiKey["\']?\s*[:=]',
    r'x-api-key',
    r'sk-[A-Za-z0-9]{12,}',
    r'AIza[0-9A-Za-z_\-]{20,}',
    r'ghp_[A-Za-z0-9]{20,}',
    r'gho_[A-Za-z0-9]{20,}',
    r'github_pat_[A-Za-z0-9_]{20,}',
    r'password\s*[:=]',
    r'secret\s*[:=]',
    r'token\s*[:=]',
    r'key\s*[:=]\s*[A-Za-z0-9_\-]{16,}',
]
PAT = re.compile('|'.join(PATTERNS), re.I)
# .xml/.json are uiautomator dumps and are single-line files: a line-based
# filter would delete the whole dump, so they are left alone (they hold only
# on-screen text, no credentials).
SUFFIXES = {'.log', '.txt', '.tsv', '.csv'}


def main():
    root = pathlib.Path(sys.argv[1])
    stripped = files = 0
    for p in sorted(root.rglob('*')):
        if not p.is_file() or p.suffix.lower() not in SUFFIXES:
            continue
        try:
            lines = p.read_text('utf-8', 'replace').splitlines()
        except OSError:
            continue
        keep = [ln for ln in lines if not PAT.search(ln)]
        if len(keep) != len(lines):
            files += 1
            stripped += len(lines) - len(keep)
            p.write_text('\n'.join(keep) + '\n', 'utf-8')
    print(f'credential filter: {stripped} line(s) in {files} file(s) stripped')
    return 0


if __name__ == '__main__':
    sys.exit(main())
