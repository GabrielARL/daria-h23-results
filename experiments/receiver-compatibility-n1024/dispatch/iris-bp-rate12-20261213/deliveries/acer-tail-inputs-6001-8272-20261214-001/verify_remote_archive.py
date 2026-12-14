"""Stream the uploaded archive back and bind its bytes to the delivery pins."""
from pathlib import Path
import datetime
import hashlib
import json
import subprocess
import package_canonical_tail as P

TOOLS = Path(__file__).resolve().parent


def main():
    registration_path = TOOLS / 'tail-input-registration.json'
    registration_bytes = registration_path.read_bytes()
    registration_sha256 = hashlib.sha256(registration_bytes).hexdigest()
    registration = json.loads(registration_bytes)
    command = ['gh', 'release', 'download', registration['release_tag'],
               '--repo', 'GabrielARL/daria-h23-results', '--pattern',
               registration['archive_name'], '--output', '-']
    digest, size = hashlib.sha256(), 0
    with subprocess.Popen(command, stdout=subprocess.PIPE, stdin=subprocess.DEVNULL) as process:
        for block in iter(lambda: process.stdout.read(1024 * 1024), b''):
            digest.update(block)
            size += len(block)
        P.require(process.wait() == 0, 'Remote archive download failed')
    P.require(size == registration['archive_bytes']
              and digest.hexdigest() == registration['archive_sha256'],
              'Uploaded archive differs from verified local bytes')
    P.require(P.sha(registration_path) == registration_sha256,
              'Delivery registration changed during remote verification')
    result = {'status': 'passed',
              'verified_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'method': 'complete_remote_download_stream_sha256_and_byte_count',
              'release_tag': registration['release_tag'], 'archive_name': registration['archive_name'],
              'bytes_read': size, 'sha256': digest.hexdigest(),
              'local_registration_sha256': registration_sha256,
              'additional_archive_disk_copy_created': False}
    P.write_receipt(TOOLS / 'remote-archive-verification.json', result)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
