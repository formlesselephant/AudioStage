"""Summarize a completed full run. Quantiles are per minute, never pooled."""
from pathlib import Path
from statistics import median
import sys

rows = [s.split() for s in Path(sys.argv[1]).read_text().splitlines() if s.startswith('minute ')]
assert len(rows) == 70
for hz, channels, minutes in [(96000, 2, 30), (96000, 16, 30), (192000, 16, 10)]:
    group = [r for r in rows if int(r[1]) == hz and int(r[2]) == channels]
    assert [int(r[3]) for r in group] == list(range(1, minutes + 1))
    assert all(len(r) == 12 and int(r[4])*512 == 60*hz for r in group)
    assert all(0 < float(r[10]) <= .891252 and 0 <= float(r[11]) < 1e-5 for r in group)
    def col(i): return [int(r[i]) for r in group]
    rss = col(5)
    mid = col(6)
    print(hz, channels, 'blocks/late', sum(col(4)), sum(col(9)),
          'rss first/min/max/last', rss[0], min(rss), max(rss), rss[-1],
          'median first3/last3 ns', median(mid[:3]), median(mid[-3:]),
          'worst p99/max ns', max(col(7)), max(col(8)),
          'max error', max(float(r[11]) for r in group))
