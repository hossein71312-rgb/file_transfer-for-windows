import pathlib
p = pathlib.Path('windows/runner/main.cpp')
s = p.read_text(encoding='utf-8')
fa = r'L"\u0627\u0646\u062a\u0642\u0627\u0644 \u0641\u0627\u06cc\u0644"'
s = s.replace('L"file_transfer"', fa)
p.write_text(s, encoding='utf-8')
print([l for l in s.splitlines() if 'Create(' in l])
