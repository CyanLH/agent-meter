#!/usr/bin/env python3
"""Check staged Git blobs before publishing. This is not a replacement for gitleaks."""
import os
import re
import struct
import zlib
import subprocess
import sys


def git(*args):
    p = subprocess.run(['git', *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if p.returncode:
        raise RuntimeError('git')
    return p.stdout


# Patterns deliberately cover common formats, not every possible secret or identity.
EMAIL = re.compile(rb'(?i)\b[a-z0-9.!#$%&\'*+/=?^_`{|}~-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)+\b')
HOME = re.compile(rb'(?i)(?:/' + rb'Users/|/' + rb'home/|[A-Z]:[\\/](?:Users|Documents and Settings)[\\/])[^/\\\s"\x00]+')
SECRET = re.compile(rb'(?i)(?:-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----|\b(?:sk|rk)-(?:proj-)?[a-z0-9_-]{20,}\b|\bgh[pousr]_[a-z0-9]{20,}\b|\bgithub_pat_[a-z0-9_]{20,}\b|\bAKIA[0-9A-Z]{16}\b|\bxox[baprs]-[a-z0-9-]{15,}\b|\bBearer\s+[a-z0-9._~+/=-]{20,}|["\']?(?:api[_-]?key|access[_-]?token|secret[_-]?key|client[_-]?secret|password)["\']?\s*[:=]\s*["\'][^"\'\r\n]{8,}["\'])')
# Reserved documentation domains are explicitly synthetic.
EXAMPLE = re.compile(rb'(?i)@(example\.(?:com|org|net)|example|invalid|localhost|test)$')
BAD_PART = re.compile(r'(?i)^(?:\.git|\.build|build|deriveddata|node_modules|\.swiftpm|\.venv|venv|\.idea|\.vscode|xcuserdata|logs?|\.codex|\.claude|\.aws|\.ssh|\.config)$')
BAD_NAME = re.compile(r'(?i)^(?:\.env(?:\..*)?|.*\.log(?:\..*)?|.*\.jsonl|.*\.xcuserstate|.*\.xcuserdatad|.*\.xcconfig\.local|credentials(?:\..*)?|.*\.(?:pem|key|p12|pfx|mobileprovision|keystore|jks)|id_(?:rsa|dsa|ecdsa|ed25519)(?:\..*)?|\.DS_Store)$')


def findings(data):
    result = set()
    if any(not EXAMPLE.search(m.group()) for m in EMAIL.finditer(data)):
        result.add('email')
    if HOME.search(data):
        result.add('home path')
    if SECRET.search(data):
        result.add('credential')
    return result


def public_png(data):
    """Require a well-formed PNG with no comments, EXIF, private chunks or embedded profiles."""
    if not data.startswith(b'\x89PNG\r\n\x1a\n'):
        return False
    cursor = 8
    saw_pixels = False
    while cursor + 12 <= len(data):
        size, kind = struct.unpack_from('>I4s', data, cursor)
        if kind not in (b'IHDR', b'sRGB', b'PLTE', b'gAMA', b'cHRM', b'tRNS', b'IDAT', b'IEND'):
            return False
        if cursor == 8 and (kind != b'IHDR' or size != 13):
            return False
        end = cursor + 8 + size
        if end + 4 > len(data) or zlib.crc32(data[cursor + 4:end]) != struct.unpack_from('>I', data, end)[0]:
            return False
        if kind == b'IDAT':
            saw_pixels = True
        cursor = end + 4
        if kind == b'IEND':
            return size == 0 and cursor == len(data) and saw_pixels
    return False


def safe_location(path, number):
    # A filename itself may contain a secret, identity, control characters or invalid UTF-8.
    try:
        name = path.decode('utf-8')
    except UnicodeDecodeError:
        return f'index entry {number}'
    if findings(path) or any(ord(c) < 32 or ord(c) == 127 for c in name):
        return f'index entry {number}'
    return name


def main():
    root = git('rev-parse', '--show-toplevel').rstrip(b'\n')
    os.chdir(os.fsdecode(root))
    entries = git('ls-files', '--stage', '-z').split(b'\0')
    entries = [e for e in entries if e]
    if not entries:
        print('FAIL: empty Git index', file=sys.stderr)
        return 1
    issues = []
    for number, entry in enumerate(entries, 1):
        meta, path = entry.split(b'\t', 1)
        mode, oid, stage = meta.split(b' ')
        location = safe_location(path, number)
        if stage != b'0':
            issues.append((location, 'unmerged index entry'))
            continue
        if mode == b'120000':
            issues.append((location, 'symbolic link'))
            continue
        if mode not in (b'100644', b'100755'):
            issues.append((location, 'unsupported index entry'))
            continue
        parts = os.fsdecode(path).split('/')
        if any(BAD_PART.fullmatch(p) for p in parts) or BAD_NAME.fullmatch(parts[-1]):
            issues.append((location, 'restricted file'))
        for category in findings(path):
            issues.append((location, category + ' in filename'))
        data = git('cat-file', 'blob', os.fsdecode(oid))
        for category in findings(data):
            issues.append((location, category))
        if path.lower().endswith(b'.png'):
            if not public_png(data):
                issues.append((location, 'unverified PNG metadata or structure'))
        elif b'\0' in data:
            issues.append((location, 'unsupported binary'))
    for location, category in sorted(set(issues)):
        print(f'FAIL: {category}: {location}', file=sys.stderr)
    if issues:
        return 1
    print(f'PASS: {len(entries)} staged entries checked')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, RuntimeError, ValueError):
        print('FAIL: unable to inspect Git index or blob', file=sys.stderr)
        sys.exit(2)
