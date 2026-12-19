#!/usr/bin/env python3
"""Read a uiautomator dump: list what is on screen, or find a node to tap.

  uitap.py texts  UI.xml              every text / content-desc on screen
  uitap.py tap    UI.xml 'REGEX'      "x y text" of the first node matching REGEX
  uitap.py cls    UI.xml 'EditText'   "x y class" of the first node whose class matches

Exit status 1 when nothing matches, so the shell can retry or report a miss.
No network, no model: the dump is the only input.
"""
import re
import sys
import xml.etree.ElementTree as ET

BOUNDS = re.compile(r'\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')


def nodes(path):
    root = ET.parse(path).getroot()
    for n in root.iter('node'):
        m = BOUNDS.match(n.get('bounds', ''))
        if not m:
            continue
        x1, y1, x2, y2 = (int(v) for v in m.groups())
        if x2 <= x1 or y2 <= y1:
            continue
        yield n, (x1 + x2) // 2, (y1 + y2) // 2


def labels(n):
    for key in ('text', 'content-desc'):
        v = (n.get(key) or '').strip()
        if v:
            yield v


def main():
    if len(sys.argv) < 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    mode, path = sys.argv[1], sys.argv[2]
    if mode == 'texts':
        seen = set()
        for n, x, y in nodes(path):
            for v in labels(n):
                if v in seen:
                    continue
                seen.add(v)
                print(f'    {v!r} @{x},{y} {n.get("class", "")}')
        return 0
    pattern = re.compile(sys.argv[3], re.I)
    if mode == 'tap':
        for n, x, y in nodes(path):
            for v in labels(n):
                if pattern.search(v):
                    print(f'{x} {y} {v}')
                    return 0
        return 1
    if mode == 'rowbtn':
        # the setup rows are: label on the left, button on the right. Find the
        # label, then the nearest tappable thing to its right on the same band.
        target = None
        for n, x, y in nodes(path):
            for v in labels(n):
                if pattern.search(v):
                    target = (x, y)
                    break
            if target:
                break
        if not target:
            return 1
        lx, ly = target
        best = None
        for n, x, y in nodes(path):
            if x <= lx or abs(y - ly) > 70:
                continue
            vals = list(labels(n))
            if not vals:
                continue
            if best is None or x < best[0]:
                best = (x, y, vals[0])
        if not best:
            return 1
        print(f'{best[0]} {best[1]} {best[2]}')
        return 0
    if mode == 'cls':
        for n, x, y in nodes(path):
            cls = n.get('class', '')
            if pattern.search(cls):
                print(f'{x} {y} {cls}')
                return 0
        return 1
    print(f'unknown mode {mode}', file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main())
