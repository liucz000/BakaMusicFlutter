"""Read-only URL-path inventory; intentionally omit query strings and secrets."""
import re
import subprocess
from pathlib import Path
from urllib.parse import urlsplit


def paths(source):
    found = set()
    for value in re.findall(r'https?://[^\s\'"`<>\\]+', source):
        url = urlsplit(value)
        found.add(url.netloc + url.path)
    return found


for repo, baseline, before_dir, after_dir, names in [
    (r'D:\Github\Music\LyraMesh', '2301365^', 'assets/plugins', 'assets/plugins',
     ['qq', 'wy', 'kg', 'kw', 'joox', 'soda', 'soda-k']),
    (r'D:\Github\Music\baka-plugins', '20bfcc9', 'plugins', 'plugins/v2',
     ['qq', 'wy', 'kg', 'kw', 'mg', 'bilibili', 'am']),
]:
    print(Path(repo).name, baseline)
    for name in names:
        before = subprocess.check_output(
            ['git', '-C', repo, 'show', f'{baseline}:{before_dir}/{name}.js'],
        ).decode('utf-8')
        after = Path(repo, after_dir, name + '.js').read_text(encoding='utf-8')
        old, new = paths(before), paths(after)
        print(name, 'old/new paths', len(old), len(new))
        for label, values in [('removed', old - new), ('added', new - old)]:
            for value in sorted(values):
                print(' ', label, value)
