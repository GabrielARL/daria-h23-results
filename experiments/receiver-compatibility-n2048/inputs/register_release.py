"""Verify a published input release, then commit its receipt and handoff to main."""
import argparse
import ctypes
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import urllib.request
import bundle


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('delivery', type=Path)
    parser.add_argument('registration', type=Path)
    parser.add_argument('--wait-pid', type=int, help='Wait for the Windows uploader process before registration')
    args = parser.parse_args()
    local, registration = args.delivery.resolve(), args.registration.resolve()
    bundle.write_json(local / 'publication-worker.json', dict(pid=os.getpid(),
                      wait_pid=args.wait_pid, source_sha256=bundle.sha(Path(__file__)),
                      registration=str(registration), status='started'))
    if args.wait_pid is not None:
        kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        kernel.OpenProcess.argtypes = [ctypes.c_ulong, ctypes.c_int, ctypes.c_ulong]
        kernel.OpenProcess.restype = ctypes.c_void_p
        kernel.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
        kernel.WaitForSingleObject.restype = ctypes.c_ulong
        kernel.CloseHandle.argtypes = [ctypes.c_void_p]
        handle = kernel.OpenProcess(0x00100000, False, args.wait_pid)
        if handle:
            print(f'WAITING for uploader PID {args.wait_pid}', flush=True)
            try:
                bundle.require(kernel.WaitForSingleObject(handle, 0xFFFFFFFF) == 0, 'Uploader wait failed')
            finally:
                kernel.CloseHandle(handle)
    repository = bundle.ROOT
    relative = registration.relative_to(repository).as_posix()

    def git(*arguments):
        return subprocess.check_output(['git', '-C', str(repository), *arguments], text=True).strip()

    bundle.require(git('branch', '--show-current') == 'main', 'Expected main checkout')
    bundle.require(git('remote', 'get-url', 'origin') ==
                   'https://github.com/GabrielARL/daria-h23-results.git', 'Unexpected repository')
    bundle.require(not git('diff', '--cached', '--name-only'), 'Preserve existing staged user work')
    receipt = json.loads((local / 'release.json').read_text())
    bundle.require(receipt['status'] == 'published_server_sha256_verified', 'Release not published')
    # Sync before editing; an overlapping user edit or divergent main stops this step.
    git('fetch', 'origin', 'main')
    git('merge', '--ff-only', 'origin/main')
    for name in ('delivery.json', 'README.md', 'archive-manifest.json.gz'):
        tracked = subprocess.check_output(['git', '-C', str(repository), 'show',
                                           'HEAD:' + relative + '/' + name])
        bundle.require((registration / name).read_bytes() == tracked, 'Handoff has local edits: ' + name)
    record = json.loads((registration / 'delivery.json').read_text())
    bundle.require(record['status'] == 'verified_locally_ready_to_upload', 'Handoff already updated')
    bundle.require(receipt['release_tag'] == record['release_tag'], 'Release tag differs')
    manifest = gzip.decompress((registration / 'archive-manifest.json.gz').read_bytes())
    bundle.require(hashlib.sha256(manifest).hexdigest() == record['archive_manifest_sha256'],
                   'Externally registered archive manifest differs')
    checksums = ''.join(p['sha256'] + '  ' + p['name'] + '\n' for p in record['parts']).encode()
    expected = {p['name']: (p['bytes'], p['sha256']) for p in record['parts']}
    expected['archive-manifest.json'] = (len(manifest), record['archive_manifest_sha256'])
    expected['SHA256SUMS.txt'] = (len(checksums), hashlib.sha256(checksums).hexdigest())
    request = urllib.request.Request('https://api.github.com/repos/GabrielARL/daria-h23-results/releases/tags/'
                                     + record['release_tag'], headers={'User-Agent': 'daria-input-delivery'})
    with urllib.request.urlopen(request, timeout=60) as response:
        remote = json.load(response)
    bundle.require(not remote['draft'] and remote['id'] == receipt['release_id'], 'Release is not public')
    bundle.require(remote['target_commitish'] == receipt['target_commit'], 'Release target differs')
    remote_assets = {a['name']: a for a in remote['assets']}
    receipt_assets = {a['name']: a for a in receipt['assets']}
    bundle.require(set(remote_assets) == set(receipt_assets) == set(expected), 'Release assets differ')
    for name, (size, digest) in expected.items():
        asset, saved = remote_assets[name], receipt_assets[name]
        bundle.require(asset['state'] == 'uploaded' and asset['size'] == saved['bytes'] == size
                       and asset.get('digest') == saved['server_digest'] == 'sha256:' + digest
                       and saved['sha256'] == digest and asset['id'] == saved['github_asset_id'],
                       'Published asset differs: ' + name)
        if saved['download_url'] != asset['browser_download_url']:
            saved['upload_time_download_url'] = saved['download_url']
            saved['download_url'] = asset['browser_download_url']
    source = subprocess.check_output(['git', '-C', str(repository), 'show',
                                      receipt['target_commit'] + ':experiments/receiver-compatibility-n2048/inputs/publish_delivery.py'])
    bundle.require(hashlib.sha256(source).hexdigest() == receipt['publisher_sha256'],
                   'Publisher source differs from release commit')
    bundle.require(not (registration / 'release.json').exists(), 'Release receipt already registered')
    receipt['public_asset_urls_verified'] = True
    bundle.write_json(registration / 'release.json', receipt)
    record.update(status='published_server_sha256_verified', release_url=receipt['url'],
                  receiving_host_verified=False, receiving_host_verification_required=True,
                  release_receipt_sha256=bundle.sha(registration / 'release.json'))
    (registration / 'delivery.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n',
                                               encoding='utf-8', newline='\n')
    text = '''# H3 N2048 physical inputs published for Acer

All 9,024 H3 N=2048 rate-1/2 physical input cases are complete and independently
verified. The H2 host (DESKTOP-BIIAJA2) generated this bundle for Acer
(DESKTOP-S3CP09N). Generation and initial verification took 447.156 seconds.
All six sample cases reproduced exactly across all five arrays; population and
tamper tests passed without skips. No acquisition or receiver solves occurred.

'''
    text += '[Download the complete physical bundle](' + receipt['url'] + ').\n\n'
    text += 'The archive contains all 28,969 files: physical objects, case receipts, source\n'
    text += 'snapshots, reference, completion and provenance. Every archive member passed\n'
    text += 'SHA256 readback. GitHub independently reported matching hashes and sizes for\n'
    text += 'all five release assets; the publication receipt is `release.json`.\n\n'
    text += 'Download all three parts into a fresh directory:\n\n'
    for part in record['parts']:
        text += '- [' + part['name'] + '](' + part['download_url'] + ')\n'
    text += '\nIn that directory, reconstruct and check the archive using PowerShell:\n\n```powershell\n'
    text += 'cmd /c copy /b ' + '+'.join(p['name'] for p in record['parts']) + ' ' + record['archive_name'] + '\n'
    text += "$archiveHash = (Get-FileHash -Algorithm SHA256 '" + record['archive_name'] + "').Hash.ToLowerInvariant()\n"
    text += "if ($archiveHash -ne '" + record['archive_sha256'] + "') { throw 'Archive checksum differs' }\n"
    text += 'New-Item -ItemType Directory -Path C:\\DARIA_N2048_H3_INPUTS -ErrorAction Stop\n'
    text += 'tar -xzf ' + record['archive_name'] + ' -C C:\\DARIA_N2048_H3_INPUTS\n```\n\n'
    text += 'From `experiments/receiver-compatibility-n2048/inputs`, verify using these\n'
    text += 'independently Git-registered pins, rather than trusting only bundle-local pins:\n\n```powershell\n'
    text += 'python -B bundle.py verify --output C:\\DARIA_N2048_H3_INPUTS --completion-sha '
    text += record['pins']['completion_sha256'] + ' --provenance-sha ' + record['pins']['provenance_sha256'] + '\n```\n\n'
    text += '''Acer's extraction and receiver-side verification have not been observed here.
Both receivers must use the same saved received arrays. The authenticated input
consumer, bounded offline worker/controller, source/host/output registration and
two real receiver preflight cases with full-state readback and measured RSS/storage
remain separate requirements. Run DARIA first, then IRIS after successful completion;
preserve the frozen objective and update schedules, one numerical worker/thread
and the 10 GiB reserve. Existing N1024 holds and H2 inputs are unchanged.

`registration.json` preserves the earlier local-only registration state;
`delivery.json` and `release.json` record the later full physical publication.
The compact receipts-and-source archive in Git excludes physical objects.
This is a new input registration, not archived-equivalence evidence or BER results.
'''
    (registration / 'README.md').write_text(text, encoding='utf-8', newline='\n')
    files = [relative + '/' + name for name in ('README.md', 'delivery.json', 'release.json')]
    git('add', '--', *files)
    bundle.require(set(git('diff', '--cached', '--name-only').splitlines()) == set(files),
                   'Unexpected staged files; inspect before committing')
    git('diff', '--cached', '--check')
    message = 'Deliver all 9024 N2048 H3 physical input cases to Acer via GitHub release\n\n'
    message += 'Published the complete 2950595457-byte archive in three parts. Every one of 28969 archive members passed readback; GitHub server SHA256 and byte counts match every asset. All five physical arrays are present for all 9024 H3 cases. Six sample cases reproduced exactly; independent verification and corruption tests passed. No receiver solves.\n\n'
    message += 'DOWNLOAD: ' + receipt['url'] + '\nARCHIVE SHA256: ' + record['archive_sha256'] + '\n'
    message += 'COMPLETION SHA256: ' + record['pins']['completion_sha256'] + '\nPROVENANCE SHA256: ' + record['pins']['provenance_sha256'] + '\n\n'
    message += 'ACER NEXT: download all three parts, concatenate and verify the Git-registered archive hash, extract into a fresh input directory, and run bundle.py verify against the independently registered completion/provenance pins. Then complete the authenticated consumer, bounded offline controller, source/host/output ACK and two real receiver preflight cases with full-state readback and measured RSS/storage. Run DARIA then IRIS without overlap, keeping objective/update schedules and the 10 GiB reserve. Remote extraction/preflight/launch is not claimed here. H2 inputs and existing N1024 holds are unchanged.\n'
    message_path = local / 'publication-commit-message.txt'
    message_path.write_text(message, encoding='utf-8', newline='\n')
    git('commit', '--file', str(message_path))
    commit = git('rev-parse', 'HEAD')
    git('push', 'origin', 'main')
    bundle.write_json(local / 'publication-commit.json', dict(status='pushed', commit=commit,
                      release_url=receipt['url'], receiving_host_verified=False))
    print('PUSHED ' + commit + '\n' + receipt['url'], flush=True)


if __name__ == '__main__':
    main()
