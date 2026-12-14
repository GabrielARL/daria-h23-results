"""Upload verified input parts as a GitHub release using the existing Git credential."""
import argparse
import datetime
import http.client
import json
import os
from pathlib import Path
import subprocess
import urllib.error
import urllib.parse
import urllib.request
import bundle

REPO = 'GabrielARL/daria-h23-results'
BASE = 'https://api.github.com/repos/' + REPO


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('delivery', type=Path)
    parser.add_argument('--target', required=True)
    parser.add_argument('--notes', type=Path, required=True)
    args = parser.parse_args()
    root = args.delivery.resolve()
    manifest_path = root / 'archive-manifest.json'
    manifest = json.loads(manifest_path.read_text())
    bundle.require(manifest['all_archive_members_readback_verified'] and manifest['cases'] == 9024,
                   'Full local archive verification is required')
    bundle.require(not (root / 'release.json').exists(), 'Already published; inspect existing receipt')
    # The credential never enters arguments, logs, receipts, or persistent files.
    process = subprocess.run(['git', 'credential', 'fill'],
                             input='protocol=https\nhost=github.com\n\n', text=True,
                             capture_output=True,
                             env=dict(os.environ, GIT_TERMINAL_PROMPT='0', GCM_INTERACTIVE='Never'))
    bundle.require(process.returncode == 0, 'No noninteractive GitHub credential available')
    credential = dict(line.split('=', 1) for line in process.stdout.splitlines() if '=' in line)
    headers = {'Authorization': 'Bearer ' + credential['password'],
               'Accept': 'application/vnd.github+json', 'User-Agent': 'daria-input-delivery'}

    def api(url, method='GET', data=None):
        bundle.require(url.startswith('https://api.github.com/'), 'Unexpected API origin')
        request = urllib.request.Request(url, method=method, headers=headers,
                                         data=None if data is None else json.dumps(data).encode())
        if data is not None:
            request.add_header('Content-Type', 'application/json')
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)

    account = api('https://api.github.com/user')
    bundle.require(account['login'].lower() == 'gabrielarl', 'Unexpected GitHub account')
    tag = manifest['release_tag']
    assets = [manifest_path, root / 'SHA256SUMS.txt']
    assets += [root / p['name'] for p in manifest['parts']]
    expected = {p.name: {'sha256': bundle.sha(p), 'bytes': p.stat().st_size} for p in assets}
    for part in manifest['parts']:
        bundle.require(expected[part['name']] == {k: part[k] for k in ('sha256', 'bytes')},
                       'Local part changed since packaging')
    try:
        existing = api(BASE + '/releases/tags/' + urllib.parse.quote(tag, safe=''))
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        existing = None
    bundle.require(existing is None, 'Release already exists; inspect rather than overwrite')
    release = api(BASE + '/releases', 'POST', {
        'tag_name': tag, 'target_commitish': args.target,
        'name': 'N2048 rate 1/2 H3 physical inputs: 9024 verified cases',
        'body': args.notes.read_text(encoding='utf-8'), 'draft': True,
        'prerelease': False, 'make_latest': 'false'})
    bundle.write_json(root / 'release-draft.json', {
        'id': release['id'], 'tag': tag, 'target_commit': args.target,
        'created_utc': datetime.datetime.now(datetime.timezone.utc).isoformat()})
    uploaded = []
    for path in assets:
        query = urllib.parse.urlencode({'name': path.name})
        connection = http.client.HTTPSConnection('uploads.github.com', timeout=300, blocksize=1024**2)
        try:
            with path.open('rb') as stream:
                class ProgressReader:
                    sent = 0
                    reported = 0

                    def read(self, size):
                        data = stream.read(size)
                        self.sent += len(data)
                        if self.sent - self.reported >= 64 * 1024**2:
                            print(f'UPLOADING {path.name} {self.sent}/{path.stat().st_size}', flush=True)
                            self.reported = self.sent
                        return data

                connection.request('POST', f'/repos/{REPO}/releases/{release["id"]}/assets?' + query,
                                   body=ProgressReader(), headers=dict(headers, **{
                                       'Content-Type': 'application/octet-stream',
                                       'Content-Length': str(path.stat().st_size)}))
                response = connection.getresponse()
                payload = response.read()
            bundle.require(response.status == 201, f'Upload failed for {path.name}: HTTP {response.status}')
            asset = json.loads(payload)
        finally:
            connection.close()
        info = expected[path.name]
        bundle.require(asset['size'] == info['bytes'] and asset['state'] == 'uploaded',
                       'Uploaded asset size/state differs')
        bundle.require(asset.get('digest') == 'sha256:' + info['sha256'],
                       'GitHub server SHA256 differs or is unavailable; keep release draft for inspection')
        uploaded.append(dict(name=path.name, bytes=info['bytes'], sha256=info['sha256'],
                             github_asset_id=asset['id'], server_digest=asset['digest'],
                             download_url=asset['browser_download_url']))
        bundle.write_json(root / (path.name + '.upload.json'), uploaded[-1])
        print(f'UPLOADED AND SERVER-HASH VERIFIED {path.name}', flush=True)
    release = api(BASE + '/releases/' + str(release['id']), 'PATCH',
                  {'draft': False, 'make_latest': 'false'})
    bundle.require(not release['draft'], 'Release publication failed')
    published_assets = {a['id']: a for a in release['assets']}
    for saved in uploaded:
        published = published_assets[saved['github_asset_id']]
        bundle.require(published['size'] == saved['bytes'] and published['digest'] == saved['server_digest'],
                       'Published asset changed after draft upload')
        saved['download_url'] = published['browser_download_url']
    receipt = dict(status='published_server_sha256_verified', release_id=release['id'],
                   release_tag=tag, url=release['html_url'], target_commit=args.target,
                   published_utc=release['published_at'], assets=uploaded,
                   archive_manifest_sha256=expected[manifest_path.name]['sha256'],
                   publisher_sha256=bundle.sha(Path(__file__)),
                   remote_verification='GitHub upload response SHA256 and size for every asset',
                   receiving_host_verification_required=True, receiver_solves=0)
    bundle.write_json(root / 'release.json', receipt)
    print(json.dumps(receipt, indent=2), flush=True)


if __name__ == '__main__':
    main()
