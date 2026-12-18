"""Exercise only the builder's path policy, not the NumPy DSP or real assets."""
import argparse
import ast
import contextlib
import io
from pathlib import Path
import sys
import tempfile
from unittest.mock import patch

script = Path(__file__).resolve().parents[1] / 'build-production-brirs.py'
tree = ast.parse(script.read_text())
compile(tree, str(script), 'exec')
tree.body = [node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == 'main']
namespace = {'argparse': argparse, 'Path': Path}
exec(compile(tree, str(script), 'exec'), namespace)

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    source = root / 'fixture'
    for folder in ('Backup_BRIRs_v3.3.3', 'Experiments'):
        (source / folder).mkdir(parents=True)
    for node in ast.walk(tree):
        if isinstance(node, ast.BinOp) and isinstance(node.right, ast.Constant) and str(node.right.value).endswith('.wav'):
            folder = 'Experiments' if node.left.id == 'EXP_DIR' else 'Backup_BRIRs_v3.3.3'
            (source / folder / node.right.value).write_bytes(b'original')
    before = {p: p.read_bytes() for p in source.rglob('*.wav')}
    assert len(before) == 9
    link = root / 'link'
    link.symlink_to(source, target_is_directory=True)
    existing = root / 'existing'
    existing.mkdir()
    def stop_at_dsp(path):
        assert path in before
        raise InterruptedError('injected validation failure')
    namespace['read_wav_f32'] = stop_at_dsp
    for staging, error in [(source / 'nested', SystemExit), (link / 'nested', SystemExit),
                           (existing, FileExistsError), (root / 'fresh', InterruptedError)]:
        with patch.object(sys, 'argv', ['builder', '--source', str(source), '--staging', str(staging)]), \
             contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            try:
                namespace['main']()
            except error:
                pass
            else:
                raise AssertionError(staging)
    assert not (source / 'nested').exists()
    assert {p: p.read_bytes() for p in source.rglob('*.wav')} == before
print('Staging policy: 4 cases passed; no production files processed')
