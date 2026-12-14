"""Record only a public release whose complete remote bytes have been verified."""
from pathlib import Path
import datetime
import hashlib
import json
import subprocess
import package_canonical_tail as P

TOOLS = Path(__file__).resolve().parent
REPO = 'GabrielARL/daria-h23-results'


def api(endpoint):
    return json.loads(subprocess.check_output(['gh', 'api', endpoint], text=True))


def main():
    registration_path = TOOLS / 'tail-input-registration.json'
    registration_bytes = registration_path.read_bytes()
    registration_sha = hashlib.sha256(registration_bytes).hexdigest()
    registration = json.loads(registration_bytes)
    remote_path = TOOLS / 'remote-archive-verification.json'
    remote_bytes = remote_path.read_bytes()
    remote_sha = hashlib.sha256(remote_bytes).hexdigest()
    remote = json.loads(remote_bytes)
    P.require(remote['status'] == 'passed'
              and remote['local_registration_sha256'] == registration_sha
              and remote['sha256'] == registration['archive_sha256']
              and remote['bytes_read'] == registration['archive_bytes']
              and remote['release_tag'] == registration['release_tag']
              and remote['archive_name'] == registration['archive_name'],
              'Missing exact complete remote archive verification')
    repository = api('repos/' + REPO)
    P.require(repository['private'] is False, 'Delivery repository is not public')
    release = api('repos/' + REPO + '/releases/tags/' + registration['release_tag'])
    P.require(release['draft'] is False
              and release['tag_name'] == registration['release_tag']
              and release['published_at'], 'Release is not published')
    paths = [P.ARCHIVE, Path(str(P.ARCHIVE) + '.manifest.json'),
             TOOLS / (P.STEM + '-validation.json'), registration_path,
             TOOLS / 'HANDOFF.md', TOOLS / 'final-752-reference-audit.json',
             TOOLS / 'SHA256SUMS.txt']
    assets = {asset['name']: asset for asset in release['assets']}
    P.require(len(assets) == len(release['assets']) == len(paths)
              and set(assets) == {path.name for path in paths},
              'Release asset inventory differs from the verified delivery')
    recorded = []
    for path in paths:
        asset = assets[path.name]
        digest = P.sha(path)
        P.require(asset['state'] == 'uploaded'
                  and asset['size'] == path.stat().st_size
                  and asset['digest'] == 'sha256:' + digest,
                  'Remote asset bytes differ: ' + path.name)
        if path == P.ARCHIVE:
            P.require(digest == remote['sha256']
                      and asset['browser_download_url'] == registration['download_url'],
                      'Archive changed after round-trip verification')
        recorded.append({key: asset[key] for key in
                         ('id', 'name', 'size', 'digest', 'browser_download_url')})
    P.require(P.sha(registration_path) == registration_sha,
              'Registration changed while recording publication')
    P.require(P.sha(remote_path) == remote_sha,
              'Remote verification receipt changed while recording publication')
    record = {
        'schema_version': 1,
        'status': 'public_input_delivery_verified_receiver_registration_required',
        'recorded_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'repository': REPO, 'repository_private': False,
        'release_id': release['id'], 'release_tag': release['tag_name'],
        'release_url': release['html_url'], 'published_at': release['published_at'],
        'release_draft': False, 'assets': recorded,
        'registration_sha256': registration_sha,
        'remote_archive_verification_sha256': remote_sha,
        'full_remote_archive_download_verified': True,
        'case_start': 6001, 'case_end': 8272, 'case_count': 2272,
        'production_receiver_solves': 0, 'acer_receiver_launch_verified': False,
        'final_752_status': 'pending_by_explicit_user_instruction',
    }
    P.write_receipt(TOOLS / 'publication.json', record)
    print(json.dumps(record, indent=2))


if __name__ == '__main__':
    main()
