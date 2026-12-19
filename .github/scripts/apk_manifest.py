#!/usr/bin/env python3
"""Print the parts of an APK's binary AndroidManifest.xml this probe cares about.

No aapt2, no androguard: AndroidManifest.xml inside an APK is binary XML, so
this reads the string pool and the element chunks directly. It decodes
android:foregroundServiceType into flag names, which is what decides whether
MediaProjection is allowed on Android 14.

  apk_manifest.py app.apk
"""
import struct
import sys
import zipfile

FGS_FLAGS = {
    1: 'dataSync', 2: 'mediaPlayback', 4: 'phoneCall', 8: 'location',
    16: 'connectedDevice', 32: 'mediaProjection', 64: 'camera',
    128: 'microphone', 256: 'specialUse', 512: 'systemExempted',
}
ANDROID_ATTRS = {
    0x01010003: 'name', 0x01010001: 'label', 0x01010010: 'exported',
    0x01010024: 'value', 0x01010025: 'resource', 0x01010006: 'permission',
    0x01010009: 'protectionLevel', 0x01010000: 'theme',
    0x0101021b: 'versionName', 0x0101021c: 'versionCode',
    0x01010577: 'foregroundServiceType',
}


def read_strings(data, start):
    typ, header_size, size = struct.unpack_from('<HHI', data, start)
    count, style_count, flags, strings_start, styles_start = struct.unpack_from('<IIIII', data, start + 8)
    utf8 = bool(flags & 0x100)
    base = start + strings_start
    out = []
    for i in range(count):
        off = struct.unpack_from('<I', data, start + header_size + 4 * i)[0]
        p = base + off
        if utf8:
            n = data[p]; p += 1
            if n & 0x80:
                n = ((n & 0x7f) << 8) | data[p]; p += 1
            n2 = data[p]; p += 1
            if n2 & 0x80:
                n2 = ((n2 & 0x7f) << 8) | data[p]; p += 1
            out.append(data[p:p + n2].decode('utf-8', 'replace'))
        else:
            n = struct.unpack_from('<H', data, p)[0]; p += 2
            out.append(data[p:p + n * 2].decode('utf-16-le', 'replace'))
    return out


def decode(kind, value, strings):
    """A typed attribute value: the high byte of the raw data is its type."""
    t = (value >> 24) & 0xff
    v = value & 0xffffff
    if t == 0x01:
        return f'@res/0x{v:08x}'
    if t == 0x03:
        return strings[v] if 0 <= v < len(strings) else f'@{v}'
    if t == 0x12:
        return 'true' if v else 'false'
    return str(v)


def main():
    path = sys.argv[1]
    with zipfile.ZipFile(path) as z:
        data = z.read('AndroidManifest.xml')
    strings = read_strings(data, 8)
    offset = 8
    while offset + 8 <= len(data):
        typ, header_size, size = struct.unpack_from('<HHI', data, offset)
        if not size:
            break
        if typ == 0x0102:
            name = strings[struct.unpack_from('<I', data, offset + 20)[0]]
            attr_start, attr_size, attr_count = struct.unpack_from('<HHH', data, offset + 24)
            attrs = {}
            for i in range(attr_count):
                a = offset + 16 + attr_start + i * attr_size
                ns, aname, raw, value = struct.unpack_from('<IIII', data, a)
                key = ANDROID_ATTRS.get(aname, strings[aname] if aname < len(strings) else f'attr:{aname:#x}')
                attrs[key] = decode(aname, raw if raw != 0xffffffff else value, strings) if raw == 0xffffffff else strings[raw]
            if name in ('manifest', 'activity', 'service', 'permission'):
                parts = []
                for k in ('name', 'package', 'versionName', 'exported', 'permission', 'foregroundServiceType'):
                    if k in attrs:
                        v = attrs[k]
                        if k == 'foregroundServiceType':
                            try:
                                n = int(v)
                                v = '|'.join(FGS_FLAGS.get(1 << b, str(1 << b)) for b in range(16) if n & (1 << b)) or '0 (none)'
                            except ValueError:
                                pass
                        parts.append(f'{k}={v}')
                print(f'<{name} ' + ' '.join(parts) + '>')
        offset += size
    return 0


if __name__ == '__main__':
    sys.exit(main())
