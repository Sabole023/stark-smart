#!/usr/bin/env python3
"""l10n.py wrap  – wrap Vietnamese string literals in L(…)
   l10n.py check – every L("…") key must have 5 translations with the same placeholders"""
import re, sys, json, glob, os
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
VI = re.compile('[À-ɏẠ-ỹ]')  # Latin letters with marks; not Cyrillic
SKIP_FILES = {'Shared/Core/Lang.swift'}
SKIP_LINE = re.compile(r'LocalizedStringResource|IntentDescription|@Parameter|let vipTag|l10n-skip|replacingOccurrences\(of: "\(t"')

def literal(s, i):
    """s[i] == '"': returns (end, parts); parts = [('t',text)|('x',start,end)]"""
    j = i + 1; parts = []; buf = ''
    while s[j] != '"':
        if s[j] == '\\':
            if s[j+1] == '(':
                parts.append(('t', buf)); buf = ''
                k = j + 2; d = 1
                while d:
                    if s[k] == '"': k = literal(s, k)[0]; continue
                    if s[k] == '(': d += 1
                    if s[k] == ')': d -= 1
                    k += 1
                parts.append(('x', j + 2, k - 1)); j = k; continue
            buf += {'n': '\n', 't': '\t'}.get(s[j+1], s[j+1]); j += 2; continue
        buf += s[j]; j += 1
    parts.append(('t', buf))
    return j + 1, parts

def scan(s, wrap, keys, lo=0, hi=None):
    out = ''; i = lo; hi = len(s) if hi is None else hi
    while i < hi:
        if s.startswith('//', i):
            e = s.find('\n', i); e = hi if e < 0 else e; out += s[i:e]; i = e; continue
        if s.startswith('/*', i):
            e = s.index('*/', i) + 2; out += s[i:e]; i = e; continue
        if s.startswith('"""', i):
            e = s.index('"""', i + 3) + 3; out += s[i:e]; i = e; continue
        if s[i] == '"':
            e, parts = literal(s, i)
            inner = ''; p = i
            for a in parts:
                if a[0] == 'x':
                    inner += s[p:a[1]] + scan(s, wrap, keys, a[1], a[2]); p = a[2]
            inner += s[p:e]
            ls = s.rfind('\n', 0, i) + 1; le = s.find('\n', i)
            already = re.search(r'\bL\($', s[max(0, i-3):i])
            vi = any(a[0] == 't' and VI.search(a[1]) for a in parts)
            key = ''.join(a[1] if a[0] == 't' else '%@' for a in parts)
            if already: keys.append(key)
            elif vi and wrap and not SKIP_LINE.search(s[ls:le]): inner = 'L(' + inner + ')'; keys.append(key)
            elif vi and not wrap and not SKIP_LINE.search(s[ls:le]): print('CHƯA BỌC:', key[:80])
            out += inner; i = e; continue
        out += s[i]; i += 1
    return out

keys = []
for f in sorted(glob.glob('Shared/**/*.swift', recursive=True) + glob.glob('Widget/*.swift')):
    if f in SKIP_FILES: continue
    s = open(f, encoding='utf-8').read(); n = scan(s, sys.argv[1] == 'wrap', keys)
    if n != s and sys.argv[1] == 'wrap': open(f, 'w', encoding='utf-8').write(n)
keys = list(dict.fromkeys(keys))
if sys.argv[1] == 'wrap':
    json.dump(keys, open('/tmp/keys.json', 'w'), ensure_ascii=False, indent=0); print(len(keys))
else:
    T = json.load(open('Shared/Core/lang.json', encoding='utf-8')); bad = 0
    ph = lambda t: sorted(re.findall(r'%(?:\d\$)?@', t))
    for k in keys:
        if k not in T: print('THIẾU:', k); bad += 1
    for k, v in T.items():
        if len(v) != 5 or not all(x.strip() for x in v): print('THIẾU NGÔN NGỮ:', k); bad += 1
        for x in v:
            n = len(ph(k))
            if len(ph(x)) != n or (any('$' in p for p in ph(x)) and {int(p[1]) for p in ph(x)} != set(range(1, n+1))): print('SAI CHỖ TRỐNG:', k, '→', x); bad += 1
            if VI.search(re.sub('[À-ÿŒœ]', '', x)): print('CÒN TIẾNG VIỆT:', x); bad += 1
    print(len(keys), 'khoá,', len(T), 'bản dịch,', bad, 'lỗi'); sys.exit(bad > 0)
