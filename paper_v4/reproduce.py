#!/usr/bin/env python3
"""Verify or reproduce the paper's tables and figures from archived results.

The archived build_results.py is unmodified. This adapter replaces filesystem
lookup of historical source paths with authenticated reads from this bundle.
No receiver is executed and no original workstation directory is accessed.
"""
import argparse
import importlib.util
from pathlib import Path
import sys

from bundle import Bundle, HERE, inside


def load_builder(bundle, output):
    spec = importlib.util.spec_from_file_location('archived_paper_builder', HERE / 'reference/build_results.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    # The existing provenance records deliberately keep their original paths.
    # ROOT is a virtual namespace; verified() resolves it through SOURCE_INDEX.
    original_root = Path(bundle.index['original_root'])
    module.ROOT = original_root
    module.PINS = original_root / 'joint/short_paper_cajode_coral_assets/data/pinned_sources.json'
    module.HERE = output

    def verified(path, expected):
        name = str(Path(path).relative_to(original_root))
        data = bundle.read(name, expected)
        module.SOURCE_HASHES[name] = expected
        return data.decode('utf-8')

    module.verified = verified
    return module


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument('--check', action='store_true', help='verify all artifacts and reproduce saved table contents in memory')
    action.add_argument('--output', type=Path, help='generate tables and plots in a new directory (requires Matplotlib)')
    action.add_argument('--unpack', type=Path, help='materialize all original archive files beneath a new directory')
    args = parser.parse_args()
    bundle = Bundle()
    files, artifacts = bundle.verify()
    print(f'Authenticated {files} release files and {artifacts} original artifacts.')
    if args.unpack:
        destination = args.unpack.resolve()
        destination.mkdir(parents=True, exist_ok=False)
        for name in bundle.index['source_artifacts']:
            target = inside(destination, name)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(bundle.read(name))
        print(f'Original archive bytes unpacked under {destination}')
        return
    output = HERE / 'reference' if args.check else args.output.resolve()
    if not args.check:
        output.mkdir(parents=True, exist_ok=False)
    module = load_builder(bundle, output)
    sys.argv = [str(HERE / 'reference/build_results.py')] + (['--check'] if args.check else [])
    module.main()


if __name__ == '__main__':
    main()
