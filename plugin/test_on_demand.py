import base64
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import subtitle_helper as helper
import subtitle_import


class OnDemandTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / 'requests').mkdir()
        self.row = {'id': 'SUB-0001', 'clip_id': 'clip', 'track': 1,
                    'start': 0, 'end': 25, 'text': 'Hello',
                    'in_tc': '00:00:00:00', 'out_tc': '00:00:00:24'}

    def snapshot(self, name):
        path = self.root / 'requests' / name
        with zipfile.ZipFile(path, 'w') as z:
            z.writestr('project.xml', '<test/>')
        return path

    def test_empty_queue_process_exits(self):
        subprocess.run([sys.executable, helper.__file__, '--root', str(self.root), '--once'],
                       check=True, timeout=3, capture_output=True)

    def test_export_leaves_queue_empty_and_archives_snapshot(self):
        output = self.root / 'output'
        output.mkdir()
        token = base64.urlsafe_b64encode(str(output).encode()).decode().rstrip('=')
        source = self.snapshot(f'export__25__0__00000000__test__{token}.drt')
        with patch.object(helper, 'read_snapshot', return_value=('测试', 25, 0, '00000000', [self.row])), \
                patch.object(helper, 'reveal_path'):
            helper.process_once(self.root)
        self.assertFalse(list((self.root / 'requests').iterdir()))
        self.assertTrue((self.root / 'archive' / source.name).exists())
        self.assertEqual(len(list(output.glob('*.xlsx'))), 1)

    def test_import_response_is_outside_watched_queue(self):
        book = self.root / '字幕.xlsx'
        helper.write_xlsx(book, '测试', 25, 0, '00000000', [self.row])
        token = base64.urlsafe_b64encode(str(book).encode()).decode().rstrip('=')
        source = self.snapshot(f'import__test__{token}.drt')
        helper.process_once(self.root)
        response = self.root / 'responses' / source.with_suffix('.setting').name
        self.assertEqual(response.read_text(), 'return ' + subtitle_import.lua(subtitle_import.read_workbook(book)))
        self.assertFalse(list((self.root / 'requests').iterdir()))

    def test_cancel_removes_request(self):
        source = self.snapshot('import__cancel__pick.drt')
        with patch.object(subtitle_import.sys, 'platform', 'darwin'), \
                patch.object(subtitle_import.subprocess, 'run', return_value=subprocess.CompletedProcess([], 2, b'', b'')):
            helper.process_once(self.root)
        self.assertEqual((self.root / 'responses' / source.with_suffix('.setting').name).read_text(),
                         'return ' + subtitle_import.lua({'cancelled': 1}))
        self.assertFalse(list((self.root / 'requests').iterdir()))

    def test_failed_snapshot_produces_error_response_and_clears_queue(self):
        source = self.snapshot('import__broken__pick.drt')
        with patch.object(helper, 'wait_for_snapshot', side_effect=ValueError('写入超时')):
            helper.process_once(self.root)
        self.assertFalse(source.exists())
        self.assertTrue((self.root / 'failures' / source.name).exists())
        self.assertIn(subtitle_import.lua('写入超时'),
                      (self.root / 'responses' / source.with_suffix('.setting').name).read_text())

    def test_unknown_file_cannot_keep_restarting_worker(self):
        (self.root / 'requests' / '.DS_Store').write_bytes(b'test')
        helper.process_once(self.root)
        self.assertFalse(list((self.root / 'requests').iterdir()))
        self.assertTrue((self.root / 'failures' / '.DS_Store').exists())

    def test_incomplete_snapshot_has_bounded_wait(self):
        source = self.root / 'requests' / 'incomplete.drt'
        source.touch()
        with patch.object(helper.time, 'sleep'):
            with self.assertRaisesRegex(ValueError, '未完成写入'):
                helper.wait_for_snapshot(source, timeout=0.01)


if __name__ == '__main__':
    unittest.main()
