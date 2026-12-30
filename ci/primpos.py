import hashlib
import json
import os
import re
import shutil
import urllib.request
import zipfile
from pathlib import Path

REPO = 'lcdsoftware/prim'
PACKAGES = {'windows-x64': 'primware.exe', 'linux-x64': 'primware'}


def api(path, output=None):
    request = urllib.request.Request(f'https://api.github.com/repos/{REPO}/{path}')
    request.add_unredirected_header('Authorization', 'Bearer ' + os.environ['GH_TOKEN'])
    request.add_header('Accept', 'application/vnd.github+json')
    with urllib.request.urlopen(request, timeout=90) as response:
        if output is None:
            return json.load(response)
        shutil.copyfileobj(response, output)


def validate(run, head, artifacts):
    expected = {'path': '.github/workflows/deploy.yml', 'head_branch': 'deploy',
                'event': 'push', 'status': 'completed', 'conclusion': 'success',
                'head_sha': head}
    if not all(run.get(k) == v for k, v in expected.items()):
        raise ValueError('La ejecución no corresponde al último deploy exitoso')
    if len(artifacts) != 2 or {a['name'] for a in artifacts} != set(PACKAGES):
        raise ValueError('Se requieren ambos paquetes de la misma ejecución')
    if any(a['expired'] for a in artifacts):
        raise ValueError('Artefacto vencido')


def inspect_package(path, executable, digest):
    sha = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1048576), b''):
            sha.update(block)
    if digest != 'sha256:' + sha.hexdigest():
        raise ValueError(f'Hash incorrecto para {path}')
    with zipfile.ZipFile(path) as package:
        if package.getinfo(executable).file_size == 0 or package.testzip():
            raise ValueError(f'Paquete incompleto: {path}')
    print(path.name, sha.hexdigest())


def main():
    run_id = os.environ['RUN_ID']
    if not re.fullmatch('[1-9][0-9]*', run_id):
        raise ValueError('ID de ejecución inválido')
    endpoint = f'actions/runs/{run_id}'
    run = api(endpoint)
    head = api('git/ref/heads/deploy')['object']['sha']
    artifacts = api(endpoint + '/artifacts')['artifacts']
    validate(run, head, artifacts)
    destination = Path('distribution')
    destination.mkdir()
    for item in artifacts:
        name = item['name']
        path = destination / (name + '.zip')
        with path.open('xb') as output:
            api(f"actions/artifacts/{item['id']}/zip", output)
        inspect_package(path, PACKAGES[name], item['digest'])
    print('Paquetes verificados para', head)


if __name__ == '__main__':
    main()
