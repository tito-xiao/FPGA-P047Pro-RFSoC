"""Package own code and portable workbench docs with a per-file manifest."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from afdm_lab.project_docs import MANUALS, RESULT_NAME, RESULT_SOURCE, project_manual


def main(output=None):
    files = set()
    for folder, patterns in [
        ('afdm_lab', ['*.py']), ('configs', ['*.json']), ('notebooks', ['*.ipynb']),
        ('hardware', ['*.sv', '*.ps1', '*.tcl', '*.md']), ('tests', ['*.py']),
        ('scripts', ['*.py']),
    ]:
        for pattern in patterns:
            files.update((ROOT / folder).rglob(pattern))
    files.add(ROOT / 'requirements.txt')
    members = {p.relative_to(ROOT).as_posix(): p.read_bytes() for p in sorted(files)}
    for name in MANUALS:
        members[name] = project_manual(ROOT, name)
    result = ROOT / RESULT_SOURCE
    if not result.is_file():
        result = ROOT / RESULT_NAME  # standalone distribution
    members[RESULT_NAME] = result.read_bytes()
    output = Path(output) if output is not None else ROOT / 'artifacts/afdm_workbench.zip'
    output.parent.mkdir(parents=True, exist_ok=True)
    manifest = {}
    with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as archive:
        for name, data in sorted(members.items()):
            archive.writestr('afdm_workbench/' + name, data)
            manifest[name] = hashlib.sha256(data).hexdigest()
        archive.writestr('afdm_workbench/MANIFEST.json', json.dumps(manifest, indent=2))
    with zipfile.ZipFile(output) as archive:
        if archive.testzip() is not None:
            raise RuntimeError('Package CRC verification failed')
        for name, expected in manifest.items():
            if hashlib.sha256(archive.read('afdm_workbench/' + name)).hexdigest() != expected:
                raise RuntimeError('Manifest verification failed: ' + name)
    checksum = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix('.zip.sha256').write_text(checksum + '  ' + output.name + '\n', encoding='ascii')
    print(json.dumps(dict(path=str(output), files=len(manifest), bytes=output.stat().st_size,
                          sha256=checksum), indent=2))


if __name__ == '__main__':
    main()
