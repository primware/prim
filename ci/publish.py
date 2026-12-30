import base64
import hashlib
import json
import os
import re
import subprocess
import tempfile
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

from primpos import PACKAGES, api

BASE = 'https://primware.net/wp-json/primware/v1/'
PUBLIC = 'https://primware.net/primpos/release/'
DIST = Path('distribution')


class Direct(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError('La URL de primware.net debe responder sin redirecciones')


def request(route, data=None, **params):
    url = BASE + route
    if params:
        url += '?' + urllib.parse.urlencode(params)
    binary = isinstance(data, bytes)
    if data is not None and not binary:
        data = json.dumps(data).encode()
    req = urllib.request.Request(url, data=data)
    auth = (os.environ['WP_USER'] + ':' + os.environ['WP_PASSWORD']).encode()
    req.add_unredirected_header('Authorization', 'Basic ' + base64.b64encode(auth).decode())
    req.add_header('Content-Type', 'application/octet-stream' if binary else 'application/json')
    with urllib.request.build_opener(Direct()).open(req, timeout=120) as response:
        return json.load(response)


def make_manifest():
    version = re.search(r'^version:\s*(\d+\.\d+\.\d+)(?:\+\d+)?\s*$',
                        Path('pubspec.yaml').read_text(), re.M)[1]
    meta = json.loads(Path('ci/release.json').read_text())
    platforms = {}
    for name, exe in PACKAGES.items():
        path = DIST / (name + '.zip')
        digest = hashlib.sha256()
        with path.open('rb') as stream:
            for chunk in iter(lambda: stream.read(1048576), b''):
                digest.update(chunk)
        with zipfile.ZipFile(path) as package:
            size = sum(i.file_size for i in package.infolist())
            required = ['data/icudtl.dat', 'flutter_windows.dll' if name.startswith('windows') else 'lib/libflutter_linux_gtk.so']
            if any(package.getinfo(item).file_size == 0 for item in required):
                raise ValueError('Distribución de Flutter incompleta')
        platforms[name] = dict(executable=exe, url=path.name, size=path.stat().st_size,
                               sha256=digest.hexdigest(), expandedSize=size)
    manifest = dict(schemaVersion=1, product='Prim POS', version=version,
                    releaseDate=datetime.now(timezone.utc).date().isoformat(),
                    releaseNotes=meta['releaseNotes'], updateType='optional',
                    minimumLauncherVersion='1.0.0', blockOlder=False,
                    dataSchema=meta.get('dataSchema') or 'isolated-' + version,
                    platforms=platforms)
    raw = json.dumps(manifest, ensure_ascii=False, separators=(',', ':')).encode()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / 'manifest.json'
        path.write_bytes(raw)
        signature = subprocess.check_output(['openssl', 'pkeyutl', '-sign', '-rawin',
                                             '-inkey', os.environ['SIGNING_KEY'], '-in', str(path)])
    if len(signature) != 64:
        raise ValueError('Se requiere una clave privada Ed25519 PEM')
    return raw, base64.b64encode(signature)


def check_head():
    head = api('git/ref/heads/deploy')['object']['sha']
    if head != subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip():
        raise ValueError('El checkout debe coincidir con deploy')


def deliver(raw, signature):
    chunk_size = min(request('status')['chunkSize'], 524288)
    if chunk_size < 1:
        raise ValueError('Tamaño de fragmento inválido')
    result = request('upload', dict(manifest=raw.decode(), signature=signature.decode()))
    release_id = hashlib.sha256(raw).hexdigest()
    if result['id'] != release_id:
        raise ValueError('Identificador incorrecto')
    if not result['published']:
        for platform in PACKAGES:
            with (DIST / (platform + '.zip')).open('rb') as stream:
                while True:
                    start = stream.tell()
                    chunk = stream.read(chunk_size)
                    if not chunk:
                        break
                    offset = request('upload', chunk, id=release_id, platform=platform, offset=start)
                    if offset['offset'] != stream.tell():
                        raise ValueError('Transferencia incompleta')
        check_head()
        request('publish', {'id': release_id})
    if request('status')['id'] != release_id:
        raise ValueError('Publicación no confirmada')
    for name, expected in [('manifest.json', raw), ('manifest.json.sig', signature)]:
        with urllib.request.build_opener(Direct()).open(PUBLIC + name, timeout=30) as response:
            if response.read(65537) != expected:
                raise ValueError('Revisar caché pública de ' + name)
    print('Publicación confirmada', PUBLIC, release_id)


if __name__ == '__main__':
    check_head()
    deliver(*make_manifest())
