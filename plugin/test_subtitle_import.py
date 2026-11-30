import base64
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import subtitle_import
from subtitle_helper import write_xlsx


class ImportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.book = self.root / '字幕.xlsx'
        write_xlsx(self.book, '测试', 25, 0, '00000000', [
            {'id': 'SUB-0001', 'track': 1, 'start': 0, 'end': 25,
             'in_tc': '00:00:00:00', 'out_tc': '00:00:00:24',
             'text': 'Hello', 'clip_id': 'test-clip'}])

    def request(self, token='pick'):
        inbox = self.root / 'inbox'
        inbox.mkdir(exist_ok=True)
        request = inbox / f'import__test__{token}.drt'
        request.touch()
        return request

    def run_picker(self, result=None, error=None):
        request = self.request()
        with patch.object(subtitle_import.sys, 'platform', 'darwin'), \
                patch.object(subtitle_import.subprocess, 'run', return_value=result, side_effect=error):
            subtitle_import.process(request)
        self.assertFalse(request.exists())
        return request.with_suffix('.setting').read_text()

    def test_picker_reads_bytes_without_reopening_original_path(self):
        content = self.book.read_bytes()
        expected = subtitle_import.read_workbook(self.book)
        self.book.unlink()
        result = self.run_picker(subprocess.CompletedProcess([], 0, content, b''))
        self.assertEqual(result, 'return ' + subtitle_import.lua(expected))

    def test_cancel(self):
        result = self.run_picker(subprocess.CompletedProcess([], 2, b'', b''))
        self.assertEqual(result, 'return ' + subtitle_import.lua({'cancelled': 1}))

    def test_permission_error(self):
        result = self.run_picker(subprocess.CompletedProcess([], 1, b'', b'Access denied'))
        self.assertEqual(result, 'return ' + subtitle_import.lua({'error': 'Access denied'}))

    def test_timeout(self):
        result = self.run_picker(error=subprocess.TimeoutExpired('picker', 300))
        self.assertEqual(result, 'return ' + subtitle_import.lua({'error': '选择文件超时，请重新运行字幕替换'}))

    def test_invalid_workbook(self):
        result = self.run_picker(subprocess.CompletedProcess([], 0, b'not an xlsx', b''))
        self.assertEqual(result, 'return ' + subtitle_import.lua({'error': 'File is not a zip file'}))

    def test_existing_path_requests(self):
        token = base64.urlsafe_b64encode(str(self.book).encode()).decode().rstrip('=')
        request = self.request(token)
        subtitle_import.process(request)
        self.assertEqual(request.with_suffix('.setting').read_text(),
                         'return ' + subtitle_import.lua(subtitle_import.read_workbook(self.book)))


if __name__ == '__main__':
    unittest.main()
