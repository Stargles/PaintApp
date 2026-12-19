#!/usr/bin/env python3
"""Restore one revision from a manual recording. Revision 0 is the opening scene."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory


def member(root, name):
    path = Path(name)
    if not path.parts or path.is_absolute() or '..' in path.parts or str(path) != name:
        raise ValueError(f'unsafe package path {name!r}')
    return root / path


def restore(recording, output, revision=None):
    if output.exists() or output.is_symlink():
        raise ValueError(f'{output} already exists')
    with TemporaryDirectory(dir=output.parent) as scratch:
        root = Path(scratch) / 'scene.paintproj'
        root.mkdir()
        current = 0
        pending = {}
        stopped = False
        with recording.open('rb') as lines:
            for line in lines:
                row = json.loads(line)
                event = row['event']
                if stopped:
                    raise ValueError('data after recording stop')
                if event == 'recordingStopped':
                    if current and row.get('projectRevisions') != current:
                        raise ValueError('missing project revisions')
                    stopped = True
                if event == 'projectIncomplete':
                    raise ValueError('recording lost project data at revision ' + str(current))
                if event == 'projectChunk':
                    path = member(root, row['path'])
                    path.parent.mkdir(parents=True, exist_ok=True)
                    size, digest = pending.setdefault(path, (0, hashlib.sha256()))
                    if row['offset'] != size or row['revision'] != current:
                        raise ValueError('missing or out-of-order data')
                    data = base64.b64decode(row['bytes'], validate=True)
                    with path.open('ab' if size else 'wb') as fp:
                        fp.write(data)
                    digest.update(data)
                    pending[path] = size + len(data), digest
                if event == 'projectRevision':
                    if row['revision'] != current:
                        raise ValueError('missing or out-of-order revision')
                    if {str(p.relative_to(root)): h.hexdigest() for p, (_, h) in pending.items()} != row['files']:
                        raise ValueError('incomplete or damaged files')
                    for name in row['removed']:
                        member(root, name).unlink()
                    json.loads((root / 'manifest.json').read_bytes())
                    pending.clear()
                    current += 1
                    if current - 1 == revision:
                        break
        if current == 0:
            raise ValueError('no opening document in recording')
        if pending or (revision is None and not stopped) or (revision is not None and revision != current - 1):
            raise ValueError('recording ended before requested revision was complete')
        root.rename(output)
        return current - 1


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('recording', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--revision', type=int, help='default is the final committed edit')
    args = parser.parse_args()
    try:
        print('Restored revision', restore(args.recording, args.output, args.revision))
    except (ValueError, KeyError, OSError, TypeError) as error:
        parser.error(str(error))
