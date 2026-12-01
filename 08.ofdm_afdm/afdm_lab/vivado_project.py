"""Copy the Vivado project definition and sources under a new project name."""
from pathlib import Path
import re
import shutil
from xml.sax.saxutils import quoteattr


def copy_project_sources(original: Path, destination: Path):
    sources = destination.with_suffix('.srcs')
    xml = original.read_text(encoding='utf-8')
    xml, count = re.subn(r'(<Project\b[^>]*?\bPath=)"[^"]*"',
                         lambda match: match[1] + quoteattr(destination.resolve().as_posix()),
                         xml, count=1)
    if not count:
        raise ValueError(f'Missing project path in {original}')
    shutil.copytree(original.with_suffix('.srcs'), sources)
    old_gen = (original.stem + '.gen/').encode()
    new_gen = (destination.stem + '.gen/').encode()
    for path in [*sources.rglob('*.bd'), *sources.rglob('*.xci')]:
        data = path.read_bytes()
        if old_gen in data:
            path.write_bytes(data.replace(old_gen, new_gen))
    destination.write_text(xml, encoding='utf-8')
