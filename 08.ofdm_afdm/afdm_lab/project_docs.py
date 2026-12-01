"""Read the project manuals from the dated vault, or from a standalone kit."""
from pathlib import Path
import posixpath
import re
from urllib.parse import unquote, urlsplit
from urllib.request import url2pathname


MANUALS = {
    'docs/afdm-workbench.md': ('2026-11-17', 'AFDM 分阶段工具包：从 04 继续'),
    'docs/experiments/20261117-afdm-workbench.md': ('2026-11-17', 'AFDM 后续阶段软件与功能 RTL 检查'),
    'hardware/README.md': ('2026-11-17', 'AFDM 功能 RTL 与板级接口边界'),
    'hardware/p047_ofdm/coax_5200/README.md': ('2026-11-27', 'P047Pro 5.200 GHz OFDM 同轴回环'),
    'hardware/tone_5200/README.md': ('2026-11-27', 'P047Pro 5.200 GHz 连续单音'),
}
RESULT_NAME = 'docs/experiments/20261117-afdm-workbench-results.json'
RESULT_SOURCE = 'artifacts/software_run_20261117_final/20261117-afdm-workbench-results.json'
LINK = re.compile(r'(\]\()([^()\s]+)(\))')
FENCE = re.compile(r'^ {0,3}(\x60{3,}|~{3,})(.*)$')


def project_manual(root, name):
    """Return the full standalone Markdown for one build or distribution entry."""
    local_copy = root / name
    if local_copy.is_file():
        return local_copy.read_bytes()

    vault = root.parent / '10.notebook' / '笔记'
    day, section = MANUALS[name]
    source = vault / day[:7] / (day + '.md')
    destinations = {(vault / date[:7] / (date + '.md'), heading): path
                    for path, (date, heading) in MANUALS.items()}
    destinations[(root / RESULT_SOURCE, '')] = RESULT_NAME

    def portable_link(match):
        uri = urlsplit(match.group(2))
        if uri.netloc or uri.scheme not in ('', 'file'):
            return match.group(0)
        if uri.scheme == 'file':
            target = Path(url2pathname(uri.path)).resolve()
        else:
            target = (source.parent / unquote(uri.path)).resolve() if uri.path else source
        member = destinations.get((target, unquote(uri.fragment)))
        if member is None:
            return match.group(0)
        rel = posixpath.relpath(member, posixpath.dirname(name) or '.')
        return match.group(1) + rel.replace(' ', '%20') + match.group(3)

    output = []
    fence = None
    for line in source.read_text(encoding='utf-8-sig').splitlines(keepends=True):
        marker = FENCE.match(line.rstrip('\r\n'))
        if fence is not None:
            if marker and marker[1][0] == fence[0] and len(marker[1]) >= len(fence) and not marker[2].strip():
                fence = None
        elif marker:
            fence = marker[1]
        elif line.startswith('## '):
            if output:
                break
            if line[3:].strip() == section:
                output.append('# ' + section + '\n')
            continue
        elif output:
            if line.startswith('###'):
                line = line[1:]
            line = LINK.sub(portable_link, line)
        if output:
            output.append(line)
    if not output:
        raise ValueError('Missing manual section {!r} in {}'.format(section, source))
    return (''.join(output).rstrip('\n') + '\n').encode('utf-8')
