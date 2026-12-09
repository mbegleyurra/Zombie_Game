"""Minimal text-level .tscn editing helpers (no Godot re-save, so diffs stay small and mergeable).

A scene is kept as a list of blocks; each block is one "[...]" header line plus its property lines (and the blank
line that follows). Blocks are only removed, inserted or have single property lines rewritten.
"""
import math
import re
import zlib

HDR = re.compile(r'^\[(\w+)(.*)\]\s*$')
ATTR = re.compile(r'(\w+)=("(?:[^"\\]|\\.)*"|\w+\("[^"]*"\)|[^\s\]]+)')


class Block:
    def __init__(self, text):
        self.text = text
        first = text.split('\n', 1)[0]
        m = HDR.match(first)
        self.kind = m.group(1) if m else ''
        self.attrs = {}
        if m:
            for k, v in ATTR.findall(m.group(2)):
                self.attrs[k] = v.strip('"') if v.startswith('"') else v
        self.removed = False

    # -- node helpers
    @property
    def name(self):
        return self.attrs.get('name', '')

    @property
    def parent(self):
        return self.attrs.get('parent')

    @property
    def path(self):
        p = self.parent
        if p is None:
            return '.'
        return self.name if p == '.' else p + '/' + self.name

    @property
    def instance(self):
        v = self.attrs.get('instance', '')
        m = re.match(r'ExtResource\("([^"]*)"\)', v)
        return m.group(1) if m else None

    def prop(self, key):
        m = re.search(r'^' + re.escape(key) + r' = (.*)$', self.text, re.M)
        return m.group(1) if m else None

    def set_prop(self, key, value):
        if self.prop(key) is not None:
            self.text = re.sub(r'^' + re.escape(key) + r' = .*$', key + ' = ' + value, self.text, count=1, flags=re.M)
        else:
            head, _, rest = self.text.partition('\n')
            self.text = head + '\n' + key + ' = ' + value + '\n' + rest

    def xform(self):
        return parse_xform(self.prop('transform'))


def parse_xform(v):
    """Transform3D text -> (rows 3x3, origin). Godot writes basis rows then origin."""
    if not v:
        return ([[1, 0, 0], [0, 1, 0], [0, 0, 1]], [0.0, 0.0, 0.0])
    n = [float(x) for x in re.search(r'\(([^)]*)\)', v).group(1).split(',')]
    return ([n[0:3], n[3:6], n[6:9]], n[9:12])


def fmt(x):
    if abs(x) < 1e-9:
        return '0'
    s = ('%.6f' % x).rstrip('0').rstrip('.')
    return s if s not in ('-0', '') else '0'


def xform_text(rows, o):
    vals = [rows[0][0], rows[0][1], rows[0][2], rows[1][0], rows[1][1], rows[1][2],
            rows[2][0], rows[2][1], rows[2][2], o[0], o[1], o[2]]
    return 'Transform3D(' + ', '.join(fmt(v) for v in vals) + ')'


def parse_vec3(v):
    return [float(x) for x in re.search(r'\(([^)]*)\)', v).group(1).split(',')]


def mat_vec(r, v):
    return [r[i][0] * v[0] + r[i][1] * v[1] + r[i][2] * v[2] for i in range(3)]


def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def yaw_rows(yaw):
    c, s = math.cos(yaw), math.sin(yaw)
    return [[c, 0, s], [0, 1, 0], [-s, 0, c]]


class Scene:
    def __init__(self, path):
        self.file = path
        raw = open(path, encoding='utf-8').read()
        parts = re.split(r'\n(?=\[)', raw)
        self.blocks = [Block(parts[0])] + [Block(p) for p in parts[1:]]
        self.by_path = {}
        self.children = {}
        self.uids = set()
        self.reindex()

    def reindex(self):
        self.by_path = {}
        self.children = {}
        self.uids = set()
        for b in self.blocks:
            if b.removed or b.kind != 'node':
                continue
            self.by_path[b.path] = b
            self.children.setdefault(b.parent, []).append(b)
            if 'unique_id' in b.attrs:
                self.uids.add(int(b.attrs['unique_id']))

    def save(self):
        out = '\n'.join(b.text for b in self.blocks if not b.removed)
        open(self.file, 'w', encoding='utf-8').write(out)

    # -- resources
    def ext_ids(self):
        return {b.attrs['path']: b.attrs['id'] for b in self.blocks if b.kind == 'ext_resource' and not b.removed}

    def ext_path(self, rid):
        for b in self.blocks:
            if b.kind == 'ext_resource' and b.attrs.get('id') == rid:
                return b.attrs.get('path')
        return None

    def ensure_ext(self, path, typ='PackedScene'):
        ids = self.ext_ids()
        if path in ids:
            return ids[path]
        rid = 'map_' + re.sub(r'[^A-Za-z0-9]', '_', path.rsplit('/', 1)[-1].rsplit('.', 1)[0])
        last = max(i for i, b in enumerate(self.blocks) if b.kind == 'ext_resource')
        prev = self.blocks[last]
        tail = prev.text.endswith('\n')
        if tail:
            prev.text = prev.text[:-1]
        self.blocks.insert(last + 1, Block('[ext_resource type="%s" path="%s" id="%s"]%s' % (typ, path, rid, '\n' if tail else '')))
        return rid

    def sub_by_id(self, sid):
        for b in self.blocks:
            if b.kind == 'sub_resource' and b.attrs.get('id') == sid and not b.removed:
                return b
        return None

    def add_sub(self, typ, sid, props):
        if self.sub_by_id(sid):
            return sid
        idx = max(i for i, b in enumerate(self.blocks) if b.kind in ('ext_resource', 'sub_resource') and not b.removed)
        body = ''.join('%s = %s\n' % kv for kv in props)
        self.blocks.insert(idx + 1, Block('[sub_resource type="%s" id="%s"]\n%s' % (typ, sid, body)))
        return sid

    # -- nodes
    def new_uid(self, key):
        u = zlib.crc32(key.encode()) & 0x7fffffff
        while u in self.uids or u == 0:
            u = (u * 1103515245 + 12345) & 0x7fffffff
        self.uids.add(u)
        return u

    def descendants(self, path):
        pre = path + '/'
        return [b for b in self.blocks if b.kind == 'node' and not b.removed and (b.parent == path or (b.parent or '').startswith(pre))]

    def remove_subtree(self, path):
        n = 0
        for b in [self.by_path.get(path)] + self.descendants(path):
            if b is not None and not b.removed:
                b.removed = True
                n += 1
        return n

    def index_of(self, block):
        return self.blocks.index(block)

    def insert_after_subtree(self, path, texts):
        """Inserts node blocks right after the last block of `path`'s subtree (keeps Godot's parent-before-child order)."""
        anchor = self.by_path[path]
        last = self.index_of(anchor)
        pre = path + '/'
        for i in range(last + 1, len(self.blocks)):
            b = self.blocks[i]
            if b.removed:
                continue
            if b.kind == 'node' and (b.parent == path or (b.parent or '').startswith(pre)):
                last = i
            elif b.kind == 'node':
                break
        for k, t in enumerate(texts):
            self.blocks.insert(last + 1 + k, Block(t))
        self.reindex()

    def rename(self, path, new_name):
        b = self.by_path[path]
        parent = b.parent
        new_path = new_name if parent == '.' else parent + '/' + new_name
        b.text = b.text.replace('[node name="%s"' % b.name, '[node name="%s"' % new_name, 1)
        b.attrs['name'] = new_name
        for d in self.descendants(path):
            old = d.parent
            np = new_path + old[len(path):]
            d.text = d.text.replace('parent="%s"' % old, 'parent="%s"' % np, 1)
            d.attrs['parent'] = np
        self.reindex()
        return new_path

    def unique_child_name(self, parent, base):
        names = {b.name for b in self.children.get(parent, [])}
        if base not in names:
            return base
        i = 0
        while '%s_%d' % (base, i) in names:
            i += 1
        return '%s_%d' % (base, i)
