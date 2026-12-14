#!/usr/bin/env python3.11
"""Read-only publication/source-reference validation. No receivers or writes."""
from pathlib import Path
import hashlib
import json
import subprocess

ROOT = Path(__file__).resolve().parent


def digest(data):
    return hashlib.sha256(data).hexdigest()


def main():
    manifest = json.loads((ROOT / 'publication.json').read_text())
    assert manifest['schema_version'] == 1
    assert manifest['publication_scope'] == 'instructions_and_existing_arming_evidence_only'
    assert manifest['scientific_source_commit'] == '6840bb2a8076d50f799940da3f5107b42b555b0c'
    assert manifest['new_input_arrays_generated_for_this_publication'] == 0
    assert manifest['new_receiver_jobs_launched_for_this_publication'] == 0
    for relative, record in manifest['files'].items():
        path = Path(relative)
        assert not path.is_absolute() and '..' not in path.parts
        path = ROOT / path
        assert path.is_file() and not path.is_symlink()
        raw = path.read_bytes()
        assert len(raw) == record['bytes'] and digest(raw) == record['sha256'], relative
    repository = Path(subprocess.check_output(['git', 'rev-parse', '--show-toplevel'], cwd=ROOT, text=True).strip())
    for relative, record in manifest['repository_documents'].items():
        path = Path(relative)
        assert not path.is_absolute() and '..' not in path.parts
        raw = (repository / path).read_bytes()
        assert len(raw) == record['bytes'] and digest(raw) == record['sha256'], relative
    original = Path(manifest['original_execution_root'])
    config = json.loads((ROOT / 'implementation/config.json').read_text())
    support = json.loads((ROOT / 'support-references.json').read_text())['files']
    support_by_path = {entry['original_absolute_path']: entry for entry in support}
    assert len(support_by_path) == 7
    assert digest((ROOT / 'implementation/queue.py').read_bytes()) == config['script_sha256']
    assert digest((ROOT / 'implementation/test_queue.py').read_bytes()) == config['test_sha256']
    arming = json.loads((ROOT / 'arming-verified.json').read_text())
    assert digest((ROOT / 'implementation/config.json').read_bytes()) == arming['config_sha256']
    for name, expected in arming['implementation_sha256'].items():
        assert digest((ROOT / 'implementation' / name).read_bytes()) == expected, name
    for absolute, expected in config['source_pins'].items():
        if absolute in support_by_path:
            entry = support_by_path[absolute]
            assert entry['sha256'] == expected
            raw = subprocess.check_output(['git', 'show', entry['source_commit'] + ':' + entry['repository_path']], cwd=ROOT)
            assert digest(raw) == expected and len(raw) == entry['bytes'], absolute
        else:
            relative = Path(absolute).relative_to(original)
            assert digest((ROOT / 'implementation' / relative).read_bytes()) == expected, absolute
    status = json.loads((ROOT / 'status-snapshot.json').read_text())
    assert status['state'] == 'armed_waiting_h1'
    assert status['h3_numerical_work_started'] is False and status['h3_new_cases'] == 0
    assert status['h1_numerical_lock_owned'] is True
    print(json.dumps(dict(status='passed', publication_files=len(manifest['files']),
                         immutable_support_blobs=len(support), numerical_launches=0), sort_keys=True))


if __name__ == '__main__':
    main()
